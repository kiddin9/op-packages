#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <signal.h>
#include <syslog.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/select.h>
#include <sys/wait.h>
#include <sys/ioctl.h>
#include <net/if.h>
#include <netinet/in.h>
#include <netinet/ip.h>
#include <netinet/ip_icmp.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <errno.h>

#include <uci.h>
#include <libubox/blobmsg.h>
#include <libubox/blobmsg_json.h>
#include <libubus.h>

#include "linkbackd.h"

// DNS Header struct for raw check
struct dns_header {
	uint16_t id;
	uint16_t flags;
	uint16_t qdcount;
	uint16_t ancount;
	uint16_t nscount;
	uint16_t arcount;
};

// Global daemon state
static global_config_t global_cfg;
static link_t links[MAX_LINKS];
static int link_count = 0;
static volatile sig_atomic_t keep_running = 1;
static volatile sig_atomic_t hotplug_triggered = 0;
static struct ubus_context *ubus_ctx = NULL;

static int last_active_idx = -1;
static int manual_target_idx = -1;
static time_t last_switch_time = 0;
static char last_switch_reason[128] = "";
static bool conntrack_warned = false;

static uint16_t icmp_seq_counter = 0;
static uint16_t dns_txid_counter = 0;

// Prototypes
static void restore_all_metrics(void);
static void cleanup_probe_policy_routes(void);
static bool validate_loaded_config(void);

static void handle_sigusr1(int sig) {
	(void)sig;
	hotplug_triggered = 1;
}

static void handle_signal(int sig) {
	syslog(LOG_INFO, "Received signal %d, exiting...", sig);
	keep_running = 0;
}

// Execute command safely via fork + execvp without shell interpretation
static int run_argv(char *const argv[]) {
	pid_t pid = fork();
	if (pid < 0) {
		return -1;
	}
	if (pid == 0) {
		int devnull = open("/dev/null", O_RDWR);
		if (devnull >= 0) {
			dup2(devnull, STDIN_FILENO);
			dup2(devnull, STDOUT_FILENO);
			dup2(devnull, STDERR_FILENO);
			if (devnull > 2) close(devnull);
		}
		execvp(argv[0], argv);
		_exit(127);
	}
	int status = 0;
	while (waitpid(pid, &status, 0) < 0) {
		if (errno != EINTR) return -1;
	}
	if (WIFEXITED(status)) {
		return WEXITSTATUS(status);
	}
	return -1;
}

// Calculate standard RFC 1071 internet checksum
static uint16_t calc_checksum(const void *buf, size_t len) {
	const uint8_t *data = (const uint8_t *)buf;
	uint32_t sum = 0;
	while (len > 1) {
		sum += ((uint16_t)data[0] << 8) | data[1];
		data += 2;
		len -= 2;
	}
	if (len == 1) {
		sum += ((uint16_t)data[0] << 8);
	}
	while (sum >> 16) {
		sum = (sum & 0xFFFF) + (sum >> 16);
	}
	return (uint16_t)(~sum);
}

// Monotonic millisecond helper
static int64_t now_monotonic_ms(void) {
	struct timespec ts;
	if (clock_gettime(CLOCK_MONOTONIC, &ts) == 0) {
		return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
	}
	struct timeval tv;
	gettimeofday(&tv, NULL);
	return (int64_t)tv.tv_sec * 1000 + tv.tv_usec / 1000;
}

// Get primary IPv4 address of a network device (for targeted conntrack flush)
static bool get_device_ipv4(const char *device, char *ip_out, size_t ip_len) {
	if (!device || device[0] == '\0' || !ip_out || ip_len == 0) return false;
	ip_out[0] = '\0';

	int fd = socket(AF_INET, SOCK_DGRAM, 0);
	if (fd < 0) return false;

	struct ifreq ifr;
	memset(&ifr, 0, sizeof(ifr));
	strncpy(ifr.ifr_name, device, IFNAMSIZ - 1);

	bool ok = false;
	if (ioctl(fd, SIOCGIFADDR, &ifr) == 0) {
		struct sockaddr_in *sin = (struct sockaddr_in *)&ifr.ifr_addr;
		if (inet_ntop(AF_INET, &sin->sin_addr, ip_out, ip_len) != NULL) {
			ok = true;
		}
	}
	close(fd);
	return ok;
}

// Ubus Connection Management
static bool init_ubus_connection(void) {
	if (ubus_ctx) {
		return true;
	}
	ubus_ctx = ubus_connect(NULL);
	if (!ubus_ctx) {
		syslog(LOG_ERR, "Failed to connect to ubus daemon");
		return false;
	}
	return true;
}

static void close_ubus_connection(void) {
	if (ubus_ctx) {
		ubus_free(ubus_ctx);
		ubus_ctx = NULL;
	}
}

// Ubus Callback & Parsing Data Structure
struct iface_status_data {
	bool up;
	char device[MAX_NAME_LEN];
	char gateway[MAX_IP_LEN];
	bool found;
};

enum {
	IFACE_ATTR_UP,
	IFACE_ATTR_DEVICE,
	IFACE_ATTR_L3_DEVICE,
	IFACE_ATTR_ROUTE,
	__IFACE_ATTR_MAX
};

static const struct blobmsg_policy iface_policy[__IFACE_ATTR_MAX] = {
	[IFACE_ATTR_UP] = { .name = "up", .type = BLOBMSG_TYPE_BOOL },
	[IFACE_ATTR_DEVICE] = { .name = "device", .type = BLOBMSG_TYPE_STRING },
	[IFACE_ATTR_L3_DEVICE] = { .name = "l3_device", .type = BLOBMSG_TYPE_STRING },
	[IFACE_ATTR_ROUTE] = { .name = "route", .type = BLOBMSG_TYPE_ARRAY },
};

enum {
	ROUTE_ATTR_TARGET,
	ROUTE_ATTR_NEXTHOP,
	ROUTE_ATTR_MASK,
	__ROUTE_ATTR_MAX
};

static const struct blobmsg_policy route_policy[__ROUTE_ATTR_MAX] = {
	[ROUTE_ATTR_TARGET] = { .name = "target", .type = BLOBMSG_TYPE_STRING },
	[ROUTE_ATTR_NEXTHOP] = { .name = "nexthop", .type = BLOBMSG_TYPE_STRING },
	[ROUTE_ATTR_MASK] = { .name = "mask", .type = BLOBMSG_TYPE_INT32 },
};

static void iface_status_cb(struct ubus_request *req, int type, struct blob_attr *msg) {
	(void)type;
	struct iface_status_data *data = (struct iface_status_data *)req->priv;
	struct blob_attr *tb[__IFACE_ATTR_MAX];

	if (!msg) return;

	blobmsg_parse(iface_policy, __IFACE_ATTR_MAX, tb, blob_data(msg), blob_len(msg));

	if (tb[IFACE_ATTR_UP]) {
		data->up = blobmsg_get_bool(tb[IFACE_ATTR_UP]);
	}

	if (tb[IFACE_ATTR_L3_DEVICE]) {
		strncpy(data->device, blobmsg_get_string(tb[IFACE_ATTR_L3_DEVICE]), sizeof(data->device) - 1);
	} else if (tb[IFACE_ATTR_DEVICE]) {
		strncpy(data->device, blobmsg_get_string(tb[IFACE_ATTR_DEVICE]), sizeof(data->device) - 1);
	}

	if (tb[IFACE_ATTR_ROUTE]) {
		struct blob_attr *cur;
		int rem;
		blobmsg_for_each_attr(cur, tb[IFACE_ATTR_ROUTE], rem) {
			struct blob_attr *rt_tb[__ROUTE_ATTR_MAX];
			blobmsg_parse(route_policy, __ROUTE_ATTR_MAX, rt_tb, blobmsg_data(cur), blobmsg_len(cur));

			if (rt_tb[ROUTE_ATTR_NEXTHOP]) {
				const char *nh = blobmsg_get_string(rt_tb[ROUTE_ATTR_NEXTHOP]);
				if (nh && nh[0] != '\0') {
					strncpy(data->gateway, nh, sizeof(data->gateway) - 1);
					if (rt_tb[ROUTE_ATTR_TARGET]) {
						const char *tgt = blobmsg_get_string(rt_tb[ROUTE_ATTR_TARGET]);
						if (tgt && strcmp(tgt, "0.0.0.0") == 0) {
							break;
						}
					}
				}
			}
		}
	}

	data->found = true;
}

static bool get_interface_ubus_status(const char *ifname, char *device, int dev_len, char *gateway, int gw_len, bool *is_up) {
	*is_up = false;
	if (device && dev_len > 0) device[0] = '\0';
	if (gateway && gw_len > 0) gateway[0] = '\0';

	if (!ifname || ifname[0] == '\0') {
		return false;
	}

	if (!init_ubus_connection()) {
		return false;
	}

	char ubus_path[64];
	snprintf(ubus_path, sizeof(ubus_path), "network.interface.%s", ifname);

	uint32_t id;
	if (ubus_lookup_id(ubus_ctx, ubus_path, &id) != 0) {
		close_ubus_connection();
		if (!init_ubus_connection() || ubus_lookup_id(ubus_ctx, ubus_path, &id) != 0) {
			return false;
		}
	}

	struct iface_status_data data;
	memset(&data, 0, sizeof(data));

	int ret = ubus_invoke(ubus_ctx, id, "status", NULL, iface_status_cb, &data, 1000);
	if (ret != 0 || !data.found) {
		return false;
	}

	*is_up = data.up;
	if (device && dev_len > 0) {
		strncpy(device, data.device, dev_len - 1);
		device[dev_len - 1] = '\0';
	}
	if (gateway && gw_len > 0) {
		strncpy(gateway, data.gateway, gw_len - 1);
		gateway[gw_len - 1] = '\0';
	}

	return true;
}

// Per-gateway policy route setup for multi_gw mode so probes strictly traverse the target gateway
static bool ensure_probe_policy_route(link_t *link, bool force_refresh) {
	if (global_cfg.mode != MODE_MULTI_GW) return true;
	if (link->device[0] == '\0' || link->gateway[0] == '\0' || link->probe_mark == 0) return false;

	if (!force_refresh && link->probe_route_ready &&
	    strcmp(link->probe_route_dev, link->device) == 0 &&
	    strcmp(link->probe_route_gw, link->gateway) == 0) {
		return true;
	}

	char mark_str[32];
	char table_str[16];
	char prio_str[16];
	snprintf(mark_str, sizeof(mark_str), "0x%x", link->probe_mark);
	snprintf(table_str, sizeof(table_str), "%d", link->probe_table);
	snprintf(prio_str, sizeof(prio_str), "%d", PROBE_RULE_PRIO);

	// 1. Maintain dedicated route table pointing strictly to this gateway
	char *route_argv[] = {
		"ip", "route", "replace", "default",
		"via", link->gateway,
		"dev", link->device,
		"table", table_str,
		NULL
	};
	if (run_argv(route_argv) != 0) {
		syslog(LOG_ERR, "Failed to install probe policy route for %s (gw=%s, dev=%s, table=%d)",
		       link->name, link->gateway, link->device, link->probe_table);
		link->probe_route_ready = false;
		return false;
	}

	// 2. Idempotently ensure ip rule maps probe_mark -> probe_table
	char *rule_del_argv[] = {
		"ip", "rule", "del",
		"fwmark", mark_str,
		"lookup", table_str,
		"priority", prio_str,
		NULL
	};
	run_argv(rule_del_argv);

	char *rule_add_argv[] = {
		"ip", "rule", "add",
		"fwmark", mark_str,
		"lookup", table_str,
		"priority", prio_str,
		NULL
	};
	if (run_argv(rule_add_argv) != 0) {
		syslog(LOG_ERR, "Failed to install probe policy rule for %s (mark=%s, table=%d)",
		       link->name, mark_str, link->probe_table);
		link->probe_route_ready = false;
		return false;
	}

	strncpy(link->probe_route_dev, link->device, sizeof(link->probe_route_dev) - 1);
	link->probe_route_dev[sizeof(link->probe_route_dev) - 1] = '\0';
	strncpy(link->probe_route_gw, link->gateway, sizeof(link->probe_route_gw) - 1);
	link->probe_route_gw[sizeof(link->probe_route_gw) - 1] = '\0';
	link->probe_route_ready = true;
	return true;
}

static void cleanup_probe_policy_routes(void) {
	if (global_cfg.mode != MODE_MULTI_GW) return;

	char prio_str[16];
	snprintf(prio_str, sizeof(prio_str), "%d", PROBE_RULE_PRIO);

	for (int i = 0; i < MAX_LINKS; i++) {
		char mark_str[32];
		char table_str[16];
		snprintf(mark_str, sizeof(mark_str), "0x%x", (unsigned int)(PROBE_MARK_BASE + i + 1));
		snprintf(table_str, sizeof(table_str), "%d", PROBE_TABLE_BASE + i);

		char *rule_del_argv[] = {
			"ip", "rule", "del",
			"fwmark", mark_str,
			"lookup", table_str,
			"priority", prio_str,
			NULL
		};
		run_argv(rule_del_argv);

		char *flush_argv[] = {
			"ip", "route", "flush", "table", table_str,
			NULL
		};
		run_argv(flush_argv);
	}
}

// Native raw ICMP Echo probe with SO_BINDTODEVICE + optional SO_MARK (no shell / BusyBox ping dependency)
static bool run_ping_check(const char *device, const char *target, int timeout, uint32_t mark, int *rtt_ms) {
	if (device[0] == '\0' || target[0] == '\0') return false;
	if (timeout <= 0) timeout = 1;
	*rtt_ms = -1;

	struct sockaddr_in dst;
	memset(&dst, 0, sizeof(dst));
	dst.sin_family = AF_INET;
	if (inet_pton(AF_INET, target, &dst.sin_addr) <= 0) {
		return false;
	}

	int sockfd = socket(AF_INET, SOCK_RAW, IPPROTO_ICMP);
	if (sockfd < 0) {
		return false;
	}

	int flags = fcntl(sockfd, F_GETFL, 0);
	if (flags >= 0) {
		fcntl(sockfd, F_SETFL, flags | O_NONBLOCK);
	}

	if (setsockopt(sockfd, SOL_SOCKET, SO_BINDTODEVICE, device, strlen(device)) < 0) {
		close(sockfd);
		return false;
	}

	if (mark > 0) {
		if (setsockopt(sockfd, SOL_SOCKET, SO_MARK, &mark, sizeof(mark)) < 0) {
			close(sockfd);
			return false;
		}
	}

	uint8_t packet[16];
	memset(packet, 0, sizeof(packet));

	uint16_t pid_id = (uint16_t)(getpid() & 0xFFFF);
	uint16_t seq = ++icmp_seq_counter;
	if (seq == 0) seq = ++icmp_seq_counter;

	// ICMP Echo Request header (8 bytes) + 8-byte payload
	packet[0] = ICMP_ECHO;
	packet[1] = 0;
	packet[2] = 0;
	packet[3] = 0;
	packet[4] = (uint8_t)(pid_id >> 8);
	packet[5] = (uint8_t)(pid_id & 0xFF);
	packet[6] = (uint8_t)(seq >> 8);
	packet[7] = (uint8_t)(seq & 0xFF);
	memcpy(packet + 8, "LINKBACK", 8);

	uint16_t csum = calc_checksum(packet, sizeof(packet));
	packet[2] = (uint8_t)(csum >> 8);
	packet[3] = (uint8_t)(csum & 0xFF);

	int64_t start_ms = now_monotonic_ms();
	int64_t deadline_ms = start_ms + (int64_t)timeout * 1000;

	if (sendto(sockfd, packet, sizeof(packet), 0, (struct sockaddr *)&dst, sizeof(dst)) < 0) {
		close(sockfd);
		return false;
	}

	uint8_t recv_buf[512];
	while (1) {
		int64_t now_ms = now_monotonic_ms();
		int64_t remain_ms = deadline_ms - now_ms;
		if (remain_ms <= 0) {
			break;
		}

		fd_set readfds;
		FD_ZERO(&readfds);
		FD_SET(sockfd, &readfds);
		struct timeval tv;
		tv.tv_sec = remain_ms / 1000;
		tv.tv_usec = (remain_ms % 1000) * 1000;

		int sel = select(sockfd + 1, &readfds, NULL, NULL, &tv);
		if (sel < 0) {
			if (errno == EINTR && keep_running) continue;
			break;
		}
		if (sel == 0) {
			break;
		}

		struct sockaddr_in from;
		socklen_t from_len = sizeof(from);
		ssize_t n = recvfrom(sockfd, recv_buf, sizeof(recv_buf), 0, (struct sockaddr *)&from, &from_len);
		if (n < 28) continue;

		// Parse IPv4 header length (IHL * 4)
		uint8_t ihl = (recv_buf[0] & 0x0F) * 4;
		if (ihl < 20 || n < (ssize_t)(ihl + 8)) continue;

		const uint8_t *icmp = recv_buf + ihl;
		if (icmp[0] != ICMP_ECHOREPLY || icmp[1] != 0) continue;

		uint16_t r_id = ((uint16_t)icmp[4] << 8) | icmp[5];
		uint16_t r_seq = ((uint16_t)icmp[6] << 8) | icmp[7];
		if (r_id == pid_id && r_seq == seq && from.sin_addr.s_addr == dst.sin_addr.s_addr) {
			int64_t elapsed = now_monotonic_ms() - start_ms;
			*rtt_ms = (elapsed < 0) ? 0 : (int)elapsed;
			close(sockfd);
			return true;
		}
	}

	close(sockfd);
	return false;
}

// DNS check with SO_BINDTODEVICE + optional SO_MARK + unique txid + RCODE verification
static bool run_dns_check(const char *device, const char *dns_server, const char *domain, int timeout, uint32_t mark, int *rtt_ms) {
	if (device[0] == '\0' || dns_server[0] == '\0' || domain[0] == '\0') return false;
	if (timeout <= 0) timeout = 1;
	*rtt_ms = -1;

	int64_t start_ms = now_monotonic_ms();
	int64_t deadline_ms = start_ms + (int64_t)timeout * 1000;

	int sockfd = socket(AF_INET, SOCK_DGRAM, 0);
	if (sockfd < 0) return false;

	int flags = fcntl(sockfd, F_GETFL, 0);
	if (flags >= 0) {
		fcntl(sockfd, F_SETFL, flags | O_NONBLOCK);
	}

	if (setsockopt(sockfd, SOL_SOCKET, SO_BINDTODEVICE, device, strlen(device)) < 0) {
		close(sockfd);
		return false;
	}

	if (mark > 0) {
		if (setsockopt(sockfd, SOL_SOCKET, SO_MARK, &mark, sizeof(mark)) < 0) {
			close(sockfd);
			return false;
		}
	}

	struct sockaddr_in servaddr;
	memset(&servaddr, 0, sizeof(servaddr));
	servaddr.sin_family = AF_INET;
	servaddr.sin_port = htons(53);
	if (inet_pton(AF_INET, dns_server, &servaddr.sin_addr) <= 0) {
		close(sockfd);
		return false;
	}

	uint8_t packet[512];
	memset(packet, 0, sizeof(packet));

	uint16_t txid = ++dns_txid_counter;
	if (txid == 0) txid = ++dns_txid_counter;

	struct dns_header *dns = (struct dns_header *)packet;
	dns->id = htons(txid);
	dns->flags = htons(0x0100);
	dns->qdcount = htons(1);

	uint8_t *dst = packet + sizeof(struct dns_header);
	const char *src = domain;
	while (*src) {
		const char *next = strchr(src, '.');
		size_t len = next ? (size_t)(next - src) : strlen(src);
		if (len == 0 || len > 63 || (size_t)(dst - packet) + len + 6 >= sizeof(packet)) {
			close(sockfd);
			return false;
		}
		*dst++ = (uint8_t)len;
		memcpy(dst, src, len);
		dst += len;
		src = next ? (next + 1) : (src + len);
	}
	*dst++ = 0;

	// Safe byte-by-byte write to prevent unaligned memory access on MIPS/ARM
	*dst++ = 0; *dst++ = 1; // QTYPE: A
	*dst++ = 0; *dst++ = 1; // QCLASS: IN

	size_t packet_len = (size_t)(dst - packet);

	if (sendto(sockfd, packet, packet_len, 0, (struct sockaddr *)&servaddr, sizeof(servaddr)) < 0) {
		if (errno != EAGAIN && errno != EWOULDBLOCK) {
			close(sockfd);
			return false;
		}
	}

	while (1) {
		int64_t remain_ms = deadline_ms - now_monotonic_ms();
		if (remain_ms <= 0) break;

		fd_set readfds;
		FD_ZERO(&readfds);
		FD_SET(sockfd, &readfds);
		struct timeval tv;
		tv.tv_sec = remain_ms / 1000;
		tv.tv_usec = (remain_ms % 1000) * 1000;

		int sel = select(sockfd + 1, &readfds, NULL, NULL, &tv);
		if (sel < 0) {
			if (errno == EINTR && keep_running) continue;
			break;
		}
		if (sel == 0) break;

		uint8_t response[512];
		struct sockaddr_in from;
		socklen_t from_len = sizeof(from);
		ssize_t resp_len = recvfrom(sockfd, response, sizeof(response), 0, (struct sockaddr *)&from, &from_len);
		if (resp_len < 12) continue;

		struct dns_header *resp_dns = (struct dns_header *)response;
		if (ntohs(resp_dns->id) != txid) continue;

		uint16_t rflags = ntohs(resp_dns->flags);
		// Must be a response (QR=1) and RCODE == NOERROR (0)
		if ((rflags & 0x8000) == 0 || (rflags & 0x000F) != 0) {
			close(sockfd);
			return false;
		}

		int64_t elapsed = now_monotonic_ms() - start_ms;
		*rtt_ms = (elapsed < 0) ? 0 : (int)elapsed;
		close(sockfd);
		return true;
	}

	close(sockfd);
	return false;
}

// TCP check with SO_BINDTODEVICE + optional SO_MARK
static bool run_tcp_check(const char *device, const char *tcp_target, int port, int timeout, uint32_t mark, int *rtt_ms) {
	if (device[0] == '\0' || tcp_target[0] == '\0' || port <= 0) return false;
	if (timeout <= 0) timeout = 1;
	*rtt_ms = -1;

	int64_t start_ms = now_monotonic_ms();

	int sockfd = socket(AF_INET, SOCK_STREAM, 0);
	if (sockfd < 0) return false;

	int flags = fcntl(sockfd, F_GETFL, 0);
	if (flags >= 0) {
		fcntl(sockfd, F_SETFL, flags | O_NONBLOCK);
	}

	if (setsockopt(sockfd, SOL_SOCKET, SO_BINDTODEVICE, device, strlen(device)) < 0) {
		close(sockfd);
		return false;
	}

	if (mark > 0) {
		if (setsockopt(sockfd, SOL_SOCKET, SO_MARK, &mark, sizeof(mark)) < 0) {
			close(sockfd);
			return false;
		}
	}

	struct sockaddr_in addr;
	memset(&addr, 0, sizeof(addr));
	addr.sin_family = AF_INET;
	addr.sin_port = htons(port);
	if (inet_pton(AF_INET, tcp_target, &addr.sin_addr) <= 0) {
		close(sockfd);
		return false;
	}

	int rc = connect(sockfd, (struct sockaddr *)&addr, sizeof(addr));
	if (rc < 0) {
		if (errno != EINPROGRESS) {
			close(sockfd);
			return false;
		}
	} else {
		int64_t elapsed = now_monotonic_ms() - start_ms;
		*rtt_ms = (elapsed < 0) ? 0 : (int)elapsed;
		close(sockfd);
		return true;
	}

	int64_t deadline_ms = start_ms + (int64_t)timeout * 1000;
	int sel = 0;
	while (1) {
		int64_t remain_ms = deadline_ms - now_monotonic_ms();
		if (remain_ms <= 0) {
			sel = 0;
			break;
		}
		fd_set writefds;
		FD_ZERO(&writefds);
		FD_SET(sockfd, &writefds);
		struct timeval tv;
		tv.tv_sec = remain_ms / 1000;
		tv.tv_usec = (remain_ms % 1000) * 1000;

		sel = select(sockfd + 1, NULL, &writefds, NULL, &tv);
		if (sel < 0) {
			if (errno == EINTR && keep_running) continue;
			break;
		}
		break;
	}
	if (sel <= 0) {
		close(sockfd);
		return false;
	}

	int optval = 0;
	socklen_t optlen = sizeof(optval);
	if (getsockopt(sockfd, SOL_SOCKET, SO_ERROR, &optval, &optlen) < 0 || optval != 0) {
		close(sockfd);
		return false;
	}

	int64_t elapsed = now_monotonic_ms() - start_ms;
	*rtt_ms = (elapsed < 0) ? 0 : (int)elapsed;
	close(sockfd);
	return true;
}

// UCI parser helper
static bool load_config(void) {
	struct uci_context *ctx = uci_alloc_context();
	if (!ctx) return false;

	struct uci_package *pkg = NULL;
	if (uci_load(ctx, "linkback", &pkg) != UCI_OK) {
		uci_free_context(ctx);
		return false;
	}

	// Default global settings
	memset(&global_cfg, 0, sizeof(global_cfg));
	global_cfg.enabled = false;
	global_cfg.mode = MODE_MULTI_WAN;
	strncpy(global_cfg.interface, "wan", sizeof(global_cfg.interface) - 1);
	global_cfg.flush_conntrack = false;
	global_cfg.failback_mode = FAILBACK_AUTO;
	global_cfg.check_interval = 5;
	global_cfg.check_timeout = 1;
	global_cfg.recovery_delay = 3;
	global_cfg.failover_delay = 2;

	struct uci_section *global_sec = uci_lookup_section(ctx, pkg, "global");
	if (!global_sec) {
		struct uci_element *ge;
		uci_foreach_element(&pkg->sections, ge) {
			struct uci_section *s = uci_to_section(ge);
			if (strcmp(s->type, "global") == 0) {
				global_sec = s;
				break;
			}
		}
	}

	if (global_sec) {
		const char *enabled = uci_lookup_option_string(ctx, global_sec, "enabled");
		global_cfg.enabled = (enabled && strcmp(enabled, "1") == 0);

		const char *mode = uci_lookup_option_string(ctx, global_sec, "mode");
		if (mode && strcmp(mode, "multi_gw") == 0) {
			global_cfg.mode = MODE_MULTI_GW;
		} else {
			global_cfg.mode = MODE_MULTI_WAN;
		}

		const char *iface = uci_lookup_option_string(ctx, global_sec, "interface");
		if (iface && iface[0] != '\0') {
			strncpy(global_cfg.interface, iface, sizeof(global_cfg.interface) - 1);
		}

		const char *flush_ct = uci_lookup_option_string(ctx, global_sec, "flush_conntrack");
		global_cfg.flush_conntrack = (flush_ct && strcmp(flush_ct, "1") == 0);

		const char *fb_mode = uci_lookup_option_string(ctx, global_sec, "failback_mode");
		if (fb_mode && strcmp(fb_mode, "manual") == 0) {
			global_cfg.failback_mode = FAILBACK_MANUAL;
		} else {
			global_cfg.failback_mode = FAILBACK_AUTO;
		}

		const char *interval = uci_lookup_option_string(ctx, global_sec, "check_interval");
		if (interval) global_cfg.check_interval = atoi(interval);

		const char *timeout = uci_lookup_option_string(ctx, global_sec, "check_timeout");
		if (timeout) global_cfg.check_timeout = atoi(timeout);

		const char *recovery = uci_lookup_option_string(ctx, global_sec, "recovery_delay");
		if (recovery) global_cfg.recovery_delay = atoi(recovery);

		const char *failover = uci_lookup_option_string(ctx, global_sec, "failover_delay");
		if (failover) global_cfg.failover_delay = atoi(failover);
	}

	// Parse links
	link_count = 0;
	struct uci_element *e;
	uci_foreach_element(&pkg->sections, e) {
		struct uci_section *s = uci_to_section(e);
		if (strcmp(s->type, "link") != 0) continue;

		const char *enabled = uci_lookup_option_string(ctx, s, "enabled");
		if (enabled && strcmp(enabled, "0") == 0) continue;

		link_t *link = &links[link_count];
		memset(link, 0, sizeof(link_t));

		const char *name = uci_lookup_option_string(ctx, s, "name");
		if (!name || name[0] == '\0') continue;
		strncpy(link->name, name, MAX_NAME_LEN - 1);

		link->enabled = true;

		const char *priority = uci_lookup_option_string(ctx, s, "priority");
		int prio_val = priority ? atoi(priority) : 1;
		link->priority = (prio_val > 0) ? prio_val : 1;

		link->metric = link->priority * 10;
		link->current_metric = link->metric;

		// Parse gateway for multi_gw mode
		const char *gw = uci_lookup_option_string(ctx, s, "gateway");
		if (gw) {
			strncpy(link->gateway_cfg, gw, MAX_IP_LEN - 1);
			strncpy(link->gateway, gw, MAX_IP_LEN - 1);
		}

		// Parse ping targets (split by comma or space)
		const char *pings = uci_lookup_option_string(ctx, s, "ping_targets");
		if (pings) {
			char tmp[256];
			strncpy(tmp, pings, sizeof(tmp) - 1);
			tmp[sizeof(tmp) - 1] = '\0';
			char *token = strtok(tmp, ", \t");
			while (token && link->ping_target_count < MAX_TARGETS) {
				while (*token == ' ' || *token == '\t' || *token == '\r' || *token == '\n') {
					token++;
				}
				char *end = token + strlen(token) - 1;
				while (end > token && (*end == ' ' || *end == '\t' || *end == '\r' || *end == '\n')) {
					*end = '\0';
					end--;
				}
				if (*token != '\0') {
					strncpy(link->ping_targets[link->ping_target_count], token, MAX_IP_LEN - 1);
					link->ping_target_count++;
				}
				token = strtok(NULL, ", \t");
			}
		}

		// Parse DNS targets
		const char *dns_srv = uci_lookup_option_string(ctx, s, "dns_server");
		if (dns_srv) strncpy(link->dns_server, dns_srv, MAX_IP_LEN - 1);

		const char *dns_dom = uci_lookup_option_string(ctx, s, "dns_domain");
		if (dns_dom) strncpy(link->dns_domain, dns_dom, MAX_DOMAIN_LEN - 1);

		// Parse TCP targets
		const char *tcp_tgt = uci_lookup_option_string(ctx, s, "tcp_target");
		if (tcp_tgt) strncpy(link->tcp_target, tcp_tgt, MAX_IP_LEN - 1);

		const char *tcp_p = uci_lookup_option_string(ctx, s, "tcp_port");
		if (tcp_p) link->tcp_port = atoi(tcp_p);

		const char *interval = uci_lookup_option_string(ctx, s, "check_interval");
		link->check_interval = interval ? atoi(interval) : global_cfg.check_interval;

		const char *timeout = uci_lookup_option_string(ctx, s, "check_timeout");
		link->check_timeout = timeout ? atoi(timeout) : global_cfg.check_timeout;

		const char *recovery = uci_lookup_option_string(ctx, s, "recovery_delay");
		link->recovery_delay = recovery ? atoi(recovery) : global_cfg.recovery_delay;

		const char *failover = uci_lookup_option_string(ctx, s, "failover_delay");
		link->failover_delay = failover ? atoi(failover) : global_cfg.failover_delay;

		// Default runtime states
		link->healthy = true;
		link->is_up = false;
		link->last_is_up = false;
		link->last_checked = 0;

		link_count++;
		if (link_count >= MAX_LINKS) break;
	}

	uci_unload(ctx, pkg);
	uci_free_context(ctx);

	if (!validate_loaded_config()) {
		return false;
	}

	return true;
}

// Startup-time defensive validation
static bool validate_loaded_config(void) {
	if (!global_cfg.enabled) {
		return true;
	}

	if (link_count < 2) {
		syslog(LOG_ERR, "Invalid config: at least 2 enabled monitored links are required, got %d.", link_count);
		return false;
	}

	for (int i = 0; i < link_count; i++) {
		link_t *a = &links[i];

		if (a->name[0] == '\0') {
			syslog(LOG_ERR, "Invalid config: link[%d] has empty name.", i);
			return false;
		}

		if (global_cfg.mode == MODE_MULTI_GW) {
			if (a->gateway_cfg[0] == '\0') {
				syslog(LOG_ERR, "Invalid config: link %s requires gateway IP in multi_gw mode.", a->name);
				return false;
			}
			struct in_addr test_addr;
			if (inet_pton(AF_INET, a->gateway_cfg, &test_addr) <= 0) {
				syslog(LOG_ERR, "Invalid config: link %s has invalid gateway IP: %s.", a->name, a->gateway_cfg);
				return false;
			}
		}

		if (a->priority <= 0 || a->metric <= 0) {
			syslog(LOG_ERR, "Invalid config: link %s has invalid priority %d.", a->name, a->priority);
			return false;
		}

		for (int j = i + 1; j < link_count; j++) {
			link_t *b = &links[j];
			if (a->priority == b->priority) {
				syslog(LOG_ERR, "Invalid config: duplicate priority %d on links %s and %s.", a->priority, a->name, b->name);
				return false;
			}
			if (global_cfg.mode == MODE_MULTI_GW) {
				if (strcmp(a->gateway_cfg, b->gateway_cfg) == 0) {
					syslog(LOG_ERR, "Invalid config: duplicate gateway %s on links %s and %s.", a->gateway_cfg, a->name, b->name);
					return false;
				}
			} else {
				if (strcmp(a->name, b->name) == 0) {
					syslog(LOG_ERR, "Invalid config: duplicate interface %s.", a->name);
					return false;
				}
			}
		}

		bool has_ping = (a->ping_target_count > 0);
		bool has_dns = (a->dns_server[0] != '\0' && a->dns_domain[0] != '\0');
		bool has_tcp = (a->tcp_target[0] != '\0' && a->tcp_port > 0);

		int check_count = (has_ping ? 1 : 0) + (has_dns ? 1 : 0) + (has_tcp ? 1 : 0);
		if (check_count != 1) {
			syslog(LOG_ERR, "Invalid config: link %s must have exactly one complete health-check probe configured.", a->name);
			return false;
		}

		if ((a->dns_server[0] != '\0') != (a->dns_domain[0] != '\0')) {
			syslog(LOG_ERR, "Invalid config: link %s DNS probe is incomplete.", a->name);
			return false;
		}

		if ((a->tcp_target[0] != '\0') != (a->tcp_port > 0)) {
			syslog(LOG_ERR, "Invalid config: link %s TCP probe is incomplete.", a->name);
			return false;
		}

		if (a->check_interval <= 0 || a->check_timeout <= 0 ||
		    a->recovery_delay <= 0 || a->failover_delay <= 0) {
			syslog(LOG_ERR, "Invalid config: link %s timing values must be > 0.", a->name);
			return false;
		}
	}

	return true;
}

// Retrieve the real default route metric for a device and optional gateway from /proc/net/route
static int get_system_route_metric(const char *device, const char *gateway, int expected_metric) {
	if (device[0] == '\0') return -1;
	FILE *fp = fopen("/proc/net/route", "r");
	if (!fp) return -1;

	char line[256];
	char iface[32];
	unsigned long dest = 0;
	unsigned long gw_hex = 0;
	int metric = -1;
	int first_found_metric = -1;
	bool found_expected = false;

	unsigned long expected_gw_hex = 0;
	if (gateway && gateway[0] != '\0') {
		struct in_addr addr;
		if (inet_pton(AF_INET, gateway, &addr) == 1) {
			expected_gw_hex = (unsigned long)addr.s_addr;
		}
	}

	if (fgets(line, sizeof(line), fp)) {
		while (fgets(line, sizeof(line), fp)) {
			if (sscanf(line, "%31s %lx %lx %*s %*d %*d %d", iface, &dest, &gw_hex, &metric) == 4) {
				if (strcmp(iface, device) == 0 && dest == 0) {
					if (expected_gw_hex != 0 && gw_hex != expected_gw_hex) {
						continue;
					}
					if (first_found_metric == -1) {
						first_found_metric = metric;
					}
					if (metric == expected_metric) {
						found_expected = true;
						break;
					}
				}
			}
		}
	}
	fclose(fp);

	if (found_expected) {
		return expected_metric;
	}
	return first_found_metric;
}

static int compare_links(const void *a, const void *b) {
	const link_t *la = (const link_t *)a;
	const link_t *lb = (const link_t *)b;
	return la->priority - lb->priority;
}

static void delete_default_route(const link_t *link, int metric) {
	char metric_str[16];
	snprintf(metric_str, sizeof(metric_str), "%d", metric);
	if (link->gateway[0] != '\0') {
		char *argv[] = {
			"ip", "route", "del", "default",
			"via", (char *)link->gateway,
			"dev", (char *)link->device,
			"metric", metric_str,
			NULL
		};
		run_argv(argv);
	} else {
		char *argv[] = {
			"ip", "route", "del", "default",
			"dev", (char *)link->device,
			"metric", metric_str,
			NULL
		};
		run_argv(argv);
	}
}

static int replace_default_route(const link_t *link, int metric) {
	char metric_str[16];
	snprintf(metric_str, sizeof(metric_str), "%d", metric);
	if (link->gateway[0] != '\0') {
		char *argv[] = {
			"ip", "route", "replace", "default",
			"via", (char *)link->gateway,
			"dev", (char *)link->device,
			"metric", metric_str,
			NULL
		};
		return run_argv(argv);
	} else {
		char *argv[] = {
			"ip", "route", "replace", "default",
			"dev", (char *)link->device,
			"metric", metric_str,
			NULL
		};
		return run_argv(argv);
	}
}

// Dynamic route update using fork/execvp ip route
static void update_route_metric(link_t *link, int new_metric, int old_metric_to_delete) {
	if (link->device[0] == '\0') return;

	if (old_metric_to_delete != -1 && old_metric_to_delete != new_metric) {
		delete_default_route(link, old_metric_to_delete);
	}

	if (link->current_metric != new_metric && link->current_metric != old_metric_to_delete) {
		delete_default_route(link, link->current_metric);
	}

	syslog(LOG_INFO, "Applying route metric update on link %s (dev=%s, gw=%s, priority=%d): %d -> %d",
	       link->name, link->device, link->gateway[0] ? link->gateway : "none",
	       link->priority, link->current_metric, new_metric);

	if (replace_default_route(link, new_metric) == 0) {
		link->current_metric = new_metric;
	} else {
		syslog(LOG_ERR, "Failed to apply route update for %s (priority %d)", link->name, link->priority);
	}
}

// Targeted conntrack flush on active link switch (only NAT sessions of old egress device)
static void flush_egress_conntrack(const link_t *old_link) {
	if (!global_cfg.flush_conntrack || !old_link || old_link->device[0] == '\0') return;

	if (access("/usr/sbin/conntrack", X_OK) != 0 && access("/sbin/conntrack", X_OK) != 0) {
		if (!conntrack_warned) {
			syslog(LOG_WARNING, "flush_conntrack is enabled, but 'conntrack' binary is not installed; skipping NAT session flush.");
			conntrack_warned = true;
		}
		return;
	}

	char src_ip[MAX_IP_LEN] = {0};
	if (!get_device_ipv4(old_link->device, src_ip, sizeof(src_ip))) {
		if (old_link->last_ipv4[0] != '\0') {
			strncpy(src_ip, old_link->last_ipv4, sizeof(src_ip) - 1);
		} else {
			syslog(LOG_INFO, "Unable to resolve IPv4 of old egress device %s for targeted conntrack flush.", old_link->device);
			return;
		}
	}

	char *ct_bin = (access("/usr/sbin/conntrack", X_OK) == 0) ? "/usr/sbin/conntrack" : "/sbin/conntrack";
	char *argv[] = { ct_bin, "-D", "-q", src_ip, NULL };
	int rc = run_argv(argv);
	syslog(LOG_INFO, "Flushed NAT conntrack entries for previous egress %s (%s), rc=%d", old_link->device, src_ip, rc);
}

// Restore default metrics and clean policy routes on exit
static void restore_all_metrics(void) {
	syslog(LOG_INFO, "Restoring all interface metrics on exit...");
	for (int i = 0; i < link_count; i++) {
		link_t *link = &links[i];
		if (link->enabled && link->is_up && link->device[0] != '\0') {
			if (link->current_metric != link->metric) {
				delete_default_route(link, link->current_metric);
			}
			if (replace_default_route(link, link->metric) == 0) {
				syslog(LOG_INFO, "Restored default metric %d for %s (priority %d)", link->metric, link->name, link->priority);
			}
		}
	}
	cleanup_probe_policy_routes();
}

static void write_json_escaped(FILE *fp, const char *s) {
	fputc('"', fp);
	if (s) {
		for (; *s; s++) {
			if (*s == '"' || *s == '\\') {
				fputc('\\', fp);
				fputc(*s, fp);
			} else if ((unsigned char)*s >= 0x20) {
				fputc(*s, fp);
			}
		}
	}
	fputc('"', fp);
}

// Atomically write status file via temp file + rename to prevent partial JSON reads
static void write_status_json(int active_idx) {
	FILE *fp = fopen(STATUS_TMP_FILE, "w");
	if (!fp) return;

	const char *active_link = (active_idx >= 0 && active_idx < link_count) ? links[active_idx].name : "none";

	fprintf(fp, "{\n");
	fprintf(fp, "  \"enabled\": %s,\n", global_cfg.enabled ? "true" : "false");
	fprintf(fp, "  \"mode\": \"%s\",\n", (global_cfg.mode == MODE_MULTI_GW) ? "multi_gw" : "multi_wan");
	fprintf(fp, "  \"failback_mode\": \"%s\",\n", (global_cfg.failback_mode == FAILBACK_MANUAL) ? "manual" : "auto");
	fprintf(fp, "  \"manual_target\": ");
	write_json_escaped(fp, (manual_target_idx >= 0 && manual_target_idx < link_count) ? links[manual_target_idx].name : "");
	fprintf(fp, ",\n");
	fprintf(fp, "  \"interface\": "); write_json_escaped(fp, global_cfg.interface); fprintf(fp, ",\n");
	fprintf(fp, "  \"flush_conntrack\": %s,\n", global_cfg.flush_conntrack ? "true" : "false");
	fprintf(fp, "  \"check_interval\": %d,\n", global_cfg.check_interval);
	fprintf(fp, "  \"active_link\": "); write_json_escaped(fp, active_link); fprintf(fp, ",\n");
	fprintf(fp, "  \"last_switch_time\": %ld,\n", (long)last_switch_time);
	fprintf(fp, "  \"last_switch_reason\": "); write_json_escaped(fp, last_switch_reason); fprintf(fp, ",\n");
	fprintf(fp, "  \"links\": [\n");

	for (int i = 0; i < link_count; i++) {
		link_t *link = &links[i];
		fprintf(fp, "    {\n");
		fprintf(fp, "      \"name\": "); write_json_escaped(fp, link->name); fprintf(fp, ",\n");
		fprintf(fp, "      \"priority\": %d,\n", link->priority);
		fprintf(fp, "      \"metric\": %d,\n", link->metric);
		fprintf(fp, "      \"current_metric\": %d,\n", link->current_metric);
		fprintf(fp, "      \"healthy\": %s,\n", link->healthy ? "true" : "false");
		fprintf(fp, "      \"is_up\": %s,\n", link->is_up ? "true" : "false");
		fprintf(fp, "      \"device\": "); write_json_escaped(fp, link->device); fprintf(fp, ",\n");
		fprintf(fp, "      \"gateway\": "); write_json_escaped(fp, link->gateway); fprintf(fp, ",\n");
		fprintf(fp, "      \"score\": %d,\n", link->current_score);
		fprintf(fp, "      \"consecutive_success\": %d,\n", link->consecutive_success);
		fprintf(fp, "      \"consecutive_failure\": %d,\n", link->consecutive_failure);
		fprintf(fp, "      \"check_interval\": %d,\n", link->check_interval);
		fprintf(fp, "      \"check_timeout\": %d,\n", link->check_timeout);
		fprintf(fp, "      \"recovery_delay\": %d,\n", link->recovery_delay);
		fprintf(fp, "      \"failover_delay\": %d,\n", link->failover_delay);
		const char *type = "none";
		if (link->ping_target_count > 0) type = "ping";
		else if (link->dns_server[0] != '\0') type = "dns";
		else if (link->tcp_target[0] != '\0') type = "tcp";

		fprintf(fp, "      \"check_type\": \"%s\",\n", type);
		fprintf(fp, "      \"ping\": {\"ok\": %s, \"rtt\": %d},\n", link->ping_ok ? "true" : "false", link->ping_rtt_ms);
		fprintf(fp, "      \"dns\": {\"ok\": %s, \"rtt\": %d},\n", link->dns_ok ? "true" : "false", link->dns_rtt_ms);
		fprintf(fp, "      \"tcp\": {\"ok\": %s, \"rtt\": %d}\n", link->tcp_ok ? "true" : "false", link->tcp_rtt_ms);
		fprintf(fp, "    }%s\n", (i == link_count - 1) ? "" : ",");
	}
	fprintf(fp, "  ]\n");
	fprintf(fp, "}\n");
	fflush(fp);
	fclose(fp);

	rename(STATUS_TMP_FILE, STATUS_FILE);
}

static int find_highest_priority_healthy_idx(void) {
	for (int i = 0; i < link_count; i++) {
		if (links[i].is_up && links[i].healthy) {
			return i;
		}
	}
	return -1;
}

static int find_link_by_name(const char *name) {
	if (!name || name[0] == '\0') return -1;
	for (int i = 0; i < link_count; i++) {
		if (strcmp(links[i].name, name) == 0) {
			return i;
		}
	}
	return -1;
}

// Process runtime control command written to CTRL_FILE ("auto" or "prefer <name>")
static bool process_control_command(bool *reclaim_primary) {
	*reclaim_primary = false;
	FILE *fp = fopen(CTRL_FILE, "r");
	if (!fp) return false;

	char buf[128] = {0};
	if (!fgets(buf, sizeof(buf), fp)) {
		fclose(fp);
		unlink(CTRL_FILE);
		return false;
	}
	fclose(fp);
	unlink(CTRL_FILE);

	char *nl = strpbrk(buf, "\r\n");
	if (nl) *nl = '\0';

	if (strcmp(buf, "auto") == 0) {
		manual_target_idx = -1;
		*reclaim_primary = true;
		syslog(LOG_NOTICE, "[Switch] Manual command: restoring automatic scheduling.");
		return true;
	}

	if (strncmp(buf, "prefer ", 7) == 0) {
		const char *target_name = buf + 7;
		int idx = find_link_by_name(target_name);
		if (idx >= 0 && links[idx].is_up && links[idx].healthy) {
			manual_target_idx = idx;
			syslog(LOG_NOTICE, "[Switch] Manual command: switched active target to %s", links[idx].name);
			return true;
		} else {
			syslog(LOG_WARNING, "[Switch] Ignoring manual switch to '%s': link not found or not healthy.", target_name);
		}
	}
	return false;
}

// Determine active link based on manual override, failback policy, and priority
static int select_active_link_idx(bool reclaim_primary) {
	if (manual_target_idx >= 0 && manual_target_idx < link_count) {
		if (links[manual_target_idx].is_up && links[manual_target_idx].healthy) {
			return manual_target_idx;
		}
		syslog(LOG_WARNING, "[Switch] Manual target '%s' became unhealthy; reverting to automatic failover.",
		       links[manual_target_idx].name);
		manual_target_idx = -1;
	}

	if (!reclaim_primary && global_cfg.failback_mode == FAILBACK_MANUAL &&
	    last_active_idx >= 0 && last_active_idx < link_count &&
	    links[last_active_idx].is_up && links[last_active_idx].healthy) {
		return last_active_idx;
	}

	return find_highest_priority_healthy_idx();
}

// Reconcile kernel default route metrics for all links given the selected active_idx
static void sync_all_route_metrics(int active_idx) {
	int best_healthy = find_highest_priority_healthy_idx();

	for (int i = 0; i < link_count; i++) {
		link_t *link = &links[i];
		if (link->device[0] == '\0') continue;

		int expected_metric;
		if (!link->is_up || !link->healthy) {
			expected_metric = 1000 + link->metric;
		} else if (i == active_idx && active_idx != best_healthy) {
			// Active link is lower-priority (non-preemptive hold or manual switch): promote above all base metrics
			expected_metric = ACTIVE_OVERRIDE_METRIC;
		} else {
			expected_metric = link->metric;
		}

		int real_metric = get_system_route_metric(link->device, link->gateway, expected_metric);
		if (global_cfg.mode == MODE_MULTI_GW) {
			if (real_metric != expected_metric || link->current_metric != expected_metric) {
				update_route_metric(link, expected_metric, real_metric);
			}
		} else {
			if (real_metric != -1 && (real_metric != expected_metric || link->current_metric != expected_metric)) {
				update_route_metric(link, expected_metric, real_metric);
			}
		}
	}
}

int main(int argc, char **argv) {
	(void)argc;
	(void)argv;

	openlog("linkbackd", LOG_PID | LOG_NDELAY, LOG_DAEMON);
	syslog(LOG_INFO, "Starting LinkBack daemon...");

	signal(SIGTERM, handle_signal);
	signal(SIGINT, handle_signal);
	signal(SIGUSR1, handle_sigusr1);

	if (!load_config()) {
		syslog(LOG_ERR, "Failed to load linkback config. Exiting.");
		closelog();
		return 1;
	}

	if (!global_cfg.enabled) {
		syslog(LOG_WARNING, "LinkBack is disabled globally in configuration. Exiting.");
		closelog();
		return 0;
	}

	// Sort links by priority (lowest priority number first)
	qsort(links, link_count, sizeof(link_t), compare_links);

	// Assign deterministic per-link policy routing mark & table for multi_gw probe isolation
	for (int i = 0; i < link_count; i++) {
		if (global_cfg.mode == MODE_MULTI_GW) {
			links[i].probe_mark = (uint32_t)(PROBE_MARK_BASE + i + 1);
			links[i].probe_table = PROBE_TABLE_BASE + i;
		} else {
			links[i].probe_mark = 0;
			links[i].probe_table = 0;
		}
	}

	// Clean up any stale policy routes or control files from an unclean previous exit
	cleanup_probe_policy_routes();
	unlink(CTRL_FILE);

	syslog(LOG_INFO, "Loaded %d monitored targets in %s mode (failback=%s, flush_conntrack=%d). Starting scheduler.",
	       link_count, (global_cfg.mode == MODE_MULTI_GW) ? "multi_gw" : "multi_wan",
	       (global_cfg.failback_mode == FAILBACK_MANUAL) ? "manual" : "auto",
	       global_cfg.flush_conntrack ? 1 : 0);

	while (keep_running) {
		time_t now = time(NULL);
		bool any_checked = false;
		bool ctrl_applied = false;
		bool reclaim_primary = false;

		bool force_check = false;
		if (hotplug_triggered) {
			hotplug_triggered = 0;
			if (access(CTRL_FILE, R_OK) == 0) {
				ctrl_applied = process_control_command(&reclaim_primary);
			} else {
				force_check = true;
				syslog(LOG_INFO, "[Diagnostic] Hotplug signal received (SIGUSR1), triggering immediate evaluation.");
			}
		} else if (access(CTRL_FILE, R_OK) == 0) {
			ctrl_applied = process_control_command(&reclaim_primary);
		}

		// In multi_gw mode, resolve and verify the bind interface state first
		if (global_cfg.mode == MODE_MULTI_GW) {
			char dev[MAX_NAME_LEN] = {0};
			char gw[MAX_IP_LEN] = {0};
			bool if_up = false;
			bool ubus_ok = get_interface_ubus_status(global_cfg.interface, dev, sizeof(dev), gw, sizeof(gw), &if_up);
			bool physical_up = ubus_ok && if_up && (dev[0] != '\0');

			if (dev[0] != '\0') {
				strncpy(global_cfg.device, dev, sizeof(global_cfg.device) - 1);
				global_cfg.device[sizeof(global_cfg.device) - 1] = '\0';
			}
			global_cfg.is_up = physical_up;

			if (global_cfg.is_up != global_cfg.last_is_up) {
				syslog(LOG_NOTICE, "[Diagnostic] Multi-GW bind interface '%s' (%s) state: %s -> %s",
				       global_cfg.interface, global_cfg.device[0] ? global_cfg.device : "unknown",
				       global_cfg.last_is_up ? "UP" : "DOWN",
				       global_cfg.is_up ? "UP" : "DOWN");
				global_cfg.last_is_up = global_cfg.is_up;
			}

			if (!global_cfg.is_up) {
				bool state_changed = false;
				for (int i = 0; i < link_count; i++) {
					link_t *link = &links[i];
					link->is_up = false;
					link->probe_route_ready = false;
					if (global_cfg.device[0] != '\0') {
						strncpy(link->device, global_cfg.device, sizeof(link->device) - 1);
						link->device[sizeof(link->device) - 1] = '\0';
					}
					if (link->gateway_cfg[0] != '\0') {
						strncpy(link->gateway, link->gateway_cfg, sizeof(link->gateway) - 1);
						link->gateway[sizeof(link->gateway) - 1] = '\0';
					}

					if (link->healthy || link->current_metric != 1000 + link->metric) {
						syslog(LOG_WARNING, "[Diagnostic] Multi-GW bind interface '%s' is DOWN. Demoting '%s' (gw=%s).",
						       global_cfg.interface, link->name, link->gateway[0] ? link->gateway : "none");
						link->healthy = false;
						update_route_metric(link, 1000 + link->metric, -1);
						state_changed = true;
					}

					link->current_score = 0;
					link->ping_ok = false;
					link->dns_ok = false;
					link->tcp_ok = false;
					link->consecutive_success = 0;
					link->consecutive_failure = link->failover_delay;
					link->last_checked = now;
				}

				if (state_changed) {
					write_status_json(-1);
				}
				sleep(1);
				continue;
			}
		}

		for (int i = 0; i < link_count && keep_running; i++) {
			link_t *link = &links[i];

			if (!force_check && (now - link->last_checked < link->check_interval)) {
				continue;
			}
			link->last_checked = now;
			any_checked = true;

			bool policy_ok = true;

			// 1. Fetch real-time netifd status
			if (global_cfg.mode == MODE_MULTI_GW) {
				link->is_up = true;
				strncpy(link->device, global_cfg.device, sizeof(link->device) - 1);
				link->device[sizeof(link->device) - 1] = '\0';
				strncpy(link->gateway, link->gateway_cfg, sizeof(link->gateway) - 1);
				link->gateway[sizeof(link->gateway) - 1] = '\0';

				// Ensure dedicated policy route so probes strictly traverse link->gateway
				policy_ok = ensure_probe_policy_route(link, force_check);
			} else {
				char dev[MAX_NAME_LEN] = {0};
				char gw[MAX_IP_LEN] = {0};
				bool is_up = false;
				bool ubus_ok = get_interface_ubus_status(link->name, dev, sizeof(dev), gw, sizeof(gw), &is_up);
				bool physical_up = ubus_ok && is_up && (dev[0] != '\0');

				if (physical_up != link->last_is_up) {
					syslog(LOG_NOTICE, "[Diagnostic] Multi-WAN interface '%s' (%s) state: %s -> %s",
					       link->name, dev[0] ? dev : "unknown",
					       link->last_is_up ? "UP" : "DOWN",
					       physical_up ? "UP" : "DOWN");
					link->last_is_up = physical_up;
				}

				link->is_up = physical_up;
				if (dev[0] != '\0') {
					strncpy(link->device, dev, sizeof(link->device) - 1);
					link->device[sizeof(link->device) - 1] = '\0';
				}
				if (gw[0] != '\0') {
					strncpy(link->gateway, gw, sizeof(link->gateway) - 1);
					link->gateway[sizeof(link->gateway) - 1] = '\0';
				}

				if (!physical_up) {
					if (link->healthy || link->current_metric != 1000 + link->metric) {
						syslog(LOG_WARNING, "[Diagnostic] Multi-WAN interface '%s' is DOWN. Demoting metric.", link->name);
						link->healthy = false;
						update_route_metric(link, 1000 + link->metric, -1);
					}
					link->current_score = 0;
					link->ping_ok = false;
					link->dns_ok = false;
					link->tcp_ok = false;
					link->consecutive_success = 0;
					link->consecutive_failure = link->failover_delay;
					continue;
				}
			}

			// 2. Perform health checks (bound to device + optional SO_MARK policy route)
			{
				char cur_ip[MAX_IP_LEN] = {0};
				if (get_device_ipv4(link->device, cur_ip, sizeof(cur_ip))) {
					strncpy(link->last_ipv4, cur_ip, sizeof(link->last_ipv4) - 1);
					link->last_ipv4[sizeof(link->last_ipv4) - 1] = '\0';
				}
			}
			bool check_success = false;
			uint32_t probe_mark = (global_cfg.mode == MODE_MULTI_GW) ? link->probe_mark : 0;

			if (!policy_ok) {
				link->ping_ok = false;
				link->dns_ok = false;
				link->tcp_ok = false;
			} else if (link->ping_target_count > 0) {
				link->ping_ok = false;
				link->ping_rtt_ms = -1;
				for (int p = 0; p < link->ping_target_count; p++) {
					int rtt = -1;
					if (run_ping_check(link->device, link->ping_targets[p], link->check_timeout, probe_mark, &rtt)) {
						link->ping_ok = true;
						link->ping_rtt_ms = rtt;
						break;
					}
				}
				check_success = link->ping_ok;
			} else if (link->dns_server[0] != '\0' && link->dns_domain[0] != '\0') {
				link->dns_ok = false;
				link->dns_rtt_ms = -1;
				int rtt = -1;
				if (run_dns_check(link->device, link->dns_server, link->dns_domain, link->check_timeout, probe_mark, &rtt)) {
					link->dns_ok = true;
					link->dns_rtt_ms = rtt;
				}
				check_success = link->dns_ok;
			} else if (link->tcp_target[0] != '\0' && link->tcp_port > 0) {
				link->tcp_ok = false;
				link->tcp_rtt_ms = -1;
				int rtt = -1;
				if (run_tcp_check(link->device, link->tcp_target, link->tcp_port, link->check_timeout, probe_mark, &rtt)) {
					link->tcp_ok = true;
					link->tcp_rtt_ms = rtt;
				}
				check_success = link->tcp_ok;
			}

			link->current_score = check_success ? 1 : 0;

			// 3. Evaluate health state changes (anti-flap delay)
			if (check_success) {
				link->consecutive_success++;
				link->consecutive_failure = 0;

				if (!link->healthy && link->consecutive_success >= link->recovery_delay) {
					link->healthy = true;
					syslog(LOG_NOTICE, "[Diagnostic] Link %s (%s, gw=%s, priority %d) recovered after %d successes.",
					       link->name, link->device, link->gateway[0] ? link->gateway : "none",
					       link->priority, link->consecutive_success);
				}
			} else {
				link->consecutive_failure++;
				link->consecutive_success = 0;

				if (link->healthy && link->consecutive_failure >= link->failover_delay) {
					link->healthy = false;
					syslog(LOG_WARNING, "[Diagnostic] Link %s (%s, gw=%s, priority %d) faulted after %d failures.",
					       link->name, link->device, link->gateway[0] ? link->gateway : "none",
					       link->priority, link->consecutive_failure);
				}
			}
		}

		if (any_checked || ctrl_applied) {
			int cur_active_idx = select_active_link_idx(reclaim_primary);
			sync_all_route_metrics(cur_active_idx);

			if (last_active_idx != -1 && cur_active_idx != -1 && cur_active_idx != last_active_idx) {
				const char *direction = (ctrl_applied) ? "manual" :
				                        ((links[cur_active_idx].priority < links[last_active_idx].priority) ? "failback" : "failover");
				snprintf(last_switch_reason, sizeof(last_switch_reason), "%s: %s -> %s",
				         direction, links[last_active_idx].name, links[cur_active_idx].name);
				last_switch_time = now;
				syslog(LOG_NOTICE, "[Switch] Active link changed (%s)", last_switch_reason);
				flush_egress_conntrack(&links[last_active_idx]);
			}
			if (cur_active_idx != -1) {
				last_active_idx = cur_active_idx;
			}
			write_status_json(cur_active_idx);
		}

		sleep(1);
	}

	restore_all_metrics();
	close_ubus_connection();
	unlink(STATUS_FILE);
	unlink(STATUS_TMP_FILE);
	unlink(CTRL_FILE);
	syslog(LOG_INFO, "LinkBack daemon terminated successfully.");
	closelog();
	return 0;
}

#ifndef LINKBACKD_H
#define LINKBACKD_H

#include <stdbool.h>
#include <stdint.h>
#include <time.h>

#define MAX_LINKS 16
#define MAX_NAME_LEN 32
#define MAX_TARGETS 8
#define MAX_IP_LEN 64
#define MAX_DOMAIN_LEN 128
#define STATUS_FILE "/var/run/linkback.json"
#define STATUS_TMP_FILE "/var/run/linkback.json.tmp"
#define CTRL_FILE "/var/run/linkback.ctrl"

#define ACTIVE_OVERRIDE_METRIC 5
#define PROBE_MARK_BASE 0x1000
#define PROBE_TABLE_BASE 190
#define PROBE_RULE_PRIO 900

typedef enum {
	MODE_MULTI_WAN = 0,
	MODE_MULTI_GW = 1
} linkback_mode_t;

typedef enum {
	FAILBACK_AUTO = 0,
	FAILBACK_MANUAL = 1
} failback_mode_t;

typedef struct {
	char name[MAX_NAME_LEN];
	bool enabled;
	int priority;
	int metric;

	// Explicit gateway IP for multi_gw mode
	char gateway_cfg[MAX_IP_LEN];

	// Ping config
	char ping_targets[MAX_TARGETS][MAX_IP_LEN];
	int ping_target_count;

	// DNS config
	char dns_server[MAX_IP_LEN];
	char dns_domain[MAX_DOMAIN_LEN];

	// TCP config
	char tcp_target[MAX_IP_LEN];
	int tcp_port;

	// Thresholds
	int check_interval;
	int check_timeout;
	int recovery_delay;
	int failover_delay;

	// Policy routing state for multi_gw per-gateway probe isolation
	uint32_t probe_mark;
	int probe_table;
	bool probe_route_ready;
	char probe_route_dev[MAX_NAME_LEN];
	char probe_route_gw[MAX_IP_LEN];

	// Runtime state
	char device[MAX_NAME_LEN];   // physical interface name e.g., pppoe-wan, eth1, br-lan
	char gateway[MAX_IP_LEN];    // gateway IP address
	char last_ipv4[MAX_IP_LEN];  // cached local IPv4 for conntrack flush after link down
	bool is_up;                  // whether interface is reported up by netifd
	bool last_is_up;             // track interface UP/DOWN transition for logging
	bool healthy;                // daemon link health state
	int consecutive_success;
	int consecutive_failure;
	time_t last_checked;         // Last health check timestamp

	// Detailed health checks status
	bool ping_ok;
	int ping_rtt_ms;
	bool dns_ok;
	int dns_rtt_ms;
	bool tcp_ok;
	int tcp_rtt_ms;

	int current_score;
	int current_metric;          // actual system metric applied
} link_t;

typedef struct {
	bool enabled;
	linkback_mode_t mode;
	char interface[MAX_NAME_LEN]; // Bind interface in multi_gw mode (e.g. wan)
	char device[MAX_NAME_LEN];    // Resolved device in multi_gw mode (e.g. eth0)
	bool is_up;                   // Bind interface netifd up status
	bool last_is_up;              // track bind interface UP/DOWN transition for logging
	bool flush_conntrack;         // Flush old egress NAT conntrack entries on failover/failback
	failback_mode_t failback_mode;// Auto preemptive failback or manual non-preemptive hold
	int check_interval;
	int check_timeout;
	int recovery_delay;
	int failover_delay;
} global_config_t;

#endif // LINKBACKD_H

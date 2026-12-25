#define _GNU_SOURCE
#include <errno.h>
#include <netdb.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <syslog.h>
#include <time.h>
#include <unistd.h>

#include <libubox/uloop.h>

#include "core/util.h"
#include "sys/mqtt.h"

#define KEEPALIVE 60          /* seconds, told to the broker */
#define PING_EVERY 30         /* seconds between pings */
#define SILENT_MAX 90         /* nothing from the broker this long: the connection is dead */
#define CONNECT_TIMEOUT 10000 /* ms for TCP and the CONNACK */
#define MAX_PACKET (256 * 1024)
#define MAX_OUT (1024 * 1024) /* send buffer: a broker this far behind is dropped */

static const int BACKOFF[] = { 5, 10, 30, 60 };

typedef enum { ST_IDLE, ST_TCP, ST_LOGIN, ST_UP } state;

struct rl_mqtt {
	rl_mqtt_cbs cbs;
	void *ctx;
	rl_mqtt_params p;
	bool running;
	state st;
	struct uloop_fd fd;
	struct uloop_timeout timer; /* connect timeout, reconnect */
	struct uloop_timeout ping;
	rl_buf in, out;
	int failures;
	int64_t since, last_rx, last_error_ts;
	char last_error[160];
	bool error_logged;
	uint64_t published;
	uint16_t packet_id;
};

static int64_t now_s(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec;
}

static void watch(rl_mqtt *m)
{
	unsigned flags = ULOOP_READ;
	if (m->st == ST_TCP || m->out.len)
		flags |= ULOOP_WRITE;
	uloop_fd_add(&m->fd, flags);
}

static void close_socket(rl_mqtt *m)
{
	if (m->fd.fd >= 0) {
		uloop_fd_delete(&m->fd);
		close(m->fd.fd);
		m->fd.fd = -1;
	}
	uloop_timeout_cancel(&m->ping);
	m->in.len = m->out.len = 0;
	m->st = ST_IDLE;
}

static void set_error(rl_mqtt *m, const char *fmt, const char *arg)
{
	snprintf(m->last_error, sizeof(m->last_error), fmt, arg);
	m->last_error_ts = (int64_t)time(NULL);
	if (!m->error_logged)
		syslog(LOG_WARNING, "mqtt %s:%d: %s", m->p.host, m->p.port, m->last_error);
	m->error_logged = true; /* once until a connection succeeds again */
}

static void retry_later(rl_mqtt *m)
{
	int i = m->failures < (int)RL_ARRAY_SIZE(BACKOFF) ? m->failures : (int)RL_ARRAY_SIZE(BACKOFF) - 1;
	m->failures++;
	uloop_timeout_set(&m->timer, BACKOFF[i] * 1000);
}

static void fail(rl_mqtt *m, const char *fmt, const char *arg)
{
	bool was_up = m->st == ST_UP;
	set_error(m, fmt, arg);
	close_socket(m);
	m->since = (int64_t)time(NULL);
	retry_later(m);
	if (was_up && m->cbs.lost)
		m->cbs.lost(m->ctx);
}

static void flush(rl_mqtt *m)
{
	while (m->out.len) {
		ssize_t n = send(m->fd.fd, m->out.data, m->out.len, MSG_NOSIGNAL | MSG_DONTWAIT);
		if (n < 0) {
			if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR)
				break;
			fail(m, "send: %s", strerror(errno));
			return;
		}
		rl_buf_consume(&m->out, (size_t)n);
	}
	watch(m);
}

static void handle(rl_mqtt *m, const rl_mqtt_packet *p)
{
	switch (p->type) {
	case RL_MQTT_CONNACK:
		if (m->st != ST_LOGIN)
			break;
		if (p->return_code) {
			/* a wrong password does not get better by retrying fast */
			m->failures = (int)RL_ARRAY_SIZE(BACKOFF) - 1;
			fail(m, "refused: %s", rl_mqtt_connack_text(p->return_code));
			return;
		}
		m->st = ST_UP;
		m->failures = 0;
		m->since = (int64_t)time(NULL);
		m->last_error[0] = '\0';
		syslog(LOG_INFO, "mqtt connected to %s:%d", m->p.host, m->p.port);
		m->error_logged = false;
		uloop_timeout_cancel(&m->timer);
		uloop_timeout_set(&m->ping, PING_EVERY * 1000);
		if (m->cbs.connected)
			m->cbs.connected(m->ctx);
		break;
	case RL_MQTT_PUBLISH:
		if (m->st == ST_UP && p->topic[0] && m->cbs.message)
			m->cbs.message(m->ctx, p);
		break;
	default:
		break; /* SUBACK, PINGRESP: only that the broker is alive */
	}
}

static void on_readable(rl_mqtt *m)
{
	uint8_t buf[4096];
	for (;;) {
		ssize_t n = recv(m->fd.fd, buf, sizeof(buf), MSG_DONTWAIT);
		if (n == 0) {
			fail(m, "%s", "the broker closed the connection");
			return;
		}
		if (n < 0) {
			if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR)
				break;
			fail(m, "recv: %s", strerror(errno));
			return;
		}
		rl_buf_append(&m->in, buf, (size_t)n);
		m->last_rx = now_s();
	}
	size_t used = 0;
	while (m->st != ST_IDLE) {
		rl_mqtt_packet p;
		long n = rl_mqtt_parse(m->in.data + used, m->in.len - used, MAX_PACKET, &p);
		if (n < 0) {
			fail(m, "%s", "the server does not speak MQTT 3.1.1");
			return;
		}
		if (n == 0)
			break;
		used += (size_t)n;
		handle(m, &p);
	}
	if (m->st != ST_IDLE)
		rl_buf_consume(&m->in, used);
}

static void login(rl_mqtt *m)
{
	rl_mqtt_connect c = { .client_id = m->p.client_id, .username = m->p.username, .password = m->p.password,
			      .will_topic = m->p.will_topic, .will_payload = "offline", .will_retain = true,
			      .keepalive = KEEPALIVE };
	if (rl_mqtt_enc_connect(&m->out, &c) != 0) {
		fail(m, "%s", "login fields too long");
		return;
	}
	m->st = ST_LOGIN;
	m->last_rx = now_s();
	flush(m);
}

static void fd_cb(struct uloop_fd *fd, unsigned int events)
{
	rl_mqtt *m = container_of(fd, rl_mqtt, fd);
	if (m->st == ST_TCP) {
		int err = 0;
		socklen_t len = sizeof(err);
		if (getsockopt(fd->fd, SOL_SOCKET, SO_ERROR, &err, &len) != 0)
			err = errno;
		if (err) {
			fail(m, "connect: %s", strerror(err));
			return;
		}
		if (!(events & ULOOP_WRITE))
			return;
		login(m);
		return;
	}
	if (events & ULOOP_READ)
		on_readable(m);
	if (m->st != ST_IDLE && (events & ULOOP_WRITE))
		flush(m);
	if (m->st != ST_IDLE && (fd->eof || fd->error))
		fail(m, "%s", "connection lost");
}

static void dial(rl_mqtt *m)
{
	char port[8];
	struct addrinfo hints = { .ai_family = AF_UNSPEC, .ai_socktype = SOCK_STREAM, .ai_flags = AI_ADDRCONFIG }, *res;
	snprintf(port, sizeof(port), "%d", m->p.port);
	/* names go through the router's own resolver (dnsmasq): quick, but blocking */
	int rc = getaddrinfo(m->p.host, port, &hints, &res);
	if (rc != 0) {
		set_error(m, "cannot resolve the broker: %s", gai_strerror(rc));
		retry_later(m);
		return;
	}
	int s = socket(res->ai_family, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
	if (s < 0) {
		freeaddrinfo(res);
		set_error(m, "socket: %s", strerror(errno));
		retry_later(m);
		return;
	}
	rc = connect(s, res->ai_addr, res->ai_addrlen);
	freeaddrinfo(res);
	if (rc != 0 && errno != EINPROGRESS) {
		close(s);
		set_error(m, "connect: %s", strerror(errno));
		retry_later(m);
		return;
	}
	m->fd.fd = s;
	m->fd.cb = fd_cb;
	m->st = ST_TCP;
	watch(m);
	uloop_timeout_set(&m->timer, CONNECT_TIMEOUT);
}

static void timer_cb(struct uloop_timeout *t)
{
	rl_mqtt *m = container_of(t, rl_mqtt, timer);
	if (!m->running)
		return;
	if (m->st == ST_TCP || m->st == ST_LOGIN) {
		fail(m, "%s", m->st == ST_TCP ? "connect: timed out" : "no answer to the login");
		return;
	}
	if (m->st == ST_IDLE)
		dial(m);
}

static void ping_cb(struct uloop_timeout *t)
{
	rl_mqtt *m = container_of(t, rl_mqtt, ping);
	if (m->st != ST_UP)
		return;
	if (now_s() - m->last_rx > SILENT_MAX) {
		fail(m, "%s", "the broker stopped answering");
		return;
	}
	rl_mqtt_enc_pingreq(&m->out);
	flush(m);
	if (m->st == ST_UP)
		uloop_timeout_set(t, PING_EVERY * 1000);
}

rl_mqtt *rl_mqtt_new(const rl_mqtt_cbs *cbs, void *ctx)
{
	rl_mqtt *m = calloc(1, sizeof(*m));
	if (!m)
		abort();
	m->cbs = *cbs;
	m->ctx = ctx;
	m->fd.fd = -1;
	m->timer.cb = timer_cb;
	m->ping.cb = ping_cb;
	return m;
}

static void goodbye(rl_mqtt *m, const char *offline_payload)
{
	if (m->st == ST_UP) {
		if (offline_payload && m->p.will_topic[0])
			rl_mqtt_enc_publish(&m->out, m->p.will_topic, offline_payload, strlen(offline_payload), true);
		rl_mqtt_enc_disconnect(&m->out);
		/* one try: the daemon is going, the will covers what does not get out */
		if (send(m->fd.fd, m->out.data, m->out.len, MSG_NOSIGNAL | MSG_DONTWAIT) < 0)
			syslog(LOG_DEBUG, "mqtt goodbye not sent: %s", strerror(errno));
	}
	close_socket(m);
	uloop_timeout_cancel(&m->timer);
	m->running = false;
}

void rl_mqtt_stop(rl_mqtt *m, const char *offline_payload)
{
	if (m)
		goodbye(m, offline_payload);
}

void rl_mqtt_free(rl_mqtt *m, const char *offline_payload)
{
	if (!m)
		return;
	goodbye(m, offline_payload);
	rl_buf_free(&m->in);
	rl_buf_free(&m->out);
	free(m);
}

void rl_mqtt_start(rl_mqtt *m, const rl_mqtt_params *p)
{
	if (m->running && !memcmp(&m->p, p, sizeof(*p)))
		return;
	if (m->running)
		goodbye(m, "offline");
	m->p = *p;
	m->running = true;
	m->failures = 0;
	m->error_logged = false;
	m->last_error[0] = '\0';
	m->since = (int64_t)time(NULL);
	dial(m);
}

bool rl_mqtt_connected(const rl_mqtt *m)
{
	return m && m->st == ST_UP;
}

int rl_mqtt_publish(rl_mqtt *m, const char *topic, const char *payload, size_t len, bool retain)
{
	if (!rl_mqtt_connected(m) || m->out.len > MAX_OUT)
		return -1;
	if (rl_mqtt_enc_publish(&m->out, topic, payload, len, retain) != 0)
		return -1;
	m->published++;
	flush(m);
	return 0;
}

int rl_mqtt_subscribe(rl_mqtt *m, const char *const *filters, size_t n)
{
	if (!rl_mqtt_connected(m))
		return -1;
	if (++m->packet_id == 0)
		m->packet_id = 1;
	if (rl_mqtt_enc_subscribe(&m->out, m->packet_id, filters, n) != 0)
		return -1;
	flush(m);
	return 0;
}

void rl_mqtt_get_status(const rl_mqtt *m, rl_mqtt_status *s)
{
	memset(s, 0, sizeof(*s));
	if (!m)
		return;
	s->running = m->running;
	s->connected = m->st == ST_UP;
	s->since = m->since;
	s->last_error_ts = m->last_error_ts;
	snprintf(s->last_error, sizeof(s->last_error), "%s", m->last_error);
	s->published = m->published;
}

/*
 * One MQTT connection to a broker in the event loop (plain TCP, QoS 0): connect with a timeout, keepalive
 * pings, reconnects with backoff and a bounded send buffer. core/mqtt encodes and parses the packets.
 */
#ifndef RL_SYS_MQTT_H
#define RL_SYS_MQTT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "core/mqtt.h"

typedef struct {
	char host[128];
	int port;
	char username[64];
	char password[128];
	char client_id[64];
	char will_topic[RL_MQTT_TOPIC_MAX]; /* gets a retained "offline" when the connection drops */
} rl_mqtt_params;

typedef struct {
	/* The broker accepted the login: subscribe and publish what it should have. */
	void (*connected)(void *ctx);
	void (*message)(void *ctx, const rl_mqtt_packet *p);
	/* An accepted connection went away (a reconnect follows by itself). */
	void (*lost)(void *ctx);
} rl_mqtt_cbs;

typedef struct {
	bool running;   /* configured and trying */
	bool connected; /* login accepted */
	int64_t since;  /* connected since, or trying since */
	int64_t last_error_ts;
	char last_error[160];
	uint64_t published;
} rl_mqtt_status;

typedef struct rl_mqtt rl_mqtt;

rl_mqtt *rl_mqtt_new(const rl_mqtt_cbs *cbs, void *ctx);
/* Sends offline_payload to the will topic (when connected and not NULL) and a DISCONNECT, then closes. */
void rl_mqtt_free(rl_mqtt *m, const char *offline_payload);
/* Connects, or reconnects when the parameters changed; the same parameters leave a connection alone. */
void rl_mqtt_start(rl_mqtt *m, const rl_mqtt_params *p);
/* Like free's goodbye, but the client can be started again. */
void rl_mqtt_stop(rl_mqtt *m, const char *offline_payload);
bool rl_mqtt_connected(const rl_mqtt *m);
/* QoS 0; -1 when not connected or the send buffer is full (the message is dropped). */
int rl_mqtt_publish(rl_mqtt *m, const char *topic, const char *payload, size_t len, bool retain);
int rl_mqtt_subscribe(rl_mqtt *m, const char *const *filters, size_t n);
void rl_mqtt_get_status(const rl_mqtt *m, rl_mqtt_status *s);

#endif

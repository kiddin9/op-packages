/*
 * The MQTT 3.1.1 packets the Home Assistant bridge needs (QoS 0 only): encoding into a growing buffer and a
 * reader for what a broker sends back. Pure: sys/mqtt owns the socket.
 */
#ifndef RL_MQTT_H
#define RL_MQTT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define RL_MQTT_MAX_REMAINING 268435455u /* the protocol's limit */
#define RL_MQTT_TOPIC_MAX 256

typedef struct {
	uint8_t *data;
	size_t len, cap;
} rl_buf;

void rl_buf_free(rl_buf *b);
/* Drops the first n bytes. */
void rl_buf_consume(rl_buf *b, size_t n);
void rl_buf_append(rl_buf *b, const void *data, size_t n);

typedef struct {
	const char *client_id;
	const char *username; /* NULL or "": none */
	const char *password; /* only with a username */
	const char *will_topic; /* NULL: no will */
	const char *will_payload;
	bool will_retain;
	uint16_t keepalive; /* seconds */
} rl_mqtt_connect;

/* Each appends one packet to out; -1 (nothing appended) when a field is too long for the protocol. */
int rl_mqtt_enc_connect(rl_buf *out, const rl_mqtt_connect *c);
int rl_mqtt_enc_publish(rl_buf *out, const char *topic, const void *payload, size_t len, bool retain);
/* QoS 0 subscriptions to n topic filters. */
int rl_mqtt_enc_subscribe(rl_buf *out, uint16_t packet_id, const char *const *filters, size_t n);
int rl_mqtt_enc_pingreq(rl_buf *out);
int rl_mqtt_enc_disconnect(rl_buf *out);

typedef enum {
	RL_MQTT_CONNACK = 2,
	RL_MQTT_PUBLISH = 3,
	RL_MQTT_SUBACK = 9,
	RL_MQTT_PINGRESP = 13,
} rl_mqtt_type;

typedef struct {
	uint8_t type; /* rl_mqtt_type, or anything else the broker sent (ignored by the caller) */
	/* CONNACK */
	uint8_t return_code; /* 0 accepted, 1 bad protocol, 2 id rejected, 3 unavailable, 4 bad login, 5 not authorised */
	/* PUBLISH */
	char topic[RL_MQTT_TOPIC_MAX]; /* "" when the topic was longer: skip the message */
	bool retain;
	const uint8_t *payload; /* points into the parsed buffer */
	size_t payload_len;
} rl_mqtt_packet;

/*
 * Reads one packet from the start of buf: the bytes it took (> 0), 0 when more are needed, -1 when the
 * stream is not MQTT (or a packet exceeds max_packet bytes): close the connection.
 */
long rl_mqtt_parse(const uint8_t *buf, size_t len, size_t max_packet, rl_mqtt_packet *p);

/* Text for a CONNACK return code. */
const char *rl_mqtt_connack_text(uint8_t rc);

#endif

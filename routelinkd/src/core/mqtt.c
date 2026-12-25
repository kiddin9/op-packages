#include <stdlib.h>
#include <string.h>

#include "core/mqtt.h"
#include "core/util.h"

void rl_buf_free(rl_buf *b)
{
	free(b->data);
	*b = (rl_buf){ 0 };
}

void rl_buf_consume(rl_buf *b, size_t n)
{
	if (n >= b->len) {
		b->len = 0;
		return;
	}
	memmove(b->data, b->data + n, b->len - n);
	b->len -= n;
}

void rl_buf_append(rl_buf *b, const void *data, size_t n)
{
	b->data = rl_grow(b->data, &b->cap, b->len + n, 1);
	memcpy(b->data + b->len, data, n);
	b->len += n;
}

static void put8(rl_buf *b, uint8_t v)
{
	rl_buf_append(b, &v, 1);
}

static void put16(rl_buf *b, uint16_t v)
{
	uint8_t x[2] = { (uint8_t)(v >> 8), (uint8_t)v };
	rl_buf_append(b, x, 2);
}

static void put_str(rl_buf *b, const char *s, size_t n)
{
	put16(b, (uint16_t)n);
	rl_buf_append(b, s, n);
}

/* Fixed header: type and flags, then the remaining length in 1-4 bytes. */
static void put_header(rl_buf *b, uint8_t first, size_t remaining)
{
	put8(b, first);
	do {
		uint8_t byte = remaining % 128;
		remaining /= 128;
		if (remaining)
			byte |= 0x80;
		put8(b, byte);
	} while (remaining);
}

static bool fits16(const char *s)
{
	return strlen(s) <= 0xFFFF;
}

int rl_mqtt_enc_connect(rl_buf *out, const rl_mqtt_connect *c)
{
	const char *id = c->client_id ? c->client_id : "";
	bool user = c->username && c->username[0];
	bool pass = user && c->password;
	bool will = c->will_topic && c->will_topic[0];
	const char *will_payload = will && c->will_payload ? c->will_payload : "";
	if (!fits16(id) || (user && !fits16(c->username)) || (pass && !fits16(c->password)) ||
	    (will && (!fits16(c->will_topic) || !fits16(will_payload))))
		return -1;
	size_t rem = 10 + 2 + strlen(id);
	if (will)
		rem += 2 + strlen(c->will_topic) + 2 + strlen(will_payload);
	if (user)
		rem += 2 + strlen(c->username);
	if (pass)
		rem += 2 + strlen(c->password);
	uint8_t flags = 0x02; /* clean session */
	if (will)
		flags |= 0x04 | (c->will_retain ? 0x20 : 0); /* will QoS 0 */
	if (pass)
		flags |= 0x40;
	if (user)
		flags |= 0x80;
	put_header(out, 0x10, rem);
	put_str(out, "MQTT", 4);
	put8(out, 4); /* protocol level 3.1.1 */
	put8(out, flags);
	put16(out, c->keepalive);
	put_str(out, id, strlen(id));
	if (will) {
		put_str(out, c->will_topic, strlen(c->will_topic));
		put_str(out, will_payload, strlen(will_payload));
	}
	if (user)
		put_str(out, c->username, strlen(c->username));
	if (pass)
		put_str(out, c->password, strlen(c->password));
	return 0;
}

int rl_mqtt_enc_publish(rl_buf *out, const char *topic, const void *payload, size_t len, bool retain)
{
	size_t tlen = strlen(topic);
	if (!tlen || tlen > 0xFFFF || len > RL_MQTT_MAX_REMAINING - 2 - tlen)
		return -1;
	put_header(out, 0x30 | (retain ? 1 : 0), 2 + tlen + len);
	put_str(out, topic, tlen);
	if (len)
		rl_buf_append(out, payload, len);
	return 0;
}

int rl_mqtt_enc_subscribe(rl_buf *out, uint16_t packet_id, const char *const *filters, size_t n)
{
	size_t rem = 2;
	if (!n)
		return -1;
	for (size_t i = 0; i < n; i++) {
		if (!filters[i][0] || !fits16(filters[i]))
			return -1;
		rem += 2 + strlen(filters[i]) + 1;
	}
	put_header(out, 0x82, rem); /* SUBSCRIBE carries flags 0010 */
	put16(out, packet_id ? packet_id : 1);
	for (size_t i = 0; i < n; i++) {
		put_str(out, filters[i], strlen(filters[i]));
		put8(out, 0); /* QoS 0 */
	}
	return 0;
}

int rl_mqtt_enc_pingreq(rl_buf *out)
{
	put_header(out, 0xC0, 0);
	return 0;
}

int rl_mqtt_enc_disconnect(rl_buf *out)
{
	put_header(out, 0xE0, 0);
	return 0;
}

long rl_mqtt_parse(const uint8_t *buf, size_t len, size_t max_packet, rl_mqtt_packet *p)
{
	if (len < 2)
		return 0;
	size_t rem = 0, mult = 1, pos = 1;
	for (;;) {
		if (pos >= len)
			return 0;
		uint8_t byte = buf[pos++];
		rem += (size_t)(byte & 0x7F) * mult;
		if (!(byte & 0x80))
			break;
		if (pos > 4)
			return -1; /* at most four length bytes */
		mult *= 128;
	}
	if (rem > max_packet || rem > RL_MQTT_MAX_REMAINING)
		return -1;
	if (len - pos < rem)
		return 0;
	const uint8_t *body = buf + pos;
	memset(p, 0, sizeof(*p));
	p->type = buf[0] >> 4;
	switch (p->type) {
	case RL_MQTT_CONNACK:
		if (rem != 2)
			return -1;
		p->return_code = body[1];
		break;
	case RL_MQTT_PUBLISH: {
		uint8_t qos = (buf[0] >> 1) & 3;
		if (qos == 3 || rem < 2)
			return -1;
		size_t tlen = (size_t)body[0] << 8 | body[1];
		size_t head = 2 + tlen + (qos ? 2 : 0); /* QoS 1/2 carry a packet id */
		if (head > rem)
			return -1;
		if (tlen < sizeof(p->topic)) {
			memcpy(p->topic, body + 2, tlen);
			p->topic[tlen] = '\0';
			if (memchr(p->topic, '\0', tlen))
				p->topic[0] = '\0'; /* not a valid topic */
		}
		p->retain = buf[0] & 1;
		p->payload = body + head;
		p->payload_len = rem - head;
		break;
	}
	default:
		break;
	}
	return (long)(pos + rem);
}

const char *rl_mqtt_connack_text(uint8_t rc)
{
	switch (rc) {
	case 0:
		return "accepted";
	case 1:
		return "unacceptable protocol version";
	case 2:
		return "client id rejected";
	case 3:
		return "server unavailable";
	case 4:
		return "bad user name or password";
	case 5:
		return "not authorised";
	default:
		return "refused";
	}
}

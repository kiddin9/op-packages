#include "t.h"

#include "core/mqtt.h"

static int eq_bytes(const rl_buf *b, const uint8_t *want, size_t n)
{
	return b->len == n && !memcmp(b->data, want, n);
}

static void test_connect(void)
{
	rl_buf b = { 0 };
	rl_mqtt_connect c = { .client_id = "rl", .keepalive = 60 };
	T_EQ_I64(rl_mqtt_enc_connect(&b, &c), 0);
	static const uint8_t plain[] = { 0x10, 14, 0, 4, 'M', 'Q', 'T', 'T', 4, 0x02, 0, 60, 0, 2, 'r', 'l' };
	T_ASSERT(eq_bytes(&b, plain, sizeof(plain)));
	rl_buf_free(&b);

	c = (rl_mqtt_connect){ .client_id = "rl", .username = "u", .password = "pw", .will_topic = "t/s",
			       .will_payload = "offline", .will_retain = true, .keepalive = 30 };
	T_EQ_I64(rl_mqtt_enc_connect(&b, &c), 0);
	static const uint8_t full[] = { 0x10, 35, 0, 4, 'M', 'Q', 'T', 'T', 4, 0xE6, 0, 30, 0, 2, 'r', 'l', 0, 3, 't', '/', 's',
					0, 7, 'o', 'f', 'f', 'l', 'i', 'n', 'e', 0, 1, 'u', 0, 2, 'p', 'w' };
	T_ASSERT(eq_bytes(&b, full, sizeof(full)));
	rl_buf_free(&b);

	/* a password needs a user name; an empty user name means none */
	c = (rl_mqtt_connect){ .client_id = "rl", .username = "", .password = "pw" };
	T_EQ_I64(rl_mqtt_enc_connect(&b, &c), 0);
	T_EQ_U64(b.data[9], 0x02);
	rl_buf_free(&b);
}

static void test_publish_and_length(void)
{
	rl_buf b = { 0 };
	T_EQ_I64(rl_mqtt_enc_publish(&b, "a/b", "on", 2, true), 0);
	static const uint8_t want[] = { 0x31, 7, 0, 3, 'a', '/', 'b', 'o', 'n' };
	T_ASSERT(eq_bytes(&b, want, sizeof(want)));
	rl_buf_free(&b);

	/* an empty retained payload deletes the retained message */
	T_EQ_I64(rl_mqtt_enc_publish(&b, "a", "", 0, true), 0);
	static const uint8_t del[] = { 0x31, 3, 0, 1, 'a' };
	T_ASSERT(eq_bytes(&b, del, sizeof(del)));
	rl_buf_free(&b);

	/* remaining length 200 = two bytes: 0xC8 0x01 */
	char payload[195];
	memset(payload, 'x', sizeof(payload));
	T_EQ_I64(rl_mqtt_enc_publish(&b, "abc", payload, sizeof(payload), false), 0);
	T_EQ_U64(b.data[0], 0x30);
	T_EQ_U64(b.data[1], 0xC8);
	T_EQ_U64(b.data[2], 0x01);
	T_EQ_U64(b.len, 3 + 200);
	rl_mqtt_packet p;
	T_EQ_I64(rl_mqtt_parse(b.data, b.len, 1 << 20, &p), (long)b.len);
	T_EQ_U64(p.type, RL_MQTT_PUBLISH);
	T_EQ_STR(p.topic, "abc");
	T_EQ_U64(p.payload_len, sizeof(payload));
	T_ASSERT(!p.retain);
	/* incomplete input: wait for more */
	T_EQ_I64(rl_mqtt_parse(b.data, b.len - 1, 1 << 20, &p), 0);
	T_EQ_I64(rl_mqtt_parse(b.data, 2, 1 << 20, &p), 0);
	/* too big for the reader's limit */
	T_EQ_I64(rl_mqtt_parse(b.data, b.len, 100, &p), -1);
	rl_buf_free(&b);

	T_EQ_I64(rl_mqtt_enc_publish(&b, "", "x", 1, false), -1);
	T_EQ_U64(b.len, 0);
}

static void test_subscribe(void)
{
	rl_buf b = { 0 };
	const char *f[] = { "a/#", "s" };
	T_EQ_I64(rl_mqtt_enc_subscribe(&b, 7, f, 2), 0);
	static const uint8_t want[] = { 0x82, 12, 0, 7, 0, 3, 'a', '/', '#', 0, 0, 1, 's', 0 };
	T_ASSERT(eq_bytes(&b, want, sizeof(want)));
	rl_buf_free(&b);
	T_EQ_I64(rl_mqtt_enc_subscribe(&b, 1, f, 0), -1);

	rl_mqtt_enc_pingreq(&b);
	rl_mqtt_enc_disconnect(&b);
	static const uint8_t two[] = { 0xC0, 0, 0xE0, 0 };
	T_ASSERT(eq_bytes(&b, two, sizeof(two)));
	rl_buf_free(&b);
}

static void test_parse(void)
{
	rl_mqtt_packet p;
	static const uint8_t connack[] = { 0x20, 2, 0, 5 };
	T_EQ_I64(rl_mqtt_parse(connack, sizeof(connack), 1024, &p), 4);
	T_EQ_U64(p.type, RL_MQTT_CONNACK);
	T_EQ_U64(p.return_code, 5);
	T_EQ_STR(rl_mqtt_connack_text(5), "not authorised");

	static const uint8_t bad_connack[] = { 0x20, 3, 0, 0, 0 };
	T_EQ_I64(rl_mqtt_parse(bad_connack, sizeof(bad_connack), 1024, &p), -1);

	/* QoS 1 publish: packet id after the topic */
	static const uint8_t q1[] = { 0x33, 7, 0, 1, 't', 0, 9, 'h', 'i' };
	T_EQ_I64(rl_mqtt_parse(q1, sizeof(q1), 1024, &p), 9);
	T_EQ_STR(p.topic, "t");
	T_ASSERT(p.retain);
	T_EQ_U64(p.payload_len, 2);
	T_ASSERT(!memcmp(p.payload, "hi", 2));

	/* topic length past the packet */
	static const uint8_t broken[] = { 0x30, 3, 0, 9, 'x' };
	T_EQ_I64(rl_mqtt_parse(broken, sizeof(broken), 1024, &p), -1);

	/* five length bytes */
	static const uint8_t len5[] = { 0x30, 0xFF, 0xFF, 0xFF, 0xFF, 0x01 };
	T_EQ_I64(rl_mqtt_parse(len5, sizeof(len5), RL_MQTT_MAX_REMAINING, &p), -1);

	/* SUBACK and PINGRESP; two packets in a row */
	static const uint8_t two[] = { 0x90, 3, 0, 1, 0, 0xD0, 0 };
	long n = rl_mqtt_parse(two, sizeof(two), 1024, &p);
	T_EQ_I64(n, 5);
	T_EQ_U64(p.type, RL_MQTT_SUBACK);
	T_EQ_I64(rl_mqtt_parse(two + n, sizeof(two) - (size_t)n, 1024, &p), 2);
	T_EQ_U64(p.type, RL_MQTT_PINGRESP);
}

static void test_buf(void)
{
	rl_buf b = { 0 };
	rl_buf_append(&b, "hello", 5);
	rl_buf_consume(&b, 2);
	T_EQ_U64(b.len, 3);
	T_ASSERT(!memcmp(b.data, "llo", 3));
	rl_buf_consume(&b, 10);
	T_EQ_U64(b.len, 0);
	rl_buf_free(&b);
}

int main(void)
{
	T_RUN(test_connect);
	T_RUN(test_publish_and_length);
	T_RUN(test_subscribe);
	T_RUN(test_parse);
	T_RUN(test_buf);
	T_DONE();
}

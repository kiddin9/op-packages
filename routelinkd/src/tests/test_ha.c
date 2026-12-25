#include <stdlib.h>

#include <json-c/json.h>

#include "t.h"

#include "core/ha.h"

#define MAX_MSGS 64

typedef struct {
	char topic[MAX_MSGS][RL_HA_TOPIC_MAX];
	json_object *payload[MAX_MSGS];
	int n;
} sink;

static void collect(const char *topic, const char *payload, void *ctx)
{
	sink *s = ctx;
	if (s->n >= MAX_MSGS)
		return;
	snprintf(s->topic[s->n], RL_HA_TOPIC_MAX, "%s", topic);
	s->payload[s->n] = json_tokener_parse(payload);
	T_ASSERT(s->payload[s->n] != NULL);
	s->n++;
}

static void sink_free(sink *s)
{
	for (int i = 0; i < s->n; i++)
		json_object_put(s->payload[i]);
	s->n = 0;
}

static json_object *find(const sink *s, const char *topic)
{
	for (int i = 0; i < s->n; i++)
		if (!strcmp(s->topic[i], topic))
			return s->payload[i];
	return NULL;
}

static const char *get_str(json_object *o, const char *path0, const char *path1)
{
	json_object *v = NULL;
	if (!json_object_object_get_ex(o, path0, &v))
		return "<missing>";
	if (path1 && !json_object_object_get_ex(v, path1, &v))
		return "<missing>";
	return v ? json_object_get_string(v) : "<null>";
}

static rl_ha_conf conf(bool zh)
{
	rl_ha_conf c = { 0 };
	rl_ha_conf_init(&c, "001122aabbcc", "routelink", "homeassistant");
	snprintf(c.router_name, sizeof(c.router_name), "RouteLink OpenWrt");
	snprintf(c.version, sizeof(c.version), "1.1.0");
	c.zh = zh;
	return c;
}

static void test_ids_and_topics(void)
{
	char id[13], t[RL_HA_TOPIC_MAX];
	T_ASSERT(rl_ha_mac_id("AA:BB:CC:00:11:22", id));
	T_EQ_STR(id, "aabbcc001122");
	T_ASSERT(rl_ha_mac_id("aa-bb-cc-00-11-22", id));
	T_ASSERT(!rl_ha_mac_id("AA:BB:CC:00:11", id));
	T_ASSERT(!rl_ha_mac_id("AA:BB:CC:00:11:22:33", id));
	T_ASSERT(!rl_ha_mac_id("AA:BB:CC:00:11:2G", id));

	rl_ha_conf c = conf(false);
	T_EQ_STR(c.node, "routelink_001122aabbcc");
	T_EQ_STR(c.base, "routelink/001122aabbcc");
	rl_ha_device_topic(&c, "AA:BB:CC:00:11:22", "presence", t, sizeof(t));
	T_EQ_STR(t, "routelink/001122aabbcc/aabbcc001122/presence");
	rl_ha_config_filter(&c, t, sizeof(t));
	T_EQ_STR(t, "homeassistant/+/routelink_001122aabbcc/+/config");

	T_ASSERT(rl_ha_is_config_topic(&c, "homeassistant/sensor/routelink_001122aabbcc/router_down/config"));
	T_ASSERT(!rl_ha_is_config_topic(&c, "homeassistant/sensor/routelink_001122aabbccdd/router_down/config"));
	T_ASSERT(!rl_ha_is_config_topic(&c, "homeassistant/sensor/routelink_001122aabbcc/router_down/state"));
	T_ASSERT(!rl_ha_is_config_topic(&c, "homeassistant//routelink_001122aabbcc/x/config"));
	T_ASSERT(!rl_ha_is_config_topic(&c, "other/sensor/routelink_001122aabbcc/x/config"));

	T_ASSERT(rl_ha_topic_ok("routelink"));
	T_ASSERT(rl_ha_topic_ok("home/routelink"));
	T_ASSERT(!rl_ha_topic_ok(""));
	T_ASSERT(!rl_ha_topic_ok("a/#"));
	T_ASSERT(!rl_ha_topic_ok("/a"));
	T_ASSERT(!rl_ha_topic_ok("a/"));
	T_ASSERT(!rl_ha_topic_ok("a//b"));
	T_ASSERT(!rl_ha_topic_ok("a b"));
}

static void test_router_configs(void)
{
	rl_ha_conf c = conf(false);
	rl_ha_features f = { .internet = true, .traffic = true, .n_targets = 2 };
	f.targets[0] = (rl_ha_target){ .id = 0 };
	f.targets[1] = (rl_ha_target){ .id = 3, .label = "1.1.1.1" };
	sink s = { 0 };
	rl_ha_router_configs(&c, &f, collect, &s);
	/* internet, 5 traffic sensors, 2 x (latency, loss), events */
	T_EQ_I64(s.n, 1 + 5 + 4 + 1);

	json_object *inet = find(&s, "homeassistant/binary_sensor/routelink_001122aabbcc/router_internet/config");
	T_ASSERT(inet != NULL);
	T_EQ_STR(get_str(inet, "unique_id", NULL), "routelink_001122aabbcc_router_internet");
	T_EQ_STR(get_str(inet, "device_class", NULL), "connectivity");
	T_EQ_STR(get_str(inet, "state_topic", NULL), "routelink/001122aabbcc/router");
	T_EQ_STR(get_str(inet, "availability_topic", NULL), "routelink/001122aabbcc/status");
	T_EQ_STR(get_str(inet, "name", NULL), "Internet");
	T_EQ_STR(get_str(inet, "origin", "name"), "RouteLink");
	json_object *dev = NULL, *ids = NULL;
	T_ASSERT(json_object_object_get_ex(inet, "device", &dev));
	T_ASSERT(json_object_object_get_ex(dev, "identifiers", &ids));
	T_EQ_STR(json_object_get_string(json_object_array_get_idx(ids, 0)), "routelink_001122aabbcc");
	T_EQ_STR(get_str(dev, "name", NULL), "RouteLink OpenWrt");

	json_object *down = find(&s, "homeassistant/sensor/routelink_001122aabbcc/router_down/config");
	T_ASSERT(down != NULL);
	T_EQ_STR(get_str(down, "value_template", NULL), "{{ value_json.down }}");
	T_EQ_STR(get_str(down, "unit_of_measurement", NULL), "Mbit/s");
	T_EQ_STR(get_str(down, "device_class", NULL), "data_rate");

	json_object *lat = find(&s, "homeassistant/sensor/routelink_001122aabbcc/router_lat_3/config");
	T_ASSERT(lat != NULL);
	T_EQ_STR(get_str(lat, "name", NULL), "Latency 1.1.1.1");
	json_object *gw = find(&s, "homeassistant/sensor/routelink_001122aabbcc/router_loss_0/config");
	T_ASSERT(gw != NULL);
	T_EQ_STR(get_str(gw, "name", NULL), "Packet loss gateway");

	json_object *ev = find(&s, "homeassistant/event/routelink_001122aabbcc/router_events/config");
	T_ASSERT(ev != NULL);
	json_object *types = NULL;
	T_ASSERT(json_object_object_get_ex(ev, "event_types", &types));
	T_EQ_I64(json_object_array_length(types), 6);
	T_EQ_STR(get_str(ev, "state_topic", NULL), "routelink/001122aabbcc/event");
	sink_free(&s);

	/* nothing runs: only the event entity */
	rl_ha_features none = { 0 };
	c.zh = true;
	rl_ha_router_configs(&c, &none, collect, &s);
	T_EQ_I64(s.n, 1);
	T_EQ_STR(get_str(s.payload[0], "name", NULL), "事件");
	sink_free(&s);
}

static void test_device_configs(void)
{
	rl_ha_conf c = conf(true);
	rl_ha_features f = { .traffic = true, .wifi = true };
	rl_ha_device d = { .mac = "AA:BB:CC:00:11:22", .name = "小明的手机" };
	sink s = { 0 };
	rl_ha_device_configs(&c, &f, &d, collect, &s);
	T_EQ_I64(s.n, 1 + 4 + 1);
	json_object *tr = find(&s, "homeassistant/device_tracker/routelink_001122aabbcc/aabbcc001122_presence/config");
	T_ASSERT(tr != NULL);
	T_EQ_STR(get_str(tr, "name", NULL), "<null>"); /* the device's name */
	T_EQ_STR(get_str(tr, "source_type", NULL), "router");
	T_EQ_STR(get_str(tr, "state_topic", NULL), "routelink/001122aabbcc/aabbcc001122/presence");
	T_EQ_STR(get_str(tr, "json_attributes_topic", NULL), "routelink/001122aabbcc/aabbcc001122/attributes");
	T_EQ_STR(get_str(tr, "device", "name"), "小明的手机");
	T_EQ_STR(get_str(tr, "device", "via_device"), "routelink_001122aabbcc");
	json_object *dev = NULL, *cns = NULL;
	json_object_object_get_ex(tr, "device", &dev);
	T_ASSERT(json_object_object_get_ex(dev, "connections", &cns));
	json_object *cn = json_object_array_get_idx(cns, 0);
	T_EQ_STR(json_object_get_string(json_object_array_get_idx(cn, 1)), "aa:bb:cc:00:11:22");

	json_object *sig = find(&s, "homeassistant/sensor/routelink_001122aabbcc/aabbcc001122_signal/config");
	T_ASSERT(sig != NULL);
	T_EQ_STR(get_str(sig, "name", NULL), "信号");
	T_EQ_STR(get_str(sig, "state_topic", NULL), "routelink/001122aabbcc/aabbcc001122/state");
	sink_free(&s);

	/* no name: the MAC; no traffic accounting, no Wi-Fi: only the tracker */
	rl_ha_features ap = { 0 };
	rl_ha_device bare = { .mac = "AA:BB:CC:00:11:22" };
	rl_ha_device_configs(&c, &ap, &bare, collect, &s);
	T_EQ_I64(s.n, 1);
	T_EQ_STR(get_str(s.payload[0], "device", "name"), "AA:BB:CC:00:11:22");
	sink_free(&s);

	rl_ha_device bad = { .mac = "nope" };
	rl_ha_device_configs(&c, &ap, &bad, collect, &s);
	T_EQ_I64(s.n, 0);
}

static void test_states(void)
{
	rl_ha_router_state r = { .internet = 1, .wan_rx_rate = 1250000, .wan_tx_rate = 125, .today_rx = 1234567890,
				 .online = 7, .n_lat = 2 };
	r.lat[0] = (rl_ha_latency){ .id = 0, .known = true, .answered = true, .rtt_us = 1520, .loss_pct = 0 };
	r.lat[1] = (rl_ha_latency){ .id = 3, .known = true, .answered = false, .loss_pct = 100 };
	char *j = rl_ha_router_state_json(&r);
	T_EQ_STR(j, "{\"internet\":true,\"down\":10.000,\"up\":0.001,\"today_down\":1234.6,\"today_up\":0.0,\"online\":7,"
		    "\"lat_0\":1.5,\"loss_0\":0,\"lat_3\":null,\"loss_3\":100}");
	free(j);

	r = (rl_ha_router_state){ .internet = -1 };
	j = rl_ha_router_state_json(&r);
	T_EQ_STR(j, "{\"internet\":null,\"down\":0.000,\"up\":0.000,\"today_down\":0.0,\"today_up\":0.0,\"online\":0}");
	free(j);

	rl_ha_device_state d = { .rx_rate = 250000, .today_tx = 5000000, .has_signal = true, .signal = -61 };
	j = rl_ha_device_state_json(&d);
	T_EQ_STR(j, "{\"down\":2.000,\"up\":0.000,\"today_down\":0.0,\"today_up\":5.0,\"signal\":-61}");
	free(j);

	const char *ips[] = { "192.168.1.20", "fd00::20" };
	rl_ha_device_attrs a = { .mac = "AA:BB:CC:00:11:22", .name = "Phone", .hostname = "phone", .ifname = "",
				 .ips = ips, .n_ips = 2, .last_seen = 1700000000, .online = true };
	j = rl_ha_device_attrs_json(&a);
	T_EQ_STR(j, "{\"mac\":\"AA:BB:CC:00:11:22\",\"name\":\"Phone\",\"host_name\":\"phone\",\"ip\":\"192.168.1.20\","
		    "\"ips\":[\"192.168.1.20\",\"fd00::20\"],\"last_seen\":1700000000,\"online\":true}");
	free(j);
}

static void test_events(void)
{
	rl_notify_event ev = { .kind = RL_NE_OUTAGE, .ts = 100, .duration = 42, .cause = "redial" };
	char *j = rl_ha_event_json(&ev);
	T_EQ_STR(j, "{\"event_type\":\"outage\",\"ts\":100,\"duration\":42,\"cause\":\"redial\"}");
	free(j);

	ev = (rl_notify_event){ .kind = RL_NE_DEVICE_LEAVE, .ts = 5, .duration = 700 };
	snprintf(ev.mac, sizeof(ev.mac), "AA:BB:CC:00:11:22");
	snprintf(ev.name, sizeof(ev.name), "Phone \"x\"");
	j = rl_ha_event_json(&ev);
	T_EQ_STR(j, "{\"event_type\":\"device_leave\",\"ts\":5,\"mac\":\"AA:BB:CC:00:11:22\",\"name\":\"Phone \\\"x\\\"\","
		    "\"away_seconds\":700}");
	free(j);

	ev = (rl_notify_event){ .kind = RL_NE_QUOTA_EXCEEDED, .ts = 1, .used = 2500000, .limit = 2000000, .slow_down = true };
	j = rl_ha_event_json(&ev);
	T_EQ_STR(j, "{\"event_type\":\"quota_exceeded\",\"ts\":1,\"used_mb\":2.5,\"limit_mb\":2.0,\"slow_down\":true}");
	free(j);
}

int main(void)
{
	T_RUN(test_ids_and_topics);
	T_RUN(test_router_configs);
	T_RUN(test_device_configs);
	T_RUN(test_states);
	T_RUN(test_events);
	T_DONE();
}

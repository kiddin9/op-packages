#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <json-c/json.h>

#include "core/ha.h"
#include "core/util.h"

#define SUPPORT_URL "https://github.com/tsix2019/RouteLink"

static const char *const EVENT_TYPES[] = { "device_new", "device_arrive", "device_leave",
					   "quota_warn", "quota_exceeded", "outage" };

void rl_ha_conf_init(rl_ha_conf *c, const char *id, const char *base_topic, const char *prefix)
{
	snprintf(c->node, sizeof(c->node), "routelink_%s", id);
	snprintf(c->base, sizeof(c->base), "%s/%s", base_topic, id);
	snprintf(c->prefix, sizeof(c->prefix), "%s", prefix);
}

bool rl_ha_mac_id(const char *mac, char out[13])
{
	int n = 0;
	if (!mac)
		return false;
	for (const char *p = mac; *p; p++) {
		if (isxdigit((unsigned char)*p)) {
			if (n == 12)
				return false;
			out[n++] = (char)tolower((unsigned char)*p);
		} else if (*p != ':' && *p != '-') {
			return false;
		}
	}
	out[n] = '\0';
	return n == 12;
}

void rl_ha_topic(const rl_ha_conf *c, const char *leaf, char *out, size_t size)
{
	snprintf(out, size, "%s/%s", c->base, leaf);
}

void rl_ha_device_topic(const rl_ha_conf *c, const char *mac, const char *leaf, char *out, size_t size)
{
	char id[13] = "";
	rl_ha_mac_id(mac, id);
	snprintf(out, size, "%s/%s/%s", c->base, id, leaf);
}

void rl_ha_config_filter(const rl_ha_conf *c, char *out, size_t size)
{
	snprintf(out, size, "%s/+/%s/+/config", c->prefix, c->node);
}

bool rl_ha_is_config_topic(const rl_ha_conf *c, const char *topic)
{
	size_t lp = strlen(c->prefix), ln = strlen(c->node);
	if (strncmp(topic, c->prefix, lp) || topic[lp] != '/')
		return false;
	const char *comp = topic + lp + 1, *slash = strchr(comp, '/');
	if (!slash || slash == comp || strncmp(slash + 1, c->node, ln) || slash[1 + ln] != '/')
		return false;
	const char *obj = slash + 2 + ln, *end = strchr(obj, '/');
	return end && end != obj && !strcmp(end, "/config");
}

bool rl_ha_topic_ok(const char *s)
{
	size_t n = s ? strlen(s) : 0;
	if (!n || n > 60 || s[0] == '/' || s[n - 1] == '/')
		return false;
	for (size_t i = 0; i < n; i++)
		if (s[i] == '+' || s[i] == '#' || s[i] == ' ' || (unsigned char)s[i] < 0x20 || (i && s[i] == '/' && s[i - 1] == '/'))
			return false;
	return true;
}

/* ---- json helpers ---- */

static json_object *num(double v, int decimals)
{
	char buf[48];
	snprintf(buf, sizeof(buf), "%.*f", decimals, v);
	return json_object_new_double_s(v, buf);
}

static void add_str(json_object *o, const char *key, const char *v)
{
	json_object_object_add(o, key, json_object_new_string(v));
}

static char *finish(json_object *o)
{
	const char *s = json_object_to_json_string_ext(o, JSON_C_TO_STRING_PLAIN | JSON_C_TO_STRING_NOSLASHESCAPE);
	char *copy = strdup(s ? s : "{}");
	json_object_put(o);
	if (!copy)
		abort();
	return copy;
}

static double mbit(uint64_t bytes_per_sec)
{
	return (double)bytes_per_sec * 8.0 / 1e6;
}

static double mb(uint64_t bytes)
{
	return (double)bytes / 1e6;
}

/* ---- discovery ---- */

typedef struct {
	const rl_ha_conf *c;
	rl_ha_emit emit;
	void *ctx;
	json_object *device; /* shared, copied into every config */
	char state[RL_HA_TOPIC_MAX];
} disc;

static json_object *router_device(const rl_ha_conf *c)
{
	json_object *d = json_object_new_object(), *ids = json_object_new_array();
	json_object_array_add(ids, json_object_new_string(c->node));
	json_object_object_add(d, "identifiers", ids);
	add_str(d, "name", c->router_name[0] ? c->router_name : "RouteLink");
	add_str(d, "manufacturer", "OpenWrt");
	if (c->model[0])
		add_str(d, "model", c->model);
	add_str(d, "sw_version", c->version);
	return d;
}

static json_object *lan_device(const rl_ha_conf *c, const rl_ha_device *dev, const char *mac12)
{
	char id[80], mac[18];
	json_object *d = json_object_new_object(), *ids = json_object_new_array(), *cns = json_object_new_array(),
		    *cn = json_object_new_array();
	snprintf(id, sizeof(id), "%s_%s", c->node, mac12);
	json_object_array_add(ids, json_object_new_string(id));
	json_object_object_add(d, "identifiers", ids);
	/* lowercase with colons: how Home Assistant normalises MACs, so devices of other integrations merge */
	snprintf(mac, sizeof(mac), "%.2s:%.2s:%.2s:%.2s:%.2s:%.2s", mac12, mac12 + 2, mac12 + 4, mac12 + 6, mac12 + 8,
		 mac12 + 10);
	json_object_array_add(cn, json_object_new_string("mac"));
	json_object_array_add(cn, json_object_new_string(mac));
	json_object_array_add(cns, cn);
	json_object_object_add(d, "connections", cns);
	add_str(d, "name", dev->name[0] ? dev->name : dev->mac);
	add_str(d, "via_device", c->node);
	return d;
}

/* The fields every config has; name NULL = the device's name. */
static json_object *base_config(disc *x, const char *object, const char *name)
{
	char uid[160], avail[RL_HA_TOPIC_MAX];
	json_object *o = json_object_new_object(), *origin = json_object_new_object();
	snprintf(uid, sizeof(uid), "%s_%s", x->c->node, object);
	add_str(o, "unique_id", uid);
	json_object_object_add(o, "name", name ? json_object_new_string(name) : NULL);
	rl_ha_topic(x->c, "status", avail, sizeof(avail));
	add_str(o, "availability_topic", avail);
	json_object_object_add(o, "device", json_object_get(x->device));
	add_str(origin, "name", "RouteLink");
	add_str(origin, "sw_version", x->c->version);
	add_str(origin, "support_url", SUPPORT_URL);
	json_object_object_add(o, "origin", origin);
	return o;
}

static void send_config(disc *x, const char *component, const char *object, json_object *o)
{
	char topic[RL_HA_TOPIC_MAX];
	snprintf(topic, sizeof(topic), "%s/%s/%s/%s/config", x->c->prefix, component, x->c->node, object);
	char *payload = finish(o);
	x->emit(topic, payload, x->ctx);
	free(payload);
}

typedef struct {
	const char *key;       /* object suffix and JSON key in the state */
	const char *en, *zh;   /* entity name */
	const char *unit;
	const char *device_class;
	const char *state_class;
	int precision;
	const char *icon;
} sensor_spec;

static void sensor(disc *x, const char *object_prefix, const sensor_spec *s, const char *name_override)
{
	char object[96], tpl[96];
	snprintf(object, sizeof(object), "%s_%s", object_prefix, s->key);
	json_object *o = base_config(x, object, name_override ? name_override : x->c->zh ? s->zh : s->en);
	add_str(o, "state_topic", x->state);
	snprintf(tpl, sizeof(tpl), "{{ value_json.%s }}", s->key);
	add_str(o, "value_template", tpl);
	if (s->unit)
		add_str(o, "unit_of_measurement", s->unit);
	if (s->device_class)
		add_str(o, "device_class", s->device_class);
	if (s->state_class)
		add_str(o, "state_class", s->state_class);
	if (s->precision >= 0)
		json_object_object_add(o, "suggested_display_precision", json_object_new_int(s->precision));
	if (s->icon)
		add_str(o, "icon", s->icon);
	send_config(x, "sensor", object, o);
}

static const sensor_spec RATE_DOWN = { "down", "Download rate", "下载速率", "Mbit/s", "data_rate", "measurement", 2,
				       "mdi:download" };
static const sensor_spec RATE_UP = { "up", "Upload rate", "上传速率", "Mbit/s", "data_rate", "measurement", 2,
				     "mdi:upload" };
static const sensor_spec TODAY_DOWN = { "today_down", "Downloaded today", "今日下载", "MB", "data_size",
					"total_increasing", 0, NULL };
static const sensor_spec TODAY_UP = { "today_up", "Uploaded today", "今日上传", "MB", "data_size",
				      "total_increasing", 0, NULL };

void rl_ha_router_configs(const rl_ha_conf *c, const rl_ha_features *f, rl_ha_emit emit, void *ctx)
{
	disc x = { c, emit, ctx, router_device(c), "" };
	rl_ha_topic(c, "router", x.state, sizeof(x.state));

	if (f->internet) {
		json_object *o = base_config(&x, "router_internet", c->zh ? "外网连接" : "Internet");
		add_str(o, "state_topic", x.state);
		/* "None": unknown (not judged yet) */
		add_str(o, "value_template",
			"{% if value_json.internet is none %}None{% elif value_json.internet %}ON{% else %}OFF{% endif %}");
		add_str(o, "device_class", "connectivity");
		send_config(&x, "binary_sensor", "router_internet", o);
	}
	if (f->traffic) {
		sensor(&x, "router", &RATE_DOWN, NULL);
		sensor(&x, "router", &RATE_UP, NULL);
		sensor(&x, "router", &TODAY_DOWN, NULL);
		sensor(&x, "router", &TODAY_UP, NULL);
		static const sensor_spec ONLINE = { "online", "Online devices", "在线设备", NULL, NULL, "measurement", -1,
						    "mdi:devices" };
		sensor(&x, "router", &ONLINE, NULL);
	}
	for (int i = 0; i < f->n_targets; i++) {
		const rl_ha_target *t = &f->targets[i];
		char key_lat[16], key_loss[16], name[96];
		const char *label = t->label[0] ? t->label : c->zh ? "网关" : "gateway";
		snprintf(key_lat, sizeof(key_lat), "lat_%d", t->id);
		snprintf(key_loss, sizeof(key_loss), "loss_%d", t->id);
		sensor_spec lat = { key_lat, NULL, NULL, "ms", "duration", "measurement", 1, "mdi:timer-outline" };
		sensor_spec loss = { key_loss, NULL, NULL, "%", NULL, "measurement", 0, "mdi:lan-disconnect" };
		snprintf(name, sizeof(name), c->zh ? "延迟 %s" : "Latency %s", label);
		sensor(&x, "router", &lat, name);
		snprintf(name, sizeof(name), c->zh ? "丢包 %s" : "Packet loss %s", label);
		sensor(&x, "router", &loss, name);
	}

	json_object *o = base_config(&x, "router_events", c->zh ? "事件" : "Events");
	char topic[RL_HA_TOPIC_MAX];
	rl_ha_topic(c, "event", topic, sizeof(topic));
	add_str(o, "state_topic", topic);
	json_object *types = json_object_new_array();
	for (size_t i = 0; i < RL_ARRAY_SIZE(EVENT_TYPES); i++)
		json_object_array_add(types, json_object_new_string(EVENT_TYPES[i]));
	json_object_object_add(o, "event_types", types);
	add_str(o, "icon", "mdi:router-network");
	send_config(&x, "event", "router_events", o);

	json_object_put(x.device);
}

void rl_ha_device_configs(const rl_ha_conf *c, const rl_ha_features *f, const rl_ha_device *d, rl_ha_emit emit,
			  void *ctx)
{
	char mac12[13], object[64], topic[RL_HA_TOPIC_MAX];
	if (!rl_ha_mac_id(d->mac, mac12))
		return;
	disc x = { c, emit, ctx, lan_device(c, d, mac12), "" };
	rl_ha_device_topic(c, d->mac, "state", x.state, sizeof(x.state));

	snprintf(object, sizeof(object), "%s_presence", mac12);
	json_object *o = base_config(&x, object, NULL);
	rl_ha_device_topic(c, d->mac, "presence", topic, sizeof(topic));
	add_str(o, "state_topic", topic);
	rl_ha_device_topic(c, d->mac, "attributes", topic, sizeof(topic));
	add_str(o, "json_attributes_topic", topic);
	add_str(o, "payload_home", "home");
	add_str(o, "payload_not_home", "not_home");
	add_str(o, "source_type", "router");
	send_config(&x, "device_tracker", object, o);

	if (f->traffic) {
		sensor(&x, mac12, &RATE_DOWN, NULL);
		sensor(&x, mac12, &RATE_UP, NULL);
		sensor(&x, mac12, &TODAY_DOWN, NULL);
		sensor(&x, mac12, &TODAY_UP, NULL);
	}
	if (f->wifi) {
		static const sensor_spec SIGNAL = { "signal", "Signal", "信号", "dBm", "signal_strength", "measurement", 0,
						    NULL };
		sensor(&x, mac12, &SIGNAL, NULL);
	}
	json_object_put(x.device);
}

/* ---- states ---- */

char *rl_ha_router_state_json(const rl_ha_router_state *s)
{
	json_object *o = json_object_new_object();
	json_object_object_add(o, "internet", s->internet < 0 ? NULL : json_object_new_boolean(s->internet));
	json_object_object_add(o, "down", num(mbit(s->wan_rx_rate), 3));
	json_object_object_add(o, "up", num(mbit(s->wan_tx_rate), 3));
	json_object_object_add(o, "today_down", num(mb(s->today_rx), 1));
	json_object_object_add(o, "today_up", num(mb(s->today_tx), 1));
	json_object_object_add(o, "online", json_object_new_int64(s->online));
	for (int i = 0; i < s->n_lat; i++) {
		const rl_ha_latency *l = &s->lat[i];
		char key[16];
		snprintf(key, sizeof(key), "lat_%d", l->id);
		json_object_object_add(o, key, l->known && l->answered ? num(l->rtt_us / 1000.0, 1) : NULL);
		snprintf(key, sizeof(key), "loss_%d", l->id);
		json_object_object_add(o, key, l->known ? json_object_new_int(l->loss_pct) : NULL);
	}
	return finish(o);
}

char *rl_ha_device_state_json(const rl_ha_device_state *s)
{
	json_object *o = json_object_new_object();
	json_object_object_add(o, "down", num(mbit(s->rx_rate), 3));
	json_object_object_add(o, "up", num(mbit(s->tx_rate), 3));
	json_object_object_add(o, "today_down", num(mb(s->today_rx), 1));
	json_object_object_add(o, "today_up", num(mb(s->today_tx), 1));
	json_object_object_add(o, "signal", s->has_signal ? json_object_new_int(s->signal) : NULL);
	return finish(o);
}

char *rl_ha_device_attrs_json(const rl_ha_device_attrs *a)
{
	json_object *o = json_object_new_object(), *ips = json_object_new_array();
	add_str(o, "mac", a->mac ? a->mac : "");
	if (a->name && a->name[0])
		add_str(o, "name", a->name);
	if (a->hostname && a->hostname[0])
		add_str(o, "host_name", a->hostname);
	if (a->n_ips)
		add_str(o, "ip", a->ips[0]);
	for (size_t i = 0; i < a->n_ips; i++)
		json_object_array_add(ips, json_object_new_string(a->ips[i]));
	json_object_object_add(o, "ips", ips);
	if (a->ifname && a->ifname[0])
		add_str(o, "interface", a->ifname);
	json_object_object_add(o, "last_seen", json_object_new_int64(a->last_seen));
	json_object_object_add(o, "online", json_object_new_boolean(a->online));
	return finish(o);
}

char *rl_ha_event_json(const rl_notify_event *ev)
{
	static const char *const kinds[] = {
		[RL_NE_DEVICE_NEW] = "device_new",	 [RL_NE_DEVICE_ARRIVE] = "device_arrive",
		[RL_NE_DEVICE_LEAVE] = "device_leave",	 [RL_NE_QUOTA_WARN] = "quota_warn",
		[RL_NE_QUOTA_EXCEEDED] = "quota_exceeded", [RL_NE_OUTAGE] = "outage",
	};
	json_object *o = json_object_new_object();
	add_str(o, "event_type", (size_t)ev->kind < RL_ARRAY_SIZE(kinds) ? kinds[ev->kind] : "unknown");
	json_object_object_add(o, "ts", json_object_new_int64(ev->ts));
	if (ev->mac[0])
		add_str(o, "mac", ev->mac);
	if (ev->name[0])
		add_str(o, "name", ev->name);
	if (ev->ip[0])
		add_str(o, "ip", ev->ip);
	switch (ev->kind) {
	case RL_NE_DEVICE_LEAVE:
	case RL_NE_DEVICE_ARRIVE:
		if (ev->duration)
			json_object_object_add(o, "away_seconds", json_object_new_int64(ev->duration));
		break;
	case RL_NE_QUOTA_WARN:
	case RL_NE_QUOTA_EXCEEDED:
		json_object_object_add(o, "used_mb", num(mb(ev->used), 1));
		json_object_object_add(o, "limit_mb", num(mb(ev->limit), 1));
		json_object_object_add(o, "slow_down", json_object_new_boolean(ev->slow_down));
		break;
	case RL_NE_OUTAGE:
		json_object_object_add(o, "duration", json_object_new_int64(ev->duration));
		if (ev->cause)
			add_str(o, "cause", ev->cause);
		break;
	default:
		break;
	}
	return finish(o);
}

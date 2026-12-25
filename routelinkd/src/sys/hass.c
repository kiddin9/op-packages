#define _GNU_SOURCE
#include <net/if.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <unistd.h>

#include <libubox/uloop.h>

#include "core/ha.h"
#include "core/util.h"
#include "core/version.h"
#include "sys/daemon.h"
#include "sys/hass.h"
#include "sys/mqtt.h"

#define PROBE_WINDOW 6 /* probes per target: a minute at one round every 10 s */
#define MAX_IPS 8

typedef struct {
	uint32_t topic_hash, payload_hash;
	char *topic;
	bool seen;       /* produced by the current round */
	bool is_config;
} retained;

typedef struct {
	uint8_t n, pos;
	bool answered[PROBE_WINDOW];
	uint32_t rtt_us[PROBE_WINDOW];
} probe_ring;

struct rl_hass {
	rl_mqtt *mqtt;
	bool dirty;   /* configuration to apply */
	bool wanted;  /* switched on with a broker set */
	bool enabled; /* connecting or connected */
	rl_ha_conf conf;
	char id[24];
	retained *ret;
	size_t n_ret, cap_ret;
	bool force;         /* republish everything (new connection, Home Assistant restarted) */
	bool settled;       /* a round went out on this connection: leftovers can be told apart */
	int64_t last_round; /* monotonic-ish: daemon clock */
	uint32_t devices, entities;
	probe_ring probes[RL_LAT_IDS];
	char status_topic[RL_HA_TOPIC_MAX];
	char event_topic[RL_HA_TOPIC_MAX];
	char birth_topic[96];
	char filter[RL_HA_TOPIC_MAX];
	struct rl_daemon *d;        /* from the last tick */
	struct uloop_timeout soon; /* a round right after the login, not at the next sample */
};

/* ---- retained messages ---- */

static uint32_t hash(const char *s, size_t n)
{
	return rl_fnv1a(s, n, RL_FNV_SEED);
}

static retained *find(rl_hass *h, const char *topic, uint32_t th)
{
	for (size_t i = 0; i < h->n_ret; i++)
		if (h->ret[i].topic_hash == th && !strcmp(h->ret[i].topic, topic))
			return &h->ret[i];
	return NULL;
}

/* A retained message this round wants: sent when new or changed (or everything is being republished). */
static void put(rl_hass *h, const char *topic, const char *payload, bool is_config)
{
	uint32_t th = hash(topic, strlen(topic)), ph = hash(payload, strlen(payload)) | 1; /* 0 = never sent */
	retained *r = find(h, topic, th);
	if (!r) {
		h->ret = rl_grow(h->ret, &h->cap_ret, h->n_ret + 1, sizeof(retained));
		r = &h->ret[h->n_ret++];
		*r = (retained){ .topic_hash = th, .topic = strdup(topic), .is_config = is_config };
		if (!r->topic)
			abort();
	}
	r->seen = true;
	if (r->payload_hash == ph && !h->force)
		return;
	if (rl_mqtt_publish(h->mqtt, topic, payload, strlen(payload), true) == 0)
		r->payload_hash = ph;
	else
		r->payload_hash = 0; /* try again next round */
}

static void emit_config(const char *topic, const char *payload, void *ctx)
{
	rl_hass *h = ctx;
	put(h, topic, payload, true);
	h->entities++;
}

static void put_owned(rl_hass *h, const char *topic, char *payload)
{
	put(h, topic, payload, false);
	free(payload);
}

/* Clears (empty retained payload) what the round did not produce. */
static void sweep(rl_hass *h)
{
	size_t k = 0;
	for (size_t i = 0; i < h->n_ret; i++) {
		retained *r = &h->ret[i];
		if (r->seen) {
			r->seen = false;
			h->ret[k++] = *r;
			continue;
		}
		if (rl_mqtt_publish(h->mqtt, r->topic, "", 0, true) != 0) {
			h->ret[k++] = *r; /* not out: next round */
			continue;
		}
		free(r->topic);
	}
	h->n_ret = k;
}

static void forget_all(rl_hass *h)
{
	for (size_t i = 0; i < h->n_ret; i++)
		free(h->ret[i].topic);
	h->n_ret = 0;
}

/* ---- what to show ---- */

static bool exposed(const rl_config *cfg, const rl_devflag *f)
{
	if (f && f->ha >= 0)
		return f->ha == 1;
	switch (cfg->mqtt_devices) {
	case RL_HA_EXPOSE_WATCHED:
		return f && f->watch;
	case RL_HA_EXPOSE_ALL:
		return true;
	case RL_HA_EXPOSE_SELECTED:
		return false;
	default:
		return f && (f->trusted || f->watch);
	}
}

static const rl_rate *rate_of(const rl_daemon *d, uint16_t dev)
{
	const rl_rate *r;
	size_t n = rl_agg_rates(d->agg, &r);
	for (size_t i = 0; i < n; i++)
		if (r[i].dev == dev)
			return &r[i];
	return NULL;
}

typedef struct {
	uint64_t *rx, *tx;
	size_t n;
	uint64_t wan_rx, wan_tx;
} today_ctx;

static bool today_cb(const rl_rec *r, void *x)
{
	today_ctx *t = x;
	if (r->dev == RL_DEV_WAN) {
		t->wan_rx += r->rx;
		t->wan_tx += r->tx;
	} else if (r->dev < t->n && (r->cls == RL_CLASS_INTERNET || r->cls == RL_CLASS_LAN)) {
		t->rx[r->dev] += r->rx;
		t->tx[r->dev] += r->tx;
	}
	return true;
}

static void features(const rl_daemon *d, rl_ha_features *f)
{
	memset(f, 0, sizeof(*f));
	f->internet = rl_daemon_probe_on(d);
	f->traffic = rl_daemon_traffic_on(d);
	f->wifi = rl_daemon_wifi_on(d);
	uint64_t mask = rl_daemon_probe_targets(d);
	for (int id = 0; id < RL_LAT_IDS && f->n_targets < RL_HA_MAX_TARGETS; id++) {
		if (!(mask >> id & 1))
			continue;
		rl_ha_target *t = &f->targets[f->n_targets++];
		t->id = id;
		if (id != RL_LAT_GATEWAY)
			rl_ip_format(&d->targets.slot[id].ip, t->label);
	}
}

static void latency(const rl_hass *h, const rl_ha_features *f, rl_ha_router_state *s)
{
	for (int i = 0; i < f->n_targets; i++) {
		const probe_ring *p = &h->probes[f->targets[i].id];
		rl_ha_latency *l = &s->lat[s->n_lat++];
		*l = (rl_ha_latency){ .id = f->targets[i].id, .known = p->n > 0 };
		uint64_t sum = 0;
		int answered = 0;
		for (int k = 0; k < p->n; k++)
			if (p->answered[k]) {
				answered++;
				sum += p->rtt_us[k];
			}
		l->answered = answered > 0;
		l->rtt_us = answered ? (uint32_t)(sum / (uint64_t)answered) : 0;
		l->loss_pct = p->n ? (p->n - answered) * 100 / p->n : 0;
	}
}

static void device_name(const rl_device *dv, char *out, size_t size)
{
	snprintf(out, size, "%s", dv->name[0] ? dv->name : dv->hostname);
}

static void round_out(rl_hass *h, rl_daemon *d)
{
	rl_ha_features f;
	char topic[RL_HA_TOPIC_MAX];
	features(d, &f);
	h->entities = 0;
	h->devices = 0;

	rl_ha_router_configs(&h->conf, &f, emit_config, h);

	size_t n = rl_devtab_count(d->devs);
	today_ctx t = { calloc(n + 1, sizeof(uint64_t)), calloc(n + 1, sizeof(uint64_t)), n, 0, 0 };
	if (!t.rx || !t.tx)
		abort();
	rl_agg_open(d->agg, RL_TIER_DAY, today_cb, &t); /* the open day bucket is today */

	rl_ha_router_state rs = { .internet = f.internet ? !d->outage.down : -1 };
	const rl_rate *wan = rate_of(d, RL_DEV_WAN);
	if (wan) {
		rs.wan_rx_rate = wan->rx_rate;
		rs.wan_tx_rate = wan->tx_rate;
	}
	rs.today_rx = t.wan_rx;
	rs.today_tx = t.wan_tx;

	for (size_t i = 0; i < n; i++) {
		rl_device *dv = rl_devtab_at(d->devs, i);
		const rl_wifi_sta *st = f.wifi ? rl_wifi_find(d->wifi, &dv->mac) : NULL;
		bool online = st && !f.traffic ? st->associated : dv->online;
		rs.online += online;
		if (!exposed(&d->cfg, rl_daemon_devflag(d, &dv->mac)) || h->devices >= RL_HASS_MAX_DEVICES)
			continue;
		h->devices++;

		rl_ha_device hd = { 0 };
		rl_mac_format(&dv->mac, hd.mac);
		device_name(dv, hd.name, sizeof(hd.name));
		rl_ha_device_configs(&h->conf, &f, &hd, emit_config, h);

		const rl_rate *r = rate_of(d, dv->idx);
		rl_ha_device_state ds = { .today_rx = t.rx[i], .today_tx = t.tx[i] };
		if (r) {
			ds.rx_rate = r->rx_rate;
			ds.tx_rate = r->tx_rate;
		}
		if (st && st->associated && (st->s.has & RL_STA_SIGNAL)) {
			ds.has_signal = true;
			ds.signal = st->s.signal;
		}
		rl_ha_device_topic(&h->conf, hd.mac, "state", topic, sizeof(topic));
		put_owned(h, topic, rl_ha_device_state_json(&ds));

		rl_ip ips[MAX_IPS];
		char ip_s[MAX_IPS][RL_IP_STRLEN];
		const char *ip_p[MAX_IPS];
		size_t k = rl_neigh_ips(d->neigh, &dv->mac, ips, MAX_IPS);
		for (size_t j = 0; j < k; j++) {
			rl_ip_format(&ips[j], ip_s[j]);
			ip_p[j] = ip_s[j];
		}
		rl_ha_device_attrs a = { .mac = hd.mac, .name = dv->name, .hostname = dv->hostname,
					 .ifname = st && st->associated ? st->ifname : NULL, .ips = ip_p, .n_ips = k,
					 .last_seen = dv->last_seen, .online = online };
		rl_ha_device_topic(&h->conf, hd.mac, "attributes", topic, sizeof(topic));
		put_owned(h, topic, rl_ha_device_attrs_json(&a));

		rl_ha_device_topic(&h->conf, hd.mac, "presence", topic, sizeof(topic));
		if (dv->home != RL_HOME_UNKNOWN) {
			put(h, topic, dv->home == RL_HOME_IN ? "home" : "not_home", false);
		} else {
			/* not judged yet: the retained one from before stays until then */
			retained *old = find(h, topic, hash(topic, strlen(topic)));
			if (old)
				old->seen = true;
		}
	}
	free(t.rx);
	free(t.tx);

	latency(h, &f, &rs);
	rl_ha_topic(&h->conf, "router", topic, sizeof(topic));
	put_owned(h, topic, rl_ha_router_state_json(&rs));
	put(h, h->status_topic, "online", false);
	sweep(h);
	h->force = false;
	h->settled = true;
}

/* ---- connection ---- */

static void on_connected(void *ctx)
{
	rl_hass *h = ctx;
	h->force = true;
	h->settled = false;
	h->last_round = 0;
	uloop_timeout_set(&h->soon, 500); /* not from within the socket callback */
}

static void soon_cb(struct uloop_timeout *t)
{
	rl_hass *h = container_of(t, rl_hass, soon);
	if (h->d)
		rl_hass_tick(h, h->d);
}

static void on_lost(void *ctx)
{
	rl_hass *h = ctx;
	h->settled = false;
	for (size_t i = 0; i < h->n_ret; i++)
		h->ret[i].payload_hash = 0;
}

static void on_message(void *ctx, const rl_mqtt_packet *p)
{
	rl_hass *h = ctx;
	if (!strcmp(p->topic, h->birth_topic)) {
		if (p->payload_len == 6 && !memcmp(p->payload, "online", 6)) {
			h->force = true; /* Home Assistant (re)started: discovery and states again */
			h->last_round = 0;
			uloop_timeout_set(&h->soon, 1000);
		}
		return;
	}
	/* a discovery config of this router that no round produced: left from an earlier run */
	if (!h->settled || !p->payload_len || !rl_ha_is_config_topic(&h->conf, p->topic))
		return;
	retained *r = find(h, p->topic, hash(p->topic, strlen(p->topic)));
	if (!r) {
		syslog(LOG_INFO, "mqtt: removing the old Home Assistant entity %s", p->topic);
		rl_mqtt_publish(h->mqtt, p->topic, "", 0, true);
	}
}

static const rl_mqtt_cbs CBS = { on_connected, on_message, on_lost };

rl_hass *rl_hass_new(void)
{
	rl_hass *h = calloc(1, sizeof(*h));
	if (!h)
		abort();
	h->mqtt = rl_mqtt_new(&CBS, h);
	h->dirty = true;
	h->soon.cb = soon_cb;
	return h;
}

void rl_hass_free(rl_hass *h)
{
	if (!h)
		return;
	uloop_timeout_cancel(&h->soon);
	rl_mqtt_free(h->mqtt, "offline");
	forget_all(h);
	free(h->ret);
	free(h);
}

void rl_hass_configure(rl_hass *h)
{
	h->dirty = true;
}

/* The router's id: option node_id, else the LAN interface's MAC address (stable across restarts). */
static bool router_id(const rl_daemon *d, char *out, size_t size)
{
	if (d->cfg.mqtt_id[0]) {
		snprintf(out, size, "%s", d->cfg.mqtt_id);
		return true;
	}
	for (int i = 0; i < d->net.n_lan; i++) {
		char ifname[IF_NAMESIZE], path[64], line[32];
		if (!if_indextoname((unsigned)d->net.lan_ifindex[i], ifname))
			continue;
		snprintf(path, sizeof(path), "/sys/class/net/%s/address", ifname);
		FILE *f = fopen(path, "r");
		if (!f)
			continue;
		bool ok = fgets(line, sizeof(line), f) != NULL;
		fclose(f);
		char id[13];
		line[strcspn(line, "\r\n")] = '\0';
		if (ok && rl_ha_mac_id(line, id) && strcmp(id, "000000000000")) {
			snprintf(out, size, "%s", id);
			return true;
		}
	}
	return false;
}

static void read_model(char *out, size_t size)
{
	FILE *f = fopen("/tmp/sysinfo/model", "r");
	out[0] = '\0';
	if (!f)
		return;
	if (fgets(out, (int)size, f))
		out[strcspn(out, "\r\n")] = '\0';
	fclose(f);
}

static void apply(rl_hass *h, rl_daemon *d)
{
	const rl_config *c = &d->cfg;
	char id[24];
	h->wanted = c->mqtt && c->mqtt_host[0];
	if (!c->mqtt || !c->mqtt_host[0] || !d->net_ready || !router_id(d, id, sizeof(id))) {
		if (h->enabled)
			syslog(LOG_INFO, "mqtt: Home Assistant connection off");
		rl_mqtt_stop(h->mqtt, "offline");
		h->enabled = false;
		h->dirty = h->wanted; /* waiting for the network: try again on the next tick */
		return;
	}
	h->dirty = false;
	h->enabled = true;
	rl_ha_conf old = h->conf;
	rl_ha_conf_init(&h->conf, id, c->mqtt_base, c->mqtt_prefix);
	char host[48] = "";
	if (gethostname(host, sizeof(host) - 1) != 0)
		host[0] = '\0';
	snprintf(h->conf.router_name, sizeof(h->conf.router_name), "RouteLink %s", host[0] ? host : "OpenWrt");
	read_model(h->conf.model, sizeof(h->conf.model));
	snprintf(h->conf.version, sizeof(h->conf.version), "%s", rl_version());
	h->conf.zh = rl_config_notify_zh(c->notify_lang, d->zonename);
	if (strcmp(old.node, h->conf.node) || strcmp(old.base, h->conf.base) || strcmp(old.prefix, h->conf.prefix))
		forget_all(h); /* different topics: nothing published so far applies */
	snprintf(h->id, sizeof(h->id), "%s", id);
	rl_ha_topic(&h->conf, "status", h->status_topic, sizeof(h->status_topic));
	rl_ha_topic(&h->conf, "event", h->event_topic, sizeof(h->event_topic));
	snprintf(h->birth_topic, sizeof(h->birth_topic), "%s/status", h->conf.prefix);
	rl_ha_config_filter(&h->conf, h->filter, sizeof(h->filter));

	rl_mqtt_params p;
	memset(&p, 0, sizeof(p));
	snprintf(p.host, sizeof(p.host), "%s", c->mqtt_host);
	p.port = c->mqtt_port;
	snprintf(p.username, sizeof(p.username), "%s", c->mqtt_user);
	snprintf(p.password, sizeof(p.password), "%s", c->mqtt_pass);
	snprintf(p.client_id, sizeof(p.client_id), "routelinkd-%s", id);
	snprintf(p.will_topic, sizeof(p.will_topic), "%s", h->status_topic);
	rl_mqtt_start(h->mqtt, &p);
	h->force = true; /* names or language may have changed */
	h->last_round = 0;
}

void rl_hass_tick(rl_hass *h, rl_daemon *d)
{
	h->d = d;
	if (h->dirty)
		apply(h, d);
	if (!h->enabled || !rl_mqtt_connected(h->mqtt))
		return;
	int64_t now = rl_daemon_now();
	if (h->last_round && now >= h->last_round && now - h->last_round < RL_HASS_MIN_INTERVAL)
		return;
	bool first = !h->settled;
	h->last_round = now;
	round_out(h, d);
	if (first) {
		/* after the first round: what comes back on the config filter and is not ours is a leftover */
		const char *filters[] = { h->birth_topic, h->filter };
		rl_mqtt_subscribe(h->mqtt, filters, RL_ARRAY_SIZE(filters));
	}
}

void rl_hass_event(rl_hass *h, const rl_notify_event *ev)
{
	if (!h || !h->enabled || !rl_mqtt_connected(h->mqtt))
		return;
	char *payload = rl_ha_event_json(ev);
	rl_mqtt_publish(h->mqtt, h->event_topic, payload, strlen(payload), false);
	free(payload);
}

void rl_hass_probe(rl_hass *h, int id, bool answered, uint32_t rtt_us)
{
	if (!h || id < 0 || id >= RL_LAT_IDS)
		return;
	probe_ring *p = &h->probes[id];
	p->answered[p->pos] = answered;
	p->rtt_us[p->pos] = rtt_us;
	p->pos = (uint8_t)((p->pos + 1) % PROBE_WINDOW);
	if (p->n < PROBE_WINDOW)
		p->n++;
}

void rl_hass_get_status(const rl_hass *h, rl_hass_status *s)
{
	rl_mqtt_status m;
	memset(s, 0, sizeof(*s));
	rl_mqtt_get_status(h->mqtt, &m);
	s->enabled = h->wanted;
	s->connected = m.connected;
	s->since = m.since;
	s->last_error_ts = m.last_error_ts;
	snprintf(s->last_error, sizeof(s->last_error), "%s", m.last_error);
	snprintf(s->node_id, sizeof(s->node_id), "%s", h->id);
	s->devices = h->devices;
	s->entities = h->entities;
	s->published = m.published;
}

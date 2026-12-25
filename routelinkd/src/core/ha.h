/*
 * Home Assistant MQTT discovery (pure): the topics, the discovery configs of the router's entities and of
 * every exposed LAN device, and the state and event payloads. sys/hass decides what to show and sends it.
 *
 * Topics: <prefix>/<component>/<node>/<object>/config for discovery (node = routelink_<id>, one per router);
 * <base>/status (online / offline, the will), <base>/router (router state JSON), <base>/event (events),
 * <base>/<mac12>/state, /presence (home / not_home) and /attributes for the devices.
 */
#ifndef RL_HA_H
#define RL_HA_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "core/notify.h"

#define RL_HA_MAX_TARGETS 9 /* the next hop and at most 8 custom targets */
#define RL_HA_TOPIC_MAX 256

typedef struct {
	char node[48];        /* routelink_<id> */
	char base[112];       /* <base_topic>/<id> */
	char prefix[64];      /* discovery prefix */
	char router_name[64]; /* the router's HA device */
	char model[64];
	char version[32];
	bool zh; /* entity names in Chinese */
} rl_ha_conf;

/* Fills node and base from the router id (lowercase hex) and the configured base topic and prefix. */
void rl_ha_conf_init(rl_ha_conf *c, const char *id, const char *base_topic, const char *prefix);

typedef struct {
	int id;          /* latency target id (0 = the WAN's next hop) */
	char label[48];  /* the address, or "" for the next hop */
} rl_ha_target;

/* What the router has to show: entities only exist for what runs. */
typedef struct {
	bool internet; /* latency probes run: the connectivity sensor */
	bool traffic;  /* traffic accounting: WAN rates, today's use, online devices */
	rl_ha_target targets[RL_HA_MAX_TARGETS];
	int n_targets;
	bool wifi; /* this router is an access point: device signal */
} rl_ha_features;

typedef struct {
	char mac[18]; /* AA:BB:CC:DD:EE:FF */
	char name[64]; /* shown name ("" = the MAC) */
} rl_ha_device;

typedef void (*rl_ha_emit)(const char *topic, const char *payload, void *ctx);

/* Discovery configs (retained) of the router's entities, one emit each. */
void rl_ha_router_configs(const rl_ha_conf *c, const rl_ha_features *f, rl_ha_emit emit, void *ctx);
/* Discovery configs of one LAN device. */
void rl_ha_device_configs(const rl_ha_conf *c, const rl_ha_features *f, const rl_ha_device *d, rl_ha_emit emit,
			  void *ctx);

typedef struct {
	int id;
	bool known;      /* probed in the last minute */
	uint32_t rtt_us; /* average over the answered probes; 0 when none answered */
	bool answered;   /* any answered */
	int loss_pct;
} rl_ha_latency;

typedef struct {
	int internet; /* -1 unknown (probes off or not judged yet), 0 down, 1 up */
	uint64_t wan_rx_rate, wan_tx_rate; /* bytes per second */
	uint64_t today_rx, today_tx;       /* WAN bytes today */
	uint32_t online;
	rl_ha_latency lat[RL_HA_MAX_TARGETS];
	int n_lat;
} rl_ha_router_state;

typedef struct {
	uint64_t rx_rate, tx_rate; /* bytes per second */
	uint64_t today_rx, today_tx;
	bool has_signal;
	int signal; /* dBm */
} rl_ha_device_state;

typedef struct {
	const char *mac, *name, *hostname, *ifname;
	const char *const *ips; /* IPv4 first */
	size_t n_ips;
	int64_t last_seen;
	bool online; /* active within the last three minutes (home waits longer) */
} rl_ha_device_attrs;

/* Payloads; malloc'd, free with free(). */
char *rl_ha_router_state_json(const rl_ha_router_state *s);
char *rl_ha_device_state_json(const rl_ha_device_state *s);
char *rl_ha_device_attrs_json(const rl_ha_device_attrs *a);
/* An event entity payload: event_type plus the notice's details. */
char *rl_ha_event_json(const rl_notify_event *ev);

/* 12 lowercase hex digits of a MAC (AA:BB:.. or aa-bb-..); false when it is not one. */
bool rl_ha_mac_id(const char *mac, char out[13]);
/* <base>/<mac12>/<leaf> */
void rl_ha_device_topic(const rl_ha_conf *c, const char *mac, const char *leaf, char *out, size_t size);
/* <base>/<leaf> */
void rl_ha_topic(const rl_ha_conf *c, const char *leaf, char *out, size_t size);
/* <prefix>/+/<node>/+/config: every discovery config of this router (to find leftovers). */
void rl_ha_config_filter(const rl_ha_conf *c, char *out, size_t size);
/* A discovery topic of this router. */
bool rl_ha_is_config_topic(const rl_ha_conf *c, const char *topic);
/* A base topic or discovery prefix: no wildcards, no leading or trailing '/', not empty. */
bool rl_ha_topic_ok(const char *s);

#endif

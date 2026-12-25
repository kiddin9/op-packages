/*
 * Home Assistant over MQTT (docs/superpowers/specs/2026-12-25-home-assistant-integration-design.md): the
 * router and the exposed LAN devices become entities through MQTT discovery, their states are published
 * after the samples (at most every RL_HASS_MIN_INTERVAL s), push notices become events.
 *
 * Every retained message (discovery configs, states, presence) is kept as "what the broker should have":
 * each round publishes what changed and clears what is no longer wanted (a device that stopped being
 * exposed). Discovery configs of this router left from earlier runs are found through a subscription and
 * cleared too.
 */
#ifndef RL_SYS_HASS_H
#define RL_SYS_HASS_H

#include <stdbool.h>
#include <stdint.h>

#include "core/notify.h"

#define RL_HASS_MIN_INTERVAL 10 /* seconds between two state rounds (the app's live lease samples every 2 s) */
#define RL_HASS_MAX_DEVICES 128

struct rl_daemon;
typedef struct rl_hass rl_hass;

rl_hass *rl_hass_new(void);
/* Says goodbye to the broker (status offline). */
void rl_hass_free(rl_hass *h);
/* The configuration was (re)read: applied on the next tick. */
void rl_hass_configure(rl_hass *h);
/* After every sample: connects once the network is known, publishes a round when due. */
void rl_hass_tick(rl_hass *h, struct rl_daemon *d);
void rl_hass_event(rl_hass *h, const rl_notify_event *ev);
/* A probe of latency target id (the last minute's probes make the latency and loss sensors). */
void rl_hass_probe(rl_hass *h, int id, bool answered, uint32_t rtt_us);

typedef struct {
	bool enabled;
	bool connected;
	int64_t since;
	int64_t last_error_ts;
	char last_error[160];
	char node_id[24];
	uint32_t devices;  /* exposed LAN devices */
	uint32_t entities; /* discovery configs */
	uint64_t published;
} rl_hass_status;

void rl_hass_get_status(const rl_hass *h, rl_hass_status *s);

#endif

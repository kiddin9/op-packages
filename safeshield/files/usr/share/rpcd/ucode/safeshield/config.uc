'use strict';

let core = require('core');
let fs = require('fs');
let runtime = require('runtime');

let uci = core.uci;
let PKG_NAME = core.PKG_NAME;
let CONFIG_SCHEMA_NAME = core.CONFIG_SCHEMA_NAME;
let CONFIG_SCHEMA_VERSION = core.CONFIG_SCHEMA_VERSION;
let CONFIG_SPEC = core.CONFIG_SPEC;
let reload_uci = core.reload_uci;
let cfg = core.cfg;
let to_bool = core.to_bool;
let to_int = core.to_int;
let api_error = core.api_error;
let uci_commit_option = core.uci_commit_option;
let bool_uci = core.bool_uci;
let run_service_action = runtime.run_service_action;
let start_refresh_async = runtime.start_refresh_async;

function config_public_value(name, spec) {
    let raw = cfg(name, null);

    if (spec.kind == 'bool') {
        return to_bool(raw, spec.def);
    }

    return to_int(raw, spec.def);
}

function build_config() {
    reload_uci();

    let values = {};

    for (let name, spec in CONFIG_SPEC) {
        values[name] = config_public_value(name, spec);
    }

    values.statistics_enabled = cfg('statistics_consent_version', '0') == '2' && cfg('statistics_enabled', '0') == '1';
    values.enabled = to_bool(cfg('enabled', '0'), false);

    return {
        schema: {
            name: CONFIG_SCHEMA_NAME,
            version: CONFIG_SCHEMA_VERSION
        },
        values: values,
        device: {
            vendor: cfg('device_vendor', ''),
            model: cfg('device_model', ''),
            arch: cfg('device_arch', ''),
            memory_mb: to_int(cfg('device_memory_mb', ''), 0)
        }
    };
}

function validate_config_value(name, value) {
    let spec = CONFIG_SPEC[name];

    if (!spec) {
        if (name == 'enabled') {
            return api_error('dedicated_method_required', 'Use set_enabled to change enabled state', name);
        }


        return api_error('unknown_option', 'Unsupported SafeShield configuration option', name);
    }

    if (spec.kind == 'bool') {
        if (type(value) != 'bool') {
            return api_error('invalid_type', 'Expected a boolean value', name);
        }

        return {
            ok: true,
            uci: bool_uci(value),
            value: value
        };
    }

    if (spec.kind == 'int') {
        if (type(value) != 'int') {
            return api_error('invalid_type', 'Expected an integer value', name);
        }

        if (value < spec.min || value > spec.max) {
            return api_error(
                'out_of_range',
                sprintf('Value must be between %d and %d', spec.min, spec.max),
                name
            );
        }

        return {
            ok: true,
            uci: sprintf('%d', value),
            value: value
        };
    }

    return api_error('invalid_spec', 'Invalid internal configuration specification', name);
}

function config_update_call(request) {
    reload_uci();

    let values = request.args.values || {};
    let changes = {};
    let changed_names = [];

    if (type(values) != 'object') {
        return api_error('invalid_type', 'values must be an object', 'values');
    }

    if (values.statistics_enabled != null || values.cloud_statistics_enabled != null || values.cloud_names_enabled != null || values.cloud_clients != null) {
        if (request.args.consent_version != 2 || type(values.statistics_enabled) != 'bool' ||
            type(values.cloud_statistics_enabled) != 'bool' || type(values.cloud_names_enabled) != 'bool' ||
            type(values.cloud_clients) != 'array' || length(values.cloud_clients) > 128 || length(keys(values)) != 4 ||
            (values.cloud_statistics_enabled && !values.statistics_enabled) ||
            (!values.cloud_statistics_enabled && (values.cloud_names_enabled || length(values.cloud_clients)))) {
            return api_error('statistics_consent_required', 'Explicit current statistics privacy choices are required');
        }
        let now = time();
        if (values.statistics_enabled && now < 1700000000)
            return api_error('statistics_clock_invalid', 'Synchronize the router clock before enabling statistics');
        let local_was_enabled = cfg('statistics_consent_version', '0') == '2' && cfg('statistics_enabled', '0') == '1';
        let previous_cloud_at = to_int(cfg('cloud_statistics_consent_at', '0'), 0);
        let cloud_was_enabled = local_was_enabled && cfg('cloud_statistics_enabled', '0') == '1' && previous_cloud_at >= 1700000000;
        let binding = {};
        try { binding = json(fs.readfile(core.PRIVACY_SYNC_DIR + '/binding.json') || '{}'); } catch (e) {}
        if (type(binding) != 'object') binding = {};
        let binding_id = binding.binding_id;
        if (values.cloud_statistics_enabled && (type(binding_id) != 'string' || !match(binding_id, /^[0-9a-f-]{36}$/)))
            return api_error('statistics_cloud_not_ready', 'Connect the router to SmartSafeHub before enabling cloud statistics');
        // A withdrawal uses the binding of the grant, even while offline.
        if (!values.cloud_statistics_enabled) binding_id = cfg('statistics_consent_binding', '');
        let stored_epoch = to_int(cfg('statistics_consent_epoch', '0'), 0);
        let acknowledged = int(fs.readfile(core.PRIVACY_SYNC_DIR + '/ack') || '0');
        let accepted = int(fs.readfile(core.PRIVACY_SYNC_DIR + '/accepted') || '0');
        let binding_changed = values.cloud_statistics_enabled && binding_id != cfg('statistics_consent_binding', '');
        let reconsent = values.cloud_statistics_enabled && (binding_changed ||
            (type(binding.minimum_epoch) == 'int' && binding.minimum_epoch > stored_epoch) ||
            (acknowledged == stored_epoch && accepted != stored_epoch));
        // Only explicitly approved LAN devices are eligible. Keep random UUIDs
        // in router-local UCI; never use a MAC hash or a hostname as identity.
        let previous = {};
        try { previous = json(cfg('cloud_client_grants', '{}')); } catch (e) {}
        if (type(previous) != 'object' || !cloud_was_enabled || reconsent) previous = {};
        let grants = {};
        for (let mac in values.cloud_clients) {
            if (type(mac) != 'string' || !match(mac, /^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/) || grants[mac])
                return api_error('statistics_client_invalid', 'Invalid or duplicate client selection');
            let id = previous[mac];
            if (type(id) != 'string' || !match(id, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/)) {
                id = replace(fs.readfile('/proc/sys/kernel/random/uuid') || '', /[\r\n]+$/g, '');
                if (!match(id, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/))
                    return api_error('statistics_identity_unavailable', 'Could not create a private client identifier');
            }
            grants[mac] = id;
        }
        let scope_changed = cfg('cloud_names_enabled', '0') != bool_uci(values.cloud_names_enabled) ||
            length(keys(previous)) != length(keys(grants));
        for (let mac, id in grants) if (previous[mac] != id) scope_changed = true;
        if (cfg('statistics_consent_version', '0') == '2' && !scope_changed && !reconsent &&
            local_was_enabled == values.statistics_enabled && cloud_was_enabled == values.cloud_statistics_enabled &&
            cfg('cloud_statistics_enabled', '0') == bool_uci(values.cloud_statistics_enabled)) {
            let reconciled = run_service_action('reconcile_statistics', 60000);
            return { ok: reconciled.ok, committed: false, changed: [], restarted: false,
                reconciled: reconciled.ok, service_rc: reconciled.rc,
                error: reconciled.ok ? null : { code: 'statistics_reconcile_failed', message: 'Runtime reconciliation failed' },
                config: build_config() };
        }
        // Epoch is also the pending-upload invalidation token. Never reuse it
        // after a scope change, even for multiple saves in the same second.
        let epoch = now;
        let last_epoch = to_int(cfg('statistics_consent_epoch', cfg('statistics_consent_at', '0')), 0);
        if (type(binding.minimum_epoch) == 'int' && binding.minimum_epoch > last_epoch) last_epoch = binding.minimum_epoch;
        if (epoch <= last_epoch) epoch = last_epoch + 1;
        let changed = [];
        if (scope_changed) push(changed, 'cloud_client_scope');
        if (local_was_enabled != values.statistics_enabled) push(changed, 'statistics_enabled');
        if (cloud_was_enabled != values.cloud_statistics_enabled) push(changed, 'cloud_statistics_enabled');
        // Purge legacy/pre-consent snapshots before the first opt-in. If cleanup
        // fails, do not commit a grant. A withdrawal always commits first.
        if (values.statistics_enabled && !local_was_enabled) {
            let cleared = run_service_action('reconcile_statistics', 60000);
            if (!cleared.ok) return api_error('statistics_reconcile_failed', 'Could not clear pre-consent statistics');
        }
        // The durable queue and the preference change are committed together.
        // Only cloud-related choices leave the router; local-only choices stay local.
        let events = [];
        try { events = json(cfg('statistics_consent_events', '[]')); } catch (e) {}
        if (type(events) != 'array') events = [];
        let pending = [];
        for (let event in events) {
            if (type(event) == 'object' && event.consent_epoch > acknowledged) push(pending, event);
        }
        events = pending;
        if (values.cloud_statistics_enabled || (binding_id && (cloud_was_enabled || cfg('cloud_statistics_enabled', '0') == '1'))) {
            let ids = [];
            for (let mac, id in grants) push(ids, id);
            push(events, { binding_id: binding_id, consent_epoch: epoch, consent_version: 2, occurred_at: now,
                local_enabled: values.statistics_enabled, cloud_enabled: values.cloud_statistics_enabled,
                names_enabled: values.cloud_names_enabled, client_ids: ids });
        }
        let preferences = {
            statistics_enabled: bool_uci(values.statistics_enabled),
            cloud_statistics_enabled: bool_uci(values.cloud_statistics_enabled),
            statistics_consent_version: '2',
            statistics_consent_at: sprintf('%d', now),
            statistics_consent_epoch: sprintf('%d', epoch),
            statistics_consent_binding: values.cloud_statistics_enabled ? binding_id : '',
            statistics_consent_events: sprintf('%J', events),
            cloud_names_enabled: bool_uci(values.cloud_names_enabled),
            cloud_client_grants: sprintf('%J', grants),
            local_statistics_consent_at: values.statistics_enabled ?
                (local_was_enabled ? cfg('local_statistics_consent_at', sprintf('%d', now)) : sprintf('%d', now)) : '0',
            cloud_statistics_consent_at: values.cloud_statistics_enabled ? sprintf('%d', now) : '0'
        };
        for (let name, value in preferences) {
            if (!uci.set(PKG_NAME, 'config', name, value)) {
                uci.revert(PKG_NAME);
                return api_error('uci_set_failed', 'Could not save statistics privacy settings', name);
            }
        }
        if (!uci.commit(PKG_NAME)) {
            uci.revert(PKG_NAME);
            return api_error('uci_commit_failed', 'Could not save statistics privacy settings');
        }
        reload_uci();
        let reconciled = run_service_action('reconcile_statistics', 60000);
        return {
            ok: reconciled.ok, committed: true, changed: changed,
            restarted: false, reconciled: reconciled.ok, service_rc: reconciled.rc,
            error: reconciled.ok ? null : { code: 'statistics_reconcile_failed', message: 'Privacy settings saved but runtime reconciliation failed' },
            config: build_config()
        };
    }

    for (let name, value in values) {
        let checked = validate_config_value(name, value);

        if (!checked.ok) {
            return checked;
        }

        let current = cfg(name, null);
        if (sprintf('%s', current) != checked.uci) {
            changes[name] = checked.uci;
            push(changed_names, name);
        }
    }

    if (length(changed_names) == 0) {
        return {
            ok: true,
            changed: [],
            restarted: false,
            config: build_config()
        };
    }

    for (let name, value in changes) {
        if (!uci.set(PKG_NAME, 'config', name, value)) {
            uci.revert(PKG_NAME);
            return api_error('uci_set_failed', 'Failed to update SafeShield configuration', name);
        }
    }

    if (!uci.commit(PKG_NAME)) {
        uci.revert(PKG_NAME);
        return api_error('uci_commit_failed', 'Failed to commit SafeShield configuration');
    }

    reload_uci();

    let restarted = run_service_action('restart', 60000);
    if (!restarted.ok) {
        return {
            ok: false,
            committed: true,
            changed: changed_names,
            restarted: false,
            service_rc: restarted.rc,
            error: {
                code: 'service_restart_failed',
                message: 'Configuration was committed but SafeShield failed to restart'
            },
            config: build_config()
        };
    }

    let refresh = start_refresh_async();

    return {
        ok: true,
        changed: changed_names,
        restarted: true,
        refresh: {
            requested: true,
            accepted: refresh.accepted,
            reason: refresh.reason || ''
        },
        config: build_config()
    };
}

function set_enabled_call(request) {
    reload_uci();

    if (request.args.enabled == null) {
        return api_error('missing_argument', 'enabled is required', 'enabled');
    }

    if (type(request.args.enabled) != 'bool') {
        return api_error('invalid_type', 'enabled must be a boolean', 'enabled');
    }

    let enabled = request.args.enabled;
    let current = to_bool(cfg('enabled', '0'), false);
    let changed = enabled != current;

    if (changed && !uci_commit_option('enabled', bool_uci(enabled))) {
        return api_error('uci_commit_failed', 'Failed to update enabled state');
    }

    let restarted = run_service_action('restart', 60000);
    if (!restarted.ok) {
        return {
            ok: false,
            committed: changed,
            changed: changed,
            accepted: false,
            target_enabled: enabled,
            reconciled: false,
            service_rc: restarted.rc,
            error: {
                code: 'service_restart_failed',
                message: 'Enabled state is configured but SafeShield failed to request runtime lifecycle reconciliation'
            }
        };
    }

    return {
        ok: true,
        changed: changed,
        accepted: true,
        target_enabled: enabled,
        reconciled: false
    };
}

return {
    build: build_config,
    update: config_update_call,
    set_enabled: set_enabled_call
};

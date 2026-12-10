'use strict';

// Core paths, observations and service commands; no configuration writes.
import { readfile, writefile, popen, stat } from 'fs';
import { cursor } from 'uci';
import { connect } from 'ubus';
import { strip_dae_comments, parse_api_config, validate_api_for_core } from 'daeuniverse_api';

const LOG_FILE = "/var/log/daeuniverse/daeuniverse.log";

export const CORE_BINS = {
	honk: "/usr/bin/honk-core",
	dae: "/usr/bin/dae"
};

export const CORE_DEFAULTS = {
	honk: {
		config_file: "/etc/daeuniverse/honk/config.dae",
		api_file: "/etc/daeuniverse/honk/config.d/api.dae"
	},
	dae: {
		config_file: "/etc/daeuniverse/dae/config.dae",
		api_file: "/etc/daeuniverse/dae/api.dae"
	}
};

function is_executable(path) {
	if (!path) return false;
	let s = stat(path);
	if (!s || s.type != "file") return false;
	let safe = replace(path, "'", "'\\''");
	return system("test -x '" + safe + "'") == 0;
};

function get_installed_cores() {
	return {
		honk: is_executable(CORE_BINS.honk),
		dae: is_executable(CORE_BINS.dae)
	};
};

export function get_uci_core() {
	let u = cursor();
	let core = null;
	if (u) {
		u.load("daeuniverse");
		core = u.get("daeuniverse", "config", "core");
		if (!core) {
			u.foreach("daeuniverse", "daeuniverse", function(s) {
				if (s.core) {
					core = s.core;
					return false;
				}
			});
		}
	}
	return (core == "dae" || core == "honk") ? core : "honk";
};

export function get_core_config_file(core) {
	core = (core == "dae") ? "dae" : "honk";
	let u = cursor();
	let p = null;
	if (u) {
		u.load("daeuniverse");
		p = u.get("daeuniverse", "config", (core == "dae") ? "dae_config_file" : "honk_config_file");
	}
	return p || CORE_DEFAULTS[core].config_file;
};

export function get_core_api_file(core) {
	return (core == "dae") ? CORE_DEFAULTS.dae.api_file : CORE_DEFAULTS.honk.api_file;
};

function match_core_pid(pid, core_name, bin_name) {
	if (!pid) return false;
	let comm = readfile("/proc/" + pid + "/comm");
	if (!comm || trim(comm) != bin_name)
		return false;

	let raw_cmd = readfile("/proc/" + pid + "/cmdline");
	if (!raw_cmd) return false;

	// /proc/<pid>/cmdline is NUL-delimited; split() avoids C-string truncation.
	let argv = split(raw_cmd, "\x00");
	if (core_name == "dae")
		return length(argv) > 1 && argv[1] == "run";

	// Ignore one-shot subcommands (reload, mode, proxy, delay, config, admin).
	return length(argv) == 1 || (length(argv) > 1 && substr(argv[1], 0, 1) == "-");
};

function find_pid_by_bin(core_name, bin_name) {
	let p = popen("pidof " + bin_name + " 2>/dev/null");
	let pids = p ? p.read("all") : "";
	if (p) p.close();
	if (!pids) return null;
	for (let _, token in split(trim(pids), /[ \t\r\n]+/)) {
		if (match(token, /^[0-9]+$/) && match_core_pid(token, core_name, bin_name))
			return token;
	}
	return null;
};

export function get_running_core() {
	let bus = connect();
	if (bus) {
		let svc = bus.call("service", "list", { name: "daeuniverse" });
		bus.disconnect();
		let instances = svc && svc.daeuniverse && svc.daeuniverse.instances;
		if (instances) {
			for (let _, inst in instances) {
				if (inst && inst.running && inst.pid) {
					let bin = (inst.command && inst.command[0]) ? inst.command[0] : "";
					let core = (bin == CORE_BINS.dae || match(bin, /\/dae$/)) ? "dae" : "honk";
					return { pid: "" + inst.pid, core: core };
				}
			}
		}
		if (svc != null) return { pid: null, core: null };
	}

	let honk_pid = find_pid_by_bin("honk", "honk-core");
	if (honk_pid)
		return { pid: honk_pid, core: "honk" };

	let dae_pid = find_pid_by_bin("dae", "dae");
	if (dae_pid)
		return { pid: dae_pid, core: "dae" };

	return { pid: null, core: null };
};

function get_core_version(core) {
	let bin = CORE_BINS[core];
	if (!bin || !is_executable(bin)) return "";
	let p = popen(bin + " --version 2>/dev/null");
	let out = p ? p.read("all") : "";
	if (p) p.close();
	let first = trim(split(trim(out || ""), /[\r\n]+/)[0] || "");
	if (!first) return "";
	let parts = split(first, /[ \t]+/);
	let ver = parts[length(parts) - 1];
	let m = match(ver, /^[0-9]{4}\.[0-9]{2}\.[0-9]{2}~(.+)$/);
	return m ? m[1] : ver;
};

export function check_dae_managed_layout(config_file) {
	let raw = readfile(config_file);
	if (raw == null) return { code: "layout_unmanaged", detail: config_file };
	let flat = trim(replace(strip_dae_comments(raw), /[ \t\r\n]+/g, " "));
	if (!match(flat, /^include *\{ *(config\.d\/\*\.dae +api\.dae|api\.dae +config\.d\/\*\.dae) *\}$/))
		return { code: "layout_unmanaged", detail: config_file };
	return null;
};

export function run_dae_validate(config_file) {
	if (!is_executable(CORE_BINS.dae))
		return { ok: false, code: "dae_not_installed", message: "/usr/bin/dae is not installed" };
	let safe_cfg = replace(config_file, "'", "'\\''");
	let cmd = sprintf("DAE_LOCATION_ASSET='/usr/share/v2ray' '%s' validate -c '%s' 2>&1", CORE_BINS.dae, safe_cfg);
	let p = popen(cmd);
	let out = p ? p.read("all") : "";
	let rc = p ? p.close() : -1;
	if (rc != 0) {
		return { ok: false, code: "dae_validate_failed", message: trim(out || "dae config validation failed") };
	}
	return { ok: true };
};

export function get_api_config(core) {
	if (core != "dae" && core != "honk")
		core = get_uci_core();
	let api_file = get_core_api_file(core);
	let raw = readfile(api_file) || "";
	return {
		file: api_file,
		raw: raw,
		parsed: parse_api_config(raw)
	};
};

export function prepare_core_switch(target_core) {
	if (target_core != "honk" && target_core != "dae")
		return { success: false, code: "invalid_core", detail: target_core, message: "Invalid core: " + target_core };

	let installed = get_installed_cores();
	if (!installed[target_core])
		return { success: false, code: "core_not_installed", detail: CORE_BINS[target_core], message: "Selected core is not installed: " + CORE_BINS[target_core] };

	let api_cfg = get_api_config(target_core);
	let config_file = get_core_config_file(target_core);

	if (api_cfg.parsed.format) {
		let check = validate_api_for_core(target_core, api_cfg.parsed);
		if (!check.ok)
			return { success: false, code: check.code, message: check.message };
	}

	let warning = null;
	if (target_core == "dae") {
		let v = run_dae_validate(config_file);
		if (!v.ok)
			return { success: false, code: "dae_validate_failed", detail: v.message, message: "dae configuration validation failed:\n" + v.message };
		warning = check_dae_managed_layout(config_file);
	}

	return {
		success: true,
		core: target_core,
		warning: warning
	};
};

function service_status() {
	let proc = get_running_core();
	return { running: !!proc.pid, active_core: proc.core || get_uci_core(), pid: proc.pid };
};

export function run_service(action) {
	let previous = get_running_core();
	let p = popen("/etc/init.d/daeuniverse " + action + " 2>&1");
	let output = p ? p.read("all") : "";
	let rc = p ? p.close() : -1;
	if (rc != 0)
		return { success: false, queued: false, code: action + "_failed", message: trim(output || "Service command failed") };
	let status = service_status();
	if (action == "restart") {
		let u = cursor();
		u.load("daeuniverse");
		let enabled = u.get("daeuniverse", "config", "enabled") == "1";
		if (enabled) {
			for (let i = 0; i < 20 && (!status.running || status.pid == previous.pid); i++) {
				sleep(250);
				status = service_status();
			}
			if (!status.running || status.pid == previous.pid)
				return { success: false, queued: false, code: "restart_failed", message: "New service instance did not start", status: status };
		}
	}
	return { success: true, queued: false, status: status };
};

export function get_status() {
	let proc = get_running_core();
	let running = !!proc.pid;
	let configured_core = get_uci_core();
	let installed = get_installed_cores();
	let memory = null;
	if (running) {
		let status_str = readfile("/proc/" + proc.pid + "/status");
		if (status_str) {
			let rss_m = match(status_str, /VmRSS:[ \t]+([0-9]+)[ \t]+kB/);
			if (rss_m) {
				memory = sprintf("%.1f MB", +rss_m[1] / 1024);
			}
		}
	}
	return {
		running: running,
		memory: memory,
		active_core: proc.core || configured_core,
		configured_core: configured_core,
		installed_cores: installed
	};
};

export function get_cores() {
	let proc = get_running_core();
	let installed = get_installed_cores();
	let configured = get_uci_core();
	return {
		configured_core: configured,
		active_core: proc.core || configured,
		running: !!proc.pid,
		installed_cores: installed,
		versions: {
			honk: installed.honk ? get_core_version("honk") : "",
			dae: installed.dae ? get_core_version("dae") : ""
		}
	};
};

export function validate_config(c) {
	if (!c) c = get_uci_core();
	let api_cfg = get_api_config(c);
	let check = validate_api_for_core(c, api_cfg.parsed);
	if (!check.ok)
		return { valid: false, code: check.code, message: check.message };

	if (c == "dae") {
		let config_file = get_core_config_file("dae");
		let layout_warn = check_dae_managed_layout(config_file);
		let v = run_dae_validate(config_file);
		if (!v.ok)
			return { valid: false, code: "dae_validate_failed", detail: v.message, message: v.message, warning: layout_warn };
		return { valid: true, warning: layout_warn };
	}
	return { valid: true };
};

export function get_log() {
	let p = popen("if [ -e " + LOG_FILE + " ]; then tail -n 1000 " + LOG_FILE + "; fi");
	if (p) {
		let content = p.read("all");
		if (p.close() == 0) return { log: content || "" };
	}
	return { success: false, message: "Unable to read service log" };
};

export function clear_log() {
	if (system("mkdir -p /var/log/daeuniverse") != 0 || writefile(LOG_FILE, "") != 0)
		return { success: false, code: "log_clear_failed", message: "Unable to clear log file" };
	return { success: true };
};

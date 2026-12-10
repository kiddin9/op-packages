'use strict';

// Managed configuration sets and dashboard lifecycle policy.
import { readfile, writefile, popen, stat, mkdir, chmod } from 'fs';
import { cursor } from 'uci';
import { commit_files, shell_quote } from 'daeuniverse_files';
import {
	DEFAULT_HOST,
	DEFAULT_PORT,
	DEFAULT_SECRET,
	parse_api_config,
	validate_api_for_core,
	render_api_file
} from 'daeuniverse_api';
import {
	CORE_DEFAULTS,
	get_uci_core,
	get_core_config_file,
	get_core_api_file,
	get_running_core,
	check_dae_managed_layout,
	run_dae_validate,
	get_api_config,
	run_service
} from 'daeuniverse_runtime';

const DL_SCRIPT = "/usr/share/daeuniverse/download_dashboard.sh";
const DL_LOG_FILE = "/var/run/daeuniverse-dashboard/download.log";
const DL_STATUS_FILE = "/var/run/daeuniverse-dashboard/download.status";

const DASHBOARD_DIRS = {
	zashboard: "/etc/daeuniverse/zashboard",
	doona: "/etc/daeuniverse/doona",
	doona_lite: "/etc/daeuniverse/doona-lite"
};

function get_uci_dashboard_type(u) {
	if (!u) return null;
	u.load("daeuniverse");
	let requested_type = u.get("daeuniverse", "config", "dashboard");
	if (!requested_type) {
		u.foreach("daeuniverse", "daeuniverse", function(s) {
			if (s.dashboard) {
				requested_type = s.dashboard;
				return false;
			}
		});
	}
	return requested_type;
};

function normalize_dashboard_type(type) {
	if (type == "doona-lite")
		return "doona_lite";
	return type;
};

function get_dashboard_dir(type) {
	type = normalize_dashboard_type(type);
	return DASHBOARD_DIRS[type] || DASHBOARD_DIRS.doona;
};

function is_other_default_ui(ui_path, current_type) {
	current_type = normalize_dashboard_type(current_type);
	for (let t, dir in DASHBOARD_DIRS) {
		if (t != current_type && dir == ui_path)
			return true;
	}
	return false;
};

function is_valid_dashboard_type(type) {
	if (type == "none")
		return true;

	type = normalize_dashboard_type(type);
	for (let known in keys(DASHBOARD_DIRS))
		if (known == type)
			return true;

	return false;
};

function is_safe_ui_dir(path) {
	return !!path && match(path, /^\/etc\/daeuniverse\/[A-Za-z0-9_-][A-Za-z0-9._-]*$/) &&
		path != "/etc/daeuniverse/honk" && path != "/etc/daeuniverse/dae";
};

let revision_cache = {};

export function get_dashboard_info(requested_type) {
	let u = cursor();
	if (!is_valid_dashboard_type(requested_type) && u) {
		requested_type = get_uci_dashboard_type(u);
	}
	if (!is_valid_dashboard_type(requested_type)) requested_type = "none";

	let configured_core = get_uci_core();
	let api_cfg = get_api_config(configured_core);
	let parsed = api_cfg.parsed;
	let proc = get_running_core();

	let res = {
		dashboard_type: requested_type,
		configured: false,
		has_ui: false,
		running: !!proc.pid,
		active_core: proc.core || configured_core,
		configured_core: configured_core,
		config_file: api_cfg.file,
		external_controller: "",
		host: "",
		port: "",
		secret: "",
		external_ui: "",
		ui_revision: ""
	};

	if (requested_type == "none") {
		return res;
	}

	let target_default_ui = get_dashboard_dir(requested_type);

	if (parsed && parsed.enabled && parsed.listen) {
		res.external_controller = parsed.listen;
		res.host = parsed.host;
		res.port = parsed.port || DEFAULT_PORT;
		res.secret = parsed.secret;

		res.external_ui = (parsed.ui && !is_other_default_ui(parsed.ui, requested_type)) ? parsed.ui : target_default_ui;

		let s = stat(res.external_ui + "/index.html");
		res.has_ui = (s && s.type == "file") ? true : false;
		if (res.has_ui) {
			// stat timestamps have one-second resolution. Cache only settled entries.
			let signature = sprintf("%J", [res.external_ui, s.dev, s.inode, s.size, s.mtime, s.ctime]);
			if (revision_cache.signature != signature) {
				let digest = popen("sha256sum " + shell_quote(res.external_ui + "/index.html"));
				let output = digest ? digest.read("all") : "";
				let rc = digest ? digest.close() : -1;
				let m = match(output || "", /^([0-9a-f]{64}) /);
				if (rc == 0 && m) {
					res.ui_revision = m[1];
					if (s.ctime < time()) revision_cache = { signature: signature, digest: m[1] };
				}
			}
			if (revision_cache.signature == signature) res.ui_revision = revision_cache.digest;
		}

		res.configured = !res.has_ui || (!!parsed.ui && !is_other_default_ui(parsed.ui, requested_type));
	}

	return res;
};

export function download_dashboard(requested_type, url) {
	if (requested_type == null) {
		requested_type = get_uci_dashboard_type(cursor());
		if (!requested_type || requested_type == "none") requested_type = "doona";
	}
	if (!is_valid_dashboard_type(requested_type) || requested_type == "none")
		return { success: false, code: "invalid_dashboard_type", message: "Invalid dashboard type" };
	requested_type = normalize_dashboard_type(requested_type);

	url = url || "";
	if (!match(url, /^https:\/\//) || match(url, /[ \t\r\n"`]/)) {
		return { success: false, code: "invalid_url", message: "Invalid URL" };
	}

	let configured_core = get_uci_core();
	let api_cfg = get_api_config(configured_core);
	let parsed = api_cfg.parsed;
	let target_dir = get_dashboard_dir(requested_type);
	if (parsed && parsed.ui && !is_other_default_ui(parsed.ui, requested_type)) {
		target_dir = parsed.ui;
	}

	if (!is_safe_ui_dir(target_dir))
		return { success: false, code: "unsafe_target", message: "Refusing to deploy to an unsafe target directory" };

	if (!stat(DL_SCRIPT)) {
		return { success: false, code: "script_missing", detail: DL_SCRIPT, message: "Script not found: " + DL_SCRIPT };
	}
	if (system(["/bin/sh", DL_SCRIPT, "--prepare"]) != 0)
		return { success: false, code: "download_failed", message: "Unable to prepare download directory" };

	let task = trim(readfile("/proc/sys/kernel/random/uuid") || "");
	if (!match(task, /^[0-9a-f-]{36}$/))
		return { success: false, code: "download_failed", message: "Unable to create download task" };
	let status_file = DL_STATUS_FILE + "." + task;
	let status = "QUEUED " + task + "\n";
	if (writefile(status_file, status) != length(status))
		return { success: false, code: "download_failed", message: "Unable to initialize download task" };
	let cmd = sprintf("/bin/sh %s %s %s %s %s >/dev/null 2>&1 &",
		shell_quote(DL_SCRIPT), shell_quote(target_dir), shell_quote(url),
		shell_quote(requested_type), shell_quote(task));
	if (system(cmd) != 0) {
		writefile(status_file, "FAILED " + task + "\n");
		return { success: false, code: "download_failed", message: "failed to dispatch the download task" };
	}
	return { success: true, target_dir: target_dir, url: url, queued: true, task_id: task };
};

function api_dashboard_file(core, target_type, target_ui, has_target_ui) {
	let path = get_core_api_file(core);
	let raw = readfile(path);
	if (raw == null) die("Unable to read API configuration: " + path);
	let cfg = parse_api_config(raw);
	cfg.enabled = target_type != "none";
	if (cfg.enabled) {
		cfg.config_write = true;
		if (!cfg.listen) cfg.listen = DEFAULT_HOST + ":" + DEFAULT_PORT;
		if (!cfg.secret && !cfg.password_auth)
			cfg.secret = DEFAULT_SECRET;
		if (has_target_ui) cfg.ui = target_ui;
		else cfg.ui = "";
	}
	let check = validate_api_for_core(core, cfg);
	if (!check.ok) die(check.message);
	return { path: path, content: render_api_file(core, cfg, raw), expected: raw };
};

function validate_candidate(core, files, stage) {
	let api = readfile(get_core_api_file(core));
	for (let _, file in files)
		if (file.path == get_core_api_file(core)) api = file.content;
	let check = validate_api_for_core(core, parse_api_config(api || ""));
	if (!check.ok) die(check.message);
	if (core == "honk") {
		for (let _, file in files)
			if (file.path == CORE_DEFAULTS.honk.config_file && get_core_config_file(core) != file.path)
				die("The selected Honk entry file has changed; refresh the page");
		return;
	}
	let config = get_core_config_file(core);
	if (config != CORE_DEFAULTS.dae.config_file || check_dae_managed_layout(config))
		die("Managed editing requires the default dae include layout");
	let candidate = stage + "/candidate";
	if (!mkdir(candidate, 0700) ||
	    system("cp -a /etc/daeuniverse/dae/. " + shell_quote(candidate + "/")) != 0)
		die("Unable to stage dae configuration");
	for (let _, file in files) {
		let path = candidate + substr(file.path, length("/etc/daeuniverse/dae"));
		let written = writefile(path, file.content);
		if (written == null || written != length(file.content) || !chmod(path, 0600))
			die("Unable to write candidate configuration");
	}
	let result = run_dae_validate(candidate + "/config.dae");
	if (!result.ok) die(result.message);
};

export function save_config(core, files) {
	let names = core == "dae"
		? [ "api.dae", "config.d/global.dae", "config.d/dns.dae", "config.d/subscription.dae", "config.d/node.dae", "config.d/group.dae", "config.d/routing.dae" ]
		: [ "config.dae", "config.d/api.dae", "config.d/dns.dae", "config.d/node.dae", "config.d/route.dae" ];
	if ((core != "dae" && core != "honk") || type(files) != "array" || !length(files) || length(files) > length(names))
		return { success: false, code: "invalid_config_files", message: "Invalid configuration file set" };
	let seen = {};
	let total = 0;
	for (let _, file in files) {
		if (type(file) != "object" || type(file.path) != "string" || type(file.content) != "string")
			return { success: false, code: "invalid_config_files", message: "Invalid configuration file" };
		let allowed = false;
		for (let _, name in names)
			if (file.path == "/etc/daeuniverse/" + core + "/" + name) allowed = true;
		if (!allowed || seen[file.path])
			return { success: false, code: "invalid_config_files", message: "Invalid configuration file" };
		seen[file.path] = true;
		total += length(file.content);
	}
	if (total > 4 * 1024 * 1024)
		return { success: false, code: "invalid_config_files", message: "Configuration is too large" };
	try {
		return commit_files(files, function(stage) { validate_candidate(core, files, stage); });
	} catch (e) {
		return { success: false, code: "config_save_failed", message: e.message };
	}
};

export function switch_dashboard_api(target_type, defer_apply, core, target_ui) {
	target_type = normalize_dashboard_type(target_type);
	if (!is_valid_dashboard_type(target_type))
		return { success: false, code: "invalid_dashboard_type", message: "Invalid dashboard type" };
	let active_core = core || get_uci_core();
	if (active_core != "dae" && active_core != "honk")
		return { success: false, code: "invalid_core", message: "Invalid core" };
	if (target_ui && !is_safe_ui_dir(target_ui))
		return { success: false, code: "unsafe_target", message: "Refusing to use an unsafe target directory" };
	target_ui = target_ui || get_dashboard_dir(target_type);
	let s = stat(target_ui + "/index.html");
	let has_ui = s && s.type == "file";
	let files = [];
	try {
		push(files, api_dashboard_file(active_core, target_type, target_ui, has_ui));
		let other = active_core == "dae" ? "honk" : "dae";
		if (stat(get_core_api_file(other)))
			push(files, api_dashboard_file(other, target_type, target_ui, has_ui));
		let u = defer_apply ? null : cursor();
		if (!defer_apply && !u) die("Unable to open UCI configuration");
		let result = commit_files(files, null, function() {
			if (!u) return;
			u.load("daeuniverse");
			if (!u.set("daeuniverse", "config", "dashboard", target_type) || !u.commit("daeuniverse")) {
				u.revert("daeuniverse");
				die("Unable to save dashboard preference");
			}
		});
		if (!defer_apply && u.get("daeuniverse", "config", "enabled") == "1") {
			result = run_service("restart");
			if (!result.success) {
				result.saved = true;
				return result;
			}
		}
		result.type = target_type;
		result.pending_download = target_type != "none" && !has_ui;
		return result;
	} catch (e) {
		return { success: false, code: "config_save_failed", message: e.message };
	}
};

export function download_status(task_id) {
	if (task_id != null) {
		if (!match(task_id, /^[0-9a-f-]{36}$/))
			return { status: "SUPERSEDED", log: "" };
		let raw = readfile(DL_STATUS_FILE + "." + task_id);
		if (raw == null) return { status: "SUPERSEDED", log: "" };
		let fields = split(trim(raw), /[ \t]+/);
		let status = fields[0] || "QUEUED";
		let log = status == "QUEUED" ? "" : readfile(DL_LOG_FILE + "." + task_id) || "";
		return { status: status, log: log };
	}
	let raw = readfile(DL_STATUS_FILE) || "IDLE";
	let status = split(trim(raw), /[ \t]+/)[0] || "IDLE";
	return { status: status, log: readfile(DL_LOG_FILE) || "" };
};

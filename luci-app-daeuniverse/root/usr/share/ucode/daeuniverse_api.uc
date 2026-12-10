'use strict';

export const DEFAULT_HOST = "0.0.0.0";
export const DEFAULT_PORT = "9527";
export const DEFAULT_SECRET = "dae114514";

export function parse_host_port(addr) {
	let res = { host: "", port: "" };
	if (!addr) return res;
	let m_v6 = match(addr, /^\[([^\]]+)\]:([0-9]+)$/);
	let m_v4 = match(addr, /^([^:]+):([0-9]+)$/);
	let m_p = match(addr, /^:([0-9]+)$/);
	if (m_v6) {
		res.host = m_v6[1];
		res.port = m_v6[2];
	} else if (m_v4) {
		res.host = m_v4[1];
		res.port = m_v4[2];
	} else if (m_p) {
		res.host = "0.0.0.0";
		res.port = m_p[1];
	} else if (match(addr, /^[0-9]+$/)) {
		res.host = "0.0.0.0";
		res.port = addr;
	}
	return res;
};

export function strip_dae_comments(content) {
	if (!content) return "";
	let lines = split(content, /[\r\n]+/);
	let clean_lines = [];

	for (let idx, line in lines) {
		let in_single = false;
		let in_double = false;
		let escaped = false;
		let clean = "";
		let len = length(line);

		for (let i = 0; i < len; i++) {
			let c = substr(line, i, 1);

			if (escaped) {
				escaped = false;
				clean += c;
				continue;
			}
			if (c == "\\" && (in_single || in_double)) {
				escaped = true;
				clean += c;
				continue;
			}
			if (c == "'" && !in_double) {
				in_single = !in_single;
				clean += c;
			} else if (c == '"' && !in_single) {
				in_double = !in_double;
				clean += c;
			} else if (!in_single && !in_double && c == '#') {
				break;
			} else {
				clean += c;
			}
		}
		if (match(clean, /[^ \t\r\n]/)) {
			push(clean_lines, clean);
		}
	}
	return join("\n", clean_lines);
};

function parse_bool(val, fallback) {
	if (!val) return fallback;
	let v = lc(trim(replace(val, /^['"]|['"]$/g, "")));
	if (v == "true" || v == "1" || v == "yes" || v == "on") return true;
	if (v == "false" || v == "0" || v == "no" || v == "off") return false;
	return fallback;
}

function unquote_scalar(val) {
	if (!val) return "";
	let s = trim(val);
	if (length(s) >= 2) {
		let first = substr(s, 0, 1);
		let last = substr(s, length(s) - 1, 1);
		if ((first == "'" && last == "'") || (first == '"' && last == '"')) {
			return substr(s, 1, length(s) - 2);
		}
	}
	return s;
}

function quote_scalar(val, raw) {
	let s = "" + (val == null ? "" : val);
	// The core strips surrounding quotes but does not unescape their contents.
	if (raw != null && unquote_scalar(raw) == s) return raw;
	let trailing = match(s, /(\\+)$/);
	if (!match(s, /[\r\n]/) && (!trailing || length(trailing[1]) % 2 == 0)) {
		if (index(s, "'") == -1) return "'" + s + "'";
		if (index(s, '"') == -1) return '"' + s + '"';
	}
	die("Unable to represent API scalar without changing its value");
}

function find_api_block(content, include_clash, empty_experimental) {
	let single = false, double = false, escaped = false;

	for (let i = 0; i < length(content); i++) {
		let c = substr(content, i, 1);
		if (escaped) {
			escaped = false;
			continue;
		}
		if (c == "\\" && (single || double)) {
			escaped = true;
			continue;
		}
		if (c == "'" && !double) {
			single = !single;
			continue;
		}
		if (c == "\"" && !single) {
			double = !double;
			continue;
		}
		if (single || double)
			continue;
		if (c == "#") {
			while (i + 1 < length(content) && substr(content, i + 1, 1) != "\n") i++;
			continue;
		}
		if (empty_experimental && c == "e" && (i == 0 || match(substr(content, i - 1, 1), /[ \t\r\n{}]/))) {
			let empty = match(substr(content, i), /^experimental[ \t]*\{[ \t\r\n]*\}/);
			if (empty) return { start: i, end: i + length(empty[0]) };
		}
		if ((c != "a" && c != "n" && c != "c") ||
		    (i > 0 && !match(substr(content, i - 1, 1), /[ \t\r\n{}]/)))
			continue;

		let header = match(substr(content, i), /^(native_api|clash_api|api)[ \t]*\{/);
		if (!header || (!include_clash && header[1] == "clash_api"))
			continue;

		let open = i + length(header[0]) - 1;
		let body_start = open + 1;
		let depth = 1, in_single = false, in_double = false, in_escape = false;
		for (let j = body_start; j < length(content); j++) {
			let ch = substr(content, j, 1);
			if (in_escape) {
				in_escape = false;
				continue;
			}
			if (ch == "\\" && (in_single || in_double)) {
				in_escape = true;
				continue;
			}
			if (ch == "'" && !in_double) {
				in_single = !in_single;
			} else if (ch == "\"" && !in_single) {
				in_double = !in_double;
			} else if (!in_single && !in_double) {
				if (ch == "#") {
					while (j + 1 < length(content) && substr(content, j + 1, 1) != "\n") j++;
				} else if (ch == "{") depth++;
				else if (ch == "}" && --depth == 0)
					return { format: header[1] == "api" ? "dae" : "honk",
						start: i, end: j + 1, body: substr(content, body_start, j - body_start) };
			}
		}
		return null;
	}
	return null;
}

// ucode's regexp anchor '^' also matches at the start of later lines, so a
// regexp cannot tell whether a field begins at exactly position i.
function is_field_start(content, i) {
	let tab = sprintf("%c", 9);
	let j = i;
	while (j < length(content) && (substr(content, j, 1) == " " || substr(content, j, 1) == tab)) j++;
	let name = j;
	while (j < length(content) && match(substr(content, j, 1), /[A-Za-z0-9_]/)) j++;
	if (j == name) return false;
	while (j < length(content) && (substr(content, j, 1) == " " || substr(content, j, 1) == tab)) j++;
	return substr(content, j, 1) == ":";
};
function split_inline_api_fields(content) {
	let out = "", single = false, double = false, escaped = false, line_start = false;
	let tab = sprintf("%c", 9);

	for (let i = 0; i < length(content); i++) {
		let c = substr(content, i, 1);
		if (escaped) {
			escaped = false;
			out += c;
		} else if (c == "\\" && (single || double)) {
			escaped = true;
			out += c;
		} else if (c == "'" && !double) {
			single = !single;
			out += c;
		} else if (c == "\"" && !single) {
			double = !double;
			out += c;
		} else if (!single && !double && (c == " " || c == tab) && !line_start && is_field_start(content, i)) {
			out += sprintf("%c", 10);
			line_start = true;
		} else {
			out += c;
		}
		if (c == "\n" || c == "\r")
			line_start = true;
		else if (c != " " && c != tab)
			line_start = false;
	}
	return out;
};
export function parse_api_config(raw_content) {
	let clean = strip_dae_comments(raw_content || "");
	let found = find_api_block(clean);
	let format = found ? found.format : null;
	let block = found ? split_inline_api_fields(found.body) : null;

	let res = {
		format: format,
		enabled: false,
		config_write: false,
		allow_anonymous_loopback: false,
		password_auth: false,
		listen: "",
		ui: "",
		secret: "",
		host: "",
		port: "",
		raw_scalars: {},
		extra_lines: {}
	};

	if (!block) return res;

	let lines = split(block, "\n");
	for (let i, line in lines) {
		let t = trim(line);
		if (match(t, /^((experimental|native_api|api)[ \t]*\{|\})$/))
			continue;
		let kv = match(t, /^([a-zA-Z0-9_]+)[ \t]*:[ \t]*(.*)$/);
		if (!kv) continue;
		let k = kv[1];
		let v = trim(kv[2]);
		if (k == "listen" || k == "secret" || k == "ui")
			res.raw_scalars[k] = v;
		if (k == "enabled") {
			res.enabled = parse_bool(v, false);
		} else if (k == "config_write") {
			res.config_write = parse_bool(v, false);
		} else if (k == "allow_anonymous_loopback") {
			res.allow_anonymous_loopback = parse_bool(v, false);
		} else if (k == "password_auth") {
			res.password_auth = parse_bool(v, false);
		} else if (k == "listen") {
			res.listen = unquote_scalar(v);
		} else if (k == "secret") {
			res.secret = unquote_scalar(v);
		} else if (k == "ui") {
			res.ui = unquote_scalar(v);
		} else {
			res.extra_lines[k] = v;
		}
	}

	let hp = parse_host_port(res.listen);
	res.host = hp.host;
	res.port = hp.port;

	return res;
};

function is_valid_socket_addr(addr) {
	if (!addr) return false;
	let m = match(addr, /^(\[([0-9a-fA-F:]+)\]|([0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3})):([0-9]+)$/);
	if (!m) return false;
	let port = +m[4];
	if (port < 1 || port > 65535) return false;
	let address = iptoarr(m[2] || m[3]);
	return address != null && length(address) == (m[2] ? 16 : 4);
}

function is_loopback_listener(listen) {
	let address = iptoarr(parse_host_port(listen).host);
	if (!address) return false;
	if (length(address) == 4) return address[0] == 127;
	if (length(address) != 16 || address[15] != 1) return false;
	for (let i = 0; i < 15; i++)
		if (address[i] != 0) return false;
	return true;
}

// dae is checked by `dae validate -c`; honk has no validate command, so check
// the native_api fields here.
export function validate_api_for_core(core, cfg) {
	if (!cfg || core == "dae") return { ok: true };
	if (cfg.secret && (match(cfg.secret, /[^!-~]/) || index(cfg.secret, ",") != -1)) {
		return { ok: false, code: "native_secret_invalid", message: "native_api.secret must be visible ASCII without commas or whitespace." };
	}
	if (cfg.password_auth && cfg.secret) {
		return { ok: false, code: "native_auth_conflict", message: "native_api.password_auth requires an empty secret." };
	}
	if (cfg.password_auth && cfg.allow_anonymous_loopback) {
		return { ok: false, code: "native_auth_conflict", message: "native_api.password_auth cannot be combined with anonymous loopback." };
	}
	if (cfg.config_write && (!cfg.secret || cfg.secret == "") && !cfg.password_auth) {
		return { ok: false, code: "native_secret_required", message: "native_api.config_write requires secret or password_auth." };
	}
	if (cfg.enabled && !is_valid_socket_addr(cfg.listen)) {
		return { ok: false, code: "native_listen_not_numeric", message: "native_api.listen must be a numeric IP:port (for example 0.0.0.0:9527)." };
	}
	if (cfg.enabled && !cfg.secret && !cfg.password_auth &&
	    !(cfg.allow_anonymous_loopback && is_loopback_listener(cfg.listen))) {
		return { ok: false, code: "native_secret_required", message: "native_api requires secret, password_auth, or explicitly anonymous loopback." };
	}
	return { ok: true };
};

export function strip_api_blocks(raw_content) {
	let cleaned = raw_content || "";
	let block;
	while ((block = find_api_block(cleaned, true, true)) != null)
		cleaned = substr(cleaned, 0, block.start) + substr(cleaned, block.end);
	return trim(cleaned);
};

export function render_api_file(core, cfg, raw_existing) {
	let indent = (core == "dae") ? "    " : "        ";
	let body = [];
	let raw = cfg.raw_scalars || {};
	push(body, indent + "enabled: " + (cfg.enabled ? "true" : "false"));
	if (cfg.listen && cfg.listen != "")
		push(body, indent + "listen: " + quote_scalar(cfg.listen, raw.listen));
	if (cfg.secret != null && cfg.secret != "")
		push(body, indent + "secret: " + quote_scalar(cfg.secret, raw.secret));
	if (cfg.allow_anonymous_loopback)
		push(body, indent + "allow_anonymous_loopback: true");
	if (cfg.password_auth && core != "dae")
		push(body, indent + "password_auth: true");
	if (cfg.ui && cfg.ui != "")
		push(body, indent + "ui: " + quote_scalar(cfg.ui, raw.ui));
	push(body, indent + "config_write: " + (cfg.config_write ? "true" : "false"));

	for (let k in sort(keys(cfg.extra_lines || {}))) {
		push(body, indent + k + ": " + cfg.extra_lines[k]);
	}

	let block = (core == "dae")
		? ("api {\n" + join("\n", body) + "\n}\n")
		: ("experimental {\n    native_api {\n" + join("\n", body) + "\n    }\n}\n");

	let base = strip_api_blocks(raw_existing);
	if (base == "") {
		let header = (core == "dae")
			? "# /etc/daeuniverse/dae/api.dae\n"
			: "# /etc/daeuniverse/honk/config.d/api.dae\n";
		return header + block;
	}
	return base + "\n\n" + block;
};

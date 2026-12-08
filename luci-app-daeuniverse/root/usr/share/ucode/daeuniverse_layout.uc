'use strict';

import { readfile, writefile, lstat, realpath, glob, mkdir, mkdtemp, chmod, lsdir, unlink, rmdir } from 'fs';
import { commit_files } from 'daeuniverse_files';
import { get_uci_core, get_core_config_file, get_running_core } from 'daeuniverse_runtime';

const ROOT = "/etc/daeuniverse/honk";
const MAIN = ROOT + "/config.dae";
const API = ROOT + "/config.d/api.dae";
const MAX_BACKUPS = 3;
const MAX_BACKUP_BYTES = 16 * 1024 * 1024;
const TARGETS = { dns: "dns", node: "node", subscription: "node", group: "node", routing: "route" };

function fail(code, message) { die(code + "|" + message); }
function error_result(e) {
	let parts = split(e.message || "Layout conversion failed", "|");
	return { success: false, code: length(parts) > 1 ? parts[0] : "layout_conversion_failed",
		message: length(parts) > 1 ? join("|", slice(parts, 1)) : parts[0] };
}
function guard() {
	if (get_uci_core() != "honk") fail("unsupported_core", "Layout conversion is available only for Honk");
	if (get_core_config_file("honk") != MAIN)
		fail("unsupported_config_path", "Layout conversion requires the default Honk configuration path");
	let running = get_running_core();
	if (running.pid && running.core == "honk") {
		let raw = readfile("/proc/" + running.pid + "/cmdline");
		if (raw == null) fail("running_mode_unknown", "Unable to verify the running Honk storage mode");
		let args = split(raw, "\x00");
		for (let i, arg in args)
			if (arg == "--store=db" || (arg == "--store" && args[i + 1] == "db"))
				fail("unsupported_db_store", "Layout conversion supports file configuration only; Honk is running with --store db");
	}
	if (realpath(ROOT) != ROOT || realpath(ROOT + "/config.d") != ROOT + "/config.d")
		fail("unsafe_config_directory", "The default Honk directory and config.d must exist without symlinks");
}
function white(c) { return c != "" && index(" \t\r\n\v\f", c) >= 0; }

// Require separate brace tokens to distinguish blocks from unquoted values.
function tokens(text, adjacent_quotes) {
	let out = [], i = 0;
	while (i < length(text)) {
		let c = substr(text, i, 1);
		if (white(c)) { i++; continue; }
		if (c == "#") { while (i < length(text) && substr(text, i, 1) != "\n") i++; continue; }
		let start = i, bare_brace = false;
		while (i < length(text) && !white(substr(text, i, 1))) {
			c = substr(text, i, 1);
			let prev = i > start ? substr(text, i - 1, 1) : "";
			if ((c == "'" || c == '"') && (i == start || index("(,:", prev) >= 0 || adjacent_quotes)) {
				let quote = c, closed = false;
				i++;
				while (i < length(text)) {
					c = substr(text, i, 1);
					if (c == "\n" || c == "\r") break;
					if (c == "\\") {
						if (substr(text, i + 1, 1) == "\n" || substr(text, i + 1, 1) == "\r") break;
						i += 2; continue;
					}
					i++;
					if (c == quote) { closed = true; break; }
				}
				if (!closed) fail("unsupported_lexical_syntax", "A quoted token is not closed on its physical line");
				continue;
			}
			if (c == "{" || c == "}") bare_brace = true;
			i++;
		}
		let raw = substr(text, start, i - start);
		if (bare_brace && raw != "{" && raw != "}")
			fail("unsupported_lexical_syntax", "Compact or embedded unquoted braces cannot be moved safely; use whitespace-separated braces");
		push(out, { raw: raw, start: start, end: i });
	}
	return out;
}
function sections(text) {
	let ts = tokens(text, false), out = [], cursor = 0;
	for (let i = 0; i < length(ts);) {
		let header = ts[i++];
		if (!match(header.raw, /^[A-Za-z_][A-Za-z0-9_-]*$/) || ts[i]?.raw != "{")
			fail("unsupported_statement", "Only named top-level blocks can be moved safely");
		let opening = ts[i++], depth = 1, closing = null;
		while (i < length(ts)) {
			let t = ts[i++];
			if (t.raw == "{") depth++;
			if (t.raw == "}") depth--;
			if (!depth) { closing = t; break; }
		}
		if (!closing) fail("unbalanced_blocks", "Configuration contains an unclosed block");
		push(out, { name: header.raw, prefix: substr(text, cursor, header.start - cursor),
			body: substr(text, opening.end, closing.start - opening.end),
			header: substr(text, header.start, opening.end - header.start),
			raw: substr(text, cursor, closing.end - cursor) });
		cursor = closing.end;
	}
	return { blocks: out, tail: substr(text, cursor) };
}
function include_paths(block) {
	let ts = tokens(block.body, true), paths = [], trivia = "", cursor = 0;
	for (let _, t in ts) {
		trivia += substr(block.body, cursor, t.start - cursor);
		cursor = t.end;
		let raw = t.raw, pos = 0;
		while (pos < length(raw)) {
			let q = substr(raw, pos, 1), value;
			if (q == "'" || q == '"') {
				let start = ++pos;
				while (pos < length(raw) && substr(raw, pos, 1) != q) {
					if (substr(raw, pos, 1) == "\\") pos++;
					pos++;
				}
				if (pos >= length(raw)) fail("unsupported_include", "Unclosed include pattern");
				value = substr(raw, start, pos - start); pos++;
			} else { value = substr(raw, pos); pos = length(raw); }
			if (value != "config.d/*.dae" && !match(value, /^config\.d\/[A-Za-z0-9_-]+\.dae$/))
				fail("unsupported_include", "Only config.d/*.dae and explicit local config.d/<name>.dae includes are supported");
			push(paths, value);
		}
	}
	trivia += substr(block.body, cursor);
	return { paths: paths, trivia: block.prefix + substr(block.header, length(block.name), length(block.header) - length(block.name) - 1) + trivia };
}
function read_source(path, missing) {
	let info = lstat(path);
	if (!info && missing) return null;
	if (!info || info.type != "file" || realpath(path) != path)
		fail("unsafe_config_file", "Configuration must be a regular local file: " + path);
	let text = readfile(path);
	if (text == null) fail("unreadable_config", "Unable to read configuration: " + path);
	if (length(text) > 4 * 1024 * 1024) fail("config_too_large", "Configuration exceeds the layout conversion size limit");
	return text;
}
function child_names() { return sort(glob(ROOT + "/config.d/*.dae") || []); }
function snapshot() {
	guard();
	let docs = [], original = {}, active = {}, names = child_names();
	let text = read_source(MAIN, false), parsed = sections(text), paths = [];
	original[MAIN] = text; active[MAIN] = true;
	push(docs, { path: MAIN, parsed: parsed });
	for (let _, block in parsed.blocks)
		if (block.name == "include") for (let _, path in include_paths(block).paths) push(paths, path);
	for (let _, pattern in paths) {
		let expanded = pattern == "config.d/*.dae" ? names : [ ROOT + "/" + pattern ];
		if (!length(expanded)) fail("empty_include", "An include pattern matches no files");
		for (let _, path in expanded) {
			if (!match(path, /\/config\.d\/[A-Za-z0-9_-]+\.dae$/)) fail("unsafe_include", "An included filename is not a controlled local name");
			if (active[path]) fail("duplicate_include", "Duplicate or circular includes are not supported");
			text = read_source(path, false); parsed = sections(text);
			for (let _, block in parsed.blocks)
				if (block.name == "include") fail("nested_include", "Included files must not contain include blocks");
			active[path] = true; original[path] = text;
			push(docs, { path: path, parsed: parsed });
		}
	}
	let total = 0;
	for (let _, value in original) total += length(value);
	if (total > 4 * 1024 * 1024 || length(docs) > 64) fail("config_too_large", "Configuration set exceeds layout conversion limits");
	return { docs: docs, original: original, active: active, names: names };
}
// Extract direct native_api children; preserve other experimental settings.
function native_parts(block) {
	if (block.name != "experimental") return { count: 0, rest: block.raw, api: "" };
	let ts = tokens(block.body, false), depth = 0, found = [], last = 0;
	for (let i = 0; i < length(ts); i++) {
		let t = ts[i];
		if (!depth && t.raw == "native_api") {
			if (i && ts[i - 1].raw != "}" && !match(substr(block.body, ts[i - 1].end, t.start - ts[i - 1].end), /[\r\n]/))
				fail("ambiguous_native_api", "native_api must start a direct child entry");
			if (ts[i + 1]?.raw != "{") fail("ambiguous_native_api", "native_api must be a direct child block");
			let j = i + 2, nested = 1;
			while (j < length(ts) && nested) {
				if (ts[j].raw == "{") nested++;
				if (ts[j].raw == "}") nested--;
				j++;
			}
			if (nested) fail("unbalanced_blocks", "Unclosed native_api block");
			push(found, { start: t.start, end: ts[j - 1].end });
			i = j - 1; continue;
		}
		if (t.raw == "{") depth++;
		if (t.raw == "}") depth--;
	}
	let rest = "", api = "";
	for (let _, part in found) {
		rest += substr(block.body, last, part.start - last);
		api += substr(block.body, part.start, part.end - part.start);
		last = part.end;
	}
	rest += substr(block.body, last);
	return { count: length(found), rest: block.prefix + block.header + rest + "}",
		api: "experimental {\n" + api + "\n}\n", only_api: !length(tokens(rest, false)) };
}
function append(output, text) {
	return output + (length(output) && substr(output, -1) != "\n" && length(text) && substr(text, 0, 1) != "\n" && substr(text, 0, 1) != "\r" ? "\n" : "") + text;
}
function append_section(output, text) {
	let section = replace(text, /^[ \t\r\n]+|[ \t\r\n]+$/g, "");
	if (!length(section)) return output;
	return length(output) ? output + "\n" + section : section;
}
function inspect(s) {
	let inline = false, misplaced = false, api_dirty = false, count = 0;
	for (let _, doc in s.docs) for (let _, block in doc.parsed.blocks) {
		let parts = native_parts(block); count += parts.count;
		if (parts.count && doc.path != API) inline = true;
		if (block.name == "include") continue;
		let target = TARGETS[block.name];
		if (doc.path != MAIN && doc.path != API && (!target || doc.path != ROOT + "/config.d/" + target + ".dae")) misplaced = true;
		if (doc.path == MAIN && target) misplaced = true;
		if (doc.path == API && (block.name != "experimental" || !parts.only_api)) api_dirty = true;
	}
	if (count > 1) fail("multiple_native_api", "Multiple native_api blocks cannot be converted losslessly");
	let nonapi_refs = false;
	for (let path, _ in s.active) if (path != MAIN && path != API) nonapi_refs = true;
	return { layout: inline || api_dirty || (nonapi_refs && misplaced) ? "mixed" : nonapi_refs ? "split" : "merged", inline_api: inline };
}
export function get_honk_layout() {
	try {
		let s = snapshot(), state = inspect(s);
		return { supported: true, layout: state.layout, files: map(s.docs, d => d.path),
			inline_api: state.inline_api, storage: "file", database_supported: false };
	} catch (e) {
		let result = error_result(e);
		return { supported: false, code: result.code, message: result.message, files: [] };
	}
}
function check_snapshot(s) {
	guard();
	if (join("\n", child_names()) != join("\n", s.names)) fail("configuration_changed", "The config.d file set changed before conversion");
	for (let path, value in s.original) {
		if (value == null ? lstat(path) != null : read_source(path, false) != value)
			fail("configuration_changed", "A configuration file changed before conversion: " + path);
	}
}
function checked_write(path, text) {
	let n = writefile(path, text);
	if (n == null || n != length(text) || !chmod(path, 0600) || readfile(path) != text)
		fail("backup_failed", "Unable to write and verify a private layout backup");
}
function backup_inventory(dir) {
	if (lstat(dir)?.type != "directory" || realpath(dir) != dir)
		fail("unsafe_backup", "Unsafe layout backup directory; inspect manually: " + dir);
	let names = lsdir(dir), allowed = { "manifest.json": true }, bytes = 0;
	let info = lstat(dir + "/manifest.json"), modified = info?.mtime, manifest;
	if (!names || info?.type != "file" || realpath(dir + "/manifest.json") != dir + "/manifest.json" || info.size > 65536)
		fail("unsafe_backup", "Invalid layout backup manifest; inspect manually: " + dir);
	try { manifest = json(readfile(dir + "/manifest.json")); }
	catch (e) { fail("unsafe_backup", "Unreadable layout backup manifest; inspect manually: " + dir); }
	if (manifest?.version != 1 || manifest.entry != MAIN ||
		(manifest.mode != "merge" && manifest.mode != "split") || type(manifest.files) != "array" ||
		!length(manifest.files) || length(manifest.files) > 68 || type(manifest.changed) != "array")
		fail("unsafe_backup", "Unrecognized layout backup manifest; inspect manually: " + dir);
	let paths = {};
	for (let _, item in manifest.files) {
		if (type(item.path) != "string" || (item.path != MAIN &&
			(index(item.path, ROOT + "/config.d/") != 0 || !match(substr(item.path, length(ROOT + "/config.d/")), /^[A-Za-z0-9_-]+\.dae$/))) || paths[item.path] ||
			(item.existed !== true && item.existed !== false) ||
			(item.existed ? (type(item.backup) != "string" || !match(item.backup, /^original-[0-9]+$/) || allowed[item.backup]) : item.backup != null))
			fail("unsafe_backup", "Invalid layout backup file list; inspect manually: " + dir);
		paths[item.path] = true;
		if (item.existed) allowed[item.backup] = true;
	}
	// Older backups may contain a success marker.
	if (lstat(dir + "/success")) allowed.success = true;
	for (let _, name in names) {
		info = lstat(dir + "/" + name);
		if (!allowed[name] || info?.type != "file" || realpath(dir + "/" + name) != dir + "/" + name)
			fail("unsafe_backup", "Unexpected layout backup contents; inspect manually: " + dir);
		bytes += info.size;
	}
	if (length(names) != length(keys(allowed)))
		fail("unsafe_backup", "Incomplete layout backup; inspect manually: " + dir);
	return { dir: dir, names: names, bytes: bytes, modified: modified,
		sequence: type(manifest.sequence) == "int" ? manifest.sequence : 0 };
}
// Check directory contents before deleting backup files.
function remove_backup(dir, allowed) {
	let names = lsdir(dir);
	if (realpath(dir) != dir || lstat(dir)?.type != "directory" || !names)
		fail("backup_cleanup_failed", "Unable to safely clean layout backup: " + dir);
	for (let _, name in names)
		if (index(allowed, name) < 0 || lstat(dir + "/" + name)?.type != "file" || realpath(dir + "/" + name) != dir + "/" + name)
			fail("backup_cleanup_failed", "Unexpected contents prevent layout backup cleanup: " + dir);
	for (let _, name in names)
		if (!unlink(dir + "/" + name)) fail("backup_cleanup_failed", "Unable to remove layout backup file: " + dir + "/" + name);
	if (!rmdir(dir)) fail("backup_cleanup_failed", "Unable to remove layout backup directory: " + dir);
}
function backup(s, mode, changes) {
	let base = ROOT + "/.layout-backups", info = lstat(base);
	if (!info && !mkdir(base, 0700)) fail("backup_failed", "Unable to create the layout backup directory");
	if (realpath(base) != base || lstat(base)?.type != "directory" || !chmod(base, 0700))
		fail("backup_failed", "Layout backup directory must be a private local directory");
	let names = lsdir(base), existing = [], sequence = 0;
	if (!names) fail("unsafe_backup", "Unable to inspect layout backups: " + base);
	for (let _, name in names) {
		if (!match(name, /^conversion-[A-Za-z0-9]{6}$/))
			fail("unsafe_backup", "Unexpected layout backup entry; inspect manually: " + base + "/" + name);
		let item = backup_inventory(base + "/" + name);
		push(existing, item); sequence = max(sequence, item.sequence);
	}
	let dir = mkdtemp(base + "/conversion-XXXXXX"), created = [];
	if (!dir) fail("backup_failed", "Unable to create a private conversion backup");
	try {
		if (!chmod(dir, 0700)) fail("backup_failed", "Unable to secure the conversion backup: " + dir);
		let manifest = { version: 1, sequence: sequence + 1, mode: mode, entry: MAIN, files: [], changed: map(changes, c => c.path) };
		let i = 0;
		for (let path, text in s.original) {
			let name = text == null ? null : "original-" + i++;
			if (name) { push(created, name); checked_write(dir + "/" + name, text); }
			push(manifest.files, { path: path, existed: text != null, backup: name });
		}
		push(created, "manifest.json");
		checked_write(dir + "/manifest.json", sprintf("%J\n", manifest));
		// Flush the new backup before deleting old copies.
		if (system("sync") != 0) fail("backup_failed", "Unable to flush the persistent layout backup: " + dir);
		let current = backup_inventory(dir), count = length(existing) + 1, bytes = current.bytes;
		if (current.bytes > MAX_BACKUP_BYTES)
			fail("backup_limit", "The current layout backup exceeds the 16 MiB size limit");
		for (let _, item in existing) bytes += item.bytes;
		sort(existing, (a, b) => a.sequence - b.sequence || a.modified - b.modified || (a.dir < b.dir ? -1 : 1));
		for (let _, item in existing) {
			if (count <= MAX_BACKUPS && bytes <= MAX_BACKUP_BYTES) break;
			let checked = backup_inventory(item.dir);
			remove_backup(item.dir, checked.names);
			count--; bytes -= item.bytes;
		}
		return dir;
	} catch (e) {
		remove_backup(dir, created);
		die(e.message);
	}
}
export function convert_honk_layout(mode) {
	let backup_dir = "";
	try {
		if (mode != "merge" && mode != "split") fail("invalid_layout", "Layout mode must be merge or split");
		let s = snapshot(), state = inspect(s), desired = mode == "merge" ? "merged" : "split";
		let output = {}, main = "", api = "", extracted = false;
		for (let _, doc in s.docs) {
			let keep_api = "";
			for (let _, block in doc.parsed.blocks) {
				if (block.name == "include") { main = append_section(main, include_paths(block).trivia); continue; }
				let parts = native_parts(block), raw = block.raw;
				if (parts.count) {
					if (doc.path == API && parts.only_api) { keep_api = append(keep_api, block.raw); continue; }
					api = append(api, parts.api); extracted = true; raw = parts.rest;
				}
				let target = mode == "split" ? TARGETS[block.name] : null;
				if (target) {
					let path = ROOT + "/config.d/" + target + ".dae";
					output[path] = append_section(output[path] || "", raw);
				} else main = append_section(main, raw);
			}
			if (doc.path == API) api = append(keep_api, api) + doc.parsed.tail;
			else main = append_section(main, doc.parsed.tail);
			if (doc.path != MAIN && doc.path != API) output[doc.path] = output[doc.path] || "";
		}
		if (extracted && !s.active[API]) {
			let existing = read_source(API, true); s.original[API] = existing;
			if (existing != null && length(existing)) fail("unreferenced_output", "The unreferenced API output is nonempty; move or reconcile it before conversion");
		}
		let refs = [];
		if (s.active[API] || extracted) { output[API] = api; push(refs, "config.d/api.dae"); }
		for (let name in [ "dns", "node", "route" ]) {
			let path = ROOT + "/config.d/" + name + ".dae";
			if (mode == "split") {
				output[path] = output[path] || "";
				push(refs, "config.d/" + name + ".dae");
			}
		}
		if (length(refs)) main = "include {\n  " + join("\n  ", refs) + "\n}\n" + main;
		output[MAIN] = main + (length(main) && substr(main, -1) != "\n" ? "\n" : "");
		let changes = [];
		for (let path, text in output) {
			if (!s.active[path] && !(path in s.original)) s.original[path] = read_source(path, true);
			if (!s.active[path] && s.original[path] != null && length(s.original[path]))
				fail("unreferenced_output", "An unreferenced output is nonempty; move or reconcile it before conversion: " + path);
			if (s.original[path] != text) push(changes, { path: path, content: text,
				expected: s.original[path], expected_missing: s.original[path] == null });
		}
		if (state.layout == desired && !state.inline_api) changes = [];
		if (length(changes)) commit_files(changes, function() {
			check_snapshot(s);
			backup_dir = backup(s, mode, changes);
			check_snapshot(s);
		}, null, { allow_create: true });
		return { success: true, layout: desired, changed: length(changes) > 0, backup_dir: backup_dir,
			files: length(changes) ? keys(output) : map(s.docs, d => d.path), requires_reload: true };
	} catch (e) {
		let result = error_result(e);
		if (backup_dir) result.backup_dir = backup_dir;
		return result;
	}
}

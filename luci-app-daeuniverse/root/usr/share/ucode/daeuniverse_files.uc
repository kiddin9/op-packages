'use strict';

import { readfile, writefile, lstat, realpath, open, mkdtemp, chmod, rename } from 'fs';

export function shell_quote(value) {
	return "'" + replace(value, "'", "'\\''") + "'";
}

function write_checked(path, content) {
	let written = writefile(path, content);
	if (written == null || written != length(content) || !chmod(path, 0600) || readfile(path) != content)
		die("Unable to write complete configuration: " + path);
}

// Callers restrict paths; all replacements share one lock and filesystem.
export function commit_files(files, validate, after_commit) {
	let root = "/etc/daeuniverse";
	if (realpath(root) != root)
		die("Configuration directory must not be a symlink");
	let lock_path = root + "/.config.lock";
	let lock_stat = lstat(lock_path);
	if (lock_stat && lock_stat.type != "file")
		die("Invalid configuration lock");
	let lock = open(lock_path, "a", 0600);
	if (!lock || !lock.lock("xn")) {
		if (lock) lock.close();
		die("Another configuration save is in progress");
	}
	let stage = mkdtemp(root + "/.save-XXXXXX");
	if (!stage) {
		lock.close();
		die("Unable to stage configuration");
	}
	let records = [];
	let installed = [];
	let preserve = false;
	let failure = null;
	try {
		for (let i, file in files) {
			let parent = replace(file.path, /\/[^/]+$/, "");
			let info = lstat(file.path);
			if (realpath(parent) != parent || !info || info.type != "file")
				die("Configuration is not a regular managed file: " + file.path);
			let original = readfile(file.path);
			if (original == null)
				die("Unable to read configuration: " + file.path);
			if (file.expected != null && original != file.expected)
				die("Configuration changed before save: " + file.path);
			let record = { path: file.path, content: file.content, original: original,
				staged: stage + "/new-" + i, backup: stage + "/old-" + i };
			write_checked(record.staged, record.content);
			write_checked(record.backup, original);
			push(records, record);
		}
		if (validate) validate(stage, records);
		for (let _, record in records)
			if (readfile(record.path) != record.original)
				die("Configuration changed during save: " + record.path);
		for (let _, record in records) {
			if (!rename(record.staged, record.path))
				die("Unable to replace configuration: " + record.path);
			push(installed, record);
		}
		if (after_commit) after_commit();
	} catch (e) {
		failure = e.message || "Configuration save failed";
		for (let i = length(installed) - 1; i >= 0; i--)
			if (!rename(installed[i].backup, installed[i].path))
				preserve = true;
	}
	if (!preserve)
		system("rm -rf " + shell_quote(stage));
	lock.close();
	if (failure)
		die(failure + (preserve ? "; recovery copies retained at " + stage : ""));
	return { success: true, queued: false };
}

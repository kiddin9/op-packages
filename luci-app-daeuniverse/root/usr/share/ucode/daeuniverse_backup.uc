'use strict';

import { readfile, writefile, lstat, realpath, mkdir, chmod, lsdir, unlink, rmdir } from 'fs';
import { make_private_directory } from 'daeuniverse_files';

const MAX_BACKUPS = 3;
const MAX_BACKUP_BYTES = 16 * 1024 * 1024;

function fail(code, message) { die(code + "|" + message); };

function checked_write(path, text) {
	let n = writefile(path, text);
	if (n == null || n != length(text) || !chmod(path, 0600) || readfile(path) != text)
		fail("backup_failed", "Unable to write and verify a private layout backup");
};
function backup_inventory(dir) {
	let directory = lstat(dir);
	if (directory?.type != "directory" || realpath(dir) != dir)
		fail("unsafe_backup", "Unsafe layout backup directory; inspect manually: " + dir);
	let names = lsdir(dir), bytes = 0, sequence = 0, modified = directory.mtime;
	if (!names) fail("unsafe_backup", "Unable to inspect layout backup: " + dir);
	for (let _, name in names) {
		let info = lstat(dir + "/" + name);
		if (info?.type != "file" || realpath(dir + "/" + name) != dir + "/" + name)
			fail("unsafe_backup", "Unexpected layout backup contents; inspect manually: " + dir);
		bytes += info.size;
		if (name == "manifest.json") modified = info.mtime;
		if (name == "manifest.json" && info.size <= 65536) {
			try {
				let manifest = json(readfile(dir + "/" + name));
				if (type(manifest?.sequence) == "int" && manifest.sequence > 0)
					sequence = manifest.sequence;
			} catch (e) {}
		}
	}
	return { dir: dir, names: names, bytes: bytes, modified: modified, sequence: sequence };
};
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
};
export function backup(root, entry, s, mode, changes) {
	let base = root + "/.layout-backups", info = lstat(base);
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
	let dir = make_private_directory(base + "/conversion-XXXXXX"), created = [];
	if (!dir) fail("backup_failed", "Unable to create a private conversion backup");
	try {
		if (!chmod(dir, 0700)) fail("backup_failed", "Unable to secure the conversion backup: " + dir);
		let manifest = { version: 1, sequence: sequence + 1, mode: mode, entry: entry, files: [], changed: map(changes, c => c.path) };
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
};

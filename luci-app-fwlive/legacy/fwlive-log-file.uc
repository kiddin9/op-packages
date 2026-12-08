/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright 2026 Lucas Albers <lucas.b.albers@gmail.com> */
// Bounded legacy System Log file reader. A caller MUST supervise this process
// with a deadline: fs.open() cannot request O_NONBLOCK on OpenWrt 24.10.
import { open, stat } from 'fs';
import { cursor } from 'uci';

const MAX_BYTES = 524288;
const MAX_LINES = 2000;

function fail() { exit(1); }
function decimal(s) {
	if (type(s) != 'string' || !match(s, /^[0-9]{1,18}$/)) fail();
	return int(s);
}
function samefile(st, major, minor, inode) {
	return st && st.type == 'file' && st.dev &&
		st.dev.major == major && st.dev.minor == minor && st.inode == inode;
}
// ucode's regexp can stop at NUL and its JSON formatter copies invalid UTF-8.
// Validate the complete record before either operation.
function valid_record_text(s) {
	if (index(s, chr(0)) >= 0) return false;
	// Most log records are printable ASCII. Avoid one call per byte in that case.
	if (match(s, /^[ -~\t\r]*$/)) return true;
	for (let i = 0; i < length(s); i++) {
		let a = ord(s, i);
		if (a < 128) continue;
		let n = a >= 194 && a <= 223 ? 1 :
			(a >= 224 && a <= 239 ? 2 : (a >= 240 && a <= 244 ? 3 : 0));
		if (!n || i + n >= length(s)) return false;
		let b = ord(s, i + 1);
		if (b < 128 || b > 191 || (a == 224 && b < 160) ||
			(a == 237 && b > 159) || (a == 240 && b < 144) ||
			(a == 244 && b > 143)) return false;
		for (let j = 2; j <= n; j++) {
			b = ord(s, i + j);
			if (b < 128 || b > 191) return false;
		}
		i += n;
	}
	return true;
}
// Search in fixed chunks so a long line does not require a ucode-level call
// per byte, and repeated searches never copy the entire bounded suffix.
function previous_newline(data, from) {
	while (from >= 0) {
		let begin = from > 4095 ? from - 4095 : 0;
		let chunk = substr(data, begin, from - begin + 1);
		let pos = rindex(chunk, '\n');
		// Pinned ucode's rindex() omits offset zero when length > 1.
		if (pos < 0 && ord(chunk, 0) == 10) pos = 0;
		if (pos >= 0) return begin + pos;
		from = begin - 1;
	}
	return -1;
}
function path() {
	let value = cursor().get('system', '@system[0]', 'log_file');
	if (type(value) != 'string' || !length(value) || substr(value, 0, 1) != '/') fail();
	return value;
}

if (length(ARGV) != 4) fail();
let limit = decimal(ARGV[0]);
let major = decimal(ARGV[1]);
let minor = decimal(ARGV[2]);
let inode = decimal(ARGV[3]);
if (limit < 1 || limit > MAX_LINES) fail();

let filename = path();
let before = stat(filename);
if (!samefile(before, major, minor, inode)) fail();
let fd = open(filename, 're');
if (!fd) fail();
let pinned = stat('/proc/self/fd/' + fd.fileno());
if (!samefile(pinned, major, minor, inode) || pinned.size < before.size ||
	(pinned.size == before.size && (pinned.mtime != before.mtime || pinned.ctime != before.ctime))) fail();
let start = pinned.size > MAX_BYTES ? pinned.size - MAX_BYTES : 0;
let readStart = start > 0 ? start - 1 : 0;
if (!fd.seek(readStart, 0)) fail();
let data = pinned.size == readStart ? '' : fd.read(pinned.size - readStart);
if (data == null || length(data) != pinned.size - readStart) fail();
let partialFirst = start > 0 && substr(data, 0, 1) != '\n';
if (start > 0) data = substr(data, 1);
let after = stat('/proc/self/fd/' + fd.fileno());
let selected = stat(filename);
// Appending while reading is normal: retain the captured prefix, but reject
// shrinkage and equal-size rewrites detected by available metadata. An
// unobserved truncate-and-regrow on the same inode remains indistinguishable.
if (!samefile(after, major, minor, inode) || !samefile(selected, major, minor, inode) ||
	after.size < pinned.size || selected.size < pinned.size ||
	(after.size == pinned.size && (after.mtime != pinned.mtime || after.ctime != pinned.ctime)) ||
	(selected.size == pinned.size && (selected.mtime != pinned.mtime || selected.ctime != pinned.ctime)) ||
	path() != filename) fail();
fd.close();

// Only complete newline-terminated records belong to the snapshot. A bounded
// suffix can begin inside a record and an active writer can leave a partial one.
// Scan backwards before constructing records. Splitting a newline-heavy 512 KiB
// file into every line would allocate hundreds of thousands of array entries.
let records = [];
let end = previous_newline(data, length(data) - 1);
while (end >= 0 && length(records) < limit) {
	let lineEnd = end;
	end = previous_newline(data, end - 1);
	let lineStart = end + 1;
	if (lineStart == 0 && partialFirst) break;
	push(records, { text: substr(data, lineStart, lineEnd - lineStart), offset: start + lineStart });
}
records = reverse(records);
let out = [];
let months = { Jan: 1, Feb: 2, Mar: 3, Apr: 4, May: 5, Jun: 6,
	Jul: 7, Aug: 8, Sep: 9, Oct: 10, Nov: 11, Dec: 12 };
let facilities = { kern: 0, user: 1, mail: 2, daemon: 3, auth: 4, syslog: 5,
	lpr: 6, news: 7, uucp: 8, cron: 9, authpriv: 10, ftp: 11,
	local0: 16, local1: 17, local2: 18, local3: 19, local4: 20,
	local5: 21, local6: 22, local7: 23 };
let priorities = { emerg: 0, panic: 0, alert: 1, crit: 2, err: 3, error: 3,
	warn: 4, warning: 4, notice: 5, info: 6, debug: 7 };
for (let record in records) {
	let line = record.text;
	if (!valid_record_text(line)) continue;
	let recordOffset = record.offset;
	// Stock logread writes ctime, facility.priority, then the logd message.
	let m = match(line, /^[A-Za-z]{3} ([A-Za-z]{3}) +([0-9]{1,2}) ([0-9]{2}):([0-9]{2}):([0-9]{2}) ([0-9]{4}) (\[[0-9]+\.[0-9]{3}\] )?([^ .]+)\.([^ ]+) (kernel: )?(.*)$/);
	let ts = null;
	let msg = line;
	let priority = null;
	let source = null;
	if (m && months[m[1]]) {
		let seconds = timelocal({ year: int(m[6]), mon: months[m[1]], mday: int(m[2]),
			hour: int(m[3]), min: int(m[4]), sec: int(m[5]), isdst: -1 });
		if (seconds != null) ts = seconds * 1000;
		if (m[7]) {
			let precision = match(m[7], /^\[([0-9]+)\.([0-9]{3})\] /);
			if (precision) ts = int(precision[1]) * 1000 + int(precision[2]);
		}
		if (facilities[m[8]] != null && priorities[m[9]] != null)
			priority = facilities[m[8]] * 8 + priorities[m[9]];
		source = m[10] ? 0 : 1;
		msg = m[11];
	}
	push(out, { id: sprintf('file:%d:%d:%d:%d', major, minor, inode, recordOffset), time: ts, priority: priority, source: source, msg: msg });
}
// Keep the descriptor snapshot in a bounded first line of the JSON reply.
// rpcd can validate it without parsing the potentially large log array again.
printf('{"file_snapshot":{"id":"%d:%d:%d","size":"%d"},\n"log":%J}\n',
	major, minor, inode, pinned.size, out);
// Status 3 carries a successful sample whose byte window could hide earlier
// complete records. The supervising reader must still verify the source.
if (start > 0 && length(records) < limit)
	exit(3);

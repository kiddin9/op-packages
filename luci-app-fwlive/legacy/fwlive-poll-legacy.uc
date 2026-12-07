/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright 2026 Lucas Albers <lucas.b.albers@gmail.com> */

import { stdin, stat, popen, readfile, realpath } from "fs";
import { cursor } from "uci";

const wrapper = "/usr/libexec/syslog-wrapper";
const logreadPaths = ["/sbin/logread", "/usr/sbin/logread"];
const logdPackage = "/usr/lib/opkg/info/logd";

// Pinned luci-mod-status syslog-wrapper from the stock 24.10 feed.
const stockWrapperDigest = "771aa3945463b07993e30762a2ee39376b710816e4ee317a101005b98b8e57a6";

function access(conn, sid, scope, object, method) {
	const reply = conn.call("session", "access", {
		ubus_rpc_session: sid, scope, object, "function": method
	});
	if (reply?.access !== true && reply?.access !== false)
		exit(1);
	return reply.access;
}

function packagedExecutable(status) {
	return status?.type == "file" && status.uid == 0 &&
		status.perm.user_exec && !status.perm.group_write && !status.perm.other_write;
}

function matchesStockWrapper() {
	const status = stat(wrapper);
	if (!packagedExecutable(status) || status.size != 267)
		return false;

	// This fixed command hashes a root-owned package file. System Log
	// configuration and request values never enter the command.
	const process = popen("/bin/busybox sha256sum /usr/libexec/syslog-wrapper");
	if (!process)
		exit(1);
	const checksum = process.read(65);
	if (process.close() !== 0 || checksum == null)
		exit(1);
	return checksum === stockWrapperDigest + " ";
}

function packageVersion(packagePath) {
	const control = readfile(packagePath + ".control", 4096);
	if (control == null)
		return null;

	const fields = split(control, "\n");
	if (!("Package: logd" in fields) ||
		!("Source: feeds/base/system/ubox" in fields || "Source: package/system/ubox" in fields))
		return null;
	for (let field in fields)
		if (index(field, "Version: ") == 0)
			return substr(field, 9);
	return null;
}

function installedLogdProvider(series, provider) {
	const version = packageVersion(logdPackage);
	const prefix = series == "23.05" ? "2022-08-13-4c7b720b-" : "2024.04.26~85f10530-r";
	const files = readfile(logdPackage + ".list", 4096);
	if (!version || index(version, prefix) != 0 || !files || !(provider in split(files, "\n")))
		return false;

	// Stock installations trust the root-managed package and its
	// executable. A matching firmware copy provides additional proof.
	const firmwarePath = "/rom" + provider;
	if (stat(firmwarePath)?.type == "file" && packageVersion("/rom" + logdPackage) == version) {
		const result = system(["/bin/busybox", "cmp", "-s", firmwarePath, provider], 500);
		if (result === 1)
			return false;
		if (result !== 0)
			exit(1);
	}
	return true;
}

function logdSource(series, path) {
	const resolved = realpath(path);
	const provider = series == "23.05" ? "/sbin/logread" : "/usr/libexec/logread-ubox";
	const status = stat(provider);
	if (resolved != provider || !packagedExecutable(status) || !installedLogdProvider(series, provider))
		return null;
	return { kind: "logd", path, dev: status.dev, inode: status.inode };
}

function wrapperSource() {
	if (!matchesStockWrapper())
		return null;

	const config = cursor();
	if (!config.load("system"))
		exit(1);
	const path = config.get("system", "@system[0]", "log_file");
	if (path != null && path != "") {
		// Only the absolute path selected by UCI is supported. Path data
		// comes from router configuration only.
		if (type(path) != "string" || !match(path, /^\//) || index(path, "\r") >= 0 || index(path, "\n") >= 0)
			return null;
		const status = stat(path);
		if (status?.type == "file")
			return { kind: "file", path, dev: status.dev, inode: status.inode };
	}

	const pathToLogread = stat(logreadPaths[0])?.type == "file" ?
		logreadPaths[0] : logreadPaths[1];
	return logdSource("24.10", pathToLogread);
}

function authorize(conn, sid, series) {
	if (!access(conn, sid, "cgi-io", "exec", "read"))
		return null;

	switch (series) {
	case "23.05":
		if (!access(conn, sid, "ubus", "file", "stat"))
			return null;
		// The 23.05 view chooses the first stat result available to
		// this session. A denied or absent first path does not bind it.
		for (let path in logreadPaths) {
			if (!access(conn, sid, "file", path, "stat") || !stat(path))
				continue;
			if (!access(conn, sid, "file", path + " -e ^", "exec"))
				return null;
			return logdSource(series, path);
		}
		return null;
	case "24.10":
		return access(conn, sid, "file", wrapper, "exec") ? wrapperSource() : null;
	}
	return null;
}

function resolveAgain(series, source) {
	if (series == "23.05" && source?.kind == "logd" &&
		(source.path == logreadPaths[0] || source.path == logreadPaths[1]))
		return logdSource(series, source.path);
	if (series == "24.10")
		return wrapperSource();
	return null;
}

function readAuthorized(series, lines, source) {
	if (type(lines) != "int" || lines < 1 || lines > 2000)
		exit(1);

	const expected = sprintf("%J", source);
	if (!source || sprintf("%J", resolveAgain(series, source)) != expected)
		exit(1);

	let result;
	if (source.kind == "file") {
		// ucode's fs.open() is blocking. Its single-purpose child is
		// supervised here so a concurrent path replacement cannot
		// stall polling before the child checks the opened descriptor.
		result = system([
			"/usr/bin/ucode", "-S", "/usr/libexec/fwlive-log-file.uc", lines,
			source.dev.major, source.dev.minor, source.inode
		], 2000);
	} else {
		result = system([
			"/bin/ubus", "-t", "5", "call", "log", "read",
			sprintf("%J", { lines, stream: false })
		], 5500);
	}

	// The shell retains the result only on success. If the configured
	// source changed during the read, discard the sample and retry.
	if (result !== 0 && (source.kind != "file" || result !== 3))
		exit(1);
	if (sprintf("%J", resolveAgain(series, source)) != expected)
		exit(1);
	// A verified file worker can return 3 with a valid byte-limited sample.
	exit(result);
}

if (ARGV[0] == "read")
	readAuthorized(ARGV[1], int(ARGV[2]), json(stdin)?.source);

return { authorize };

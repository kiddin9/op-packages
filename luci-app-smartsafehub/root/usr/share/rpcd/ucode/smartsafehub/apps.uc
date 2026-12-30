// SPDX-License-Identifier: GPL-3.0-or-later
'use strict';

import * as fs from 'fs';
import { failure, success } from './core.uc';
import { ensure_job, job_state, request_job } from './rpc-jobs.uc';

const CATALOG_FILE = '/tmp/smartsafehub/apps-catalog.json';
const PURCHASED_FILE = '/tmp/smartsafehub/apps-purchased';

function text(value, max_length) {
	return type(value) == 'string' && length(value) <= max_length ? value : '';
}

// Display-only public HTTPS URLs. No credential-bearing / private hosts,
// non-standard ports, whitespace, SVG or scheme-relative content.
function public_https_url(value, image) {
    const url = text(value, 500);
    if (!length(url))
        return '';

    // Icon URLs have a single trusted origin and exact path format. Validate
    // these directly: the generic URL expression must never discard /app-icons/.
    if (image)
        return match(url, /^https:\/\/www\.smartsafehub\.com\/media\/app-icons\/[a-f0-9]{32}\.png$/) != null ? url : '';

    // ucode uses POSIX extended regular expressions, not JavaScript RegExp.
    // Use the POSIX space class instead of \s and avoid non-portable \b.
    if (match(url, /^https:\/\/[a-zA-Z0-9][a-zA-Z0-9.-]*\.[a-zA-Z]{2,}(:443)?(\/[^[:space:]<>"'@#]*)?(\?[^[:space:]<>"'@#]*)?$/) == null ||
        match(url, /^https:\/\/[a-zA-Z0-9.-]*\.(localhost|internal|local)(:443)?(\/|\?|$)/i) != null)
        return '';
    return url;
}

// Only open LuCI pages served by this router. Reject query strings, fragments,
// percent escapes, scheme-relative URLs and path traversal from catalog data.
function luci_web_ui_path(value) {
	if (!text(value, 160) ||
		match(value, /^\/cgi-bin\/luci\/admin\/[a-z0-9_-]+(\/[a-z0-9_-]+)*$/) == null)
		return '';
	return value;
}

// A static launch must be the app's own single directory, never a router
// administration endpoint, escaped URL, query, fragment or another app.
function static_app_id(id) {
	return type(id) == 'string' && match(id, /^[a-z0-9]([a-z0-9-]{0,78}[a-z0-9])?$/) != null &&
		id != 'cgi-bin' && id != 'luci-static' && id != 'luci' && id != 'ubus' && id != 'smartsafehub';
}

export function approved_web_ui(item, id) {
	let path = '';
	let kind = item?.web_ui?.type;
	let pkg = item?.web_ui?.package;
	if (id == 'travelmate') {
		if (item?.web_ui?.type == 'luci' &&
			item?.web_ui?.path == '/cgi-bin/luci/admin/services/travelmate' &&
			item?.web_ui?.package == 'luci-app-travelmate')
			path = '/cgi-bin/luci/admin/services/travelmate';
	}
	else if (id == 'wake-on-lan') {
		if (item?.web_ui?.type == 'luci' &&
			item?.web_ui?.path == '/cgi-bin/luci/admin/services/wol' &&
			item?.web_ui?.package == 'luci-app-wol')
			path = '/cgi-bin/luci/admin/services/wol';
	}
	else if (id == 'jarbis') {
		// Never let an alternate LuCI/static path override Jarbis' fixed
		// internal SmartSafeHub route, even when catalog data changes.
		if (item?.web_ui?.type == 'smartsafehub' &&
			item?.web_ui?.path == '#smarthome' && item?.web_ui?.package == 'jarbis')
			path = '#smarthome';
	}
	else if (id == 'arcdrop') {
		if (item?.web_ui?.type == 'static' &&
			item?.web_ui?.path == '/arcdrop/' &&
			item?.web_ui?.package == 'smartsafehub-app-arcdrop')
			path = '/arcdrop/';
	}
	else if (id == 'retro-arcade') {
		if (item?.web_ui?.type == 'static' &&
			item?.web_ui?.path == '/retro-arcade/' &&
			item?.web_ui?.package == 'smartsafehub-app-retro-arcade')
			path = '/retro-arcade/';
	}
	else if (id == 'network-usage-monitor') {
		// Only catalogs predating web_ui may use the historical fallback.
		if (item?.web_ui == null || (kind == 'luci' &&
			item?.web_ui?.path == '/cgi-bin/luci/admin/services/nlbw/display' && pkg == 'luci-app-nlbwmon')) {
			kind = 'luci';
			pkg = 'luci-app-nlbwmon';
			path = '/cgi-bin/luci/admin/services/nlbw/display';
		}
	}
	else if (kind == 'static') {
		if (static_app_id(id) && item?.web_ui?.path == '/' + id + '/' &&
			(pkg == id || pkg == 'smartsafehub-app-' + id))
			path = item.web_ui.path;
	}
	else if (kind == 'luci')
		path = luci_web_ui_path(item.web_ui.path);
	if (!length(path) || type(item?.packages) != 'array' || length(item.packages) > 32)
		return null;
	for (let pin in item.packages) {
		if (type(pin) == 'object' && pin?.name == pkg)
			return { type: kind, path: path };
	}
	return null;
};

// App IDs Hub reported as purchased. Only labels cards; every install still
// asks Hub, so a missing or stale file cannot permit or block one.
function purchased_apps() {
	const raw = fs.readfile(PURCHASED_FILE);
	const ids = {};
	if (type(raw) != 'string' || length(raw) > 16384)
		return ids;
	for (let id in split(raw, '\n')) {
		if (match(id, /^[a-z0-9][a-z0-9-]{0,79}$/) != null)
			ids[id] = true;
	}
	return ids;
}

// This endpoint is *read-only*. The catalog never supplies executable
// commands, repository URLs or permissions to a package installer. The
// separate privileged installer must revalidate every approval in the future.
export function read_apps_catalog(request) {
	// Never perform an HTTP request on rpcd's event loop. Serve a last-known
	// display-only snapshot while the detached worker updates it atomically.
	if (request?.args?.refresh == true) request_job('catalog');
	else ensure_job('catalog');
	const operation = job_state('catalog');
	const raw = fs.readfile(CATALOG_FILE);
	const pending = operation.phase == 'starting' || operation.phase == 'running';
	if (type(raw) != 'string' || length(raw) < 2) {
		return success({ schema: 1, deviceCode: '', firmwareBuildId: '', channel: '', apps: [],
			ready: false, refreshing: pending, refreshFailed: operation.phase == 'failed' });
	}
	if (length(raw) > 131072) {
		return failure('APPS_CATALOG_INVALID', '앱 목록 데이터가 올바르지 않습니다.');
	}

	let data;
	try {
		data = json(raw);
	}
	catch (e) {
		return failure('APPS_CATALOG_INVALID', '앱 목록을 읽지 못했습니다.');
	}
	if (type(data) != 'object' || data?.schema != 1 || type(data?.apps) != 'array' ||
		length(data.apps) > 100 || !text(data?.device_code, 80) ||
		!text(data?.firmware_build_id, 80)) {
		return failure('APPS_CATALOG_INVALID', '앱 목록 형식이 올바르지 않습니다.');
	}

	// A firmware change invalidates the old catalog before any cards are shown.
	// The ROM metadata takes precedence over writable overlay metadata.
	let metadataRaw = fs.readfile('/rom/usr/share/smartsafehub/firmware.json');
	if (type(metadataRaw) != 'string' || !length(metadataRaw))
		metadataRaw = fs.readfile('/usr/share/smartsafehub/firmware.json');
	if (type(metadataRaw) == 'string' && length(metadataRaw)) {
		let metadata = null;
		try { metadata = json(metadataRaw); } catch (e) { /* reject stale catalog below */ }
		if (metadata == null || metadata?.device_code != data.device_code ||
			metadata?.build_id != data.firmware_build_id ||
			(metadata?.channel ?? 'stable') != (data?.channel ?? 'stable'))
			return success({ schema: 1, deviceCode: '', firmwareBuildId: '', channel: '', apps: [],
				ready: false, refreshing: pending, refreshFailed: operation.phase == 'failed' });
	}
	const purchased = purchased_apps();
	const apps = [];
	for (let item in data.apps) {
		if (type(item) != 'object' || item.runtime != 'router' || item.installer != 'apk') {
			continue;
		}
		const id = text(item?.id, 80);
		const name = text(item?.name, 120);
		if (!length(id) || !length(name) || match(id, /^[a-z0-9][a-z0-9-]{0,79}$/) == null) {
			continue;
		}
		// Only UI copy crosses into the unprivileged browser. All package hashes,
		// permissions and install descriptors remain server-side until an installer
		// with independent verification is implemented.
		push(apps, {
			id: id,
			name: name,
			summary: text(item?.summary, 320),
			description: text(item?.description, 2000),
			category: text(item?.category, 64),
			// An older or unexpected catalog must never imply first-party ownership.
			publisherType: item?.publisher_type == 'first_party' ? 'first_party' : 'third_party',
			developerName: text(item?.developer?.name, 200),
			developerWebsiteUrl: public_https_url(item?.developer?.website_url, false),
			iconImageUrl: public_https_url(item?.icon_image_url, true),
			// An unknown price stays empty; the page must never guess "free".
			pricing: item?.pricing == 'free' || item?.pricing == 'paid' ? item.pricing : '',
			purchased: purchased[id] == true,
			version: text(item?.version, 64),
			webUi: approved_web_ui(item, id),
		});
	}
	return success({
		schema: 1,
		deviceCode: data.device_code,
		firmwareBuildId: data.firmware_build_id,
		channel: text(data?.channel, 16),
		apps: apps,
		ready: true,
		refreshing: pending,
		refreshFailed: operation.phase == 'failed',
	});
};

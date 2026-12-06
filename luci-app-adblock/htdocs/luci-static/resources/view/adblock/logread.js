'use strict';
'require view';
'require poll';
'require rpc';
'require uci';
'require view.adblock.common as Common';

const callLogRead = rpc.declare({
	object: 'log',
	method: 'read',
	params: ['lines', 'stream', 'oneshot'],
	expect: {}
});

const PREF_NEWEST = 'adb-log-newest';
const PREF_WRAP = 'adb-log-wrap';
const PREF_RAW = 'adb-log-raw';

function readPref(key, fallback) {
	try {
		const v = window.localStorage.getItem(key);
		if (v === '1') return true;
		if (v === '0') return false;
	} catch (e) { }
	return fallback;
}

function writePref(key, val) {
	try {
		window.localStorage.setItem(key, val ? '1' : '0');
	} catch (e) { }
}

function translateAction(act) {
	const map = {
		'boot': _('Action: boot'),
		'start': _('Action: start'),
		'reload': _('Action: reload'),
		'restart': _('Action: restart'),
		'stop': _('Action: stop'),
		'suspend': _('Action: suspend'),
		'resume': _('Action: resume'),
		'report': _('Action: report'),
		'search': _('Action: search'),
		'dump': _('Action: dump'),
		'nftreload': _('Action: nftreload'),
		'mail': _('Action: mail')
	};
	return map[act] || act;
}

const LOG_RULES = [
	{
		re: /^blocklist with overall (.+?) blocked domains loaded successfully \((.+)\)$/,
		level: 'ok',
		fn: m => _('Blocklist loaded successfully: %s blocked domains active (%s)').format(m[1], m[2])
	},
	{
		re: /^restrictive jail mode enabled successfully \((.+)\)$/,
		level: 'ok',
		fn: m => _('Restrictive allowlist-only (Jail) mode enabled (%s)').format(m[1])
	},
	{
		re: /^adblock instance started ::: action: ([^,]+), priority: ([^,]+), pid: (\S+)$/,
		level: 'info',
		fn: m => _('Service task started — action: %s, priority: %s, PID: %s').format(translateAction(m[1]), m[2], m[3])
	},
	{
		re: /^adblock is currently disabled, please set the config option 'adb_enabled' to '1' to use this service$/,
		level: 'warn',
		fn: () => _('Adblock is currently disabled; enable it in Overview and click Save & Apply')
	},
	{
		re: /^upstream network ready after (\d+)s boot wait$/,
		level: 'info',
		fn: m => _('Upstream network ready after %ss boot wait, starting rule download').format(m[1])
	},
	{
		re: /^upstream network not ready after (\d+)s boot wait, proceeding with local\/cached lists$/,
		level: 'warn',
		fn: m => _('Upstream network still not ready after %ss boot wait; loading local and cached lists first').format(m[1])
	},
	{
		re: /^some remote feeds were unreachable during boot, scheduling one delayed retry in (\d+)s$/,
		level: 'warn',
		fn: m => _('Some remote rule sources were unreachable during boot; scheduled one automatic retry in %ss').format(m[1])
	},
	{
		re: /^download of '([^']+)' failed, url: (.+), rc: (\S+)$/,
		level: 'warn',
		fn: m => _('Failed to download rule source "%s" (exit code: %s, URL: %s)').format(m[1], m[3], m[2])
	},
	{
		re: /^preparation of '([^']+)' failed, rc: (\S+)$/,
		level: 'warn',
		fn: m => _('Failed to parse or prepare rule source "%s" (exit code: %s)').format(m[1], m[2])
	},
	{
		re: /^available memory \((\d+) MB\) below protection threshold \((\d+) MB\), skipping blocklist load to prevent OOM$/,
		level: 'warn',
		fn: m => _('Available memory (%s MB) is below the protection threshold (%s MB); skipped blocklist loading to prevent OOM').format(m[1], m[2])
	},
	{
		re: /^low memory protection capped blocklist from (\d+) to (\d+) domains \((\d+) MB free, (\d+) DNS instance\(s\), threshold (\d+) MB\)$/,
		level: 'warn',
		fn: m => _('Low memory protection active: capped blocklist from %s to %s domains (%s MB free across %s DNS instance(s), threshold %s MB)').format(m[1], m[2], m[3], m[4], m[5])
	},
	{
		re: /^stripped (\d+) malformed rule line\(s\) before loading into dnsmasq$/,
		level: 'warn',
		fn: m => _('Automatically stripped %s malformed rule line(s) before loading into dnsmasq').format(m[1])
	},
	{
		re: /^stripped (\d+) malformed rule line\(s\) before loading into smartdns$/,
		level: 'warn',
		fn: m => _('Automatically stripped %s malformed rule line(s) before loading into SmartDNS').format(m[1])
	},
	{
		re: /^candidate blocklist failed 'dnsmasq --test' syntax validation, rejecting broken ruleset$/,
		level: 'error',
		fn: () => _('Candidate blocklist failed dnsmasq --test syntax validation; rejected broken ruleset to protect DNS')
	},
	{
		re: /^candidate blocklist failed 'unbound-checkconf' validation, rejecting broken ruleset$/,
		level: 'error',
		fn: () => _('Candidate blocklist failed unbound-checkconf syntax validation; rejected broken ruleset')
	},
	{
		re: /^DNS backend failed with active blocklist, rolling back to empty ruleset to preserve network connectivity$/,
		level: 'error',
		fn: () => _('DNS backend failed to start with active blocklist; automatically rolled back to empty ruleset to preserve network connectivity')
	},
	{
		re: /^dns backend restart with adblock blocklist failed$/,
		level: 'error',
		fn: () => _('DNS backend restart with adblock blocklist failed')
	},
	{
		re: /^dns backend restart in jail mode failed$/,
		level: 'error',
		fn: () => _('DNS backend restart in allowlist-only (Jail) mode failed')
	},
	{
		re: /^no merge input, only header written to (.+)$/,
		level: 'warn',
		fn: m => _('No valid rule entries to merge; wrote empty ruleset to %s').format(m[1])
	},
	{
		re: /^jail mode active without allowlist, blocking all queries$/,
		level: 'warn',
		fn: () => _('Allowlist-only (Jail) mode is active with an empty allowlist; blocking all DNS queries')
	},
	{
		re: /^adblock-related nft rules loaded$/,
		level: 'info',
		fn: () => _('Firewall nftables rules loaded')
	},
	{
		re: /^adblock-related nft rules removed$/,
		level: 'info',
		fn: () => _('Firewall nftables rules removed')
	},
	{
		re: /^failed to validate\/load adblock-related nft rules, skipping firewall rules without interrupting DNS$/,
		level: 'warn',
		fn: () => _('Failed to validate or load firewall nftables rules; skipped firewall rules without interrupting DNS')
	},
	{
		re: /^failed to load adblock-related nft rules$/,
		level: 'error',
		fn: () => _('Failed to load firewall nftables rules')
	},
	{
		re: /^failed to remove adblock-related nft rules$/,
		level: 'error',
		fn: () => _('Failed to remove firewall nftables rules')
	},
	{
		re: /^tcpdump capture starting for interface: ([^,]+), port: ([^,]+), filter: ([^,]+), dir: (.+)$/,
		level: 'info',
		fn: m => _('Started DNS report capture — interface: %s, port: %s, filter: %s, directory: %s').format(m[1], m[2], m[3], m[4])
	},
	{
		re: /^please install the package 'tcpdump' or 'tcpdump-mini' to use the reporting feature$/,
		level: 'warn',
		fn: () => _('Please install tcpdump or tcpdump-mini to use the DNS Report feature')
	},
	{
		re: /^the reporting directory '([^']+)' does not exist\/is not mounted yet, please set 'adb_reportdir' accordingly$/,
		level: 'warn',
		fn: m => _('Report directory "%s" does not exist or is not mounted yet; please check Report Directory settings').format(m[1])
	},
	{
		re: /^the base directory '([^']+)' does not exist\/is not mounted yet, please create the directory or raise the 'adb_triggerdelay' to defer the adblock start$/,
		level: 'error',
		fn: m => _('Working directory "%s" does not exist or is not mounted yet; check Base Directory or increase Trigger Delay').format(m[1])
	},
	{
		re: /^dns backend not found, please set 'adb_dns' manually$/,
		level: 'error',
		fn: () => _('DNS backend not found; please specify DNS Backend manually in Advanced Settings')
	},
	{
		re: /^download utility with SSL support not found, please set 'adb_fetchcmd' manually$/,
		level: 'error',
		fn: () => _('No download utility with SSL/HTTPS support found; please install curl, wget-ssl or libustream-ssl')
	},
	{
		re: /^command '([^']+)'\/'([^']+)' not found$/,
		level: 'error',
		fn: m => _('Required system command "%s" / "%s" was not found').format(m[1], m[2])
	},
	{
		re: /^system libraries not found$/,
		level: 'error',
		fn: () => _('Required OpenWrt system shell libraries were not found')
	},
	{
		re: /^(suspend|resume) adblock service via external DNS bridge$/,
		level: 'info',
		fn: m => m[1] === 'suspend'
			? _('Suspended adblock filtering via external DNS bridge')
			: _('Resumed adblock filtering via external DNS bridge')
	},
	{
		re: /^(suspend|resume) adblock service via local DNS$/,
		level: 'info',
		fn: m => m[1] === 'suspend'
			? _('Suspended adblock filtering via local DNS')
			: _('Resumed adblock filtering via local DNS')
	},
	{
		re: /^failed to load external DNS bridge: (.+)$/,
		level: 'warn',
		fn: m => _('Failed to load external DNS bridge: %s').format(m[1])
	},
	{
		re: /^failed to remove external DNS bridge$/,
		level: 'warn',
		fn: () => _('Failed to remove external DNS bridge')
	},
	{
		re: /^external DNS bridge loaded: (.+)$/,
		level: 'debug',
		fn: m => _('External DNS bridge loaded: %s').format(m[1])
	},
	{
		re: /^external DNS bridge removed$/,
		level: 'debug',
		fn: () => _('External DNS bridge removed')
	},
	{
		re: /^mail successfully sent to '([^']+)'$/,
		level: 'ok',
		fn: m => _('Notification email sent successfully to "%s"').format(m[1])
	},
	{
		re: /^failed to send mail to '([^']+)' with rc '([^']+)'$/,
		level: 'warn',
		fn: m => _('Failed to send notification email to "%s" (exit code: %s)').format(m[1], m[2])
	},
	{
		re: /^msmtp mail daemon not found$/,
		level: 'warn',
		fn: () => _('Mail client msmtp was not found; please install msmtp first')
	},
	{
		re: /^f_passwall_sync ::: synced (dnsmasq|smartdns) instance '([^']+)'$/,
		level: 'debug',
		fn: m => _('PassWall sync: updated %s instance "%s"').format(m[1], m[2])
	},
	{
		re: /^f_dns\s+::: dns: ([^,]+), dns_instance: ([^,]+), dns_user: ([^,]+), dns_dir: ([^,]+), backup_dir: ([^,]+), final_dir: (.+)$/,
		level: 'debug',
		fn: m => _('DNS config — backend: %s, instance: %s, user: %s, DNS dir: %s, backup dir: %s, output dir: %s').format(m[1], m[2], m[3], m[4], m[5], m[6])
	},
	{
		re: /^f_fetch\s+::: update: ([^,]+), cmd: ([^,]+), parm: (.+), etag_parm: (.+), geo_parm: (.+)$/,
		level: 'debug',
		fn: m => _('Downloader config — auto-detected: %s, command: %s, params: %s').format(m[1], m[2], m[3])
	},
	{
		re: /^f_dnsup\s+::: dns: ([^,]+), cache_cmd: ([^,]+), lookup_domain: ([^,]+), restart_rc: ([^,]+), dns_flush: ([^,]+), dns_timeout: ([^,]+), dns_cnt: ([^,]+), nft_rc: ([^,]+), rc: (\S+)$/,
		level: 'debug',
		fn: m => _('DNS healthcheck — backend: %s, probe: %s, restart rc: %s, retries: %s/%ss, final rc: %s').format(m[1], m[3], m[4], m[7], m[6], m[9])
	},
	{
		re: /^f_etag\s+::: feed: ([^,]+), mode: ([^,]+), http_code: ([^,]+), rc: (\S+)$/,
		level: 'debug',
		fn: m => _('ETag check — source: %s, mode: %s, HTTP status: %s, rc: %s').format(m[1], m[2], m[3], m[4])
	},
	{
		re: /^f_list\s+::: name: ([^,]+), mode: ([^,]+), cnt: ([^,]+), in_rc: ([^,]+), out_rc: (\S+)$/,
		level: 'debug',
		fn: m => _('List step — source: %s, stage: %s, count: %s, in rc: %s, out rc: %s').format(m[1], m[2], m[3], m[4], m[5])
	},
	{
		re: /^f_tld\s+::: name: ([^,]+), cnt: ([^,]+), cnt_tld: (\S+)$/,
		level: 'debug',
		fn: m => _('TLD compression — before: %s, after: %s').format(m[2], m[3])
	},
	{
		re: /^adblock-related nft allow rules prepared for external DNS (.+)$/,
		level: 'debug',
		fn: m => _('Prepared nftables unfiltered DNS bypass rules for: %s').format(m[1])
	},
	{
		re: /^adblock-related nft remote allow rules prepared for external DNS (.+) with timeout of (\S+) minutes$/,
		level: 'debug',
		fn: m => _('Prepared nftables temporary remote DNS bypass rules (%s, timeout: %s min)').format(m[1], m[2])
	},
	{
		re: /^adblock-related nft block rules prepared for external DNS (.+)$/,
		level: 'debug',
		fn: m => _('Prepared nftables filtered DNS policy rules for: %s').format(m[1])
	},
	{
		re: /^adblock-related nft local DNS enforcement rules prepared for devices: (.*) and ports: (.*)$/,
		level: 'debug',
		fn: m => _('Prepared nftables local DNS enforcement rules — devices: %s, ports: %s').format(m[1] || '-', m[2] || '-')
	}
];

function formatTimestamp(ms) {
	const d = new Date(ms);
	if (Number.isNaN(d.getTime())) return '';
	const pad = n => String(n).padStart(2, '0');
	return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
}

function classifyFallbackLevel(prio, body) {
	if (typeof prio === 'number') {
		const sev = prio & 7;
		if (sev <= 3) return 'error';
		if (sev === 4) return 'warn';
		if (sev === 7) return 'debug';
	}
	if (/\s:::\s/.test(body) && /^f_/.test(body)) return 'debug';
	if (/\b(failed|error|emerg|not found|rejecting|rolling back)\b/i.test(body)) return 'warn';
	if (/\bsuccessfully\b/i.test(body)) return 'ok';
	return 'info';
}

function parseEntry(entry) {
	const rawMsg = String(entry?.msg || '').trim();
	const ts = formatTimestamp(entry?.time);
	let pid = '';
	let body = rawMsg;

	const prefixMatch = rawMsg.match(/^(?:[a-z0-9_]+\.[a-z0-9_]+\s+)?adblock(?:-[^\s:\[]+)?(?:\[(\d+)\])?:\s*([\s\S]*)$/i);
	if (prefixMatch) {
		pid = prefixMatch[1] || '';
		body = prefixMatch[2].trim();
	}

	let level = null;
	let localized = body;
	for (let i = 0; i < LOG_RULES.length; i++) {
		const rule = LOG_RULES[i];
		const m = body.match(rule.re);
		if (m) {
			level = rule.level;
			localized = rule.fn(m);
			break;
		}
	}

	if (!level) {
		level = classifyFallbackLevel(entry?.priority, body);
	}
	if (typeof entry?.priority === 'number' && (entry.priority & 7) <= 3 && level !== 'error') {
		level = 'error';
	}

	const rawLine = ts ? `[${ts}] ${rawMsg}` : rawMsg;
	return {
		id: entry?.id ?? '',
		ts: ts,
		pid: pid,
		level: level,
		rawMsg: rawMsg,
		rawLine: rawLine,
		text: localized,
		searchBlob: `${ts} ${pid} ${localized} ${rawMsg}`.toLowerCase()
	};
}

function levelMeta(level) {
	switch (level) {
		case 'ok': return { cls: 'is-ok', label: _('Log OK') };
		case 'warn': return { cls: 'is-warn', label: _('Log Warning') };
		case 'error': return { cls: 'is-error', label: _('Log Error') };
		case 'debug': return { cls: 'is-debug', label: _('Log Debug') };
		default: return { cls: 'is-info', label: _('Log Info') };
	}
}

function copyTextFallback(text) {
	if (navigator.clipboard && window.isSecureContext) {
		return navigator.clipboard.writeText(text);
	}
	return new Promise(function (resolve, reject) {
		try {
			const ta = document.createElement('textarea');
			ta.value = text;
			ta.setAttribute('readonly', 'readonly');
			ta.style.position = 'fixed';
			ta.style.top = '-9999px';
			ta.style.opacity = '0';
			document.body.appendChild(ta);
			ta.focus();
			ta.select();
			const ok = document.execCommand('copy');
			document.body.removeChild(ta);
			ok ? resolve() : reject(new Error('execCommand failed'));
		} catch (err) {
			reject(err);
		}
	});
}

return view.extend({
	load: () => Promise.all([uci.load('adblock').catch(() => 0), Common.detectTcpdump()]),

	render: function () {
		Common.syncNav();

		let filterKw = '';
		let activeLevel = 'all';
		let newestFirst = readPref(PREF_NEWEST, true);
		let wrapLines = readPref(PREF_WRAP, true);
		let showRaw = readPref(PREF_RAW, false);
		let paused = false;
		let entries = [];
		let lastSig = '';
		let initialScrolled = false;

		const debugCfg = uci.get('adblock', 'global', 'adb_debug') === '1';

		const getFiltered = () => {
			return entries.filter(item => {
				if (activeLevel === 'warn' && item.level !== 'warn' && item.level !== 'error') return false;
				if (activeLevel === 'info' && item.level !== 'info' && item.level !== 'ok') return false;
				if (activeLevel === 'debug' && item.level !== 'debug') return false;
				if (filterKw && !item.searchBlob.includes(filterKw)) return false;
				return true;
			});
		};

		const updateFilterPills = () => {
			const counts = { all: entries.length, warn: 0, info: 0, debug: 0 };
			entries.forEach(item => {
				if (item.level === 'warn' || item.level === 'error') counts.warn++;
				else if (item.level === 'debug') counts.debug++;
				else counts.info++;
			});

			const pillDefs = [
				['all', _('All'), counts.all],
				['warn', _('Warnings & Errors'), counts.warn],
				['info', _('Normal'), counts.info],
				['debug', _('Debug Logging'), counts.debug]
			];

			pillDefs.forEach(([key, label, cnt]) => {
				const btn = document.getElementById('adb-pill-' + key);
				if (!btn) return;
				btn.textContent = `${label} (${cnt})`;
				btn.classList.toggle('is-active', activeLevel === key);
				btn.classList.toggle('has-alert', key === 'warn' && cnt > 0 && activeLevel !== 'warn');
				if (key === 'debug') {
					btn.style.display = (cnt > 0 || debugCfg || activeLevel === 'debug') ? '' : 'none';
				}
			});
		};

		const renderList = (force) => {
			const listEl = document.getElementById('adb-log-list');
			if (!listEl) return;

			updateFilterPills();

			// Do not clobber active text selection while user is copying text
			if (!force && typeof window.getSelection === 'function') {
				const sel = window.getSelection();
				if (sel && !sel.isCollapsed && sel.anchorNode && listEl.contains(sel.anchorNode)) {
					return;
				}
			}

			const filtered = getFiltered();
			const ordered = newestFirst ? filtered.slice().reverse() : filtered;
			const sig = `${activeLevel}|${filterKw}|${newestFirst ? 1 : 0}|${wrapLines ? 1 : 0}|${showRaw ? 1 : 0}|${ordered.length}|${ordered[0]?.id ?? ''}|${ordered[ordered.length - 1]?.id ?? ''}|${ordered[ordered.length - 1]?.rawMsg ?? ''}`;
			if (!force && sig === lastSig) return;
			lastSig = sig;

			listEl.classList.toggle('is-nowrap', !wrapLines);

			const wasAtBottom = !newestFirst && (
				!initialScrolled ||
				(listEl.scrollHeight - listEl.scrollTop - listEl.clientHeight < 36)
			);

			const countEl = document.getElementById('adb-log-summary');
			if (countEl) {
				countEl.textContent = (filtered.length === entries.length)
					? _('Total %d entries').format(entries.length)
					: _('Showing %d / %d entries').format(filtered.length, entries.length);
			}

			if (ordered.length === 0) {
				const emptyMsg = entries.length === 0
					? _('No adblock logs yet.')
					: _('No matching log entries.');
				listEl.replaceChildren(E('div', { 'class': 'adb-log-empty' }, [emptyMsg]));
				return;
			}

			const frag = document.createDocumentFragment();
			ordered.forEach(item => {
				if (showRaw) {
					frag.appendChild(E('div', {
						'class': `adb-log-row ${levelMeta(item.level).cls}`
					}, [
						E('span', { 'class': 'adb-log-msg' }, [item.rawLine])
					]));
					return;
				}

				const meta = levelMeta(item.level);
				frag.appendChild(E('div', {
					'class': `adb-log-row ${meta.cls}`,
					'title': item.rawLine
				}, [
					E('span', { 'class': 'adb-log-time' }, [item.ts]),
					E('span', { 'class': `adb-log-badge ${meta.cls}` }, [meta.label]),
					E('span', { 'class': 'adb-log-msg' }, [
						item.text,
						item.pid ? E('span', { 'class': 'adb-log-pid' }, [`#${item.pid}`]) : ''
					])
				]));
			});

			listEl.replaceChildren(frag);

			if (newestFirst) {
				if (!initialScrolled) {
					listEl.scrollTop = 0;
					initialScrolled = true;
				}
			} else if (wasAtBottom) {
				listEl.scrollTop = listEl.scrollHeight;
				initialScrolled = true;
			}
		};

		const fetchLogs = (manual) => {
			if (!manual && (paused || document.hidden)) {
				return Promise.resolve();
			}
			const btnRefresh = document.getElementById('adb-btn-refresh');
			if (manual && btnRefresh) btnRefresh.disabled = true;

			return callLogRead(1200, false, true).then(res => {
				if (!document.getElementById('adb-log-list')) return;
				entries = (res?.log ?? [])
					.filter(entry => /\badblock(?:-[^\s:\[]+)?(?:\[\d+\])?:/i.test(entry?.msg || '') || /\badblock[-\[]/i.test(entry?.msg || ''))
					.map(parseEntry);
				renderList(Boolean(manual));
			}).catch(() => { }).finally(() => {
				if (manual && btnRefresh) btnRefresh.disabled = false;
			});
		};

		const pollFn = () => fetchLogs(false);
		this._pollFn = pollFn;
		poll.add(pollFn, 4);

		const onVisChange = () => {
			if (!document.hidden && !paused) {
				fetchLogs(false);
			}
		};
		this._onVisChange = onVisChange;
		document.addEventListener('visibilitychange', onVisChange);

		const makePill = (key, label) => E('button', {
			'id': 'adb-pill-' + key,
			'type': 'button',
			'class': 'adb-pill' + (activeLevel === key ? ' is-active' : ''),
			'click': function () {
				activeLevel = key;
				renderList(true);
			}
		}, [label]);

		const clearSearchBtn = E('button', {
			'type': 'button',
			'class': 'adb-search-clear',
			'style': 'display:none;',
			'title': _('Clear filter'),
			'click': function () {
				const inp = document.getElementById('adb-log-search');
				if (inp) {
					inp.value = '';
					inp.focus();
				}
				filterKw = '';
				clearSearchBtn.style.display = 'none';
				renderList(true);
			}
		}, ['×']);

		const pauseBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button',
			'click': function () {
				paused = !paused;
				pauseBtn.textContent = paused ? _('Resume Refresh') : _('Pause Refresh');
				pauseBtn.classList.toggle('cbi-button-neutral', paused);
				if (!paused) fetchLogs(true);
			}
		}, [_('Pause Refresh')]);

		const copyBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button',
			'click': function () {
				const filtered = getFiltered();
				const ordered = newestFirst ? filtered.slice().reverse() : filtered;
				if (!ordered.length) {
					Common.notify(_('No log entries to copy.'), 'info');
					return;
				}
				const lines = ordered.map(item => showRaw
					? item.rawLine
					: `[${item.ts}] [${levelMeta(item.level).label}] ${item.text}${item.pid ? ' (#' + item.pid + ')' : ''}`
				).join('\n');

				copyTextFallback(lines).then(() => {
					const orig = copyBtn.textContent;
					copyBtn.textContent = _('Copied!');
					window.setTimeout(() => { copyBtn.textContent = orig; }, 1500);
				}).catch(() => {
					Common.notify(_('Unable to copy logs to clipboard.'), 'warning');
				});
			}
		}, [_('Copy Logs')]);

		const makeCheckChip = (label, initial, onChange) => E('label', {
			'class': 'adb-check-chip'
		}, [
			E('input', {
				'type': 'checkbox',
				'checked': initial ? 'checked' : null,
				'change': function (ev) { onChange(Boolean(ev.target.checked)); }
			}),
			E('span', {}, [label])
		]);

		const css = `
			.adb-log-toolbar {
				display: flex;
				justify-content: space-between;
				align-items: center;
				gap: .65em;
				flex-wrap: wrap;
				margin-bottom: .75em;
			}
			.adb-log-left, .adb-log-right {
				display: flex;
				align-items: center;
				gap: .45em;
				flex-wrap: wrap;
			}
			.adb-pill-group {
				display: inline-flex;
				align-items: center;
				gap: .3em;
				flex-wrap: wrap;
			}
			.adb-pill {
				appearance: none;
				border: 1px solid rgba(128, 128, 128, 0.28);
				background: rgba(128, 128, 128, 0.06);
				color: inherit;
				border-radius: 999px;
				padding: .24em .72em;
				font-size: .85em;
				line-height: 1.35;
				cursor: pointer;
				transition: background .15s ease, border-color .15s ease;
				font-variant-numeric: tabular-nums;
			}
			.adb-pill:hover {
				background: rgba(128, 128, 128, 0.14);
			}
			.adb-pill.is-active {
				background: rgba(37, 99, 235, 0.16);
				border-color: rgba(37, 99, 235, 0.55);
				color: #2563eb;
				font-weight: 600;
			}
			.adb-pill.has-alert {
				border-color: rgba(217, 119, 6, 0.55);
				color: #d97706;
			}
			.adb-log-summary {
				font-size: .84em;
				opacity: .68;
				margin-left: .25em;
				font-variant-numeric: tabular-nums;
			}
			.adb-search-wrap {
				position: relative;
				display: inline-flex;
				align-items: center;
			}
			.adb-search-wrap input.cbi-input-text {
				width: 14.5em !important;
				min-width: 11em;
				margin: 0 !important;
				padding-right: 1.8em !important;
			}
			.adb-search-clear {
				position: absolute;
				right: .35em;
				border: none;
				background: transparent;
				color: inherit;
				opacity: .55;
				cursor: pointer;
				font-size: 1.1em;
				line-height: 1;
				padding: .1em .25em;
			}
			.adb-search-clear:hover {
				opacity: .95;
			}
			.adb-check-chip {
				display: inline-flex;
				align-items: center;
				gap: .32em;
				font-size: .86em;
				padding: .2em .45em;
				border-radius: 4px;
				cursor: pointer;
				user-select: none;
				margin: 0 !important;
				white-space: nowrap;
			}
			.adb-check-chip input[type="checkbox"] {
				margin: 0 !important;
				vertical-align: middle;
			}
			#adb-log-list {
				min-height: 440px;
				max-height: 74vh;
				overflow: auto;
				border: 1px solid rgba(128, 128, 128, 0.25);
				border-radius: 6px;
				background: rgba(128, 128, 128, 0.035);
				font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, "Liberation Mono", monospace;
				font-size: 12.5px;
				line-height: 1.55;
			}
			.adb-log-row {
				display: flex;
				align-items: flex-start;
				gap: .65em;
				padding: .36em .75em;
				border-bottom: 1px solid rgba(128, 128, 128, 0.1);
				border-left: 3px solid transparent;
			}
			.adb-log-row:last-child {
				border-bottom: none;
			}
			.adb-log-row:hover {
				background: rgba(128, 128, 128, 0.07);
			}
			.adb-log-row.is-ok {
				border-left-color: #16a34a;
			}
			.adb-log-row.is-warn {
				border-left-color: #d97706;
				background: rgba(217, 119, 6, 0.055);
			}
			.adb-log-row.is-error {
				border-left-color: #dc2626;
				background: rgba(220, 38, 38, 0.075);
			}
			.adb-log-row.is-debug {
				opacity: .82;
			}
			.adb-log-time {
				flex: 0 0 auto;
				opacity: .66;
				white-space: nowrap;
				font-variant-numeric: tabular-nums;
			}
			.adb-log-badge {
				flex: 0 0 auto;
				display: inline-block;
				min-width: 3.1em;
				text-align: center;
				font-size: .82em;
				font-weight: 600;
				line-height: 1.45;
				padding: .05em .42em;
				border-radius: 4px;
				white-space: nowrap;
			}
			.adb-log-badge.is-ok {
				background: rgba(22, 163, 74, 0.15);
				color: #16a34a;
			}
			.adb-log-badge.is-info {
				background: rgba(37, 99, 235, 0.14);
				color: #2563eb;
			}
			.adb-log-badge.is-warn {
				background: rgba(217, 119, 6, 0.16);
				color: #d97706;
			}
			.adb-log-badge.is-error {
				background: rgba(220, 38, 38, 0.16);
				color: #dc2626;
			}
			.adb-log-badge.is-debug {
				background: rgba(128, 128, 128, 0.16);
				opacity: .85;
			}
			.adb-log-msg {
				flex: 1 1 auto;
				min-width: 0;
				word-break: break-word;
				white-space: pre-wrap;
			}
			#adb-log-list.is-nowrap .adb-log-msg {
				white-space: pre;
				word-break: normal;
			}
			.adb-log-pid {
				display: inline-block;
				margin-left: .45em;
				font-size: .86em;
				opacity: .52;
			}
			.adb-log-empty {
				padding: 3.2em 1em;
				text-align: center;
				opacity: .62;
				font-family: system-ui, -apple-system, sans-serif;
				font-size: .95em;
			}
			@media (max-width: 720px) {
				.adb-log-row {
					flex-wrap: wrap;
					gap: .3em .5em;
				}
				.adb-log-msg {
					flex-basis: 100%;
				}
			}
		`;

		return E('div', { 'class': 'cbi-map' }, [
			E('style', {}, [css]),
			E('h2', {}, [_('Log View')]),
			E('div', { 'class': 'cbi-section' }, [
				E('div', { 'class': 'cbi-section-descr', 'style': 'margin-bottom:.65em;' }, [
					_('Real-time adblock service logs with level filtering, keyword search, and hover preview of raw syslog lines.')
				]),
				E('div', { 'class': 'adb-log-toolbar' }, [
					E('div', { 'class': 'adb-log-left' }, [
						E('div', { 'class': 'adb-pill-group' }, [
							makePill('all', _('All')),
							makePill('warn', _('Warnings & Errors')),
							makePill('info', _('Normal')),
							makePill('debug', _('Debug Logging'))
						]),
						E('span', { 'id': 'adb-log-summary', 'class': 'adb-log-summary' }, [''])
					]),
					E('div', { 'class': 'adb-log-right' }, [
						E('div', { 'class': 'adb-search-wrap' }, [
							E('input', {
								'id': 'adb-log-search',
								'type': 'text',
								'class': 'cbi-input-text',
								'spellcheck': 'false',
								'placeholder': _('Filter logs...'),
								'input': function (ev) {
									filterKw = ev.target.value.trim().toLowerCase();
									clearSearchBtn.style.display = filterKw ? '' : 'none';
									renderList(true);
								}
							}),
							clearSearchBtn
						]),
						makeCheckChip(_('Newest first'), newestFirst, function (val) {
							newestFirst = val;
							writePref(PREF_NEWEST, val);
							initialScrolled = false;
							renderList(true);
						}),
						makeCheckChip(_('Wrap lines'), wrapLines, function (val) {
							wrapLines = val;
							writePref(PREF_WRAP, val);
							renderList(true);
						}),
						makeCheckChip(_('Raw syslog'), showRaw, function (val) {
							showRaw = val;
							writePref(PREF_RAW, val);
							renderList(true);
						}),
						pauseBtn,
						copyBtn,
						E('button', {
							'id': 'adb-btn-refresh',
							'type': 'button',
							'class': 'btn cbi-button cbi-button-action',
							'click': () => fetchLogs(true)
						}, [_('Refresh')])
					])
				]),
				E('div', { 'id': 'adb-log-list' }, [
					E('div', { 'class': 'adb-log-empty' }, [_('Loading logs...')])
				])
			])
		]);
	},

	unload: function () {
		if (this._pollFn) {
			poll.remove(this._pollFn);
			this._pollFn = null;
		}
		if (this._onVisChange) {
			document.removeEventListener('visibilitychange', this._onVisChange);
			this._onVisChange = null;
		}
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});

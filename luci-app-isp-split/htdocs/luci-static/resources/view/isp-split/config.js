// SPDX-License-Identifier: LicenseRef-MITNC-1.0
'use strict';
'require view';
'require fs';
'require ui';

/*
 * openwrt-isp-split — OpenClash 风格语义化配置页
 *
 * · 策略下拉菜单全部自动显示为「电信宽带（wan1）」「联通宽带（wan2）」等中文名称；
 * · 非三大运营商集合（如 cernet）统一展示为「兜底流量」；
 * · 分成 3 个标签页：常用设置 / 域名与补段 / 数据源与更多；
 * · 底部粘性保存栏一次性调用 `isp-split conf set-batch` 原子写入。
 */

var CMD = '/usr/sbin/isp-split';
var OVERVIEW_URL = 'admin/network/isp-split/overview';
var WIZARD_URL = 'admin/network/isp-split/wizard';
var CONFIG_URL = 'admin/network/isp-split/config';
var MWAN3_URL = 'admin/network/mwan3';

var ISP_LABELS = {
	chinatelecom: '中国电信', chinanet: '中国电信', telecom: '中国电信',
	unicom_cnc: '中国联通', unicom: '中国联通',
	cmcc: '中国移动', mobile: '中国移动'
};

var ISP_BROADBAND = {
	chinatelecom: '电信宽带', chinanet: '电信宽带', telecom: '电信宽带',
	unicom_cnc: '联通宽带', unicom: '联通宽带',
	cmcc: '移动宽带', mobile: '移动宽带'
};

var BRAND_LOGO = {
	chinatelecom: 'logo-chinatelecom.png', chinanet: 'logo-chinatelecom.png', telecom: 'logo-chinatelecom.png',
	unicom_cnc: 'logo-unicom.png', unicom: 'logo-unicom.png',
	cmcc: 'logo-mobile.png', mobile: 'logo-mobile.png'
};

function clearEl(el) {
	while (el && el.firstChild) el.removeChild(el.firstChild);
}

function logoBox(src) {
	var file = BRAND_LOGO[src];
	if (file) {
		var img = document.createElement('img');
		img.src = L.resource('isp-split/logos/' + file);
		img.alt = ISP_LABELS[src] || _('兜底流量');
		return E('div', { 'class': 'isp-logo-box has-logo' }, [ img ]);
	}
	return E('div', { 'class': 'isp-logo-box' }, [ _('兜底') ]);
}

function run(args) {
	return fs.exec(CMD, args).then(function(res) {
		if (res && res.code) {
			var out = ((res.stdout || '') + (res.stderr || '')).trim();
			throw new Error('isp-split ' + args.join(' ') + ' 失败（退出码 ' + res.code + '）' + (out ? '：' + out : ''));
		}
		return res;
	});
}

function isIPv4(s) {
	if (!/^\d{1,3}(\.\d{1,3}){3}$/.test(s)) return false;
	var p = s.split('.');
	for (var i = 0; i < p.length; i++) if (+p[i] > 255) return false;
	return true;
}

function isCIDR(s) {
	var p = String(s).split('/');
	return p.length === 2 && isIPv4(p[0]) && /^\d{1,2}$/.test(p[1]) && +p[1] >= 0 && +p[1] <= 32;
}

function isDomain(s) {
	return /^[A-Za-z0-9._-]+$/.test(s) && s.charAt(0) !== '.' && s.charAt(s.length - 1) !== '.' && s.indexOf('..') < 0;
}

function errBox() { return E('div', { 'class': 'isp-err' }); }
function setErr(box, msg) {
	if (!box) return;
	box.textContent = msg || '';
	box.classList.toggle('is-on', !!msg);
}

return view.extend({
	load: function() {
		return Promise.all([
			run(['conf', 'get']),
			fs.exec(CMD, ['health', '--json']).catch(function() { return null; }),
			fs.exec(CMD, ['policy-check', '--json']).catch(function() { return null; })
		]);
	},

	render: function(res) {
		var out = (res && res[0] && res[0].stdout) || '';
		var health = null, pcheck = null;
		try { health = JSON.parse(((res[1] && res[1].stdout) || '').trim() || 'null'); } catch (e) {}
		try { pcheck = JSON.parse(((res[2] && res[2].stdout) || '').trim() || 'null'); } catch (e) {}

		var model = {
			mode: 'bind',
			policies: [],
			ifaces: [],
			isp: [],
			dns: [],
			domains: [],
			ipsplit: [],
			/* lc:begin */
			lc: { enable: true, geo: true, provider: 'auto', interval: 60 }
			/* lc:end */
		};

		out.split('\n').forEach(function(line) {
			if (!line || /^\s*#/.test(line)) return;
			var f = line.split('\t');
			if (f[0] === 'dns_mode') model.mode = (f[1] || 'bind').trim();
			else if (f[0] === 'policies') model.policies = (f[1] || '').trim().split(/\s+/).filter(Boolean);
			else if (f[0] === 'ifaces') model.ifaces = (f[1] || '').trim().split(/\s+/).filter(Boolean);
			else if (f[0] === 'isp' && f.length >= 5) model.isp.push({ src: f[1], set: f[2], policy: f[3], enabled: f[4] === '1' });
			else if (f[0] === 'dns' && f.length >= 3) model.dns.push({ policy: f[1], dns: f[2], test: null });
			else if (f[0] === 'domain' && f.length >= 3) model.domains.push({ domain: f[1], policy: f[2] });
			else if (f[0] === 'ipsplit' && f.length >= 3) model.ipsplit.push({ cidr: f[1], policy: f[2] });
			/* lc:begin */
			else if (f[0] === 'line_check_enable') model.lc.enable = (f[1] || '1') === '1';
			else if (f[0] === 'line_check_geo') model.lc.geo = (f[1] || '1') === '1';
			else if (f[0] === 'line_check_provider') model.lc.provider = f[1] || 'auto';
			else if (f[0] === 'line_check_interval') model.lc.interval = parseInt(f[1], 10) || 60;
			/* lc:end */
		});

		model.policies.forEach(function(p) {
			if (!model.dns.some(function(r) { return r.policy === p; }))
				model.dns.push({ policy: p, dns: '', test: null });
		});

		/* 语义化策略显示名：wan_only -> 电信宽带（wan1） */
		var polName = {};
		model.isp.forEach(function(r) {
			if (!polName[r.policy] && ISP_BROADBAND[r.src]) polName[r.policy] = ISP_BROADBAND[r.src];
		});
		var polIface = {};
		((health && health.policies) || []).forEach(function(p) {
			var ms = (p.members || []).filter(function(m) { return +m.pct > 0; });
			if (ms.length) polIface[p.name] = ms[0].iface;
		});
		function friendlyPolicy(pol) {
			var base = polName[pol] || _('兜底出口');
			var ifc = polIface[pol];
			return ifc ? (base + '（' + ifc + '）') : (base + '（' + pol + '）');
		}

		var dirtyDot = E('span', { 'class': 'isp-dot is-ok' });
		var dirtyText = E('span', {}, [ _('已与磁盘配置同步') ]);
		var outPre = E('pre', { 'id': 'cfg-out', 'class': 'isp-out' }, [ _('尚未执行操作') ]);
		var outWrap = E('details', { 'class': 'isp-details' }, [
			E('summary', {}, [ _('查看预检 / 保存输出') ]),
			outPre
		]);

		function markDirty(on) {
			dirtyDot.className = 'isp-dot ' + (on ? 'is-warn' : 'is-ok');
			dirtyText.textContent = on ? _('有未保存的修改') : _('已与磁盘配置同步');
		}

		function showOut(text, kind) {
			outPre.textContent = text || '';
			outPre.className = 'isp-out' + (kind ? ' is-' + kind : '');
			outWrap.open = true;
		}

		function policySelect(val, onChange) {
			var sel = E('select', { 'class': 'isp-select', 'change': function() { onChange(sel.value); markDirty(true); } },
				model.policies.map(function(p) {
					return E('option', { 'value': p, 'selected': p === val ? '' : null }, [ friendlyPolicy(p) ]);
				}));
			if (!model.policies.length)
				sel.appendChild(E('option', { 'value': val || '' }, [ val || _('（无可用宽带策略）') ]));
			return sel;
		}

		/* ---------------- Tab 1：常用设置 ---------------- */

		var ispListEl = E('div', {});
		function renderIsp() {
			clearEl(ispListEl);
			model.isp.forEach(function(r) {
				var chk = E('input', { 'type': 'checkbox', 'checked': r.enabled ? '' : null });
				chk.addEventListener('change', function() { r.enabled = chk.checked; markDirty(true); });
				var dnsRow = model.dns.filter(function(d) { return d.policy === r.policy; })[0];
				var dnsHint = (dnsRow && dnsRow.dns) ? ('DNS ' + dnsRow.dns) : _('跟随默认 DNS');
				var label = ISP_LABELS[r.src] || _('兜底流量');

				ispListEl.appendChild(E('div', { 'class': 'isp-cfg-row', 'title': _('源：') + r.src + ' / ' + _('策略：') + r.policy }, [
					E('div', { 'class': 'isp-cfg-isp' }, [
						logoBox(r.src),
						E('div', {}, [
							E('div', { 'style': 'font-weight:700;font-size:0.9rem;' }, [ label ]),
							E('div', { 'style': 'font-size:0.72rem;color:var(--isp-muted);' }, [ r.set ])
						])
					]),
					policySelect(r.policy, function(v) { r.policy = v; }),
					E('div', { 'style': 'font-size:0.8rem;color:var(--isp-muted);' }, [ dnsHint ]),
					E('label', { 'class': 'isp-switch' }, [ chk, E('i') ])
				]));
			});
		}
		renderIsp();

		var dnsListEl = E('div', {});
		function validateDns(r) {
			if (!r.dns) { setErr(r._e, ''); r._valid = true; return true; }
			if (!isIPv4(r.dns)) { setErr(r._e, _('请输入合法 IPv4 地址')); r._valid = false; return false; }
			setErr(r._e, ''); r._valid = true; return true;
		}
		function renderDns() {
			clearEl(dnsListEl);
			model.dns.forEach(function(r) {
				r._e = errBox();
				var inp = E('input', { 'type': 'text', 'class': 'isp-input', 'value': r.dns, 'placeholder': '223.5.5.5' });
				inp.addEventListener('input', function() { r.dns = inp.value.trim(); validateDns(r); markDirty(true); });
				var resEl = E('div', { 'class': 'isp-test-result' }, [ r.test ? r.test.text : '' ]);
				if (r.test) resEl.className = 'isp-test-result ' + (r.test.ok ? 'is-ok' : 'is-bad');

				dnsListEl.appendChild(E('div', { 'class': 'isp-cfg-domain-row' }, [
					E('div', {}, [ E('strong', {}, [ friendlyPolicy(r.policy) ]), r._e ]),
					inp,
					E('div', {}, [
						E('button', { 'class': 'isp-btn isp-btn-sm', 'click': function() {
							resEl.className = 'isp-test-result'; resEl.textContent = _('测试中…');
							fs.exec(CMD, ['dnstest', r.policy, '--json']).then(function(rr) {
								var d = null;
								try { d = JSON.parse((rr.stdout || '').trim() || 'null'); } catch (e) {}
								r.test = (d && d.ok) ? { ok: true, text: _('可用') } : { ok: false, text: _('无响应') };
								resEl.className = 'isp-test-result ' + (r.test.ok ? 'is-ok' : 'is-bad');
								resEl.textContent = r.test.text;
							});
						} }, [ _('测线') ]),
						resEl
					])
				]));
				validateDns(r);
			});
		}
		renderDns();

		var modeSel = E('select', { 'class': 'isp-select', 'style': 'max-width:300px;', 'change': function() { model.mode = modeSel.value; markDirty(true); } }, [
			E('option', { 'value': 'bind', 'selected': model.mode === 'bind' ? '' : null }, [ _('bind（dnsmasq 绑定接口）') ]),
			E('option', { 'value': 'mark', 'selected': model.mode === 'mark' ? '' : null }, [ _('mark（nft 打标，兼容 OpenClash 接管）') ])
		]);

		var basicPanel = E('div', {}, [
			E('section', { 'class': 'isp-card' }, [
				E('div', { 'class': 'isp-card-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'isp-card-title' }, [ _('运营商出口分配') ]),
						E('div', { 'class': 'isp-card-hint' }, [ _('所有下拉菜单直接显示中文宽带名，告别晦涩的底层策略 ID。') ])
					]),
					E('a', { 'class': 'isp-btn isp-btn-ghost isp-btn-sm', 'href': L.url(MWAN3_URL) }, [ _('管理 mwan3 →') ])
				]),
				ispListEl
			]),
			E('section', { 'class': 'isp-card' }, [
				E('div', { 'class': 'isp-card-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'isp-card-title' }, [ _('多线路 DNS') ]),
						E('div', { 'class': 'isp-card-hint' }, [ _('让每条宽带使用对应运营商 DNS，避免 CDN 跨网绕行。') ])
					])
				]),
				dnsListEl,
				E('div', { 'class': 'isp-btn-row' }, [ E('span', { 'class': 'isp-kpi-unit' }, [ _('出线模式') ]), modeSel ])
			])
		]);

		/* ---------------- Tab 2：域名与补段 ---------------- */

		var domList = E('div', {});
		function validateDom(r) {
			if (!r.domain) { setErr(r._e, ''); r._valid = true; return true; }
			if (!isDomain(r.domain)) { setErr(r._e, _('域名格式不合法')); r._valid = false; return false; }
			setErr(r._e, ''); r._valid = true; return true;
		}
		function renderDom() {
			clearEl(domList);
			model.domains.forEach(function(r, idx) {
				r._e = errBox();
				var inp = E('input', { 'type': 'text', 'class': 'isp-input', 'value': r.domain, 'placeholder': 'bilivideo.com' });
				inp.addEventListener('input', function() { r.domain = inp.value.trim(); validateDom(r); markDirty(true); });
				domList.appendChild(E('div', { 'class': 'isp-cfg-domain-row' }, [
					E('div', {}, [ inp, r._e ]),
					policySelect(r.policy, function(v) { r.policy = v; }),
					E('button', { 'class': 'isp-btn isp-btn-ghost isp-btn-sm', 'click': function() { model.domains.splice(idx, 1); renderDom(); markDirty(true); } }, [ _('删除') ])
				]));
				validateDom(r);
			});
		}
		renderDom();

		var ipList = E('div', {});
		function validateIp(r) {
			if (!r.cidr) { setErr(r._e, ''); r._valid = true; return true; }
			if (!isCIDR(r.cidr)) { setErr(r._e, _('需为 CIDR，如 110.250.0.0/16')); r._valid = false; return false; }
			setErr(r._e, ''); r._valid = true; return true;
		}
		function renderIp() {
			clearEl(ipList);
			model.ipsplit.forEach(function(r, idx) {
				r._e = errBox();
				var inp = E('input', { 'type': 'text', 'class': 'isp-input', 'value': r.cidr, 'placeholder': '110.250.0.0/16' });
				inp.addEventListener('input', function() { r.cidr = inp.value.trim(); validateIp(r); markDirty(true); });
				ipList.appendChild(E('div', { 'class': 'isp-cfg-domain-row' }, [
					E('div', {}, [ inp, r._e ]),
					policySelect(r.policy, function(v) { r.policy = v; }),
					E('button', { 'class': 'isp-btn isp-btn-ghost isp-btn-sm', 'click': function() { model.ipsplit.splice(idx, 1); renderIp(); markDirty(true); } }, [ _('删除') ])
				]));
				validateIp(r);
			});
		}
		renderIp();

		var advPanel = E('div', { 'hidden': '' }, [
			E('section', { 'class': 'isp-card' }, [
				E('div', { 'class': 'isp-card-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'isp-card-title' }, [ _('域名强制走线') ]),
						E('div', { 'class': 'isp-card-hint' }, [ _('遇到个别网站 CDN 调度不准时，指定走哪条宽带。') ])
					]),
					E('button', { 'class': 'isp-btn isp-btn-sm', 'click': function() { model.domains.push({ domain: '', policy: model.policies[0] || '' }); renderDom(); markDirty(true); } }, [ _('+ 添加域名') ])
				]),
				domList
			]),
			E('section', { 'class': 'isp-card' }, [
				E('div', { 'class': 'isp-card-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'isp-card-title' }, [ _('手动补段（优先级最高）') ]),
						E('div', { 'class': 'isp-card-hint' }, [ _('补充公共 IP 库覆盖不到的网段，每次更新后自动重新合并。') ])
					]),
					E('button', { 'class': 'isp-btn isp-btn-sm', 'click': function() { model.ipsplit.push({ cidr: '', policy: model.policies[0] || '' }); renderIp(); markDirty(true); } }, [ _('+ 添加网段') ])
				]),
				ipList
			])
		]);

		/* ---------------- Tab 3：数据源与更多 ---------------- */

		var srcBody = E('tbody', {});
		((health && health.sources) || []).forEach(function(s) {
			var ok = !(s.max_fail && s.fail_days >= s.max_fail) && !(s.fail_days > 0);
			srcBody.appendChild(E('tr', {}, [
				E('td', {}, [ s.label || s.name ]),
				E('td', {}, [ E('span', { 'class': 'isp-tag is-muted' }, [ s.role ]) ]),
				E('td', {}, [ s.jaccard != null ? (s.jaccard + '%') : '—' ]),
				E('td', {}, [ E('span', { 'class': 'isp-tag ' + (s.status === 'disabled' ? 'is-muted' : (ok ? 'is-ok' : 'is-warn')) }, [ s.status === 'disabled' ? _('停用') : (ok ? _('正常') : _('异常')) ]) ])
			]));
		});

		var moreKids = [];
		/* lc:begin */
		var lcEn = E('input', { 'type': 'checkbox', 'checked': model.lc.enable ? '' : null });
		lcEn.addEventListener('change', function() { model.lc.enable = lcEn.checked; markDirty(true); });
		var lcGeo = E('input', { 'type': 'checkbox', 'checked': model.lc.geo ? '' : null });
		lcGeo.addEventListener('change', function() { model.lc.geo = lcGeo.checked; markDirty(true); });
		var lcProv = E('select', { 'class': 'isp-select', 'style': 'max-width:180px;', 'change': function() { model.lc.provider = lcProv.value; markDirty(true); } }, [
			E('option', { 'value': 'auto', 'selected': model.lc.provider === 'auto' ? '' : null }, [ 'auto' ]),
			E('option', { 'value': 'baidu', 'selected': model.lc.provider === 'baidu' ? '' : null }, [ 'baidu (HTTPS)' ]),
			E('option', { 'value': 'ip-api', 'selected': model.lc.provider === 'ip-api' ? '' : null }, [ 'ip-api (HTTP)' ]),
			E('option', { 'value': 'off', 'selected': model.lc.provider === 'off' ? '' : null }, [ 'off' ])
		]);
		var lcInt = E('input', { 'type': 'number', 'class': 'isp-input', 'style': 'max-width:120px;', 'min': '15', 'max': '3600', 'value': String(model.lc.interval || 60) });
		lcInt.addEventListener('input', function() { model.lc.interval = parseInt(lcInt.value, 10) || 60; markDirty(true); });

		moreKids.push(E('section', { 'class': 'isp-card' }, [
			E('h3', { 'class': 'isp-card-title' }, [ _('可选探测与隐私') ]),
			E('div', { 'class': 'isp-kv-list' }, [
				E('div', { 'class': 'isp-kv-row' }, [ E('span', { 'class': 'isp-kv-k' }, [ _('启用探测功能') ]), E('label', { 'class': 'isp-switch' }, [ lcEn, E('i') ]) ]),
				E('div', { 'class': 'isp-kv-row' }, [ E('span', { 'class': 'isp-kv-k' }, [ _('查询出口归属地（仅发送公网 IP）') ]), E('label', { 'class': 'isp-switch' }, [ lcGeo, E('i') ]) ]),
				E('div', { 'class': 'isp-kv-row' }, [ E('span', { 'class': 'isp-kv-k' }, [ _('归属地接口') ]), lcProv ]),
				E('div', { 'class': 'isp-kv-row' }, [ E('span', { 'class': 'isp-kv-k' }, [ _('最小间隔（秒）') ]), lcInt ])
			]),
			E('div', { 'class': 'isp-card-hint' }, [ _('关闭归属地只停止归属地查询；出口 IP 回显、STUN 与延迟探测仍会发出。') ])
		]));
		/* lc:end */

		moreKids.push(E('section', { 'class': 'isp-card' }, [
			E('h3', { 'class': 'isp-card-title' }, [ _('IP 数据源（只读）') ]),
			E('table', { 'class': 'isp-table' }, [
				E('thead', {}, [ E('tr', {}, [ E('th', {}, [_('源')]), E('th', {}, [_('角色')]), E('th', {}, [_('一致性')]), E('th', {}, [_('状态')]) ]) ]),
				srcBody
			])
		]));

		var morePanel = E('div', { 'hidden': '' }, moreKids);

		/* 标签切换 */
		var panels = [ basicPanel, advPanel, morePanel ];
		var tabBtns = [];
		var tabBar = E('div', { 'class': 'isp-seg', 'style': 'margin-bottom:16px;' }, [ _('常用设置'), _('域名与补段'), _('数据源与更多') ].map(function(label, i) {
			var btn = E('button', { 'class': 'isp-seg-btn' + (i === 0 ? ' is-active' : ''), 'click': function() {
				tabBtns.forEach(function(b, j) { b.classList.toggle('is-active', j === i); });
				panels.forEach(function(p, j) { if (j === i) p.removeAttribute('hidden'); else p.setAttribute('hidden', ''); });
			} }, [ label ]);
			tabBtns.push(btn);
			return btn;
		}));

		function batchArgs(op) {
			var args = [ 'conf', op,
				'isp_table', model.isp.map(function(r) { return r.src + ':' + r.set + ':' + r.policy + ':' + (r.enabled ? '1' : '0'); }).join('|'),
				'dns_table', model.dns.filter(function(r) { return r.dns; }).map(function(r) { return r.policy + ':' + r.dns; }).join('|'),
				'domain_split', model.domains.filter(function(r) { return r.domain; }).map(function(r) { return r.domain + ':' + r.policy; }).join('|'),
				'ip_split', model.ipsplit.filter(function(r) { return r.cidr; }).map(function(r) { return r.cidr + ':' + r.policy; }).join('|'),
				'dns_mode', model.mode
			];
			/* lc:begin */
			args.push(
				'line_check_enable', model.lc.enable ? '1' : '0',
				'line_check_geo', model.lc.geo ? '1' : '0',
				'line_check_provider', model.lc.provider,
				'line_check_interval', String(Math.max(15, Math.min(3600, model.lc.interval || 60)))
			);
			/* lc:end */
			return args;
		}

		function validateAll() {
			var ok = true;
			model.dns.forEach(function(r) { ok = validateDns(r) && ok; });
			model.domains.forEach(function(r) { ok = validateDom(r) && ok; });
			model.ipsplit.forEach(function(r) { ok = validateIp(r) && ok; });
			return ok;
		}

		function save(apply) {
			if (!validateAll()) {
				showOut(_('保存取消：请先修正标红的输入项。'), 'bad');
				return;
			}
			var logs = [];
			run(batchArgs('set-batch')).then(function(r) {
				logs.push(((r.stdout || '') + (r.stderr || '')).trim() || _('已原子保存'));
				if (!apply) return null;
				return run(['wire']).then(function() { return run(['apply']); }).then(function() { return run(['dns']); });
			}).then(function() {
				markDirty(false);
				showOut(logs.filter(Boolean).join('\n\n'), 'ok');
				ui.addNotification(null, E('p', {}, [ apply ? _('已原子保存并生效') : _('已原子保存') ]), 'info');
			}).catch(function(e) {
				showOut(String(e), 'bad');
				ui.addNotification(null, E('p', {}, [ _('保存失败：') + String(e) ]), 'danger');
			});
		}

		/* mwan3 缺失成员提醒条 */
		var policyBanner = E('div', { 'class': 'isp-banner-wrap' });
		if (pcheck && pcheck.ok === false) {
			var bad = (pcheck.policies || []).filter(function(p) { return !p.ok; });
			var badText = bad.map(function(p) { return friendlyPolicy(p.name); }).join('、');
			policyBanner.appendChild(E('div', { 'class': 'isp-banner' }, [
				E('div', { 'class': 'isp-banner-msg' }, [
					E('strong', {}, [ _('尚未绑定宽带：') + badText ]),
					E('div', {}, [ _('请先绑定对应宽带出口，分流规则才能生效。') ])
				]),
				E('button', { 'class': 'isp-btn isp-btn-primary', 'click': function() {
					ui.showModal(_('确认自动绑定宽带？'), [
						E('p', {}, [ _('将按顺序自动把 ') + badText + _(' 绑定到可用宽带接口。') ]),
						E('div', { 'class': 'right' }, [
							E('button', { 'class': 'isp-btn', 'click': ui.hideModal }, [ _('取消') ]),
							' ',
							E('button', { 'class': 'isp-btn isp-btn-primary', 'click': function() {
								ui.hideModal();
								run(['init', '--assume-yes']).then(function() { window.location.reload(); });
							} }, [ _('确认绑定') ])
						])
					]);
				} }, [ _('一键自动绑定') ])
			]));
		}

		return E('div', { 'class': 'isp-app' }, [
			E('link', { 'rel': 'stylesheet', 'href': L.resource('isp-split/isp-split.css') }),

			E('header', { 'class': 'isp-topbar' }, [
				E('div', { 'class': 'isp-brand' }, [
					E('div', { 'class': 'isp-brand-mark' }, [ 'ISP' ]),
					E('div', {}, [
						E('h2', { 'class': 'isp-brand-title' }, [ _('分流配置') ]),
						E('div', { 'class': 'isp-brand-sub' }, [ _('所有更改将通过一次原子写入保存，校验失败不改动原配置') ])
					])
				]),
				E('div', { 'class': 'isp-nav-group' }, [
					E('div', { 'class': 'isp-seg' }, [
						E('a', { 'class': 'isp-seg-btn', 'href': L.url(OVERVIEW_URL) }, [ _('总览') ]),
						E('a', { 'class': 'isp-seg-btn', 'href': L.url(WIZARD_URL) }, [ _('快速引导') ]),
						E('a', { 'class': 'isp-seg-btn is-active', 'href': L.url(CONFIG_URL) }, [ _('配置') ])
					])
				])
			]),

			policyBanner,
			tabBar,
			basicPanel,
			advPanel,
			morePanel,

			E('div', { 'class': 'isp-savebar' }, [
				E('div', { 'class': 'isp-savebar-status' }, [ dirtyDot, dirtyText ]),
				E('div', { 'class': 'isp-savebar-actions' }, [
					E('button', { 'class': 'isp-btn', 'click': function() {
						if (!validateAll()) return;
						run(batchArgs('preview')).then(function(r) {
							showOut(((r.stdout || '') + (r.stderr || '')).trim() || '(预检通过)', 'ok');
						}).catch(function(e) { showOut(String(e), 'bad'); });
					} }, [ _('预检') ]),
					E('button', { 'class': 'isp-btn', 'click': function() { save(false); } }, [ _('仅保存') ]),
					E('button', { 'class': 'isp-btn isp-btn-success', 'click': function() { save(true); } }, [ _('保存并生效') ])
				])
			]),

			outWrap
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});

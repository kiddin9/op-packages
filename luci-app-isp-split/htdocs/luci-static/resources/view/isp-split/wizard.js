// SPDX-License-Identifier: LicenseRef-MITNC-1.0
'use strict';
'require view';
'require fs';
'require ui';

/*
 * openwrt-isp-split — OpenClash 风格语义化 3 步快速引导
 *
 * 1) 环境检查：人话清单展示冲突/提示，细节折叠进 <details>；
 * 2) 认领你的宽带：直接问“哪条宽带是电信/联通/移动？”，不再暴露 wan_only 等晦涩词；
 * 3) 一键启用：首次默认推荐 sync（下载 + 写规则 + 重载 mwan3）。
 */

var CMD = '/usr/sbin/isp-split';
var STATE_FILE = '/etc/isp-split/state/wizard.json';
var STATE_SCHEMA = 1;
var OVERVIEW_URL = 'admin/network/isp-split/overview';
var WIZARD_URL = 'admin/network/isp-split/wizard';
var CONFIG_URL = 'admin/network/isp-split/config';
var MWAN3_URL = 'admin/network/mwan3';
var DOCTOR_TTL_MS = 600 * 1000;
var DOCTOR_CACHE_KEY = 'isp-split.doctor.v1';
var DONE_REDIRECT_MS = 3500;

var STEPS = [
	{ key: 'check', title: '环境检查', hint: '确认无冲突' },
	{ key: 'bind', title: '认领你的宽带', hint: '选哪条是电信/联通' },
	{ key: 'live', title: '一键启用', hint: '下载 IP 库并生效' }
];

var WIZ = {
	doctor: [ 'doctor', '--json' ],
	conf_get: [ 'conf', 'get' ],
	policy_check: [ 'policy-check', '--json' ],
	init: [ 'init' ],
	bootstrap_apply: [ 'bootstrap', '--apply' ],
	rollback_list: [ 'bootstrap', '--rollback' ],
	rollback_yes: [ 'bootstrap', '--rollback', '--yes' ],
	plan: [ 'plan' ],
	wire: [ 'wire' ],
	apply: [ 'apply' ],
	sync: [ 'sync' ]
};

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

var ISP_DESC = {
	chinatelecom: '访问电信网站 / 游戏',
	unicom_cnc: '访问联通网站 / 视频',
	cmcc: '建议选延迟更低的线路'
};

var BRAND_LOGO = {
	chinatelecom: 'logo-chinatelecom.png', chinanet: 'logo-chinatelecom.png', telecom: 'logo-chinatelecom.png',
	unicom_cnc: 'logo-unicom.png', unicom: 'logo-unicom.png',
	cmcc: 'logo-mobile.png', mobile: 'logo-mobile.png'
};

/* lc:begin */
var LC_AVAILABLE = true;
var LC_PAGE_URL = 'admin/network/isp-split/linecheck';
/* lc:end */
if (typeof LC_AVAILABLE === 'undefined') {
	var LC_AVAILABLE = false;
	var LC_PAGE_URL = '';
}

function parseJsonStr(s) {
	try {
		var v = JSON.parse(String(s || '').trim() || 'null');
		return (v && typeof v === 'object') ? v : null;
	} catch (e) { return null; }
}

function clearEl(el) {
	while (el && el.firstChild) el.removeChild(el.firstChild);
}

function nowSec() { return Math.floor(Date.now() / 1000); }

function fmtTime(sec) {
	sec = +sec || 0;
	if (!sec) return '—';
	var d = new Date(sec * 1000);
	var p = function(n) { return (n < 10 ? '0' : '') + n; };
	return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) + ' ' + p(d.getHours()) + ':' + p(d.getMinutes());
}

function normalizeState(raw) {
	var s = raw && typeof raw === 'object' ? raw : {};
	var step = parseInt(s.step, 10);
	if (isNaN(step) || step < 0 || step >= STEPS.length) step = 0;
	/* 半截写入（done=1 但没有 done_at）按未完成处理，避免刷新后误显示“已完成” */
	var done = (s.done && (+s.done_at || 0)) ? 1 : 0;
	return { schema: STATE_SCHEMA, step: step, done: done, started: +s.started || 0, updated: +s.updated || 0, done_at: +s.done_at || 0 };
}

function logoBox(src) {
	var file = BRAND_LOGO[src];
	if (file) {
		var img = document.createElement('img');
		img.src = L.resource('isp-split/logos/' + file);
		img.alt = ISP_LABELS[src] || src;
		return E('div', { 'class': 'isp-logo-box has-logo' }, [ img ]);
	}
	return E('div', { 'class': 'isp-logo-box' }, [ _('兜底') ]);
}

function parseConfGet(out) {
	var data = { ifaces: [], policies: [], isp: [] };
	String(out || '').split('\n').forEach(function(line) {
		if (!line || /^\s*#/.test(line)) return;
		var f = line.split('\t');
		if (f[0] === 'ifaces') data.ifaces = (f[1] || '').trim().split(/\s+/).filter(Boolean);
		else if (f[0] === 'policies') data.policies = (f[1] || '').trim().split(/\s+/).filter(Boolean);
		else if (f[0] === 'isp' && f.length >= 5)
			data.isp.push({ src: f[1], set: f[2], policy: f[3], enabled: f[4] === '1' });
	});
	return data;
}

return view.extend({
	load: function() {
		return fs.read(STATE_FILE).then(parseJsonStr).catch(function() { return null; });
	},

	render: function(loaded) {
		var self = this;
		this.state = normalizeState(loaded);
		this.doctor = null;
		this.doctorErr = null;
		this.doctorBusy = false;
		this.confData = null;
		this.policyCheck = null;
		this.selectedBinds = {};
		this.busy = false;
		this._redirectTimer = null;

		this.heroTitle = E('span', {}, [ _('快速引导') ]);
		this.navBox = E('div', { 'class': 'wz-steps' });
		this.bannerBox = E('div', { 'class': 'isp-banner-wrap' });
		this.body = E('div', {});
		this.note = E('div', { 'class': 'wz-note' });
		this.out = E('pre', { 'id': 'wz-out', 'class': 'isp-out' }, [ _('尚未执行命令') ]);
		this.outWrap = E('details', { 'class': 'isp-details' }, [
			E('summary', {}, [ _('查看命令输出与技术详情') ]),
			this.out
		]);

		this.prevBtn = E('button', { 'class': 'isp-btn', 'click': function() { self.goStep(self.state.step - 1); } }, [ _('← 上一步') ]);
		this.nextBtn = E('button', { 'class': 'isp-btn isp-btn-primary', 'click': function() { self.next(); } }, [ _('下一步 →') ]);
		this.rollbackBtn = E('button', { 'class': 'isp-btn isp-btn-danger isp-btn-sm', 'click': function() { self.rollbackFlow(); } }, [ _('撤销引导骨架') ]);

		var container = E('div', { 'class': 'isp-app' }, [
			E('link', { 'rel': 'stylesheet', 'href': L.resource('isp-split/isp-split.css') }),

			E('header', { 'class': 'isp-topbar' }, [
				E('div', { 'class': 'isp-brand' }, [
					E('div', { 'class': 'isp-brand-mark' }, [ 'ISP' ]),
					E('div', {}, [
						E('h2', { 'class': 'isp-brand-title' }, [ this.heroTitle ]),
						E('div', { 'class': 'isp-brand-sub' }, [ _('只需 3 步完成分流：环境检查 → 认领你的宽带 → 一键启用') ])
					])
				]),
				E('div', { 'class': 'isp-nav-group' }, [
					E('div', { 'class': 'isp-seg' }, [
						E('a', { 'class': 'isp-seg-btn', 'href': L.url(OVERVIEW_URL) }, [ _('总览') ]),
						E('a', { 'class': 'isp-seg-btn is-active', 'href': L.url(WIZARD_URL) }, [ _('快速引导') ]),
						E('a', { 'class': 'isp-seg-btn', 'href': L.url(CONFIG_URL) }, [ _('配置') ])
					])
				])
			]),

			this.bannerBox,
			this.navBox,
			this.body,
			this.note,

			E('div', { 'class': 'wz-footer' }, [
				E('div', { 'class': 'wz-footer-left' }, [ this.prevBtn, this.nextBtn ]),
				E('div', { 'class': 'wz-footer-right' }, [ this.rollbackBtn ])
			]),

			this.outWrap
		]);

		if (this.state.done) this.paintDone();
		else this.paintStep();

		return container;
	},

	saveState: function() {
		var st = { schema: STATE_SCHEMA, step: this.state.step, done: this.state.done ? 1 : 0, started: this.state.started || nowSec(), updated: nowSec(), done_at: this.state.done_at || 0 };
		this.state = st;
		return fs.write(STATE_FILE, JSON.stringify(st) + '\n').catch(function(err) {
			ui.addNotification(null, E('p', {}, [ _('保存向导进度失败：') + String(err) ]), 'warning');
		});
	},

	startOver: function() {
		var self = this;
		if (this._redirectTimer) { window.clearTimeout(this._redirectTimer); this._redirectTimer = null; }
		this.state = normalizeState({ step: 0, done: 0, started: nowSec(), done_at: this.state.done_at });
		this.doctor = null; this.confData = null; this.policyCheck = null;
		return this.saveState().then(function() { self.heroTitle.textContent = _('快速引导'); self.paintStep(); });
	},

	doctorFailed: function() {
		var checks = (this.doctor && this.doctor.checks) || [];
		for (var i = 0; i < checks.length; i++) if (checks[i].status === 'fail') return true;
		return false;
	},

	isInitialized: function() {
		var mw = (this.doctor && this.doctor.host && this.doctor.host.mwan3) || {};
		return !!(mw.installed && mw.nft && mw.table);
	},

	gateBlocked: function() {
		var gate = this.doctor && this.doctor.gate;
		if (!gate || gate.can_wire !== false) return false;
		return this.isInitialized();
	},

	canProceed: function() {
		if (this.state.step !== 0) return true;
		return !!(this.doctor && !this.doctorFailed() && !this.gateBlocked());
	},

	next: function() {
		if (this.state.step >= STEPS.length - 1) return;
		if (!this.canProceed()) {
			ui.addNotification(null, E('p', {}, [ _('请先处理标红冲突项后再继续。') ]), 'danger');
			return;
		}
		this.goStep(this.state.step + 1);
	},

	goStep: function(n) {
		if (this._redirectTimer) { window.clearTimeout(this._redirectTimer); this._redirectTimer = null; }
		this.state.step = Math.max(0, Math.min(STEPS.length - 1, n));
		this.saveState();
		this.paintStep();
	},

	paintNav: function() {
		var self = this;
		clearEl(this.navBox);
		STEPS.forEach(function(s, i) {
			var done = self.state.done || i < self.state.step;
			var current = !self.state.done && i === self.state.step;
			var cls = 'wz-step' + (done ? ' is-done' : '') + (current ? ' is-current' : '');
			self.navBox.appendChild(E('button', {
				'class': cls,
				'disabled': (i > self.state.step && !self.state.done) ? '' : null,
				'click': function() { if (i <= self.state.step || self.state.done) self.goStep(i); }
			}, [
				E('span', { 'class': 'wz-step-no' }, [ done ? '✓' : String(i + 1) ]),
				E('div', {}, [
					E('div', { 'class': 'wz-step-title' }, [ (i + 1) + '. ' + s.title ]),
					E('div', { 'class': 'wz-step-hint' }, [ s.hint ])
				])
			]));
		});

		var setHidden = function(el, hide) {
			if (hide) el.setAttribute('hidden', '');
			else el.removeAttribute('hidden');
		};
		setHidden(this.prevBtn, !(this.state.step > 0 && !this.state.done));
		setHidden(this.nextBtn, !(this.state.step < STEPS.length - 1 && !this.state.done));
		this.nextBtn.disabled = !this.canProceed();
		setHidden(this.rollbackBtn, !(this.state.step >= 1 || this.state.done));
	},

	paintBanner: function() {
		clearEl(this.bannerBox);
		if (this.state.step === 0 && this.doctor && this.doctorFailed()) {
			var n = ((this.doctor.summary || {}).conflict) || 0;
			this.bannerBox.appendChild(E('div', { 'class': 'isp-banner is-bad' }, [
				E('div', { 'class': 'isp-banner-msg' }, [
					E('strong', {}, [ _('发现 ') + n + _(' 项会导致分流失效的问题') ]),
					E('div', {}, [ _('按下方建议处理后点击「重新检查」。') ])
				])
			]));
		}
	},

	paintStep: function() {
		clearEl(this.body);
		this.note.textContent = '';
		if (this.state.done) return this.paintDone();
		this.paintNav();
		this.paintBanner();
		if (this.state.step === 0) this.paintCheck();
		else if (this.state.step === 1) this.paintBind();
		else this.paintLive();
		this.paintNav();
	},

	/* ---------------- 1. 环境检查 ---------------- */

	doctorCacheGet: function() {
		try {
			var o = JSON.parse(window.localStorage.getItem(DOCTOR_CACHE_KEY) || 'null');
			if (o && o.t && o.d && (Date.now() - o.t) < DOCTOR_TTL_MS) return o.d;
		} catch (e) {}
		return null;
	},

	doctorCachePut: function(data) {
		try { window.localStorage.setItem(DOCTOR_CACHE_KEY, JSON.stringify({ t: Date.now(), d: data })); } catch (e) {}
	},

	paintCheck: function() {
		var self = this;
		this.checkBox = E('div', { 'class': 'wz-check-list' });
		this.body.appendChild(E('section', { 'class': 'isp-card' }, [
			E('div', { 'class': 'isp-card-head' }, [
				E('div', {}, [
					E('h3', { 'class': 'isp-card-title' }, [ _('环境检查') ]),
					E('div', { 'class': 'isp-card-hint' }, [ _('只读扫描，不会修改路由器配置。') ])
				]),
				E('button', { 'class': 'isp-btn isp-btn-sm', 'click': function() { self.loadDoctor(true); } }, [ _('重新检查') ])
			]),
			this.checkBox
		]));
		if (!this.doctor && !this.doctorErr) this.loadDoctor(false);
		else this.paintCheckResult();
	},

	loadDoctor: function(force) {
		var self = this;
		if (this.doctorBusy) return;
		if (!force) {
			var c = this.doctorCacheGet();
			if (c) { this.doctor = c; this.paintCheckResult(); return; }
		}
		this.doctorBusy = true; this.doctor = null; this.doctorErr = null;
		clearEl(this.checkBox);
		this.checkBox.appendChild(E('div', { 'class': 'isp-empty' }, [ _('正在检查环境，请稍候…') ]));
		this.nextBtn.disabled = true;

		return this.runWizard('doctor').then(function(res) {
			self.doctorBusy = false;
			var d = parseJsonStr(res && res.stdout);
			if (!d) {
				self.doctorErr = (((res && res.stdout) || '') + ((res && res.stderr) || '')).trim() || _('未获取到检查结果');
				self.setOut(self.doctorErr, 'bad');
				self.paintCheckResult();
				return;
			}
			self.doctor = d;
			self.doctorCachePut(d);
			self.setOut(JSON.stringify(d, null, 2), self.doctorFailed() ? 'bad' : '');
			self.paintCheckResult();
		});
	},

	paintCheckResult: function() {
		if (!this.checkBox) return;
		clearEl(this.checkBox);
		if (this.doctorErr) {
			this.checkBox.appendChild(E('div', { 'class': 'isp-empty' }, [ _('检查失败：') + this.doctorErr ]));
			this.paintNav();
			return;
		}
		if (!this.doctor) return;
		var self = this;
		var mw = (this.doctor.host && this.doctor.host.mwan3) || {};
		this.checkBox.appendChild(E('div', { 'class': 'wz-check-row' + (mw.installed && mw.nft ? '' : ' is-bad') }, [
			E('span', { 'class': 'isp-tag ' + (mw.installed && mw.nft ? 'is-ok' : 'is-bad') }, [ mw.installed && mw.nft ? _('正常') : _('异常') ]),
			E('div', {}, [
				E('div', { 'class': 'wz-check-title' }, [ 'mwan3-nft' ]),
				E('div', { 'class': 'wz-check-desc' }, [
					mw.installed && mw.nft
						? (_('已就绪') + (mw.table ? '' : _('（下一步可一键补齐宽带骨架）')))
						: _('未检测到 nftables 版 mwan3（3.6.0+），请先安装后再继续。')
				])
			])
		]));
		(this.doctor.checks || []).forEach(function(c) {
			var st = c.status || 'unknown';
			var rowCls = st === 'fail' ? ' is-bad' : (st === 'warn' ? ' is-warn' : '');
			var tagCls = st === 'fail' ? 'is-bad' : (st === 'warn' ? 'is-warn' : (st === 'ok' ? 'is-ok' : 'is-muted'));
			var tagTxt = st === 'fail' ? _('需处理') : (st === 'warn' ? _('提示') : (st === 'ok' ? _('正常') : _('未知')));
			self.checkBox.appendChild(E('div', { 'class': 'wz-check-row' + rowCls }, [
				E('span', { 'class': 'isp-tag ' + tagCls }, [ tagTxt ]),
				E('div', {}, [
					E('div', { 'class': 'wz-check-title' }, [ c.title || c.id ]),
					E('div', { 'class': 'wz-check-desc' }, [ (c.advice && c.advice !== '无') ? c.advice : _('未发现影响分流的冲突。') ])
				])
			]));
		});
		this.paintBanner();
		this.paintNav();
	},

	/* ---------------- 2. 认领你的宽带（语义化绑定） ---------------- */

	paintBind: function() {
		this.bindArea = E('div', {});
		var links = [ E('a', { 'class': 'isp-btn isp-btn-ghost isp-btn-sm', 'href': L.url(MWAN3_URL) }, [ _('mwan3 设置') ]) ];
		if (LC_AVAILABLE) links.push(E('a', { 'class': 'isp-btn isp-btn-ghost isp-btn-sm', 'href': L.url(LC_PAGE_URL) }, [ _('先测各线路归属 →') ]));

		this.body.appendChild(E('section', { 'class': 'isp-card' }, [
			E('div', { 'class': 'isp-card-head' }, [
				E('div', {}, [
					E('h3', { 'class': 'isp-card-title' }, [ _('你的哪条宽带属于哪家运营商？') ]),
					E('div', { 'class': 'isp-card-hint' }, [ _('选好后访问对应运营商就会自动走那条宽带，无需理解底层策略名。') ])
				]),
				E('div', { 'class': 'isp-nav-group' }, links)
			]),
			this.bindArea
		]));
		if (!this.confData || !this.policyCheck) this.loadBindData();
		else this.paintBindArea();
	},

	loadBindData: function() {
		var self = this;
		clearEl(this.bindArea);
		this.bindArea.appendChild(E('div', { 'class': 'isp-empty' }, [ _('正在读取可用宽带线路…') ]));
		return Promise.all([ this.runWizard('conf_get'), this.runWizard('policy_check') ]).then(function(res) {
			self.confData = parseConfGet(res[0] && res[0].stdout);
			self.policyCheck = parseJsonStr(res[1] && res[1].stdout) || { ok: false, policies: [] };
			self.paintBindArea();
		});
	},

	paintBindArea: function() {
		var self = this;
		clearEl(this.bindArea);
		var conf = this.confData || { ifaces: [], isp: [] };
		var pmap = {};
		((this.policyCheck && this.policyCheck.policies) || []).forEach(function(p) { pmap[p.name] = p; });

		var enabledIsp = conf.isp.filter(function(r) { return r.enabled && ISP_LABELS[r.src]; });
		if (!conf.ifaces.length || !enabledIsp.length) {
			this.bindArea.appendChild(E('div', { 'class': 'isp-banner' }, [
				E('div', { 'class': 'isp-banner-msg' }, [
					E('strong', {}, [ _('尚未检测到可用的 mwan3 宽带接口') ]),
					E('div', {}, [ _('点击右侧按钮自动扫描现有宽带并补齐骨架（不覆盖手动配置）。') ])
				]),
				E('button', { 'class': 'isp-btn isp-btn-primary', 'click': function() { self.applyBootstrap(); } }, [ _('一键补齐骨架') ])
			]));
			return;
		}

		/* 按策略构建“宽带人话名” */
		var polLabel = {};
		enabledIsp.forEach(function(r) {
			if (!polLabel[r.policy] && ISP_BROADBAND[r.src]) polLabel[r.policy] = ISP_BROADBAND[r.src];
		});

		var byPol = {}, polOrder = [];
		enabledIsp.forEach(function(r) {
			if (!byPol[r.policy]) { byPol[r.policy] = []; polOrder.push(r.policy); }
			byPol[r.policy].push(r);
		});

		var grid = E('div', { 'class': 'wz-bind-grid' });
		polOrder.forEach(function(pol, idx) {
			var info = pmap[pol] || { ok: false, detail: '' };
			var items = byPol[pol];
			var primarySrc = items[0].src;
			var title = items.map(function(x) { return ISP_LABELS[x.src] || _('兜底流量'); }).join('、');
			var defaultIface = self.selectedBinds[pol] || conf.ifaces[idx % conf.ifaces.length];
			self.selectedBinds[pol] = defaultIface;

			var sel = E('select', { 'class': 'isp-select', 'change': function() { self.selectedBinds[pol] = sel.value; } },
				conf.ifaces.map(function(ifc, j) {
					var hint = (j === idx ? (polLabel[pol] || _('宽带')) + ' · ' : '') + ifc;
					return E('option', { 'value': ifc, 'selected': ifc === defaultIface ? '' : null }, [ hint ]);
				})
			);

			grid.appendChild(E('div', { 'class': 'wz-bind-card', 'title': _('底层策略：') + pol }, [
				E('div', { 'class': 'wz-bind-head' }, [
					logoBox(primarySrc),
					E('div', { 'style': 'flex:1;min-width:0;' }, [
						E('div', { 'style': 'font-weight:700;font-size:0.94rem;' }, [ title + _(' 流量') ]),
						E('div', { 'style': 'font-size:0.74rem;color:var(--isp-muted);' }, [ ISP_DESC[primarySrc] || _('指定出口宽带') ])
					]),
					E('span', { 'class': 'isp-tag ' + (info.ok ? 'is-ok' : 'is-warn') }, [ info.ok ? _('已绑定') : _('待绑定') ])
				]),
				E('label', {}, [ _('走哪条宽带出去？') ]),
				sel
			]));
		});

		this.bindArea.appendChild(grid);
		this.bindArea.appendChild(E('div', { 'class': 'isp-btn-row' }, [
			E('button', { 'class': 'isp-btn isp-btn-primary', 'click': function() { self.applyBinds(); } }, [ _('保存宽带分配') ]),
			E('button', { 'class': 'isp-btn', 'click': function() { self.applyBootstrap(); } }, [ _('补齐缺失骨架') ])
		]));
	},

	applyBootstrap: function() {
		var self = this;
		return ui.showModal(_('确认补齐 mwan3 骨架？'), [
			E('p', {}, [ _('仅新增缺失项，不覆盖已有手动配置，也不会重载 mwan3。') ]),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'isp-btn', 'click': ui.hideModal }, [ _('取消') ]),
				' ',
				E('button', { 'class': 'isp-btn isp-btn-primary', 'click': function() {
					ui.hideModal();
					return self.runBusy('bootstrap_apply', _('正在补齐骨架…'), function(r) {
						if (!r || !r.code) self.loadBindData();
					});
				} }, [ _('确认补齐') ])
			])
		]);
	},

	applyBinds: function() {
		var self = this;
		var extra = [], summary = [];
		Object.keys(this.selectedBinds).forEach(function(pol) {
			var ifc = self.selectedBinds[pol];
			if (/^[A-Za-z0-9_-]+$/.test(pol) && /^[A-Za-z0-9_-]+$/.test(ifc)) {
				extra.push('--bind', pol + '=' + ifc);
				summary.push(pol + ' → ' + ifc);
			}
		});
		if (!summary.length) return;
		return ui.showModal(_('确认保存宽带分配？'), [
			E('p', {}, [ _('将把以下运营商宽带分配写入 mwan3：') ]),
			E('ul', {}, summary.map(function(l) { return E('li', {}, [ l ]); })),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'isp-btn', 'click': ui.hideModal }, [ _('取消') ]),
				' ',
				E('button', { 'class': 'isp-btn isp-btn-primary', 'click': function() {
					ui.hideModal();
					return self.runWizard('init', extra).then(function(res) {
						var out = (((res && res.stdout) || '') + ((res && res.stderr) || '')).trim();
						var code = (res && res.code != null) ? res.code : 0;
						self.setOut(out || '(已完成)', code ? 'bad' : 'ok');
						self.note.className = 'wz-note ' + (code ? 'is-bad' : 'is-ok');
						self.note.textContent = code ? _('保存失败，请查看详情。') : _('已保存！点击「下一步 →」下载 IP 库并生效。');
						if (!code) self.loadBindData();
					});
				} }, [ _('确认写入') ])
			])
		]);
	},

	/* ---------------- 3. 一键启用 ---------------- */

	paintLive: function() {
		var self = this;
		var ack = E('input', { 'type': 'checkbox', 'id': 'wz-sync-ack' });
		var syncBtn = E('button', {
			'class': 'isp-btn isp-btn-success',
			'disabled': '',
			'click': function() { if (ack.checked) self.syncFlow(); }
		}, [ _('立即下载并启用') ]);
		ack.addEventListener('change', function() { syncBtn.disabled = !ack.checked; });

		this.body.appendChild(E('section', { 'class': 'isp-card' }, [
			E('h3', { 'class': 'isp-card-title' }, [ _('下载 IP 库并启用分流') ]),
			E('div', { 'class': 'isp-card-hint' }, [ _('最后一步，生效时网络会短暂闪断 1–3 秒。') ]),
			E('div', { 'class': 'wz-launch-grid' }, [
				E('div', { 'class': 'wz-launch-card is-recommended' }, [
					E('h4', {}, [ _('一键下载并启用'), E('span', { 'class': 'isp-tag is-ok' }, [ _('首次推荐') ]) ]),
					E('p', {}, [ _('自动下载最新电信/联通/移动 IP 库，写入规则并重载 mwan3。') ]),
					E('label', { 'class': 'wz-ack' }, [ ack, E('span', {}, [ _('我知道会短暂断流 1–3 秒') ]) ]),
					E('div', { 'class': 'isp-btn-row' }, [ syncBtn ])
				]),
				E('div', { 'class': 'wz-launch-card' }, [
					E('h4', {}, [ _('仅应用本地数据') ]),
					E('p', {}, [ _('不重新下载 IP 库，仅适合以前已同步过、刚调整完宽带分配的用户。') ]),
					E('div', { 'class': 'isp-btn-row' }, [
						E('button', { 'class': 'isp-btn', 'click': function() { self.runBusy('plan', _('正在预演…')); } }, [ _('预演') ]),
						E('button', { 'class': 'isp-btn isp-btn-primary', 'click': function() { self.enableFlow(); } }, [ _('直接启用') ])
					])
				])
			])
		]));
	},

	enableFlow: function() {
		var self = this;
		return ui.showModal(_('确认应用本地数据？'), [
			E('p', {}, [ _('将写入规则并重载 mwan3（短暂断流 1–3 秒）。') ]),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'isp-btn', 'click': ui.hideModal }, [ _('取消') ]),
				' ',
				E('button', { 'class': 'isp-btn isp-btn-primary', 'click': function() {
					ui.hideModal();
					return self.runBusy('wire', _('正在写入规则…'), function(r1) {
						if (r1 && r1.code) return;
						return self.runBusy('apply', _('正在应用集合…'), function(r2) {
							if (!r2 || !r2.code) return self.finish();
						});
					});
				} }, [ _('确认启用') ])
			])
		]);
	},

	syncFlow: function() {
		var self = this;
		return ui.showModal(_('确认一键下载并启用？'), [
			E('p', {}, [ _('将依次下载最新 IP 库、写入规则并重载 mwan3（短暂断流 1–3 秒）。') ]),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'isp-btn', 'click': ui.hideModal }, [ _('取消') ]),
				' ',
				E('button', { 'class': 'isp-btn isp-btn-success', 'click': function() {
					ui.hideModal();
					return self.runBusy('sync', _('正在下载数据并启用分流，请稍候…'), function(res) {
						if (!res || !res.code) return self.finish();
					});
				} }, [ _('确认开始') ])
			])
		]);
	},

	finish: function() {
		var self = this;
		this.state.done = 1;
		this.state.done_at = nowSec();
		this.state.step = STEPS.length - 1;
		return this.saveState().then(function() {
			self.paintDone();
			ui.addNotification(null, E('p', {}, [ _('分流已启用，即将返回总览…') ]), 'info');
			self._redirectTimer = window.setTimeout(function() { window.location.href = L.url(OVERVIEW_URL); }, DONE_REDIRECT_MS);
		});
	},

	paintDone: function() {
		var self = this;
		clearEl(this.body);
		this.heroTitle.textContent = _('配置完成');
		this.paintNav();
		this.paintBanner();
		this.body.appendChild(E('section', { 'class': 'isp-card wz-done-hero' }, [
			E('div', { 'class': 'wz-done-mark' }, [ '✓' ]),
			E('h3', {}, [ _('分流已启用') ]),
			E('p', {}, [ _('完成时间：') + fmtTime(this.state.done_at) + _('。可在总览页实时查看电信、联通、移动与兜底流量的走向。') ]),
			E('div', { 'class': 'isp-btn-row' }, [
				E('a', { 'class': 'isp-btn isp-btn-primary', 'href': L.url(OVERVIEW_URL) }, [ _('返回总览') ]),
				E('button', { 'class': 'isp-btn', 'click': function() { self.startOver(); } }, [ _('重新引导') ])
			])
		]));
	},

	rollbackFlow: function() {
		var self = this;
		return this.runWizard('rollback_list').then(function(res) {
			var text = ((res && res.stdout) || '').trim();
			self.setOut(text || ((res && res.stderr) || '').trim(), text ? '' : 'bad');
			if (!text) {
				ui.addNotification(null, E('p', {}, [ _('没有可撤销的引导骨架。') ]), 'warning');
				return;
			}
			return ui.showModal(_('确认撤销引导骨架？'), [
				E('p', {}, [ _('将删除以下引导创建的 mwan3 段（手动配置不受影响）：') ]),
				E('pre', { 'class': 'isp-out' }, [ text ]),
				E('div', { 'class': 'right' }, [
					E('button', { 'class': 'isp-btn', 'click': ui.hideModal }, [ _('取消') ]),
					' ',
					E('button', { 'class': 'isp-btn isp-btn-danger', 'click': function() {
						ui.hideModal();
						return self.runBusy('rollback_yes', _('正在撤销…'), function(r) {
							if (!r || !r.code) {
								self.state.done = 0; self.state.done_at = 0; self.state.step = 1;
								self.confData = null; self.policyCheck = null;
								self.saveState().then(function() { self.paintStep(); });
							}
						});
					} }, [ _('确认撤销') ])
				])
			]);
		});
	},

	runWizard: function(key, extra) {
		var args = WIZ[key];
		if (!Array.isArray(args)) return Promise.resolve({ code: 126, stdout: '', stderr: '不在白名单内' });
		return fs.exec(CMD, args.concat(extra || []));
	},

	runBusy: function(key, note, done) {
		var self = this;
		if (this.busy) return Promise.resolve(null);
		this.busy = true;
		this.note.className = 'wz-note';
		this.note.textContent = note;
		return this.runWizard(key).then(function(res) {
			self.busy = false;
			var out = (((res && res.stdout) || '') + ((res && res.stderr) || '')).trim();
			var code = (res && res.code != null) ? res.code : 0;
			self.setOut(out || '(已完成)', code ? 'bad' : 'ok');
			self.note.className = 'wz-note ' + (code ? 'is-bad' : 'is-ok');
			self.note.textContent = code ? _('操作失败，已展开下方详情。') : _('已完成。');
			return done ? done(res) : null;
		}).catch(function(err) {
			self.busy = false;
			self.setOut(String(err), 'bad');
			self.note.className = 'wz-note is-bad';
			self.note.textContent = _('执行异常，请查看详情。');
		});
	},

	setOut: function(text, kind) {
		if (!this.out) return;
		this.out.textContent = text || '';
		this.out.className = 'isp-out' + (kind ? ' is-' + kind : '');
		if (this.outWrap && kind === 'bad') this.outWrap.open = true;
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});

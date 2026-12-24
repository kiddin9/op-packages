// SPDX-License-Identifier: LicenseRef-MITNC-1.0
'use strict';
'require view';
'require fs';
'require ui';

/*
 * openwrt-isp-split — OpenClash 风格语义化总览页
 *
 * 原则：
 *   · 不再把 wan_only / wanb_only 当主名称，自动映射为「电信宽带」「联通宽带」「移动宽带」；
 *   · 其它未归属或非三大运营商集合统一显示为「兜底流量」；
 *   · 顶部统一控制条 + 4 格 KPI + 实时流量走向拓扑图（SVG 贝塞尔曲线）+ 折叠排障日志。
 */

var CMD = '/usr/sbin/isp-split';
var REFRESH_SEC = 10;
var DOCTOR_TTL_MS = 600 * 1000;
var DOCTOR_CACHE_KEY = 'isp-split.doctor.v1';
var WIZARD_STATE_FILE = '/etc/isp-split/state/wizard.json';
var OVERVIEW_URL = 'admin/network/isp-split/overview';
var WIZARD_URL = 'admin/network/isp-split/wizard';
var CONFIG_URL = 'admin/network/isp-split/config';
var MWAN3_URL = 'admin/network/mwan3';

var ISP_NAME = {
	chinatelecom: '中国电信', chinanet: '中国电信', telecom: '中国电信',
	unicom_cnc: '中国联通', unicom: '中国联通',
	cmcc: '中国移动', mobile: '中国移动'
};

var ISP_BROADBAND = {
	chinatelecom: '电信宽带', chinanet: '电信宽带', telecom: '电信宽带',
	unicom_cnc: '联通宽带', unicom: '联通宽带',
	cmcc: '移动宽带', mobile: '移动宽带'
};

var ISP_COLOR = {
	chinatelecom: '#2563eb', chinanet: '#2563eb', telecom: '#2563eb',
	unicom_cnc: '#e11d48', unicom: '#e11d48',
	cmcc: '#16a34a', mobile: '#16a34a'
};

var ISP_TAG_CLS = {
	chinatelecom: 'is-tel', chinanet: 'is-tel', telecom: 'is-tel',
	unicom_cnc: 'is-uni', unicom: 'is-uni',
	cmcc: 'is-cmcc', mobile: 'is-cmcc'
};

var BRAND_LOGO = {
	chinatelecom: 'logo-chinatelecom.png', chinanet: 'logo-chinatelecom.png', telecom: 'logo-chinatelecom.png',
	unicom_cnc: 'logo-unicom.png', unicom: 'logo-unicom.png',
	cmcc: 'logo-mobile.png', mobile: 'logo-mobile.png'
};

var DOW_NAMES = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];

function clearEl(el) {
	while (el && el.firstChild) el.removeChild(el.firstChild);
}

function fmtNum(n) {
	n = +n || 0;
	return String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

function fmtBytes(n) {
	n = +n || 0;
	var u = ['B', 'KiB', 'MiB', 'GiB', 'TiB'], i = 0;
	while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
	return (i === 0 ? n.toFixed(0) : n.toFixed(1)) + ' ' + u[i];
}

function humanCron(expr) {
	var f = String(expr || '').trim().split(/\s+/);
	if (f.length !== 5) return '';
	var min = /^\d+$/.test(f[0]) ? +f[0] : null;
	var hour = /^\d+$/.test(f[1]) ? +f[1] : null;
	if (min === null || hour === null || min > 59 || hour > 23) return '';
	var hhmm = (hour < 10 ? '0' : '') + hour + ':' + (min < 10 ? '0' : '') + min;
	if (f[2] === '*' && f[3] === '*' && f[4] === '*') return _('每天 ') + hhmm;
	if (f[2] === '*' && f[3] === '*' && /^\d+$/.test(f[4])) return _('每') + DOW_NAMES[(+f[4]) % 7] + ' ' + hhmm;
	return '';
}

function ispLabel(src, fallbackLabel) {
	if (src && ISP_NAME[src]) return ISP_NAME[src];
	if (src === '兜底' || src === 'cernet' || src === 'othernet') return _('兜底流量');
	if (fallbackLabel && fallbackLabel.indexOf('教育') >= 0) return _('兜底流量');
	return fallbackLabel || _('兜底流量');
}

function ispColor(src) {
	return ISP_COLOR[src] || '#64748b';
}

function logoBox(src) {
	var file = BRAND_LOGO[src];
	if (file) {
		var img = document.createElement('img');
		img.src = L.resource('isp-split/logos/' + file);
		img.alt = ispLabel(src);
		return E('div', { 'class': 'isp-logo-box has-logo' }, [ img ]);
	}
	return E('div', { 'class': 'isp-logo-box' }, [ _('兜底') ]);
}

function parseJson(res) {
	try { return JSON.parse(((res && res.stdout) || '').trim() || 'null'); } catch (e) { return null; }
}

function policyMembers(health, policy) {
	var list = (health && health.policies) || [];
	for (var i = 0; i < list.length; i++)
		if (list[i].name === policy) return list[i].members || [];
	return [];
}

function activeLines(health) {
	var order = [], used = {};
	((health && health.policies) || []).forEach(function(p) {
		(p.members || []).forEach(function(m) {
			if (order.indexOf(m.iface) < 0) order.push(m.iface);
			if (+m.pct > 0) used[m.iface] = true;
		});
	});
	var out = order.filter(function(iface) { return used[iface]; });
	return out.length ? out : order;
}

function lineInfo(health, iface) {
	var lines = (health && health.lines) || [];
	for (var i = 0; i < lines.length; i++)
		if (lines[i].iface === iface) return lines[i];
	return null;
}

/* 语义化：根据策略承载的运营商反推中文宽带名称（告别 wan_only / wanb_only） */
function buildPolicyNameMap(ops, health) {
	var map = {};
	ops.forEach(function(r) {
		if (!r || !r.policy || r.set === '兜底') return;
		var bn = ISP_BROADBAND[r.src];
		if (bn && !map[r.policy]) map[r.policy] = bn;
	});
	((health && health.policies) || []).forEach(function(p) {
		if (!map[p.name]) {
			var ms = (p.members || []).filter(function(m) { return +m.pct > 0; });
			map[p.name] = ms.length ? (_('宽带 ') + ms[0].iface) : _('默认出口');
		}
	});
	return map;
}

function buildIfaceNameMap(ifaces, ops, health) {
	var map = {};
	ifaces.forEach(function(ifc) {
		for (var i = 0; i < ops.length; i++) {
			var r = ops[i];
			if (!r || r.set === '兜底') continue;
			var bn = ISP_BROADBAND[r.src];
			if (!bn) continue;
			var ms = policyMembers(health, r.policy);
			if (ms.some(function(m) { return m.iface === ifc && +m.pct > 0; })) {
				map[ifc] = bn;
				break;
			}
		}
		if (!map[ifc]) map[ifc] = _('宽带线路');
	});
	return map;
}

function buildSvgCurves(leftNodes, ifaces, ops, health) {
	var ns = 'http://www.w3.org/2000/svg';
	var svg = document.createElementNS(ns, 'svg');
	svg.setAttribute('class', 'isp-topo-svg');
	svg.setAttribute('viewBox', '0 0 120 260');
	svg.setAttribute('fill', 'none');
	svg.setAttribute('preserveAspectRatio', 'none');
	svg.setAttribute('aria-hidden', 'true');

	var ln = Math.max(1, leftNodes.length);
	var rn = Math.max(1, ifaces.length);
	var rightY = function(idx) {
		return rn === 1 ? 130 : Math.round(62 + (136 * idx) / (rn - 1));
	};

	leftNodes.forEach(function(node, li) {
		var y1 = ln === 1 ? 130 : Math.round(32 + (196 * li) / (ln - 1));
		var targets = [];
		if (node.isFallback) {
			targets.push(0);
		} else {
			var ms = policyMembers(health, node.policy);
			ms.forEach(function(m) {
				if (+m.pct > 0) {
					var ti = ifaces.indexOf(m.iface);
					if (ti >= 0 && targets.indexOf(ti) < 0) targets.push(ti);
				}
			});
		}
		if (!targets.length) targets.push(0);

		targets.forEach(function(ti) {
			var y2 = rightY(ti);
			var path = document.createElementNS(ns, 'path');
			path.setAttribute('d', 'M0 ' + y1 + ' C 55 ' + y1 + ', 65 ' + y2 + ', 120 ' + y2);
			path.setAttribute('stroke', node.color);
			path.setAttribute('stroke-width', node.isFallback ? '2.2' : '4');
			path.setAttribute('stroke-opacity', node.isFallback ? '0.55' : '0.78');
			path.setAttribute('stroke-linecap', 'round');
			if (node.isFallback) path.setAttribute('stroke-dasharray', '5 5');
			svg.appendChild(path);
		});
	});
	return svg;
}

return view.extend({
	exec: function(args) {
		return fs.exec(CMD, args).then(function(res) {
			if (res && res.code) {
				var out = ((res.stdout || '') + (res.stderr || '')).trim();
				throw new Error('isp-split ' + args.join(' ') + ' 失败（退出码 ' + res.code + '）' + (out ? '：' + out : ''));
			}
			return res;
		});
	},

	readJson: function(args) {
		return fs.exec(CMD, args).then(function(res) {
			var data = parseJson(res);
			if (res && res.code && !data)
				throw new Error((((res.stdout || '') + (res.stderr || '')).trim()) || ('退出码 ' + res.code));
			return data;
		});
	},

	doctorCacheGet: function() {
		try {
			var o = JSON.parse(window.localStorage.getItem(DOCTOR_CACHE_KEY) || 'null');
			if (o && o.t && o.d && (Date.now() - o.t) < DOCTOR_TTL_MS) return { data: o.d, at: +o.t };
		} catch (e) {}
		return null;
	},

	doctorCachePut: function(data) {
		try { window.localStorage.setItem(DOCTOR_CACHE_KEY, JSON.stringify({ t: Date.now(), d: data })); } catch (e) {}
	},

	refreshDoctor: function(force) {
		var self = this;
		if (this._doctorInflight) return this._doctorInflight;
		if (!force) {
			var c = this.doctorCacheGet();
			if (c) { this.doctor = c.data; this.doctorAt = c.at; this.paintDoctor(); return Promise.resolve(); }
		}
		this.doctorErr = null;
		this._doctorInflight = fs.exec(CMD, ['doctor', '--json']).then(function(res) {
			var d = parseJson(res);
			if (!d) throw new Error('无返回');
			self.doctor = d;
			self.doctorAt = Date.now();
			self.doctorCachePut(d);
		}).catch(function(err) {
			self.doctorErr = String(err);
		}).then(function() {
			self._doctorInflight = null;
			self.paintDoctor();
		});
		return this._doctorInflight;
	},

	paintDoctor: function() {
		var box = document.getElementById('isp-doctor');
		if (!box) return;
		clearEl(box);
		var self = this;
		if (!this.doctor) return;
		var checks = this.doctor.checks || [];
		var fails = checks.filter(function(c) { return c.status === 'fail'; });
		var warns = checks.filter(function(c) { return c.status === 'warn'; });
		var ageMin = this.doctorAt ? Math.max(0, Math.round((Date.now() - this.doctorAt) / 60000)) : 0;
		var retryBtn = E('button', { 'class': 'isp-btn isp-btn-sm', 'click': function() { self.refreshDoctor(true); } }, [ _('重检') ]);

		if (fails.length) {
			var list = E('div', { 'class': 'isp-env-list' });
			fails.forEach(function(c) {
				list.appendChild(E('div', { 'class': 'isp-env-item' }, [
					E('span', { 'class': 'isp-env-title' }, [ c.title || c.id ]),
					E('span', { 'class': 'isp-env-adv' }, [ c.advice || '' ])
				]));
			});
			box.appendChild(E('div', { 'class': 'isp-banner is-bad' }, [
				E('div', { 'class': 'isp-banner-msg' }, [ E('strong', {}, [ _('发现 ') + fails.length + _(' 项环境冲突') ]), list ]),
				retryBtn
			]));
			return;
		}
		if (warns.length) {
			var detail = E('div', { 'class': 'isp-env-list', 'hidden': '' });
			warns.forEach(function(c) {
				detail.appendChild(E('div', { 'class': 'isp-env-item' }, [
					E('span', { 'class': 'isp-env-title' }, [ c.title || c.id ]),
					E('span', { 'class': 'isp-env-adv' }, [ c.advice || '' ])
				]));
			});
			var tg = E('button', { 'class': 'isp-btn isp-btn-sm', 'click': function() {
				var hide = !detail.hasAttribute('hidden');
				if (hide) { detail.setAttribute('hidden', ''); tg.textContent = _('查看建议'); }
				else { detail.removeAttribute('hidden'); tg.textContent = _('收起'); }
			} }, [ _('查看建议') ]);
			box.appendChild(E('div', { 'class': 'isp-banner' }, [
				E('div', { 'class': 'isp-banner-msg' }, [ E('strong', {}, [ _('环境有 ') + warns.length + _(' 项提示') ]), detail ]),
				E('div', { 'class': 'isp-banner-actions' }, [ tg, retryBtn ])
			]));
			return;
		}
		box.appendChild(E('div', { 'class': 'isp-env-ok' }, [
			E('span', { 'class': 'isp-dot is-ok' }),
			E('span', {}, [ _('环境体检正常（') + checks.length + _(' 项通过）') ]),
			E('span', { 'class': 'isp-env-sub' }, [ _('缓存 ') + ageMin + _(' 分钟') ]),
			retryBtn
		]));
	},

	loadWizardWelcome: function() {
		var box = document.getElementById('isp-welcome');
		if (!box) return;
		var show = function() {
			clearEl(box);
			box.appendChild(E('div', { 'class': 'isp-banner is-welcome' }, [
				E('div', { 'class': 'isp-banner-msg' }, [
					E('strong', {}, [ _('首次使用？3 步完成宽带认领与分流') ]),
					E('div', {}, [ _('无需理解底层策略名，直接选择哪条宽带是电信/联通，一键下载 IP 库即可生效。') ])
				]),
				E('div', { 'class': 'isp-banner-actions' }, [
					E('a', { 'class': 'isp-btn isp-btn-primary', 'href': L.url(WIZARD_URL) }, [ _('开始引导') ])
				])
			]));
		};
		fs.read(WIZARD_STATE_FILE).then(function(s) {
			var st = null;
			try { st = JSON.parse((s || '').trim() || 'null'); } catch (e) {}
			if (!st || !st.done) show();
		}).catch(show);
	},

	setOut: function(text, kind) {
		var out = document.getElementById('isp-out');
		if (out) { out.textContent = text || ''; out.className = 'isp-out' + (kind ? ' is-' + kind : ''); }
		if (this.outWrap && text) this.outWrap.open = true;
	},

	refresh: function() {
		var self = this;
		if (this._inflight) return this._inflight;
		this._inflight = Promise.all([
			this.readJson(['status', '--json']).then(function(d) {
				self.status = Array.isArray(d) ? d : ((d && d.sets) || []);
			}).catch(function() { self.status = []; }),
			this.readJson(['health', '--json']).then(function(d) {
				self.health = d || {};
			}).catch(function() { self.health = {}; })
		]).then(function() {
			self._inflight = null;
			self.paint();
		});
		return this._inflight;
	},

	run: function(args, label, confirmText) {
		var self = this;
		var doRun = function() {
			self.busy = true;
			self.setOut('正在执行：isp-split ' + args.join(' ') + ' …');
			return self.exec(args).then(function(res) {
				self.busy = false;
				self.setOut(((res.stdout || '') + (res.stderr || '')).trim() || '(已完成)', 'ok');
				ui.addNotification(null, E('p', {}, [ label + _(' 已完成') ]), 'info');
				return self.refresh();
			}).catch(function(err) {
				self.busy = false;
				self.setOut(String(err), 'bad');
				ui.addNotification(null, E('p', {}, [ _('执行失败：') + String(err) ]), 'danger');
			});
		};
		if (!confirmText) return doRun();
		return ui.showModal(_('确认') + label + '？', [
			E('p', {}, [ confirmText ]),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'isp-btn', 'click': ui.hideModal }, [ _('取消') ]),
				' ',
				E('button', { 'class': 'isp-btn isp-btn-primary', 'click': function() { ui.hideModal(); return doRun(); } }, [ _('确认执行') ])
			])
		]);
	},

	paint: function() {
		var self = this;
		var rows = this.status || [];
		var health = this.health || {};
		var ifaces = activeLines(health);
		var polNames = buildPolicyNameMap(rows, health);
		var ifaceNames = buildIfaceNameMap(ifaces, rows, health);

		/* 统计总流量与在线宽带数 */
		var totalBytes = 0, totalPk = 0, fbPk = 0, fbBytes = 0, totalElems = 0;
		var ops = [];
		rows.forEach(function(r) {
			if (!r) return;
			var pk = +r.packets || 0;
			var bt = +r.bytes || 0;
			totalPk += pk;
			totalBytes += bt;
			if (r.set === '兜底' || r.src === 'cernet' || r.src === 'othernet') {
				fbPk += pk;
				fbBytes += bt;
			} else {
				totalElems += (+r.elements || 0);
				ops.push(r);
			}
		});

		var onlineCount = 0;
		ifaces.forEach(function(ifc) {
			var info = lineInfo(health, ifc);
			if (info && info.state === 'online') onlineCount++;
		});
		var hitRate = totalPk > 0 ? Math.round((totalPk - fbPk) * 1000 / totalPk) / 10 : 0;
		var d = health.data || {};
		var diff = health.diff || {};

		/* 顶部状态胶囊 */
		if (this._livePill) {
			var allOn = ifaces.length > 0 && onlineCount === ifaces.length;
			var cls = 'isp-live-pill' + (ifaces.length === 0 ? ' is-warn' : (allOn ? '' : ' is-warn'));
			this._livePill.className = cls;
			clearEl(this._livePill);
			this._livePill.appendChild(E('span', { 'class': 'isp-pulse' }));
			this._livePill.appendChild(document.createTextNode(
				ifaces.length === 0 ? _('待配置宽带') : (allOn ? _('运行中 · ') + onlineCount + _(' 线在线') : onlineCount + ' / ' + ifaces.length + _(' 线在线'))
			));
		}

		/* KPI 行 */
		var kpiBox = document.getElementById('isp-kpis');
		if (kpiBox) {
			clearEl(kpiBox);
			var byteParts = fmtBytes(totalBytes).split(' ');
			kpiBox.appendChild(E('div', { 'class': 'isp-kpi' }, [
				E('div', { 'class': 'isp-kpi-label' }, [ E('span', {}, [ _('今日分流流量') ]), E('span', { 'class': 'isp-tag is-ok' }, [ _('实时') ]) ]),
				E('div', { 'class': 'isp-kpi-val' }, [ byteParts[0], E('span', { 'class': 'isp-kpi-unit' }, [ byteParts[1] || 'B' ]) ]),
				E('div', { 'class': 'isp-kpi-foot' }, [ _('共 ') + fmtNum(totalPk) + _(' 个连接首包') ])
			]));
			kpiBox.appendChild(E('div', { 'class': 'isp-kpi' }, [
				E('div', { 'class': 'isp-kpi-label' }, [ E('span', {}, [ _('精准命中率') ]), E('span', { 'class': 'isp-tag is-tel' }, [ hitRate >= 70 ? _('健康') : _('偏低') ]) ]),
				E('div', { 'class': 'isp-kpi-val' }, [ totalPk > 0 ? hitRate.toFixed(1) : '—', E('span', { 'class': 'isp-kpi-unit' }, [ '%' ]) ]),
				E('div', { 'class': 'isp-kpi-foot' }, [ _('兜底流量占 ') + (totalPk > 0 ? (100 - hitRate).toFixed(1) : '0.0') + '%' ])
			]));
			kpiBox.appendChild(E('div', { 'class': 'isp-kpi' }, [
				E('div', { 'class': 'isp-kpi-label' }, [ E('span', {}, [ _('在线宽带') ]), E('span', { 'class': 'isp-tag is-ok' }, [ 'mwan3' ]) ]),
				E('div', { 'class': 'isp-kpi-val' }, [ onlineCount + ' / ' + ifaces.length, E('span', { 'class': 'isp-kpi-unit' }, [ _('条') ]) ]),
				E('div', { 'class': 'isp-kpi-foot' }, [
					ifaces.length ? ifaces.map(function(i) { return ifaceNames[i]; }).join(' · ') : _('未检测到可用宽带')
				])
			]));
			kpiBox.appendChild(E('div', { 'class': 'isp-kpi' }, [
				E('div', { 'class': 'isp-kpi-label' }, [ E('span', {}, [ _('IP 库状态') ]), E('span', { 'class': 'isp-tag is-muted' }, [ humanCron(d.cron) || _('每日更新') ]) ]),
				E('div', { 'class': 'isp-kpi-val' }, [ diff.min_jaccard != null ? diff.min_jaccard : '—', E('span', { 'class': 'isp-kpi-unit' }, [ diff.min_jaccard != null ? _('% 一致') : '' ]) ]),
				E('div', { 'class': 'isp-kpi-foot' }, [ (d.updated && d.updated !== '-' ? d.updated : _('尚未下载')) + ' · ' + fmtNum(totalElems) + _(' 条网段') ])
			]));
		}

		/* 核心流量走向拓扑图 */
		var topoBox = document.getElementById('isp-topo-card');
		if (!topoBox) return;
		clearEl(topoBox);

		var leftNodes = ops.map(function(r) {
			return {
				src: r.src,
				label: ispLabel(r.src, r.label),
				sub: (r.exists ? (fmtNum(r.elements) + _(' 条网段')) : _('未生效')) + ' · ' + _('走') + (polNames[r.policy] || _('默认出口')),
				policy: r.policy,
				bytes: +r.bytes || 0,
				pk: +r.packets || 0,
				color: ispColor(r.src),
				isFallback: false
			};
		});
		leftNodes.push({
			src: '兜底',
			label: _('兜底流量'),
			sub: _('其他 / 海外 / 未归属 IP'),
			policy: '',
			bytes: fbBytes,
			pk: fbPk,
			color: '#64748b',
			isFallback: true
		});

		var leftCol = E('div', { 'class': 'isp-topo-col' }, [ E('div', { 'class': 'isp-topo-col-title' }, [ _('访问目标归属') ]) ]);
		leftNodes.forEach(function(n) {
			var pct = totalPk > 0 ? Math.round(n.pk * 1000 / totalPk) / 10 : 0;
			leftCol.appendChild(E('div', { 'class': 'isp-node', 'title': n.policy ? (_('底层策略：') + n.policy) : '' }, [
				E('div', { 'class': 'isp-node-accent', 'style': 'background:' + n.color }),
				logoBox(n.src),
				E('div', { 'class': 'isp-node-main' }, [
					E('div', { 'class': 'isp-node-name' }, [ n.label ]),
					E('div', { 'class': 'isp-node-sub' }, [ n.sub ])
				]),
				E('div', { 'class': 'isp-node-right' }, [
					E('div', { 'class': 'isp-node-val' }, [ fmtBytes(n.bytes) ]),
					E('div', { 'class': 'isp-node-pct' }, [ pct.toFixed(1) + '%' ])
				])
			]));
		});

		var rightCol = E('div', { 'class': 'isp-topo-col' }, [ E('div', { 'class': 'isp-topo-col-title' }, [ _('宽带出口（mwan3）') ]) ]);
		if (!ifaces.length) {
			rightCol.appendChild(E('div', { 'class': 'isp-empty' }, [ _('未检测到运行中的 mwan3 宽带出口。') ]));
		} else {
			ifaces.forEach(function(ifc) {
				var info = lineInfo(health, ifc) || {};
				var online = info.state === 'online';
				var tags = [];
				ops.forEach(function(r) {
					var ms = policyMembers(health, r.policy);
					if (ms.some(function(m) { return m.iface === ifc && +m.pct > 0; })) {
						tags.push(E('span', { 'class': 'isp-tag ' + (ISP_TAG_CLS[r.src] || '') }, [ _('承载：') + ispLabel(r.src, r.label) ]));
					}
				});
				if (!tags.length) tags.push(E('span', { 'class': 'isp-tag is-muted' }, [ _('兜底 / 备用出口') ]));

				var trackLine = (info.tracks || []).map(function(t) { return t.ip + ':' + t.state; }).join(' · ');
				rightCol.appendChild(E('div', { 'class': 'isp-wan-node' }, [
					E('div', { 'class': 'isp-wan-top' }, [
						E('div', { 'class': 'isp-wan-title' }, [
							E('span', { 'class': 'isp-dot ' + (online ? 'is-ok' : 'is-bad') }),
							E('span', {}, [ ifaceNames[ifc] ]),
							E('span', { 'class': 'isp-tag is-muted' }, [ ifc ])
						]),
						E('span', { 'class': 'isp-tag ' + (online ? 'is-ok' : 'is-bad') }, [ online ? _('在线') : _('离线') ])
					]),
					E('div', { 'class': 'isp-wan-meta' }, tags),
					E('div', { 'class': 'isp-wan-meta' }, [ trackLine || _('等待探测结果') ])
				]));
			});
		}

		var svgWrap = E('div', { 'class': 'isp-topo-svg-wrap' }, [
			buildSvgCurves(leftNodes, ifaces.length ? ifaces : ['wan1'], ops, health)
		]);

		var shareBar = E('div', { 'class': 'isp-share-bar' });
		var shareLegend = E('div', { 'class': 'isp-share-legend' });
		leftNodes.forEach(function(n) {
			var pct = totalPk > 0 ? Math.round(n.pk * 1000 / totalPk) / 10 : 0;
			if (n.pk > 0) shareBar.appendChild(E('div', { 'style': 'width:' + Math.max(1, pct) + '%;background:' + n.color }));
			shareLegend.appendChild(E('span', {}, [
				E('i', { 'class': 'isp-swatch', 'style': 'background:' + n.color }),
				n.label,
				E('b', {}, [ pct.toFixed(1) + '%' ])
			]));
		});

		topoBox.appendChild(E('div', { 'class': 'isp-card-head' }, [
			E('div', {}, [
				E('h3', { 'class': 'isp-card-title' }, [ _('流量走向总览') ]),
				E('div', { 'class': 'isp-card-hint' }, [ _('自动将底层策略映射为对应运营商宽带名称，悬停卡片可查看原始策略 ID。') ])
			]),
			E('a', { 'class': 'isp-btn isp-btn-ghost isp-btn-sm', 'href': L.url(MWAN3_URL) }, [ _('管理 mwan3 →') ])
		]));
		topoBox.appendChild(E('div', { 'class': 'isp-topo' }, [ leftCol, svgWrap, rightCol ]));
		topoBox.appendChild(shareBar);
		topoBox.appendChild(shareLegend);

		var fbShare = totalPk > 0 ? Math.round(fbPk * 100 / totalPk) : 0;
		if (totalPk > 0 && fbShare > 30) {
			topoBox.appendChild(E('div', { 'class': 'isp-fb-hint' }, [
				E('span', {}, [ _('兜底流量占比 ') + fbShare + _('%，偏高：可能有未覆盖网段') ]),
				E('button', { 'class': 'isp-btn isp-btn-sm', 'click': function() { self.run(['suggest'], _('缺口建议')); } }, [ _('查看补段建议') ])
			]));
		}
	},

	render: function() {
		var self = this;
		this.status = [];
		this.health = {};
		this.busy = false;
		this.paused = false;
		this.doctor = null;
		this.doctorAt = 0;
		this._inflight = null;
		this._doctorInflight = null;

		this._livePill = E('span', { 'class': 'isp-live-pill' }, [ E('span', { 'class': 'isp-pulse' }), _('加载中…') ]);
		this.outWrap = E('details', { 'class': 'isp-details' }, [
			E('summary', {}, [ _('查看命令输出与排障详情') ]),
			E('pre', { 'id': 'isp-out', 'class': 'isp-out' }, [ _('尚未执行命令') ])
		]);

		var container = E('div', { 'class': 'isp-app' }, [
			E('link', { 'rel': 'stylesheet', 'href': L.resource('isp-split/isp-split.css') }),

			E('header', { 'class': 'isp-topbar' }, [
				E('div', { 'class': 'isp-brand' }, [
					E('div', { 'class': 'isp-brand-mark' }, [ 'ISP' ]),
					E('div', {}, [
						E('h2', { 'class': 'isp-brand-title' }, [ _('运营商分流'), this._livePill ]),
						E('div', { 'class': 'isp-brand-sub' }, [ _('电信走电信 · 联通走联通 · 其余走兜底流量') ])
					])
				]),
				E('div', { 'class': 'isp-nav-group' }, [
					E('div', { 'class': 'isp-seg' }, [
						E('a', { 'class': 'isp-seg-btn is-active', 'href': L.url(OVERVIEW_URL) }, [ _('总览') ]),
						E('a', { 'class': 'isp-seg-btn', 'href': L.url(WIZARD_URL) }, [ _('快速引导') ]),
						E('a', { 'class': 'isp-seg-btn', 'href': L.url(CONFIG_URL) }, [ _('配置') ])
					]),
					E('button', {
						'class': 'isp-btn isp-btn-primary isp-btn-sm',
						'click': function() {
							self.run(['sync'], _('同步生效'), _('将下载最新运营商 IP 库、更新规则并重载 mwan3（短暂断流 1-3 秒），确认继续？'));
						}
					}, [ _('同步生效') ])
				])
			]),

			E('div', { 'id': 'isp-welcome', 'class': 'isp-banner-wrap' }),
			E('div', { 'id': 'isp-doctor', 'class': 'isp-doctor' }),
			E('div', { 'id': 'isp-kpis', 'class': 'isp-kpi-row' }),
			E('section', { 'id': 'isp-topo-card', 'class': 'isp-card' }),

			E('div', { 'class': 'isp-actions' }, [
				E('button', { 'class': 'isp-btn isp-btn-sm', 'click': function() { self.run(['refresh'], _('更新数据')); } }, [ _('仅更新 IP 库') ]),
				E('button', { 'class': 'isp-btn isp-btn-sm', 'click': function() { self.run(['verify'], _('核对规则')); } }, [ _('核对规则') ]),
				E('button', { 'class': 'isp-btn isp-btn-sm', 'click': function() { self.refresh(); } }, [ _('立即刷新') ]),
				E('button', { 'class': 'isp-btn isp-btn-sm isp-btn-ghost', 'click': function(ev) {
					self.paused = !self.paused;
					ev.target.textContent = self.paused ? _('继续自动刷新') : _('暂停自动刷新');
				} }, [ _('暂停自动刷新') ])
			]),

			this.outWrap
		]);

		this.loadWizardWelcome();
		this.refresh();
		this.refreshDoctor(false);

		this.timer = window.setInterval(function() {
			if (!document.getElementById('isp-topo-card')) {
				window.clearInterval(self.timer);
				self.timer = null;
				return;
			}
			if (self.paused || self.busy) return;
			self.refresh();
		}, REFRESH_SEC * 1000);

		return container;
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});

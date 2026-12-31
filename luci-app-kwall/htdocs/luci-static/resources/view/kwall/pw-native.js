/*
 * KWall Multi-Theme Runtime Luminance, Accent & Zero-Padding Card Alignment Sync
 * Never modifies outer LuCI theme styles; exposes CSS custom properties & root flags
 * so inner visual badges, drawers, and native modal cards match every theme seamlessly.
 */
(function () {
	'use strict';
	if (window.__pwNativeThemeReady) return;
	window.__pwNativeThemeReady = true;

	var canvas = null;
	var ctx = null;

	function parseRgba(colorStr) {
		if (!colorStr || colorStr === 'transparent' || colorStr === 'rgba(0, 0, 0, 0)') {
			return null;
		}
		try {
			if (!canvas) {
				canvas = document.createElement('canvas');
				canvas.width = 1;
				canvas.height = 1;
				ctx = canvas.getContext('2d', { willReadFrequently: true });
			}
			ctx.clearRect(0, 0, 1, 1);
			ctx.fillStyle = colorStr;
			ctx.fillRect(0, 0, 1, 1);
			var d = ctx.getImageData(0, 0, 1, 1).data;
			if (d[3] === 0) return null;
			return { r: d[0], g: d[1], b: d[2], a: d[3] / 255 };
		} catch (e) {
			return null;
		}
	}

	function resolveCompositedBg(startEl) {
		var r = 0, g = 0, b = 0, rem = 1;
		var el = startEl;
		while (el && el.nodeType === 1 && rem > 0.01) {
			var cs = window.getComputedStyle(el);
			var c = parseRgba(cs.backgroundColor);
			if (c && c.a > 0) {
				var weight = c.a * rem;
				r += c.r * weight;
				g += c.g * weight;
				b += c.b * weight;
				rem *= (1 - c.a);
			}
			el = el.parentElement;
		}
		if (rem > 0.01) {
			var rootEl = document.documentElement;
			var argonMode = rootEl.getAttribute('data-argon-mode');
			var sysDark = !!(window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
			var isExplicitDark = rootEl.getAttribute('data-darkmode') === 'true'
				|| argonMode === 'dark'
				|| (argonMode === 'normal' && sysDark);
			var fb = isExplicitDark ? 24 : 255;
			r += fb * rem;
			g += fb * rem;
			b += fb * rem;
		}
		return {
			r: Math.round(r),
			g: Math.round(g),
			b: Math.round(b),
			yiq: (r * 299 + g * 587 + b * 114) / 1000
		};
	}

	function probeThemeAccent() {
		if (!document.body) return;
		var probe = document.createElement('button');
		probe.type = 'button';
		probe.className = 'btn cbi-button cbi-button-action important cbi-button-apply';
		probe.style.cssText = 'position:fixed!important;left:-9999px!important;top:-9999px!important;visibility:hidden!important;pointer-events:none!important;';
		document.body.appendChild(probe);
		try {
			var cs = window.getComputedStyle(probe);
			var c = parseRgba(cs.backgroundColor) || parseRgba(cs.borderColor);
			if (c && c.a > 0.2) {
				var sat = Math.max(c.r, c.g, c.b) - Math.min(c.r, c.g, c.b);
				if (sat > 24) {
					document.documentElement.style.setProperty('--pw-probed-accent', 'rgb(' + c.r + ', ' + c.g + ', ' + c.b + ')');
				}
			}
		} catch (e) {}
		probe.remove();
	}

	var selectArrowProbed = false;
	var accentProbed = false;

	function probeThemeSelectArrowOnce() {
		if (selectArrowProbed || !document.body) return;
		selectArrowProbed = true;
		var root = document.documentElement;
		var probeSel = document.createElement('select');
		probeSel.className = 'cbi-input-select';
		probeSel.style.cssText = 'position:fixed!important;left:-9999px!important;top:-9999px!important;visibility:hidden!important;pointer-events:none!important;';
		document.body.appendChild(probeSel);
		var needSelectArrow = false;
		try {
			var bgImg = window.getComputedStyle(probeSel).backgroundImage;
			needSelectArrow = (!bgImg || bgImg === 'none');
		} catch (e) {}
		probeSel.remove();
		if (needSelectArrow) {
			if (root.getAttribute('data-pw-select-arrow') !== '1') {
				root.setAttribute('data-pw-select-arrow', '1');
			}
		} else if (root.hasAttribute('data-pw-select-arrow')) {
			root.removeAttribute('data-pw-select-arrow');
		}
	}

	function measureStickyHeaderTop() {
		var root = document.documentElement;
		if (!document.body) return;
		var stickyTop = 0;
		try {
			var hdrs = document.querySelectorAll('body > header, .main-right > header, header');
			for (var i = 0; i < hdrs.length; i++) {
				var h = hdrs[i];
				var hcs = window.getComputedStyle(h);
				if (hcs.display === 'none' || hcs.visibility === 'hidden') continue;
				if (hcs.position === 'sticky' || hcs.position === 'fixed') {
					var rect = h.getBoundingClientRect();
					if (rect.height > 0 && rect.height < 240 && rect.top <= 4 && rect.bottom > 0 && rect.width >= window.innerWidth * 0.55) {
						stickyTop = Math.max(stickyTop, Math.round(rect.bottom));
					}
				}
			}
		} catch (e) {}
		var nextSticky = stickyTop + 'px';
		if (root.style.getPropertyValue('--pw-sticky-top') !== nextSticky) {
			root.style.setProperty('--pw-sticky-top', nextSticky);
		}
	}

	function syncThemeMetrics() {
		var root = document.documentElement;
		if (!document.body) return;

		var sampleSec = document.querySelector('.cbi-section:not(.pw-modal-card)') || document.querySelector('#maincontent') || document.body;
		var bg = resolveCompositedBg(sampleSec);
		var argonMode = root.getAttribute('data-argon-mode');
		var sysDark = !!(window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
		var explicitDark = root.getAttribute('data-darkmode') === 'true'
			|| argonMode === 'dark'
			|| (argonMode === 'normal' && sysDark);
		var isDark = (argonMode === 'light') ? false : (explicitDark || (bg.yiq < 128));

		var prevDark = root.getAttribute('data-pw-dark') === '1';
		if (isDark) {
			if (!prevDark) root.setAttribute('data-pw-dark', '1');
		} else if (prevDark) {
			root.removeAttribute('data-pw-dark');
		}

		var nextCardBg = 'rgb(' + bg.r + ', ' + bg.g + ', ' + bg.b + ')';
		var prevCardBg = root.style.getPropertyValue('--pw-card-bg');
		if (prevCardBg !== nextCardBg) {
			root.style.setProperty('--pw-card-bg', nextCardBg);
		}
		var fgEl = sampleSec || document.body;
		var fgColor = window.getComputedStyle(fgEl).color;
		if (fgColor && root.style.getPropertyValue('--pw-card-fg') !== fgColor) {
			root.style.setProperty('--pw-card-fg', fgColor);
		}

		var realSec = document.querySelector('.cbi-section:not(.pw-modal-card):not(.cbi-tblsection)') || document.querySelector('.cbi-section:not(.pw-modal-card)');
		if (realSec) {
			var scs = window.getComputedStyle(realSec);
			var padL = parseFloat(scs.paddingLeft) || 0;
			if (padL < 4) {
				if (root.getAttribute('data-pw-zeropad') !== '1') {
					root.setAttribute('data-pw-zeropad', '1');
				}
				var refChild = realSec.querySelector('h3, .cbi-section-descr, .cbi-value');
				var childPadX = refChild ? (parseFloat(window.getComputedStyle(refChild).paddingLeft) || 16) : 16;
				var nextPadX = Math.max(12, Math.min(28, Math.round(childPadX))) + 'px';
				if (root.style.getPropertyValue('--pw-sec-pad-x') !== nextPadX) {
					root.style.setProperty('--pw-sec-pad-x', nextPadX);
				}
			} else if (root.hasAttribute('data-pw-zeropad')) {
				root.removeAttribute('data-pw-zeropad');
			}
		}

		if (!accentProbed || prevDark !== isDark) {
			accentProbed = true;
			probeThemeAccent();
		}
		probeThemeSelectArrowOnce();
		measureStickyHeaderTop();
		if ((prevDark !== isDark || prevCardBg !== nextCardBg) && typeof window.npRefreshAllAdaptive === 'function') {
			requestAnimationFrame(window.npRefreshAllAdaptive);
		}
	}

	window.pwSyncNativeTheme = syncThemeMetrics;

	function scrollActiveTabsIntoView() {
		if (!document.body) return;
		document.querySelectorAll('ul.cbi-tabmenu, #tabmenu > ul.tabs').forEach(function (strip) {
			if (strip.scrollWidth <= strip.clientWidth + 2) return;
			var act = strip.querySelector('li.cbi-tab, li.active');
			if (!act) return;
			var targetLeft = act.offsetLeft - Math.max(12, Math.floor((strip.clientWidth - act.offsetWidth) / 2));
			strip.scrollLeft = Math.max(0, targetLeft);
		});
	}

	function pwFixEmptyTablePlaceholders() {
		if (!document.body) return;
		document.querySelectorAll('#cbi-kwall table.cbi-section-table tr.placeholder > td:only-child, #cbi-kwall_server table.cbi-section-table tr.placeholder > td:only-child').forEach(function (td) {
			var tbl = td.closest('table');
			var thCnt = tbl ? tbl.querySelectorAll('tr.cbi-section-table-titles > th, tr.cbi-section-table-titles > .th, thead th').length : 0;
			var span = Math.max(thCnt || 0, 12);
			if (td.colSpan !== span) td.colSpan = span;
		});
	}

	function boot() {
		syncThemeMetrics();
		scrollActiveTabsIntoView();
		pwFixEmptyTablePlaceholders();
		setTimeout(function () { syncThemeMetrics(); scrollActiveTabsIntoView(); pwFixEmptyTablePlaceholders(); }, 180);

		try {
			var syncing = false;
			var scheduleThemeSync = function () {
				if (syncing) return;
				syncing = true;
				requestAnimationFrame(function () {
					syncing = false;
					syncThemeMetrics();
					if (typeof window.npRefreshAllAdaptive === 'function') {
						window.npRefreshAllAdaptive();
					}
				});
			};
			var resizeSyncing = false;
			var scheduleResizeSync = function () {
				if (resizeSyncing) return;
				resizeSyncing = true;
				requestAnimationFrame(function () {
					resizeSyncing = false;
					measureStickyHeaderTop();
					if (typeof window.npRefreshAllAdaptive === 'function') {
						window.npRefreshAllAdaptive();
					}
				});
			};
			var obs = new MutationObserver(scheduleThemeSync);
			obs.observe(document.documentElement, {
				attributes: true,
				attributeFilter: ['data-darkmode', 'data-argon-mode', 'data-theme', 'class']
			});
			if (document.body) {
				obs.observe(document.body, {
					attributes: true,
					attributeFilter: ['class', 'data-theme']
				});
			}
			if (window.matchMedia) {
				var mq = window.matchMedia('(prefers-color-scheme: dark)');
				if (mq.addEventListener) mq.addEventListener('change', scheduleThemeSync);
				else if (mq.addListener) mq.addListener(scheduleThemeSync);
			}
			window.addEventListener('resize', scheduleResizeSync, { passive: true });
		} catch (e) {}
	}


	/* ======================================================================
	 * Non-Blocking Toast Notifications, Inline Confirm & Form State Guards
	 * ====================================================================== */
	var toastStack = null;
	var TOAST_KW_RE = /(查看日志|核心日志|故障定责|一键自检|日志|诊断|Check logs|Diagnostics|Diagnose)/gi;
	function resolveKwallServiceBase() {
		var p = (window.location && window.location.pathname) || '';
		var m = p.match(/^(.*\/services\/[^/]+)/);
		return m ? m[1] : '/cgi-bin/luci/admin/services/kwall';
	}
	function pwDecodePcdata(s) {
		if (s == null) return '';
		return String(s).replace(/&#(34|38|39|60|62);/g, function (_m, code) {
			return String.fromCharCode(Number(code));
		});
	}
	window.pwDecodePcdata = pwDecodePcdata;

	function buildSmartToastContent(container, rawMsg, opts) {
		var str = pwDecodePcdata(rawMsg);
		var baseSvc = resolveKwallServiceBase();
		var lastIdx = 0;
		var hasAutoLink = false;
		TOAST_KW_RE.lastIndex = 0;
		var match;
		while ((match = TOAST_KW_RE.exec(str)) !== null) {
			if (match.index > lastIdx) {
				container.appendChild(document.createTextNode(str.slice(lastIdx, match.index)));
			}
			var kw = match[0];
			var kwLow = kw.toLowerCase();
			var isDiag = (kw.indexOf('定责') !== -1 || kw.indexOf('自检') !== -1 || kw.indexOf('诊断') !== -1 || kwLow.indexOf('diagnos') === 0);
			var isCore = (kw.indexOf('核心日志') !== -1);
			var a = document.createElement('a');
			a.className = 'pw-toast-link';
			a.href = baseSvc + (isDiag ? '/log?type=diag' : (isCore ? '/log?type=node' : '/log?type=main'));
			a.textContent = kw;
			a.addEventListener('click', function (ev) { ev.stopPropagation(); });
			container.appendChild(a);
			hasAutoLink = true;
			lastIdx = match.index + kw.length;
		}
		if (lastIdx < str.length) {
			container.appendChild(document.createTextNode(str.slice(lastIdx)));
		}
		if (opts && opts.actionText && (opts.actionHref || typeof opts.onAction === 'function')) {
			container.appendChild(document.createTextNode(' '));
			var actA = document.createElement('a');
			actA.className = 'pw-toast-link';
			actA.href = opts.actionHref || 'javascript:void(0)';
			actA.textContent = pwDecodePcdata(opts.actionText);
			actA.addEventListener('click', function (ev) {
				ev.stopPropagation();
				if (typeof opts.onAction === 'function') {
					ev.preventDefault();
					opts.onAction();
				}
			});
			container.appendChild(actA);
		} else if (!hasAutoLink && opts && opts.autoLogOnErr) {
			container.appendChild(document.createTextNode(' · '));
			var logA = document.createElement('a');
			logA.className = 'pw-toast-link';
			logA.href = baseSvc + '/log?type=main';
			logA.textContent = '查看日志 →';
			logA.addEventListener('click', function (ev) { ev.stopPropagation(); });
			container.appendChild(logA);
		}
	}

	window.pwToast = function (msg, type, durationMs, opts) {
		if (!msg || !document.body) return;
		if (!toastStack) {
			toastStack = document.createElement('div');
			toastStack.className = 'pw-toast-stack';
			document.body.appendChild(toastStack);
		}
		syncThemeMetrics();
		var kind = (type === 'ok' || type === 'warn' || type === 'err') ? type : 'info';
		var icon = kind === 'ok' ? '✓' : (kind === 'err' ? '✕' : (kind === 'warn' ? '⚠' : 'ℹ'));
		var cleanMsg = String(msg);
		if (kind === 'ok') cleanMsg = cleanMsg.replace(/^\s*[✓✔]\s*(?:·\s*)?/, '');
		else if (kind === 'err') cleanMsg = cleanMsg.replace(/^\s*[✕✖]\s*(?:·\s*)?/, '');
		else if (kind === 'warn') cleanMsg = cleanMsg.replace(/^\s*⚠\ufe0f?\s*(?:·\s*)?/, '');
		var item = document.createElement('div');
		item.className = 'pw-toast is-' + kind;
		var icSpan = document.createElement('span');
		icSpan.style.fontWeight = '700';
		icSpan.textContent = icon;
		var txtSpan = document.createElement('span');
		txtSpan.style.flex = '1';
		buildSmartToastContent(txtSpan, cleanMsg, opts);
		item.appendChild(icSpan);
		item.appendChild(txtSpan);
		toastStack.appendChild(item);

		var removed = false;
		var close = function () {
			if (removed) return;
			removed = true;
			if (timerId) clearTimeout(timerId);
			if (item.parentNode) item.parentNode.removeChild(item);
		};
		item.onclick = close;
		var remaining = durationMs || (kind === 'err' ? 5200 : (kind === 'warn' ? 3800 : 3000));
		var startedAt = Date.now();
		var timerId = setTimeout(close, remaining);
		item.addEventListener('mouseenter', function () {
			if (removed) return;
			if (timerId) {
				clearTimeout(timerId);
				timerId = null;
			}
			remaining = Math.max(1400, remaining - (Date.now() - startedAt));
		});
		item.addEventListener('mouseleave', function () {
			if (removed || timerId) return;
			startedAt = Date.now();
			timerId = setTimeout(close, remaining);
		});
	};


	window.pwConfirmModal = function (opts) {
		opts = opts || {};
		if (!document.body) return;
		syncThemeMetrics();
		var old = document.getElementById('pw_confirm_modal_mask');
		if (old) old.remove();
		var mask = document.createElement('div');
		mask.id = 'pw_confirm_modal_mask';
		mask.className = 'pw-modal-mask is-open';
		var card = document.createElement('div');
		card.className = 'cbi-section pw-modal-card';
		card.style.width = 'min(430px, 100%)';
		var h3 = document.createElement('h3');
		h3.textContent = pwDecodePcdata(opts.title || '确认操作');
		var body = document.createElement('div');
		body.className = 'cbi-section-node pw-pad-node';
		var p = document.createElement('div');
		p.style.cssText = 'font-size:13.5px;line-height:1.6;margin-bottom:14px;white-space:pre-line;';
		p.textContent = pwDecodePcdata(opts.message || '');
		var foot = document.createElement('div');
		foot.className = 'pw-modal-footer';
		var bCancel = document.createElement('button');
		bCancel.type = 'button';
		bCancel.className = 'btn cbi-button cbi-button-neutral';
		bCancel.textContent = pwDecodePcdata(opts.cancelText || '取消');
		var bOk = document.createElement('button');
		bOk.type = 'button';
		bOk.className = 'btn cbi-button ' + (opts.danger ? 'cbi-button-remove' : 'cbi-button-apply');
		bOk.textContent = pwDecodePcdata(opts.confirmText || '确认');

		var onKey = function (ev) {
			if (ev.key === 'Escape') {
				ev.preventDefault();
				ev.stopPropagation();
				close();
			}
		};
		var close = function () {
			document.removeEventListener('keydown', onKey, true);
			mask.remove();
		};
		document.addEventListener('keydown', onKey, true);
		bCancel.onclick = close;
		mask.onclick = function (ev) { if (ev.target === mask) close(); };
		bOk.onclick = function () {
			close();
			if (typeof opts.onConfirm === 'function') opts.onConfirm();
		};
		foot.appendChild(bCancel);
		foot.appendChild(bOk);
		body.appendChild(p);
		body.appendChild(foot);
		card.appendChild(h3);
		card.appendChild(body);
		mask.appendChild(card);
		document.body.appendChild(mask);
		bOk.focus();
	};

	/* Pure-Action Footer & Form Submit/Keydown Guard */
	var dirtyFields = Object.create(null);
	var extraDirtyCount = 0;

	function syncBodyDirtyState() {
		var cnt = Object.keys(dirtyFields).length + extraDirtyCount;
		if (document.body) {
			document.body.classList.toggle('pw-form-is-dirty', cnt > 0);
		}
	}

	window.pwMarkFormDirty = function (key) {
		if (key) dirtyFields[String(key)] = true;
		else extraDirtyCount = Math.max(1, extraDirtyCount);
		syncBodyDirtyState();
	};

	window.pwClearFormDirty = function () {
		dirtyFields = Object.create(null);
		extraDirtyCount = 0;
		syncBodyDirtyState();
	};

	window.pwSetPureActionTab = function (isPure) {
		if (!document.body) return;
		document.body.classList.toggle('pw-pure-action-tab', !!isPure);
		syncBodyDirtyState();
	};

	window.pwInitDirtyBar = function () {
		if (window._pwFormGuardReady || !document.body) return;
		var form = document.querySelector('form[name="cbi"]');
		if (!form) return;
		window._pwFormGuardReady = true;

		var initialVals = Object.create(null);
		function isTrackedField(el) {
			return !!(el && el.name && (el.name.indexOf('cbid.') === 0 || el.name.indexOf('group.order') === 0));
		}
		function trackables() {
			return form.querySelectorAll('input[name^="cbid."], select[name^="cbid."], textarea[name^="cbid."], input[name^="group.order"]');
		}
		function groupValOfName(name) {
			var parts = [];
			trackables().forEach(function (item) {
				if (item.name !== name) return;
				if (item.type === 'radio') {
					if (item.checked) parts.push('R:' + String(item.value || '1'));
				} else if (item.type === 'checkbox') {
					parts.push((item.id || '') + '=' + (item.checked ? '1' : '0'));
				} else {
					parts.push(String(item.value || ''));
				}
			});
			return parts.join('\u001f');
		}
		function captureBaseline(onlyMissing) {
			var seen = Object.create(null);
			trackables().forEach(function (el) {
				var k = el.name;
				if (!k || seen[k]) return;
				seen[k] = true;
				if (!onlyMissing || (!(k in initialVals) && !(k in dirtyFields))) {
					initialVals[k] = groupValOfName(k);
				}
			});
		}
		function evaluateKeyDirty(k) {
			if (!k) return;
			var cur = groupValOfName(k);
			if (k in initialVals) {
				if (cur !== initialVals[k]) dirtyFields[k] = true;
				else delete dirtyFields[k];
			} else if (cur !== '') {
				dirtyFields[k] = true;
			} else {
				delete dirtyFields[k];
			}
		}

		captureBaseline(false);
		setTimeout(function () { captureBaseline(true); }, 300);
		document.addEventListener('luci-loaded', function () {
			captureBaseline(true);
		});

		function onFieldMutate(ev) {
			var el = ev.target;
			if (!el || el._pwSyncing) return;
			if (!isTrackedField(el)) {
				var rawId = (el.id || '').replace(/^widget\./, '');
				if (rawId.indexOf('cbid.') === 0) {
					setTimeout(function () {
						evaluateKeyDirty(rawId);
						syncBodyDirtyState();
					}, 0);
				}
				return;
			}
			evaluateKeyDirty(el.name);
			syncBodyDirtyState();
		}
		form.addEventListener('change', onFieldMutate, true);
		form.addEventListener('input', onFieldMutate, true);

		form.addEventListener('keydown', function (ev) {
			if (ev.key !== 'Enter' || ev.defaultPrevented) return;
			var el = ev.target;
			if (!el || el.tagName !== 'INPUT') return;
			var tp = String(el.type || 'text').toLowerCase();
			if (tp === 'submit' || tp === 'button' || tp === 'reset' || tp === 'checkbox' || tp === 'radio' || tp === 'file') return;
			if (!isTrackedField(el)) {
				ev.preventDefault();
			}
		});

		form.addEventListener('submit', function () {
			if (typeof window.pwMarkServiceReloading === 'function') {
				window.pwMarkServiceReloading(6);
			}
			window.pwClearFormDirty();
		});
	};

	// Unicode-codepoint-safe middle ellipsis: preserves flag/region prefix & trailing sequence numbers (01, 02, IEPL-03)
	window.pwMidEllipsis = function (str, maxLen, headLen, tailLen) {
		var s = String(str == null ? '' : str).trim();
		if (!s) return '';
		var cps = Array.from(s);
		var limit = Number(maxLen) || 26;
		if (cps.length <= limit) return s;
		var h = Number(headLen) || Math.max(10, Math.floor(limit * 0.58));
		var t = Number(tailLen) || Math.max(6, limit - h - 1);
		if (h + t + 1 >= cps.length) return s;
		return cps.slice(0, h).join('') + ' … ' + cps.slice(cps.length - t).join('');
	};

	window.pwFmtRelAge = function (tsSec, nowSec) {
		var ts = Number(tsSec) || 0;
		if (ts <= 0) return '';
		var now = (Number(nowSec) > 0) ? Number(nowSec) : Math.floor(Date.now() / 1000);
		var diff = Math.max(0, now - ts);
		if (diff < 60) return '1m';
		var m = Math.floor(diff / 60);
		if (m < 60) return m + 'm';
		var h = Math.floor(m / 60);
		if (h < 48) return h + 'h';
		return Math.floor(h / 24) + 'd';
	};

	// ReasonButton delegate: elements with data-pw-reason explain how to unlock disabled actions on click/tap
	document.addEventListener('click', function (ev) {
		var t = ev.target && ev.target.closest ? ev.target.closest('[data-pw-reason]') : null;
		if (!t) return;
		var reason = t.getAttribute('data-pw-reason') || '';
		if (reason && (t.getAttribute('aria-disabled') === 'true' || t.classList.contains('is-reason-off'))) {
			ev.preventDefault();
			ev.stopPropagation();
			if (typeof window.pwToast === 'function') {
				window.pwToast(reason, 'warn');
			}
		}
	}, true);


	function pwInitCompactFieldRows() {
		var groups = [
			["failover_testing_time", "failover_connect_timeout", "failover_retry_num"],
			["update_week_mode", "update_time_mode", "update_interval_mode"]
		];
		groups.forEach(function (sfxList) {
			var rows = [];
			sfxList.forEach(function (sfx) {
				var el = document.querySelector('[name$=".' + sfx + '"]');
				var r = el && el.closest ? el.closest('.cbi-value') : null;
				if (r && rows.indexOf(r) === -1) rows.push(r);
			});
			if (rows.length < 2) return;
			var parent = rows[0].parentNode;
			if (!parent || (parent.classList && parent.classList.contains('pw-cbi-inline-trio'))) return;
			for (var i = 1; i < rows.length; i++) {
				if (rows[i].parentNode !== parent) return;
			}
			var wrap = document.createElement('div');
			wrap.className = 'pw-cbi-inline-trio';
			parent.insertBefore(wrap, rows[0]);
			rows.forEach(function (r) { wrap.appendChild(r); });
			var syncWrapVis = function () {
				var anyVis = rows.some(function (r) {
					return r.style.display !== 'none' && !r.hasAttribute('hidden');
				});
				wrap.style.display = anyVis ? '' : 'none';
			};
			syncWrapVis();
			if (window.MutationObserver) {
				var mo = new MutationObserver(syncWrapVis);
				rows.forEach(function (r) { mo.observe(r, { attributes: true, attributeFilter: ['style', 'class', 'hidden'] }); });
			}
		});
	}


	/* ======================================================================
	 * r49: LAN-HTTP-Safe Clipboard Helper, ReDoS-Safe Regex Helper &
	 *      Global Settings Search (Ctrl+K / '/') + Cross-Page Auto-Expand
	 * ====================================================================== */
	window.pwCopyTextFallback = function (text, onDone) {
		var str = String(text == null ? '' : text);
		var finish = function (ok) {
			if (typeof onDone === 'function') onDone(!!ok);
		};
		if (navigator.clipboard && window.isSecureContext) {
			navigator.clipboard.writeText(str).then(function () {
				finish(true);
			}).catch(function () {
				finish(execCopy(str));
			});
			return;
		}
		finish(execCopy(str));

		function execCopy(val) {
			var ta = document.createElement('textarea');
			ta.value = val;
			ta.setAttribute('readonly', 'readonly');
			ta.style.cssText = 'position:fixed;top:-9999px;left:-9999px;opacity:0;';
			document.body.appendChild(ta);
			ta.focus();
			ta.select();
			var ok = false;
			try {
				ok = document.execCommand('copy');
			} catch (e) {
				ok = false;
			}
			document.body.removeChild(ta);
			return ok;
		}
	};

	function pwEscapeRegexLiteral(str) {
		return String(str == null ? '' : str).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
	}

	function pwHasNestedQuantifierRisk(pat) {
		return /\([^()]*[+*][^()]*\)[+*{]/.test(pat);
	}

	window.pwCompileSafeRegex = function (pattern) {
		var raw = String(pattern == null ? '' : pattern).trim();
		if (!raw) return { ok: true, re: null, error: '' };
		if (raw.length > 256) {
			return { ok: false, re: null, error: 'Regex pattern too long (>256 chars)' };
		}
		if (pwHasNestedQuantifierRisk(raw)) {
			return { ok: false, re: null, error: 'Unsafe nested quantifier blocked' };
		}
		try {
			return { ok: true, re: new RegExp(raw, 'i'), error: '' };
		} catch (e) {
			return { ok: false, re: null, error: (e && e.message) ? String(e.message) : 'Invalid regular expression' };
		}
	};

	window.pwBuildSmartRegExp = function (pattern, explicitRegexMode) {
		var raw = String(pattern == null ? '' : pattern).trim();
		if (!raw) return { ok: true, re: null, isRegex: false, fallbackLiteral: false, hint: '' };
		var slashMatch = (!explicitRegexMode && raw.length >= 3) ? raw.match(/^\/(.+)\/([igmsu]*)$/) : null;
		if (!explicitRegexMode && !slashMatch) {
			return { ok: true, re: null, isRegex: false, fallbackLiteral: false, hint: '' };
		}
		var body = slashMatch ? slashMatch[1] : raw;
		var flags = slashMatch ? (slashMatch[2].indexOf('i') >= 0 ? slashMatch[2] : (slashMatch[2] + 'i')) : 'i';
		flags = flags.replace(/g/g, '');
		if (body.length <= 256 && !pwHasNestedQuantifierRisk(body)) {
			try {
				return { ok: true, re: new RegExp(body, flags), isRegex: true, fallbackLiteral: false, hint: '' };
			} catch (e) {
				var fbRe = new RegExp(pwEscapeRegexLiteral(raw), 'i');
				return {
					ok: true,
					re: fbRe,
					isRegex: true,
					fallbackLiteral: true,
					hint: (e && e.message) ? String(e.message) : 'Literal fallback'
				};
			}
		}
		return {
			ok: true,
			re: new RegExp(pwEscapeRegexLiteral(raw.slice(0, 128)), 'i'),
			isRegex: true,
			fallbackLiteral: true,
			hint: 'Literal fallback'
		};
	};

	window.pwTestSafeRegex = function (re, text) {
		if (!re) return true;
		var sample = String(text == null ? '' : text);
		if (sample.length > 512) sample = sample.slice(0, 512);
		try {
			return re.test(sample);
		} catch (e) {
			return false;
		}
	};

	function gsT(key, zhFb) {
		var dict = window.KW_GSEARCH_I18N || {};
		return pwDecodePcdata(dict[key] || zhFb);
	}

	var KWALL_SETTINGS_CATALOG = [
		{ cat: '概览与基础', title: '主开关与运行场景 (出国代理 / 回国模式)', desc: '总开关、运行模式预设与全局主节点切换', kw: 'main switch enabled outbound returnhome 主开关 出国 回国 运行场景 全局节点', path: '/settings', hl: 'enabled' },
		{ cat: '概览与基础', title: '零重载实时切换台与隐藏超时节点', desc: '毫秒级热切主节点、按调用链自动定向排空旧连接、隐藏超时节点、一键快切全局/分流/直连模式', kw: 'live switchboard hot switch drain old connections hide timeout degraded self heal sparkline route mode quick switch 实时切换 热切换 秒切 定向清流 隐藏超时 零重载 亚健康', path: '/settings', hl: 'pw_ls_toggle_btn' },
		{ cat: '节点与订阅', title: '单订阅协议过滤白名单与节点名称幂等前缀', desc: '按 VLESS / Hysteria2 / TUIC / AnyTLS 协议类型筛选订阅节点并自动冠以机场专属前缀', kw: 'subscription protocol filter whitelist blacklist remark prefix 订阅 协议过滤 白名单 黑名单 节点前缀 幂等前缀', path: '/node_list?tab=overview', tab: 'overview', hl: 'pw_nm_overview_panel' },
		{ cat: '连接与诊断', title: '定时更新结构化执行台账与事件日志簿 (Logbook)', desc: '查看订阅与分流规则集定时更新起止耗时、304 状态、节点变更数及系统自愈台账', kw: 'cron ledger scheduled task execution history logbook 定时任务 执行台账 历史 耗时 304 订阅日志 规则更新台账', path: '/log?type=logbook', hl: '' },
		{ cat: '概览与基础', title: '基础 DNS / 一键智能测速调优', desc: '直连 DNS、远程 DoH/DoH3 与自动测速择优（默认常驻展开）', kw: 'base dns auto tune doh doh3 基础dns 智能测速 自动调优 223.5.5.5 8.8.8.8 1.1.1.1', path: '/settings', hl: 'v2ray_dns_mode' },
		{ cat: '高级 DNS', title: 'FakeDNS 总开关与真实 IP 场景豁免', desc: '统一总开关：为所有代理域名与分流代理通道返回虚拟 FakeIP，并为游戏/银行/STUN 自动保留真实 IP', kw: 'fakedns fakeip bypass presets remote_fakedns 虚拟ip 秒开 游戏 网银 stun', path: '/other?tab=adv', tab: 'adv', hl: 'remote_fakedns' },
		{ cat: '透明转发', title: '禁用代理 QUIC (UDP 443 回退 TCP)', desc: '权威单一开关：规避晚高峰运营商对海外 UDP 443 的 QoS 限速丢包，无感回退 TCP', kw: 'quic udp 443 http3 youtube 卡顿 限速 丢包 disable proxy quic', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'udp_proxy_drop_ports' },
		{ cat: '智能优选', title: '智能优选与故障自动切换 (Smart Optimal)', desc: '多备选节点健康探测、高倍率剔除、故障秒切与自动回切主节点', kw: 'smart optimal failover backup health check 智能优选 故障转移 自动切换 备选池 回切', path: '/failover', hl: 'failover_enable' },
		{ cat: '节点与订阅', title: '节点列表、单进程极速批量真测速、真 UDP 探测与清理超时', desc: '单实例批量 URL 测速、真 UDP 连通探测、一键清理超时节点、解锁探测与二维码分享', kw: 'node list urltest tcping udp stun speed microtest mbps keep_top keep top chain timeline clean timeout clean_timeout custom json custom_json security plaintext unlock qrcode share 节点列表 批量测速 真udp 带宽微测 智能瘦身 链式轨道 清理超时 自定义出站 安全风险 解锁 二维码 分享链接 去重', path: '/node_list?tab=list', tab: 'list', hl: 'pw_nodelist_toolbar' },
		{ cat: '节点与订阅', title: '全格式机场订阅管理 (Clash / Sing-Box / Surge / Surfboard)、地区策略组与悬空引用巡检', desc: '兼容 Surge/Surfboard .conf 订阅与 [Panel] 公告、自动测速排序、无 UDP 预警与悬空节点引用一键修复', kw: 'subscription airport surge surfboard managed-config panel dangling references no-udp filter cron quota profile-title support-url post_update_workflow workflow region group 机场 订阅 悬空引用 无udp 定时更新 自动命名 官网 失败定责 地区策略组', path: '/node_list?tab=overview', tab: 'overview', hl: 'pw_nm_overview_panel' },
		{ cat: '分流与设备', title: '简洁分流与通道策略 (Simple Shunt)', desc: '按 AI / 流媒体 / 游戏 / 国内直连将流量分流至不同节点或动态区域池', kw: 'simple shunt rules openai netflix telegram youtube 简洁分流 分流规则 通道 策略 极简分流', path: '/simple_shunt?tab=rules', tab: 'rules', hl: 'cbi-kwall-simple_shunt_rule' },
		{ cat: '分流与设备', title: '分流拓扑全景图与规则试运行 (Dry-Run)', desc: '可视化检视分流链路与输入任意域名/IP 模拟命中通道', kw: 'shunt topology dry run simulate 分流拓扑 试运行 模拟匹配 全景图', path: '/simple_shunt?tab=topology', tab: 'topology', hl: 'pw_shunt_flat_tabs' },
		{ cat: '分流与设备', title: '局域网设备访问控制 (按 MAC / IP 分流或免代理)', desc: '指定手机、电视、NAS、游戏机走全局、直连免代理或专属节点', kw: 'device access control lan acl mac ip 局域网设备 访问控制 旁路 免代理 电视 游戏机 nas', path: '/devices', hl: 'cbi-kwall' },
		{ cat: '分流与设备', title: '自定义列表（直连 / 代理 / 屏蔽）', desc: '单节点与分流模式通用的三栏域名/IP/CIDR 混贴编辑器（直连列表、代理列表、屏蔽黑洞，保存即热生效）', kw: 'custom lists rule lists whitelist blacklist block direct proxy 自定义列表 自定义规则 白名单 黑名单 直连列表 代理列表 屏蔽列表 固定直连 固定代理 固定屏蔽', path: '/simple_shunt?tab=pin_lists', tab: 'pin_lists', hl: 'pw_pin_lists_panel' },
		{ cat: '分流与设备', title: '规则集透视镜 (SRS / Geosite 查询)', desc: '检索内置规则集中包含哪些具体域名与网段，一键核查归属', kw: 'rule-set inspector srs geosite geoip 规则集透视 搜索域名 包含查询', path: '/rule?tab=srs_view', tab: 'srs_view', hl: 'pw_shunt_flat_tabs' },
		{ cat: '分流与设备', title: '规则库更新与外部规则集防毒化缓存管家 (External Rulesets)', desc: '更新 GFWList/Chnroute，管理自定义远程 SRS/JSON 规则集缓存并一键清理孤儿缓存', kw: 'rule library update external rulesets srs magic orphan cache gfwlist chnroute chnlist geosite 规则更新 外部规则集 缓存管家 孤儿清理 防毒化', path: '/rule?tab=rule_update', tab: 'rule_update', hl: 'pw_shunt_flat_tabs' },
		{ cat: '高级 DNS', title: '外部 DNS 协同模式 (AdGuardHome / MosDNS / SmartDNS)', desc: '固定本地分流 DNS 端口供上游 AdGuardHome 或 MosDNS 无冲突串联', kw: 'external dns coop adguardhome mosdns smartdns 外部dns 协同模式 串联 固定端口 1253', path: '/other?tab=adv', tab: 'adv', hl: 'dns_coop_enable' },
		{ cat: '高级 DNS', title: 'DNS 劫持重定向与过滤代理 IPv6 (AAAA)', desc: '拦截局域网 53 端口防污染（已原生豁免 Tailscale MagicDNS）及过滤海外 AAAA', kw: 'dns redirect hijack filter proxy ipv6 aaaa magicdns tailscale dns重定向 劫持 过滤ipv6', path: '/other?tab=adv', tab: 'adv', hl: 'filter_proxy_ipv6' },
		{ cat: '高级 DNS', title: 'Always-Real-IP 免劫持场景白名单 & 按域名专属 DNS / 本地 CNAME 别名', desc: '游戏主机 STUN、Google Voice、网银绕过 FakeIP 拿真实 IP，以及多 IP Hosts 与 CNAME 域名别名', kw: 'always-real-ip always real ip fakeip bypass game console stun google voice cname alias hosts per-domain dns overrides intranet 真实ip 游戏联机 网银 域名别名 企业内网 专属dns', path: '/other?tab=adv&expand=dns_overrides', tab: 'adv', expand: 'dns_overrides', hl: 'fakeip_bypass_presets' },
		{ cat: '透明转发', title: '透明代理引擎 (标准 nftables / TUN 混合 / 全量 TUN)', desc: '切换 Redirect+TProxy 标准模式与 Sing-Box TUN 虚拟网卡引擎', kw: 'transparent proxy engine tun hybrid tproxy redirect 透明代理引擎 虚拟网卡 混合模式', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'proxy_engine' },
		{ cat: '透明转发', title: '双栈海外 IPv6 防漏护盾 & IPv6 TProxy', desc: '保留国内 IPv6 满速直连，自动阻断海外直连 IPv6 泄漏或启用 IPv6 代理', kw: 'dual-stack ipv6 leak guard ipv6 tproxy 双栈 ipv6防漏 ipv6代理 泄漏', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'ipv6_leak_guard' },
		{ cat: '透明转发', title: 'WebRTC 真实公网 IP 防漏保护', desc: '阻断浏览器 STUN 旁路探测真实宽带公网 IP', kw: 'webrtc stun leak protection 防漏 真实ip 浏览器泄漏', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'webrtc_leak_guard' },
		{ cat: '透明转发', title: '重载零泄漏护盾 (Reload Zero-Leak Shield)', desc: '完整重载窗口期通过独立内核护盾表原子拦截代理流量外泄，国内直连零中断并防止 TUN 路由回落泄漏', kw: 'reload zero leak shield guard blackhole quic fallback tun table 106 重载 零泄漏 防漏 护盾 黑洞 重启泄漏', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'reload_leak_guard' },
		{ cat: '透明转发', title: '路由器本机代理与本机直连豁免服务 (DDNS / Tailscale / Samba)', desc: '控制路由器自身流量是否走代理，并豁免本机 BT/PT、DDNS、ZeroTier 等进程', kw: 'localhost proxy local bypass daemons ddns tailscale zerotier aria2 qbittorrent 本机代理 本机豁免', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'localhost_proxy' },
		{ cat: '透明转发', title: 'TCP/UDP 转发端口、不转发豁免与 DSCP/FWMark 标记', desc: '统一管理透明代理拦截端口、PT 下载豁免端口及 DSCP/fwmark 免代理标记', kw: 'redir ports no redir ports bypass dscp fwmark mwan3 转发端口 不转发端口 端口豁免 标记', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'tcp_redir_ports' },
		{ cat: '核心与抗封锁', title: '本地 Socks5 / HTTP 混合代理监听', desc: '开启局域网显式代理端口 (Socks5 / HTTP Mixed Port)', kw: 'socks5 http mixed port 本地代理 混合端口 显式代理', path: '/other?tab=Socks', tab: 'Socks', hl: 'socks_enabled' },
		{ cat: '核心与抗封锁', title: '抗 SNI 分片与伪装 (TLS Fragment / SNI Spoof)', desc: '切分 TLS ClientHello 握手报文对抗极端环境下的 SNI 嗅探阻断', kw: 'tls record tcp fragment sni spoof 抗封锁 分片 伪装 阻断', path: '/other?tab=core', tab: 'core', hl: '_tls_fragment_mode' },
		{ cat: '核心与抗封锁', title: '全局 Cloudflare WARP 洁净出口 (防 Google 送中 / 验证码)', desc: '为代理出站套一层免配置 Cloudflare WARP 洁净落地出口，治愈 Google 送中、频繁验证码与机房 IP 封禁', kw: 'warp clean exit cloudflare 送中 验证码 洁净出口 洗白 落地', path: '/other?tab=core', tab: 'core', hl: '_warp_clean_exit' },
		{ cat: '系统维护', title: '配置备份、快照回滚、WebDAV 云同步与开机延迟启动', desc: '本地备份恢复、WebDAV 云盘一键同步回滚、进程守护与开机延迟', kw: 'backup restore snapshot webdav cloud nas jianguoyun alist nextcloud reset start delay 备份 恢复 快照 云备份 云盘 坚果云 群晖 重置 开机延迟', path: '/other?tab=maintain', tab: 'maintain', hl: '_webdav_cloud_div' },
		{ cat: '系统维护', title: '核心组件版本与 OpenWrt 软件包在线更新', desc: '查看 KWall / Sing-Box / ChinaDNS-NG 版本并通过 opkg / apk 检查与更新软件包', kw: 'app update pkg opkg apk sing-box chinadns-ng version 组件状态 核心版本 软件包更新 升级', path: '/other?tab=maintain', tab: 'maintain', hl: 'app_version' },
		{ cat: '连接与诊断', title: '实时连接监控、直连域名嗅探与一键分流固定', desc: '查看当前局域网所有活跃连接、展开完整路由链路、过滤正则并一键改分流', kw: 'live connections sniff direct pin rule regex 实时连接 活跃连接 嗅探 一键分流 正则', path: '/log?type=conns', tab: 'conns', hl: 'pw_conn_filter_inp' },
		{ cat: '连接与诊断', title: '网络诊断：故障自检、送中检测、受控抓包 (PCAP) 与 NAT 探测', desc: '检测出口 IP 是否被 Google 标记送中、生成 Wireshark SSH 远程抓包命令或导出 2MB 封顶微抓包', kw: 'network diagnostics selfcheck google area check cn marked sshdump wireshark pcap tcpdump packet capture leak shield underlay wan censorship nat fullcone 网络诊断 诊断 自检 送中检测 抓包 远程抓包 隐私防漏 宽带封锁 nat类型', path: '/log?type=diag', tab: 'diag', hl: '_log_fieldset' },
		{ cat: '连接与诊断', title: '结构化事件账本 (Logbook · 异常断电 / 熔断 / 崩溃恢复)', desc: '零闪存磨损折叠记录配置拒绝、异常断电重启、进程守护自愈与订阅/规则更新故障', kw: 'logbook event ledger crash oom power cut unclean exit emergency bypass 事件账本 异常断电 崩溃恢复 熔断历史 故障记录', path: '/log?type=logbook', tab: 'logbook', hl: '_log_fieldset' },
		{ cat: '连接与诊断', title: '运行日志与当前生效 Sing-Box 完整配置检视', desc: '实时查看服务脚本日志、Sing-Box 核心日志（默认凭据脱敏）与当前运行 JSON 配置', kw: 'service log core log mask redact credentials trace session 10m debug running config json 服务日志 核心日志 凭据脱敏 排障录制 限时debug 运行配置', path: '/log?type=main', tab: 'main', hl: 'pw_log_filter_inp' },
		{ cat: '服务端', title: 'KWall 服务端 (回家 VPN / 入站节点部署)', desc: '在公网或家庭有公网 IP 的路由器上一键搭建回家代理服务端', kw: 'server side inbound vpn home 服务端 回家 入站搭建', path: '/server', hl: 'cbi-kwall_server' }
	];

	function pwSwitchTargetSubTab(tabKey) {
		if (!tabKey) return false;
		if (tabKey === 'app_update') tabKey = 'maintain';
		if (tabKey === 'subscribe' || tabKey === 'prefs') tabKey = 'overview';
		if (typeof window.pwSwitchFlatShuntTab === 'function' && document.getElementById('pw_sft_' + tabKey)) {
			window.pwSwitchFlatShuntTab(tabKey, window.location.href, true);
			return true;
		}
		if (typeof window.pwSwitchLogTab === 'function' && document.querySelector('#pw_log_tabs li[data-log-type="' + tabKey + '"]')) {
			window.pwSwitchLogTab(tabKey);
			return true;
		}
		if (typeof window.pwSwitchNodeMgrTab === 'function' && (tabKey === 'list' || tabKey === 'overview')) {
			window.pwSwitchNodeMgrTab(tabKey);
			return true;
		}
		var ucodeLi = document.querySelector('.cbi-section ul.cbi-tabmenu > li[data-tab="' + tabKey + '"], ul.cbi-tabmenu > li[data-tab="' + tabKey + '"]');
		if (ucodeLi) {
			var a = ucodeLi.querySelector('a') || ucodeLi;
			if (a) a.click();
			document.querySelectorAll('.cbi-tabcontainer[data-tab]').forEach(function (pn) {
				pn.setAttribute('data-tab-active', pn.getAttribute('data-tab') === tabKey ? 'true' : 'false');
			});
			if (typeof window.cbi_d_update === 'function') {
				try { window.cbi_d_update(); } catch (e) {}
			}
			return true;
		}
		var compatLi = document.querySelector('ul.cbi-tabmenu > li[id$=".' + tabKey + '"]');
		if (compatLi && compatLi.id) {
			var m = compatLi.id.match(/^tab\.(.+)\.([^.]+)$/);
			if (m && typeof window.cbi_t_switch === 'function') {
				try { window.cbi_t_switch(m[1], m[2]); return true; } catch (e) {}
			}
			var ca = compatLi.querySelector('a');
			if (ca) { ca.click(); return true; }
		}
		return false;
	}

	function pwTriggerTargetExpand(expandKey) {
		if (!expandKey) return;
		if (expandKey === 'underlay') {
			var uBtn = document.getElementById('pw_underlay_toggle_btn');
			var hiddenRow = document.querySelector('div.cbi-value[id$="-v2ray_dns_mode"].pw-adv-hidden');
			if (hiddenRow && typeof window.pwToggleBasicUnderlay === 'function') {
				window.pwToggleBasicUnderlay();
			} else if (hiddenRow && uBtn) {
				uBtn.click();
			}
			return;
		}
		var btnMap = {
			dns_overrides: ['pw_btn_dns_overrides', 'dns_overrides'],
			fwd_mark: ['pw_btn_fwd_mark', 'bypass_dscp']
		};
		var spec = btnMap[expandKey];
		if (spec) {
			var btn = document.getElementById(spec[0]);
			var sample = document.querySelector('div.cbi-value[id$="-' + spec[1] + '"]');
			if (btn && (!sample || sample.classList.contains('pw-adv-hidden') || sample.style.display === 'none')) {
				btn.click();
			}
		}
	}

	function pwFindHighlightTarget(hlKey) {
		if (!hlKey) return null;
		var direct = document.getElementById(hlKey);
		if (direct && direct.offsetParent !== null) {
			return direct.closest('.cbi-value') || direct;
		}
		var cbiRow = document.querySelector('div.cbi-value[id$="-' + hlKey + '"]');
		if (cbiRow && cbiRow.offsetParent !== null) return cbiRow;
		var field = document.querySelector('[id$=".' + hlKey + '"], [name$=".' + hlKey + '"]');
		if (field) {
			var row = field.closest('.cbi-value') || field;
			if (row.offsetParent !== null) return row;
		}
		return direct || cbiRow;
	}

	function pwApplySettingFocus(opts, cleanUrlAfter) {
		if (!opts) return false;
		if (opts.tab) pwSwitchTargetSubTab(opts.tab);
		if (opts.expand) pwTriggerTargetExpand(opts.expand);
		var target = pwFindHighlightTarget(opts.hl);
		if (!target) return false;
		try {
			target.scrollIntoView({ behavior: 'smooth', block: 'center' });
		} catch (e) {
			target.scrollIntoView();
		}
		target.classList.remove('pw-focus-pulse');
		void target.offsetWidth;
		target.classList.add('pw-focus-pulse');
		setTimeout(function () {
			target.classList.remove('pw-focus-pulse');
		}, 2400);
		if (cleanUrlAfter && window.history && window.history.replaceState && window.URL) {
			try {
				var u = new URL(window.location.href);
				var mutated = false;
				if (u.searchParams.has('kwl_hl')) { u.searchParams.delete('kwl_hl'); mutated = true; }
				if (u.searchParams.has('expand')) { u.searchParams.delete('expand'); mutated = true; }
				if (mutated) {
					window.history.replaceState(null, '', u.pathname + u.search + (u.hash || ''));
				}
			} catch (e) {}
		}
		return true;
	}

	function pwCheckPendingDeepLink() {
		if (!window.URLSearchParams) return;
		var sp;
		try {
			sp = new URLSearchParams(window.location.search || '');
		} catch (e) {
			return;
		}
		var hl = sp.get('kwl_hl') || '';
		var exp = sp.get('expand') || '';
		var tab = sp.get('tab') || sp.get('type') || '';
		if (!hl && !exp) return;
		var attempts = 0;
		var tryFocus = function () {
			attempts++;
			var ok = pwApplySettingFocus({ tab: tab, expand: exp, hl: hl }, true);
			if (!ok && attempts < 8) {
				setTimeout(tryFocus, 180);
			}
		};
		setTimeout(tryFocus, 80);
	}

	window.pwFormatReloadTierMsg = function (tier, baseMsg) {
		var prefix = '✓ ';
		if (tier === 'hot') prefix = '⚡ [零断流热生效] ';
		else if (tier === 'core') prefix = '🔄 [平滑重载核心] ';
		else if (tier === 'firewall') prefix = '🛡️ [刷新防火墙规则] ';
		else if (tier === 'saved') prefix = '💾 [已保存待启动] ';
		return prefix + (baseMsg || '');
	};

	window.pwValidateSingboxOutboundJson = function (rawText) {
		var v = String(rawText || '').trim();
		if (!v) return { state: 'empty', message: '' };
		var rendered = v
			.replace(/\{\{\s*tag\s*\}\}/g, 'validate-tag')
			.replace(/\{\{\s*detour\s*\}\}/g, '')
			.replace(/\{\{\s*interface\s*\}\}/g, '');
		var parsed;
		try {
			parsed = JSON.parse(rendered);
		} catch (err) {
			return { state: 'error', message: '✕ JSON 语法错误: ' + ((err && err.message) || 'Invalid JSON') };
		}
		var ob = Array.isArray(parsed) ? parsed[0] : parsed;
		if (!ob || typeof ob !== 'object' || Array.isArray(ob)) {
			return { state: 'error', message: '✕ 顶层必须是 Sing-Box 出站 JSON 对象' };
		}
		var otype = String(ob.type || '').trim().toLowerCase();
		if (!otype) {
			return { state: 'warn', message: '⚠ 缺少必填字段 "type"（例如 "vless"、"hysteria2"、"ssh"）' };
		}
		var rawTag = String(ob.tag || '').trim().toLowerCase();
		var reserved = { 'direct': 1, 'block': 1, 'dns-out': 1, 'kwl-smart': 1, 'kwl-live': 1, 'kwl-spl-def': 1 };
		if (rawTag && reserved[rawTag]) {
			return { state: 'error', message: '✕ "tag" 不能占用系统保留标签 "' + rawTag + '"（建议使用 "{{tag}}"）' };
		}
		if (ob.server_port !== undefined) {
			if (typeof ob.server_port !== 'number' || Math.floor(ob.server_port) !== ob.server_port || ob.server_port < 1 || ob.server_port > 65535) {
				return { state: 'error', message: '✕ "server_port" 必须是 1~65535 的整数（不能写成字符串）' };
			}
		}
		var needSrv = {
			'vless': 1, 'vmess': 1, 'trojan': 1, 'shadowsocks': 1, 'hysteria2': 1,
			'tuic': 1, 'anytls': 1, 'socks': 1, 'http': 1, 'ssh': 1, 'naive': 1, 'shadowtls': 1
		};
		if (needSrv[otype]) {
			if (typeof ob.server !== 'string' || !ob.server.trim()) {
				return { state: 'error', message: '✕ "' + otype + '" 出站缺少有效的字符串字段 "server"' };
			}
			if (ob.server_port === undefined && ob.server_ports === undefined) {
				return { state: 'error', message: '✕ "' + otype + '" 出站缺少必填整数端口 "server_port"' };
			}
		}
		var objFields = ['tls', 'transport', 'multiplex', 'uot'];
		for (var i = 0; i < objFields.length; i++) {
			var fk = objFields[i];
			if (ob[fk] !== undefined && (!ob[fk] || typeof ob[fk] !== 'object' || Array.isArray(ob[fk]))) {
				return { state: 'error', message: '✕ 字段 "' + fk + '" 必须是 JSON 对象（Object）' };
			}
		}
		return {
			state: 'ok',
			message: '✓ Sing-Box 出站 Schema 校验通过 (' + otype + (ob.server ? (' · ' + ob.server + (ob.server_port ? (':' + ob.server_port) : '')) : '') + ')'
		};
	};

	function pwLoadCmdkContext(baseSvc, forceRefresh, cb) {
		var cacheKey = 'kwl_cmdk_ctx_v1';
		if (!forceRefresh && window.sessionStorage) {
			try {
				var raw = sessionStorage.getItem(cacheKey);
				if (raw) {
					var obj = JSON.parse(raw);
					if (obj && obj.ts && (Date.now() - obj.ts) < 30000 && obj.data && obj.data.ok) {
						cb(obj.data);
						return;
					}
				}
			} catch (e) {}
		}
		fetch(baseSvc + '/cmdk_context', { credentials: 'same-origin' })
			.then(function (r) { return r.json(); })
			.then(function (res) {
				if (res && res.ok) {
					try {
						if (window.sessionStorage) {
							sessionStorage.setItem(cacheKey, JSON.stringify({ ts: Date.now(), data: res }));
						}
					} catch (e) {}
					cb(res);
				}
			})
			.catch(function () {});
	}

	function pwInvalidateCmdkCache() {
		try { if (window.sessionStorage) sessionStorage.removeItem('kwl_cmdk_ctx_v1'); } catch (e) {}
	}

	window.pwOpenSettingsSearch = function () {
		if (!document.body) return;
		var existing = document.getElementById('pw_gsearch_modal_mask');
		if (existing) {
			existing.remove();
			return;
		}
		syncThemeMetrics();
		var baseSvc = resolveKwallServiceBase();
		var curPath = ((window.location && window.location.pathname) || '').replace(/\/+$/, '');

		var mask = document.createElement('div');
		mask.id = 'pw_gsearch_modal_mask';
		mask.className = 'pw-modal-mask is-open';

		var card = document.createElement('div');
		card.className = 'cbi-section pw-modal-card';
		card.style.width = 'min(610px, 100%)';

		var headRow = document.createElement('div');
		headRow.className = 'pw-gs-head-row';
		var h3 = document.createElement('h3');
		h3.style.cssText = 'margin:0 !important;padding:0 !important;font-size:15px;';
		h3.textContent = '⚡ ' + gsT('title', '全局命令与设置面板');
		var headRight = document.createElement('div');
		headRight.style.cssText = 'display:inline-flex;align-items:center;gap:6px;';
		var closeBtn = document.createElement('button');
		closeBtn.type = 'button';
		closeBtn.className = 'btn cbi-button cbi-button-neutral';
		closeBtn.style.cssText = 'margin:0 !important;min-width:30px;min-height:30px !important;height:30px;padding:0 8px !important;font-size:12px;';
		closeBtn.textContent = '✕';
		headRight.appendChild(closeBtn);

		var body = document.createElement('div');
		body.className = 'cbi-section-node pw-pad-node';
		body.style.paddingTop = '6px';

		var sWrap = document.createElement('div');
		sWrap.className = 'pw-gs-search-wrap';
		var inp = document.createElement('input');
		inp.type = 'search';
		inp.className = 'cbi-input-text';
		inp.placeholder = gsT('placeholder', '输入命令或设置关键词（如：> 切节点、全局、WARP、更新订阅、Debug、FakeDNS）...');
		inp.autocomplete = 'off';
		sWrap.appendChild(inp);

		var listBox = document.createElement('div');
		listBox.className = 'pw-gs-list';

		var footHint = document.createElement('div');
		footHint.style.cssText = 'margin-top:8px;font-size:11.5px;opacity:0.68;display:flex;justify-content:space-between;flex-wrap:wrap;gap:6px;';
		var fhLeft = document.createElement('span');
		fhLeft.textContent = '↑↓ ' + gsT('nav_hint', '选择 · Enter 执行命令或直达设置 · 输入 ">" 仅看快捷命令');
		var fhRight = document.createElement('span');
		fhRight.textContent = 'Ctrl+K / /';
		footHint.appendChild(fhLeft);
		footHint.appendChild(fhRight);

		headRow.appendChild(h3);
		headRow.appendChild(headRight);
		body.appendChild(sWrap);
		body.appendChild(listBox);
		body.appendChild(footHint);
		card.appendChild(headRow);
		card.appendChild(body);
		mask.appendChild(card);
		document.body.appendChild(mask);

		var filtered = [];
		var activeIdx = 0;
		var liveCmdCatalog = [];

		var close = function () {
			if (mask.parentNode) mask.parentNode.removeChild(mask);
		};
		closeBtn.onclick = close;
		mask.onclick = function (ev) { if (ev.target === mask) close(); };

		function runPostAction(url, formMap, okMsg, tier) {
			close();
			pwInvalidateCmdkCache();
			var fd = new FormData();
			if (formMap) {
				Object.keys(formMap).forEach(function (k) { fd.append(k, formMap[k]); });
			}
			fetch(baseSvc + url, { method: 'POST', body: fd, credentials: 'same-origin' })
				.then(function (r) { return r.json(); })
				.then(function (res) {
					if (res && res.ok) {
						var effTier = res.reload_tier || (res.hot ? 'hot' : tier) || 'core';
						if (window.pwToast) window.pwToast(window.pwFormatReloadTierMsg(effTier, okMsg), 'ok');
						if (typeof window.pwRefreshIp === 'function') setTimeout(function () { window.pwRefreshIp(true); }, 950);
						if (typeof window.pwLoadNodeOverview === 'function') setTimeout(function () { window.pwLoadNodeOverview(true); }, 700);
					} else {
						var errM = (res && res.message) || '操作未能完成';
						if (window.pwToast) window.pwToast('⚠ ' + errM, 'warn');
					}
				})
				.catch(function () {});
		}

		function buildCommandsFromCtx(ctx) {
			if (!ctx || !ctx.ok) return [];
			var cmds = [];
			var isRun = !!ctx.running;
			var curMode = ctx.route_mode || 'chnroute';
			var modeDefs = [
				{ k: 'shunt', lbl: '规则分流 (Simple Shunt)', kw: 'mode route shunt 规则分流 简洁分流' },
				{ k: 'chnroute', lbl: '绕过大陆 (Bypass CN · 临时)', kw: 'mode route chnroute 绕过大陆 大陆白名单' },
				{ k: 'gfwlist', lbl: '仅 GFW 列表 (GFWList · 临时)', kw: 'mode route gfwlist 仅gfw' },
				{ k: 'global', lbl: '全局代理 (Global Proxy · 排障)', kw: 'mode route global 全局代理' },
				{ k: 'direct', lbl: '全局直连 (Global Direct · 临时旁路)', kw: 'mode route direct 全局直连' }
			];
			if (ctx.override_active) {
				cmds.push({
					kind: 'cmd',
					title: '↺ 恢复已保存的常规路由模式',
					desc: '清除 /tmp 内存临时路由覆盖，立即恢复原分流模式',
					cat: '⚡ 快捷命令',
					badge: '可立即执行',
					kw: 'restore mode 恢复路由模式 取消临时',
					run: function () { runPostAction('/quick_switch_route_mode', { mode: 'restore' }, '已恢复常规路由模式', 'core'); }
				});
			}
			modeDefs.forEach(function (m) {
				var isCur = (curMode === m.k && (m.k !== 'shunt' || !ctx.override_active));
				cmds.push({
					kind: 'cmd',
					title: '🔀 切换路由模式 → ' + m.lbl,
					desc: '零 Flash 磨损切换路由器全局流量转发策略',
					cat: '⚡ 路由模式',
					badge: isCur ? '当前生效' : '⚡ 执行',
					blocked: isCur ? '当前生效' : '',
					kw: 'switch切换 ' + m.kw,
					run: function () {
						runPostAction('/quick_switch_route_mode', { mode: m.k, persist: m.k === 'shunt' ? '1' : '0' }, '路由模式已切换为 ' + m.lbl, 'core');
					}
				});
			});

			if (ctx.warp_supported) {
				var wOn = !!ctx.warp_active;
				cmds.push({
					kind: 'cmd',
					title: wOn ? '☁ 关闭全局 Cloudflare WARP 洁净落地出口' : '☁ 开启全局 Cloudflare WARP 洁净落地出口（一键防送中）',
					desc: '在当前代理隧道内部套一层免配置免费 WARP 出口，治愈 Google 送中/验证码与机房 IP 封禁',
					cat: '⚡ 出口保护',
					badge: wOn ? '已开启 · 点击关闭' : '⚡ 一键开启',
					kw: 'warp clean exit 送中 验证码 cloudflare 洗白 落地',
					run: function () {
						runPostAction('/toggle_warp_clean_exit', { scope: 'global', enable: wOn ? '0' : '1' }, wOn ? '已关闭全局 WARP 洁净出口' : '已开启全局 WARP 洁净落地出口', 'core');
					}
				});
			}

			var subCnt = (ctx.subs && ctx.subs.length) || 0;
			cmds.push({
				kind: 'cmd',
				title: '↻ 立即更新全部机场订阅 (' + subCnt + ')',
				desc: '后台拉取全部订阅最新节点并生成变更差异账单',
				cat: '⚡ 订阅维护',
				badge: subCnt > 0 ? '⚡ 执行' : '无订阅源',
				blocked: subCnt > 0 ? '' : '请先添加订阅源',
				kw: 'update refresh subscribe 更新订阅 刷新机场',
				run: function () {
					close();
					pwInvalidateCmdkCache();
					fetch(baseSvc + '/subscribe_manual_all', { method: 'POST', credentials: 'same-origin' })
						.then(function () {
							if (window.pwToast) window.pwToast('↻ 已在后台启动全部订阅更新', 'ok');
						}).catch(function () {});
				}
			});

			var trOn = !!ctx.trace_active;
			cmds.push({
				kind: 'cmd',
				title: trOn ? '⏹ 停止 10 分钟 Debug 抓错会话（恢复 Warn）' : '⏺ 开启 10 分钟 /tmp 内存 Debug 抓错会话',
				desc: '仅在 /tmp 内存记录详细核心日志，到期自动恢复默认级别，零闪存损耗',
				cat: '⚡ 排障工具',
				badge: trOn ? '抓错中 · 点击停止' : (isRun ? '⚡ 执行' : '需先启动服务'),
				blocked: (!trOn && !isRun) ? '服务未运行' : '',
				kw: 'debug trace log 抓错 调试日志 排障',
				run: function () {
					runPostAction('/trace_session_action', { act: trOn ? 'stop' : 'start', duration: '600' }, trOn ? '已免重启停止 Debug 抓错会话' : '已免重启开启 10 分钟 Debug 抓错', 'hot');
				}
			});

			cmds.push({
				kind: 'cmd',
				title: '🌍 运行 Google 送中与区域可用性检测',
				desc: '跳转到网络诊断页并测量当前出口在 Google / YouTube 的识别地区',
				cat: '⚡ 排障工具',
				badge: '⚡ 跳转检测',
				kw: 'google area check 送中 区域 诊断',
				run: function () {
					close();
					window.location.href = baseSvc + '/log?type=diag&autorun=google_area';
				}
			});

			(ctx.nodes || []).forEach(function (n) {
				var lat = n.stalled ? ' · ⚠ 断流' : (n.ms > 0 ? (' · ' + n.ms + 'ms') : '');
				var grp = n.group ? ('[' + n.group + '] ') : '';
				cmds.push({
					kind: 'cmd',
					title: '🚀 切换主节点 → ' + grp + n.remark,
					desc: (n.proto || 'sing-box').toUpperCase() + lat + (isRun ? '（Clash API 零断流热切）' : '（保存为主节点）'),
					cat: '🚀 节点直切',
					badge: n.active ? '当前使用中' : (n.stalled ? '⚠ 假通断流' : (n.ms > 0 ? (n.ms + ' ms') : '⚡ 切换')),
					blocked: n.active ? '当前正在使用' : '',
					kw: 'node switch 切节点 ' + (n.group || '') + ' ' + (n.remark || '') + ' ' + (n.proto || ''),
					run: function () {
						runPostAction('/live_switch_outbound', { scope: 'global', target: n.id }, '已切换至 ' + n.remark, isRun ? 'hot' : 'saved');
					}
				});
			});
			return cmds;
		}

		function executeEntry(item) {
			if (!item) return;
			if (item.kind === 'cmd') {
				if (item.blocked) {
					if (window.pwToast) window.pwToast('ℹ ' + item.blocked, 'info');
					return;
				}
				if (typeof item.run === 'function') item.run();
				return;
			}
			close();
			var targetFull = baseSvc + item.path;
			var qPos = targetFull.indexOf('?');
			var targetPathname = (qPos >= 0 ? targetFull.slice(0, qPos) : targetFull).replace(/\/+$/, '');
			var isSamePage = (curPath === targetPathname) || (curPath === baseSvc && targetPathname === (baseSvc + '/settings'));
			if (isSamePage) {
				pwApplySettingFocus({ tab: item.tab || '', expand: item.expand || '', hl: item.hl || '' }, false);
				return;
			}
			var sep = targetFull.indexOf('?') >= 0 ? '&' : '?';
			var jumpUrl = targetFull + (item.hl ? (sep + 'kwl_hl=' + encodeURIComponent(item.hl)) : '');
			window.location.href = jumpUrl;
		}

		function syncActiveRow(scrollInto) {
			var btns = listBox.querySelectorAll('.pw-gs-item');
			for (var i = 0; i < btns.length; i++) {
				var on = (i === activeIdx);
				btns[i].classList.toggle('is-active', on);
				if (on && scrollInto) {
					try { btns[i].scrollIntoView({ block: 'nearest' }); } catch (e) {}
				}
			}
		}

		function renderList() {
			var rawQ = String(inp.value || '').trim();
			var cmdOnly = false;
			if (rawQ.charAt(0) === '>') {
				cmdOnly = true;
				rawQ = rawQ.slice(1).trim();
			}
			var q = rawQ.toLowerCase();
			var terms = q ? q.split(/\s+/).filter(Boolean) : [];
			var pool = cmdOnly ? liveCmdCatalog : liveCmdCatalog.concat(KWALL_SETTINGS_CATALOG);
			var scored = [];

			for (var i = 0; i < pool.length; i++) {
				var it = pool[i];
				var isCmd = (it.kind === 'cmd');
				if (!terms.length) {
					// When query is empty, show top 7 high-frequency commands + all settings cleanly
					if (isCmd && !cmdOnly && i >= 8) continue;
					scored.push({ it: it, score: (isCmd ? 220 : 100) - i });
					continue;
				}
				var tLow = (it.title || '').toLowerCase();
				var cLow = (it.cat || '').toLowerCase();
				var dLow = (it.desc || '').toLowerCase();
				var kLow = (it.kw || '').toLowerCase();
				var allHit = true;
				var sc = isCmd ? 8 : 0;
				for (var t = 0; t < terms.length; t++) {
					var w = terms[t];
					if (tLow.indexOf(w) >= 0) sc += 32;
					else if (kLow.indexOf(w) >= 0) sc += 22;
					else if (cLow.indexOf(w) >= 0) sc += 12;
					else if (dLow.indexOf(w) >= 0) sc += 8;
					else { allHit = false; break; }
				}
				if (allHit) scored.push({ it: it, score: sc });
			}
			scored.sort(function (a, b) { return b.score - a.score; });
			filtered = scored.slice(0, 60).map(function (x) { return x.it; });
			if (activeIdx >= filtered.length) activeIdx = 0;

			while (listBox.firstChild) listBox.removeChild(listBox.firstChild);
			if (!filtered.length) {
				var empty = document.createElement('div');
				empty.style.cssText = 'padding:22px 12px;text-align:center;font-size:12.5px;opacity:0.68;';
				empty.textContent = gsT('empty', '未找到匹配的命令或设置项，可尝试输入 ">" 查看可执行命令，或输入 DNS、WARP、QUIC、分流');
				listBox.appendChild(empty);
				return;
			}
			filtered.forEach(function (item, idx) {
				var btn = document.createElement('button');
				btn.type = 'button';
				btn.className = 'pw-bare-btn pw-gs-item' + (idx === activeIdx ? ' is-active' : '');
				if (item.blocked) btn.style.opacity = '0.62';
				var main = document.createElement('div');
				main.className = 'pw-gs-main';
				var ttl = document.createElement('div');
				ttl.className = 'pw-gs-title';
				ttl.textContent = item.title;
				var dsc = document.createElement('div');
				dsc.className = 'pw-gs-desc';
				dsc.textContent = item.desc;
				main.appendChild(ttl);
				main.appendChild(dsc);
				var rightWrap = document.createElement('div');
				rightWrap.style.cssText = 'display:inline-flex;align-items:center;gap:5px;flex-shrink:0;';
				if (item.kind === 'cmd' && (item.blocked || item.badge)) {
					var bPill = document.createElement('span');
					bPill.className = 'pw-gs-cat';
					bPill.style.fontWeight = '700';
					if (item.blocked) {
						bPill.textContent = item.blocked;
					} else {
						bPill.textContent = item.badge;
					}
					rightWrap.appendChild(bPill);
				} else {
					var cat = document.createElement('span');
					cat.className = 'pw-gs-cat';
					cat.textContent = item.cat;
					rightWrap.appendChild(cat);
				}
				btn.appendChild(main);
				btn.appendChild(rightWrap);
				btn.addEventListener('mouseenter', function () {
					activeIdx = idx;
					syncActiveRow(false);
				});
				btn.addEventListener('click', function () {
					executeEntry(item);
				});
				listBox.appendChild(btn);
			});
		}

		inp.addEventListener('input', function () { activeIdx = 0; renderList(); });
		inp.addEventListener('keydown', function (ev) {
			if (ev.key === 'Escape') {
				ev.preventDefault();
				close();
			} else if (ev.key === 'ArrowDown') {
				ev.preventDefault();
				if (filtered.length) {
					activeIdx = (activeIdx + 1) % filtered.length;
					syncActiveRow(true);
				}
			} else if (ev.key === 'ArrowUp') {
				ev.preventDefault();
				if (filtered.length) {
					activeIdx = (activeIdx - 1 + filtered.length) % filtered.length;
					syncActiveRow(true);
				}
			} else if (ev.key === 'Enter') {
				ev.preventDefault();
				if (filtered[activeIdx]) executeEntry(filtered[activeIdx]);
			}
		});

		renderList();
		pwLoadCmdkContext(baseSvc, false, function (ctx) {
			if (!document.body.contains(mask)) return;
			liveCmdCatalog = buildCommandsFromCtx(ctx);
			renderList();
		});
		setTimeout(function () { inp.focus(); }, 20);
	};
	function isKwallPageContext() {
		if (document.getElementById('cbi-kwall') || document.getElementById('cbi-kwall-log') || document.getElementById('cbi-kwall_server')) {
			return true;
		}
		var p = (window.location && window.location.pathname) || '';
		return p.indexOf('/services/kwall') !== -1;
	}

	function pwMountGlobalSearchTrigger(allowFallback) {
		if (!document.body || !isKwallPageContext()) return;
		if (document.getElementById('pw_gsearch_open_btn')) return;

		var root = document.getElementById('cbi-kwall') || document.getElementById('cbi-kwall-log') || document.getElementById('cbi-kwall_server');
		if (!root) return;

		var targetTabBar = document.getElementById('pw_shunt_flat_tabs')
			|| document.getElementById('pw_log_tabs')
			|| document.getElementById('pw_nodemgr_tabs')
			|| root.querySelector('ul.cbi-tabmenu');
		if (targetTabBar && window.getComputedStyle(targetTabBar).display === 'none') {
			targetTabBar = null;
		}
		if (!targetTabBar && !allowFallback && root.querySelector('[data-tab-title], .cbi-tabcontainer[data-tab]')) {
			return;
		}

		var btn = document.createElement('button');
		btn.type = 'button';
		btn.id = 'pw_gsearch_open_btn';
		btn.className = 'pw-bare-btn pw-gsearch-trigger';
		btn.title = gsT('btn_tip', '快速搜索并跳转至任意 KWall 设置项 (Ctrl+K 或按 /)');
		var btnLbl = document.createElement('span');
		btnLbl.textContent = '⚡ ' + gsT('btn', '命令 / 搜设置');
		var btnKbd = document.createElement('kbd');
		btnKbd.textContent = 'Ctrl+K';
		btn.appendChild(btnLbl);
		btn.appendChild(btnKbd);
		btn.onclick = function (ev) {
			ev.preventDefault();
			window.pwOpenSettingsSearch();
		};

		if (targetTabBar) {
			var parentEl = targetTabBar.parentElement;
			var tabCs = window.getComputedStyle(targetTabBar);
			var tabBg = (tabCs && tabCs.backgroundColor) || '';
			var hasSegmentedTrackBg = tabBg !== '' && tabBg !== 'transparent' && tabBg !== 'rgba(0, 0, 0, 0)';
			var isShrinkTrack = parentEl && targetTabBar.offsetWidth > 0 && (targetTabBar.offsetWidth < parentEl.clientWidth - 24);
			var isCustomKwallTabs = (targetTabBar.id === 'pw_shunt_flat_tabs' || targetTabBar.id === 'pw_log_tabs' || targetTabBar.id === 'pw_nodemgr_tabs');
			var nextSib = targetTabBar.nextElementSibling;
			var isNativeTabGroup = !isCustomKwallTabs && !!(
				(nextSib && (
					nextSib.hasAttribute('data-initialized') ||
					nextSib.classList.contains('cbi-tabcontainer') ||
					nextSib.classList.contains('cbi-section-node-tabbed')
				)) ||
				(targetTabBar.querySelector && targetTabBar.querySelector('li[id^="tab."]'))
			);

			if (isShrinkTrack || hasSegmentedTrackBg) {
				if (isNativeTabGroup && parentEl) {
					btn.classList.add('pw-gsearch-float-right');
					parentEl.insertBefore(btn, targetTabBar);
				} else if (parentEl) {
					var row = document.createElement('div');
					row.className = 'pw-tabbar-row';
					var mb = parseFloat(tabCs.marginBottom) || 0;
					if (mb > 0) row.style.marginBottom = Math.max(14, Math.round(mb)) + 'px';
					parentEl.insertBefore(row, targetTabBar);
					row.appendChild(targetTabBar);
					row.appendChild(btn);
				}
			} else {
				var prevAuto = false;
				var lis = targetTabBar.children;
				for (var i = 0; i < lis.length; i++) {
					var stAttr = lis[i].getAttribute && (lis[i].getAttribute('style') || '');
					if (stAttr.replace(/\s+/g, '').indexOf('margin-left:auto') !== -1) {
						prevAuto = true;
						break;
					}
				}
				var li = document.createElement('li');
				li.className = 'pw-gsearch-tab-slot' + (prevAuto ? ' has-prev-auto' : '');
				li.appendChild(btn);
				targetTabBar.appendChild(li);
			}
		} else {
			var bar = document.createElement('div');
			bar.className = 'pw-gsearch-standalone-bar';
			bar.appendChild(btn);
			var firstSec = root.querySelector('.cbi-section');
			if (firstSec && firstSec.parentNode === root) {
				root.insertBefore(bar, firstSec);
			} else {
				root.insertBefore(bar, root.firstChild);
			}
		}
	}

	window.pwHasNativeQrDecoder = function () {
		return typeof window.BarcodeDetector === 'function' && typeof window.createImageBitmap === 'function';
	};

	window.pwDecodeQrImageFile = function (fileOrBlob, cb) {
		if (!fileOrBlob || typeof cb !== 'function') return;
		if (!window.pwHasNativeQrDecoder()) {
			cb(false, 'UNSUPPORTED');
			return;
		}
		try {
			var detector = new window.BarcodeDetector({ formats: ['qr_code'] });
			window.createImageBitmap(fileOrBlob).then(function (bmp) {
				return detector.detect(bmp).then(function (codes) {
					try { if (bmp && bmp.close) bmp.close(); } catch (e) {}
					var vals = [];
					(codes || []).forEach(function (c) {
						if (c && c.rawValue && String(c.rawValue).trim()) {
							var rv = String(c.rawValue).trim();
							if (/^sub:\/\//i.test(rv)) {
								try {
									var b64 = rv.slice(6).replace(/#.*$/, '').replace(/-/g, '+').replace(/_/g, '/');
									while (b64.length % 4) b64 += '=';
									var dec = decodeURIComponent(escape(window.atob(b64)));
									if (/^https?:\/\//i.test(dec)) rv = dec;
								} catch (e) {}
							}
							vals.push(rv);
						}
					});
					if (vals.length > 0) cb(true, vals.join('\n'));
					else cb(false, 'NOT_FOUND');
				}, function () {
					try { if (bmp && bmp.close) bmp.close(); } catch (e) {}
					cb(false, 'DETECT_ERR');
				});
			}).catch(function () {
				cb(false, 'IMAGE_ERR');
			});
		} catch (e) {
			cb(false, 'UNSUPPORTED');
		}
	};

	document.addEventListener('keydown', function (ev) {
		if (ev.isComposing || ev.keyCode === 229) return;
		if (!isKwallPageContext()) return;
		if ((ev.ctrlKey || ev.metaKey) && !ev.altKey && (ev.key === 'k' || ev.key === 'K')) {
			ev.preventDefault();
			window.pwOpenSettingsSearch();
			return;
		}
		if ((ev.ctrlKey || ev.metaKey) && !ev.altKey && (ev.key === 's' || ev.key === 'S')) {
			var nqd = document.getElementById('pw_node_quick_drawer_mask');
			if (nqd && nqd.classList.contains('is-open') && typeof window.pwSaveNodeQuickDrawer === 'function') {
				ev.preventDefault();
				window.pwSaveNodeQuickDrawer();
				return;
			}
			var sdr = document.getElementById('pw_shunt_drawer_mask');
			if (sdr && sdr.classList.contains('is-open') && typeof window.pwSaveDrawerRule === 'function') {
				ev.preventDefault();
				window.pwSaveDrawerRule(true);
				return;
			}
			var applyBtn = document.querySelector('.cbi-page-actions .cbi-button-apply:not([disabled]), .cbi-page-actions input[name="cbi.apply"]:not([disabled]), .cbi-page-actions button[name="cbi.apply"]:not([disabled])');
			if (applyBtn && applyBtn.offsetParent !== null) {
				ev.preventDefault();
				applyBtn.click();
				return;
			}
		}
		if (ev.key === 'Escape' && !ev.ctrlKey && !ev.metaKey && !ev.altKey) {
			if (!document.querySelector('.pw-modal-mask.is-open, .pw-side-drawer-mask.is-open, #pw_cmd_palette_mask.is-open')) {
				if (typeof window.dechecked_all_node === 'function' && document.querySelector('#node_list input.nodes_select:checked')) {
					window.dechecked_all_node();
					return;
				}
			}
		}
		if (ev.key === '/' && !ev.ctrlKey && !ev.metaKey && !ev.altKey) {
			var ae = document.activeElement;
			if (ae) {
				var tag = (ae.tagName || '').toUpperCase();
				if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || ae.isContentEditable) {
					return;
				}
			}
			if (document.querySelector('.pw-modal-mask.is-open, .pw-side-drawer-mask.is-open')) {
				return;
			}
			var localInputs = document.querySelectorAll('.cbi-tabcontainer:not([style*="none"]) .pw-filter input[type="search"], #pw_conn_filter_inp, #pw_log_filter_inp, #kw_dev_search, #pw_sri_lookup_inp, #pw_sri_filter_inp, #pw_cl_search_inp');
			for (var li = 0; li < localInputs.length; li++) {
				if (localInputs[li] && localInputs[li].offsetParent !== null) {
					ev.preventDefault();
					localInputs[li].focus();
					if (localInputs[li].select) localInputs[li].select();
					return;
				}
			}
			ev.preventDefault();
			window.pwOpenSettingsSearch();
		}
	});

	function pwBootGlobalSearch() {
		pwMountGlobalSearchTrigger(false);
		setTimeout(function () { pwMountGlobalSearchTrigger(true); }, 450);
		pwCheckPendingDeepLink();
	}

	document.addEventListener('luci-loaded', function () {
		setTimeout(function () { pwMountGlobalSearchTrigger(true); }, 30);
	});
	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', function () {
			setTimeout(pwBootGlobalSearch, 50);
		});
	} else {
		setTimeout(pwBootGlobalSearch, 50);
	}


	/* ======================================================================
	 * r50: Reusable Body-Mounted Fixed Action Popover (Zero Table Clipping)
	 * ====================================================================== */
	var _pwActiveFloatMenu = null;
	var _pwActiveFloatAnchor = null;
	var _pwFloatListenersBound = false;

	window.pwCloseFloatingMenu = function () {
		if (_pwActiveFloatMenu) {
			_pwActiveFloatMenu.style.display = 'none';
			_pwActiveFloatMenu = null;
		}
		if (_pwActiveFloatAnchor) {
			_pwActiveFloatAnchor.removeAttribute('data-pw-open');
			_pwActiveFloatAnchor = null;
		}
	};

	function bindFloatDismissOnce() {
		if (_pwFloatListenersBound) return;
		_pwFloatListenersBound = true;
		document.addEventListener('click', function (e) {
			if (!_pwActiveFloatMenu) return;
			if (_pwActiveFloatMenu.contains(e.target)) return;
			if (_pwActiveFloatAnchor && _pwActiveFloatAnchor.contains(e.target)) return;
			window.pwCloseFloatingMenu();
		});
		document.addEventListener('keydown', function (e) {
			if (e.key === 'Escape' && _pwActiveFloatMenu) {
				window.pwCloseFloatingMenu();
			}
		});
		window.addEventListener('scroll', function () {
			if (_pwActiveFloatMenu) window.pwCloseFloatingMenu();
		}, true);
		window.addEventListener('resize', function () {
			if (_pwActiveFloatMenu) window.pwCloseFloatingMenu();
		});
	}

	window.pwOpenFloatingMenu = function (anchorEl, menuId, items, ev) {
		if (Array.isArray(menuId)) {
			var _it = menuId, _ev = items, _id = (typeof ev === 'string' && ev) ? ev : 'pw_pop_menu_auto';
			menuId = _id; items = _it; ev = _ev;
		}
		if (ev) {
			ev.preventDefault();
			ev.stopPropagation();
		}
		if (!anchorEl || !Array.isArray(items) || !items.length) return;
		bindFloatDismissOnce();
		if (_pwActiveFloatAnchor === anchorEl && _pwActiveFloatMenu && _pwActiveFloatMenu.style.display !== 'none') {
			window.pwCloseFloatingMenu();
			return;
		}
		window.pwCloseFloatingMenu();
		var menu = document.getElementById(menuId);
		if (!menu) {
			menu = document.createElement('div');
			menu.id = menuId;
			menu.className = 'pw-pop-menu';
			menu.setAttribute('role', 'menu');
			document.body.appendChild(menu);
		}
		menu.innerHTML = '';
		items.forEach(function (it) {
			if (!it) return;
			if (it.divider) {
				var hr = document.createElement('div');
				hr.className = 'pw-pop-menu-sep';
				menu.appendChild(hr);
				return;
			}
			var b = document.createElement('button');
			b.type = 'button';
			b.className = 'pw-bare-btn pw-pop-menu-item' + (it.danger ? ' is-danger' : '');
			b.setAttribute('role', 'menuitem');
			if (it.title) b.title = pwDecodePcdata(it.title);
			var ico = document.createElement('span');
			ico.className = 'pw-pop-menu-ico';
			ico.textContent = it.icon || '';
			var lbl = document.createElement('span');
			lbl.className = 'pw-pop-menu-lbl';
			lbl.textContent = pwDecodePcdata(it.label || '');
			b.appendChild(ico);
			b.appendChild(lbl);
			b.addEventListener('click', function (ce) {
				ce.preventDefault();
				ce.stopPropagation();
				window.pwCloseFloatingMenu();
				if (typeof it.onClick === 'function') it.onClick();
			});
			menu.appendChild(b);
		});
		menu.style.visibility = 'hidden';
		menu.style.display = 'flex';
		var rect = anchorEl.getBoundingClientRect();
		var mw = menu.offsetWidth || 184;
		var mh = menu.offsetHeight || 160;
		var vw = window.innerWidth || document.documentElement.clientWidth || 1024;
		var vh = window.innerHeight || document.documentElement.clientHeight || 768;
		var left = rect.right - mw;
		if (left < 8) left = Math.min(vw - mw - 8, Math.max(8, rect.left));
		if (left + mw > vw - 8) left = Math.max(8, vw - mw - 8);
		var top = rect.bottom + 5;
		if (top + mh > vh - 10 && rect.top - mh - 5 >= 8) {
			top = rect.top - mh - 5;
		}
		menu.style.left = Math.round(left) + 'px';
		menu.style.top = Math.round(top) + 'px';
		menu.style.visibility = 'visible';
		anchorEl.setAttribute('data-pw-open', '1');
		_pwActiveFloatMenu = menu;
		_pwActiveFloatAnchor = anchorEl;
	};


	// [[ r53 Top 7: Ephemeral sessionStorage Draft Recovery & custom_json Live JSON Syntax Guard (Zero Password Caching) ]]
	function pwInitEphemeralDraftGuard() {
		if (!window.sessionStorage) return;
		var selectors = [
			'textarea[name$=".custom_outbound_json"]',
			'textarea[name$=".custom_json"]',
			'textarea[name$=".domains"]',
			'textarea[name$=".ip_cidrs"]',
			'textarea[name$=".dns_overrides"]'
		];
		var areas = document.querySelectorAll(selectors.join(','));
		if (!areas.length) return;
		var pageKey = 'kwl_draft_' + (window.location.pathname || '').replace(/[^a-zA-Z0-9_/]/g, '_');

		areas.forEach(function (ta) {
			if (!ta || ta.getAttribute('data-pw-draft-bound') === '1') return;
			ta.setAttribute('data-pw-draft-bound', '1');
			var fieldName = (ta.name || ta.id || 'ta').split('.').pop();
			var storeKey = pageKey + '__' + fieldName;
			var isJsonField = (fieldName === 'custom_json' || fieldName === 'custom_outbound_json');

			// Live Sing-Box semantic schema & syntax validator for custom_outbound_json
			var jsonStatusEl = null;
			if (isJsonField) {
				jsonStatusEl = document.createElement('div');
				jsonStatusEl.style.cssText = 'font-size:11.5px;margin-top:4px;font-weight:600;display:none;';
				ta.parentNode.insertBefore(jsonStatusEl, ta.nextSibling);
				var validateJsonLive = function () {
					var res = window.pwValidateSingboxOutboundJson(ta.value);
					if (res.state === 'empty') {
						jsonStatusEl.style.display = 'none';
						ta.classList.remove('cbi-input-invalid');
						return;
					}
					jsonStatusEl.style.display = 'block';
					jsonStatusEl.style.color = res.state === 'ok' ? '#16a34a' : (res.state === 'warn' ? '#d97706' : '#dc2626');
					jsonStatusEl.textContent = res.message;
					ta.classList.toggle('cbi-input-invalid', res.state === 'error');
				};
				ta.addEventListener('input', validateJsonLive);
				validateJsonLive();
			}

			try {
				var rawSaved = sessionStorage.getItem(storeKey);
				if (rawSaved) {
					var obj = JSON.parse(rawSaved);
					if (obj && typeof obj.val === 'string' && obj.val.trim() !== '' && obj.val !== ta.value && (Date.now() - (obj.ts || 0) < 3600000)) {
						var bar = document.createElement('div');
						bar.style.cssText = 'margin:0 0 6px 0;padding:5px 9px;border-radius:6px;border:1px solid rgba(217,119,6,0.35);background:rgba(217,119,6,0.08);font-size:12px;display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;';
						var txt = document.createElement('span');
						txt.textContent = '📝 ' + gsT('draft_found', '当前会话存在未保存的编辑草稿');
						var acts = document.createElement('span');
						acts.style.cssText = 'display:inline-flex;gap:6px;';
						var rBtn = document.createElement('button');
						rBtn.type = 'button';
						rBtn.className = 'btn cbi-button cbi-button-apply';
						rBtn.style.cssText = 'margin:0 !important;padding:1px 8px;font-size:11.5px;';
						rBtn.textContent = gsT('draft_restore', '恢复草稿');
						rBtn.onclick = function () {
							ta.value = obj.val;
							ta.dispatchEvent(new Event('input', { bubbles: true }));
							bar.remove();
						};
						var dBtn = document.createElement('button');
						dBtn.type = 'button';
						dBtn.className = 'btn cbi-button cbi-button-neutral';
						dBtn.style.cssText = 'margin:0 !important;padding:1px 8px;font-size:11.5px;';
						dBtn.textContent = gsT('draft_discard', '丢弃');
						dBtn.onclick = function () {
							try { sessionStorage.removeItem(storeKey); } catch (e) {}
							bar.remove();
						};
						acts.appendChild(rBtn);
						acts.appendChild(dBtn);
						bar.appendChild(txt);
						bar.appendChild(acts);
						ta.parentNode.insertBefore(bar, ta);
					}
				}
			} catch (e) {}

			var saveTimer = null;
			ta.addEventListener('input', function () {
				if (saveTimer) clearTimeout(saveTimer);
				saveTimer = setTimeout(function () {
					try {
						sessionStorage.setItem(storeKey, JSON.stringify({ val: ta.value, ts: Date.now() }));
					} catch (e) {}
				}, 350);
			});

			var form = ta.closest('form');
			if (form && form.getAttribute('data-pw-draft-form') !== '1') {
				form.setAttribute('data-pw-draft-form', '1');
				form.addEventListener('submit', function () {
					// Clear ephemeral drafts only when form has no client-side invalid fields
					setTimeout(function () {
						if (!form.querySelector('.cbi-input-invalid')) {
							areas.forEach(function (a) {
								var fn = (a.name || a.id || 'ta').split('.').pop();
								try { sessionStorage.removeItem(pageKey + '__' + fn); } catch (e) {}
							});
						}
					}, 10);
				});
			}
		});
	}

	// Ensure anonymous CBI tblsection Add/Remove submit buttons set cbi_state so cbi_validate_form allows section creation/removal
	document.addEventListener('click', function (ev) {
		var btn = ev.target && ev.target.closest ? ev.target.closest('input[type="submit"][name^="cbi.cts."], input[type="submit"][name^="cbi.rts."], button[type="submit"][name^="cbi.cts."], button[type="submit"][name^="cbi.rts."]') : null;
		if (btn && btn.form && btn.name) {
			btn.form.cbi_state = (btn.name.indexOf('cbi.rts.') === 0) ? 'del-section' : 'add-section';
		}
	}, true);

	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', function() { setTimeout(pwInitCompactFieldRows, 40); setTimeout(pwInitEphemeralDraftGuard, 80); });
		document.addEventListener('DOMContentLoaded', boot);
	} else {
		boot();
		setTimeout(pwInitCompactFieldRows, 40);
		setTimeout(pwInitEphemeralDraftGuard, 80);
	}
})();

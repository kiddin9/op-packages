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

	function boot() {
		syncThemeMetrics();
		scrollActiveTabsIntoView();
		setTimeout(function () { syncThemeMetrics(); scrollActiveTabsIntoView(); }, 180);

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
	function buildSmartToastContent(container, rawMsg, opts) {
		var str = String(rawMsg == null ? '' : rawMsg);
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
			actA.textContent = opts.actionText;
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
		var item = document.createElement('div');
		item.className = 'pw-toast is-' + kind;
		var icSpan = document.createElement('span');
		icSpan.style.fontWeight = '700';
		icSpan.textContent = icon;
		var txtSpan = document.createElement('span');
		txtSpan.style.flex = '1';
		buildSmartToastContent(txtSpan, msg, opts);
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

	window.pwConfirmInline = function (btn, confirmLabel, onConfirm) {
		if (!btn || typeof onConfirm !== 'function') return;
		if (btn.getAttribute('data-pw-confirming') === '1') {
			clearTimeout(btn.__pwConfirmTimer);
			btn.removeAttribute('data-pw-confirming');
			btn.classList.remove('pw-inline-confirming');
			if (btn.__pwOrigText != null) {
				if (btn.tagName === 'INPUT') btn.value = btn.__pwOrigText;
				else btn.textContent = btn.__pwOrigText;
			}
			onConfirm();
			return;
		}
		btn.__pwOrigText = (btn.tagName === 'INPUT') ? btn.value : btn.textContent;
		btn.setAttribute('data-pw-confirming', '1');
		btn.classList.add('pw-inline-confirming');
		var lbl = confirmLabel || '确认？';
		if (btn.tagName === 'INPUT') btn.value = lbl;
		else btn.textContent = lbl;
		btn.__pwConfirmTimer = setTimeout(function () {
			btn.removeAttribute('data-pw-confirming');
			btn.classList.remove('pw-inline-confirming');
			if (btn.__pwOrigText != null) {
				if (btn.tagName === 'INPUT') btn.value = btn.__pwOrigText;
				else btn.textContent = btn.__pwOrigText;
			}
		}, 3200);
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
		h3.textContent = opts.title || '确认操作';
		var body = document.createElement('div');
		body.className = 'cbi-section-node pw-pad-node';
		var p = document.createElement('div');
		p.style.cssText = 'font-size:13.5px;line-height:1.6;margin-bottom:14px;white-space:pre-line;';
		p.textContent = opts.message || '';
		var foot = document.createElement('div');
		foot.className = 'pw-modal-footer';
		var bCancel = document.createElement('button');
		bCancel.type = 'button';
		bCancel.className = 'btn cbi-button cbi-button-neutral';
		bCancel.textContent = opts.cancelText || '取消';
		var bOk = document.createElement('button');
		bOk.type = 'button';
		bOk.className = 'btn cbi-button ' + (opts.danger ? 'cbi-button-remove' : 'cbi-button-apply');
		bOk.textContent = opts.confirmText || '确认';

		var close = function () { mask.remove(); };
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

	window.pwCompileSafeRegex = function (pattern) {
		var raw = String(pattern == null ? '' : pattern).trim();
		if (!raw) return { ok: true, re: null, error: '' };
		if (raw.length > 256) {
			return { ok: false, re: null, error: 'Regex pattern too long (>256 chars)' };
		}
		try {
			return { ok: true, re: new RegExp(raw, 'i'), error: '' };
		} catch (e) {
			return { ok: false, re: null, error: (e && e.message) ? String(e.message) : 'Invalid regular expression' };
		}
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
		return dict[key] || zhFb;
	}

	var KWALL_SETTINGS_CATALOG = [
		{ cat: '概览与基础', title: '主开关与运行场景 (出国代理 / 回国模式)', desc: '总开关、运行模式预设与全局主节点切换', kw: 'main switch enabled outbound returnhome 主开关 出国 回国 运行场景 全局节点', path: '/settings', hl: 'enabled' },
		{ cat: '概览与基础', title: '零重载实时切换台 (Live Switchboard)', desc: '不重启防火墙毫秒级热切主节点与各分流通道出站', kw: 'live switchboard hot switch 实时切换 热切换 秒切 零重载', path: '/settings', hl: 'pw_ls_toggle_btn' },
		{ cat: '概览与基础', title: '端口与基础 DNS / 一键智能测速调优', desc: 'TCP/UDP 转发端口、直连 DNS、远程 DoH/DoH3 与自动测速择优', kw: 'ports base dns auto tune doh doh3 端口 基础dns 智能测速 自动调优 223.5.5.5 8.8.8.8 1.1.1.1', path: '/settings?expand=underlay', expand: 'underlay', hl: 'v2ray_dns_mode' },
		{ cat: '概览与基础', title: 'FakeDNS 极速秒开', desc: '为代理域名返回虚拟 FakeIP 消除二次远程 DNS 往返延迟', kw: 'fakedns fakeip 虚拟ip 秒开 远程dns', path: '/settings?expand=underlay', expand: 'underlay', hl: 'remote_fakedns' },
		{ cat: '概览与基础', title: '屏蔽代理 QUIC (UDP 443 回退 TCP)', desc: '规避晚高峰运营商对海外 UDP 443 的 QoS 限速丢包，无感回退 TCP', kw: 'quic udp 443 http3 youtube 卡顿 限速 丢包 disable proxy quic', path: '/settings?expand=underlay', expand: 'underlay', hl: '_basic_disable_proxy_quic' },
		{ cat: '智能优选', title: '智能优选与故障自动切换 (Smart Optimal)', desc: '多备选节点健康探测、高倍率剔除、故障秒切与自动回切主节点', kw: 'smart optimal failover backup health check 智能优选 故障转移 自动切换 备选池 回切', path: '/failover', hl: 'failover_enable' },
		{ cat: '节点与订阅', title: '节点列表、批量测速、区域流媒体解锁与分享二维码', desc: '支持 TCPing / URL 测速、Netflix/GPT 解锁探测、收藏夹与二维码分享', kw: 'node list urltest tcping unlock qrcode share 节点列表 批量测速 解锁 二维码 分享链接 去重', path: '/node_list?tab=list', tab: 'list', hl: 'pw_nodelist_toolbar' },
		{ cat: '节点与订阅', title: '机场订阅管理、关键字黑白名单过滤与定时更新', desc: '添加机场订阅 URL、全局关键字过滤、流量到期展示与定时自动更新', kw: 'subscription airport filter cron quota 机场 订阅 定时更新 关键字过滤 倍率 流量', path: '/node_list?tab=overview', tab: 'overview', hl: 'pw_nm_overview_panel' },
		{ cat: '分流与设备', title: '分流规则与通道策略 (Simple Shunt)', desc: '按 AI / 流媒体 / 游戏 / 国内直连将流量分流至不同节点或动态区域池', kw: 'simple shunt rules openai netflix telegram youtube 分流规则 通道 策略 极简分流', path: '/simple_shunt?tab=rules', tab: 'rules', hl: 'cbi-kwall-simple_shunt_rule' },
		{ cat: '分流与设备', title: '分流拓扑全景图与规则试运行 (Dry-Run)', desc: '可视化检视分流链路与输入任意域名/IP 模拟命中通道', kw: 'shunt topology dry run simulate 分流拓扑 试运行 模拟匹配 全景图', path: '/simple_shunt?tab=topology', tab: 'topology', hl: 'pw_shunt_flat_tabs' },
		{ cat: '分流与设备', title: '局域网设备访问控制 (按 MAC / IP 分流或免代理)', desc: '指定手机、电视、NAS、游戏机走全局、直连免代理或专属节点', kw: 'device access control lan acl mac ip 局域网设备 访问控制 旁路 免代理 电视 游戏机 nas', path: '/devices', hl: 'cbi-kwall' },
		{ cat: '分流与设备', title: '自定义直连 / 代理 / 屏蔽名单', desc: '手动编辑优先匹配的自定义域名与 IP/CIDR 黑白名单', kw: 'custom rule lists whitelist blacklist block direct proxy 自定义规则 白名单 黑名单 强制直连 强制代理 广告屏蔽', path: '/rule?tab=custom_list', tab: 'custom_list', hl: 'pw_shunt_flat_tabs' },
		{ cat: '分流与设备', title: '规则集透视镜 (SRS / Geosite 查询)', desc: '检索内置规则集中包含哪些具体域名与网段，一键核查归属', kw: 'rule-set inspector srs geosite geoip 规则集透视 搜索域名 包含查询', path: '/rule?tab=srs_view', tab: 'srs_view', hl: 'pw_shunt_flat_tabs' },
		{ cat: '分流与设备', title: '规则库版本与在线更新 (GeoIP / Geosite / Chnroute)', desc: '手动或定时更新 GFWList、大陆白名单、大陆 IP 段与 Sing-Box 规则集', kw: 'rule library update gfwlist chnroute chnlist geosite 规则更新 规则库 大陆白名单', path: '/rule?tab=rule_update', tab: 'rule_update', hl: 'pw_shunt_flat_tabs' },
		{ cat: '高级 DNS', title: '外部 DNS 协同模式 (AdGuardHome / MosDNS / SmartDNS)', desc: '固定本地分流 DNS 端口供上游 AdGuardHome 或 MosDNS 无冲突串联', kw: 'external dns coop adguardhome mosdns smartdns 外部dns 协同模式 串联 固定端口 1253', path: '/other?tab=adv', tab: 'adv', hl: 'dns_coop_enable' },
		{ cat: '高级 DNS', title: 'DNS 劫持重定向与过滤代理 IPv6 (AAAA)', desc: '拦截局域网 53 端口防污染（已原生豁免 Tailscale MagicDNS）及过滤海外 AAAA', kw: 'dns redirect hijack filter proxy ipv6 aaaa magicdns tailscale dns重定向 劫持 过滤ipv6', path: '/other?tab=adv', tab: 'adv', hl: 'filter_proxy_ipv6' },
		{ cat: '高级 DNS', title: '按域名指定专属 DNS (企业内网 / 校园网)', desc: '为特定内网或特殊域名单独指定上游 DNS 服务器', kw: 'per-domain dns overrides intranet 企业内网 专属dns 按域名指定', path: '/other?tab=adv&expand=dns_overrides', tab: 'adv', expand: 'dns_overrides', hl: 'dns_overrides' },
		{ cat: '透明转发', title: '透明代理引擎 (标准 nftables / TUN 混合 / 全量 TUN)', desc: '切换 Redirect+TProxy 标准模式与 Sing-Box TUN 虚拟网卡引擎', kw: 'transparent proxy engine tun hybrid tproxy redirect 透明代理引擎 虚拟网卡 混合模式', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'proxy_engine' },
		{ cat: '透明转发', title: '旁路由 / 单臂路由非对称路由兼容', desc: '解决旁路由架构下国内直连 TCP 半开丢包、网页打不开或断流问题', kw: 'side-router bypass gateway asymmetric conntrack invalid 旁路由 单臂路由 非对称 丢包 国内打不开', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'bypass_gateway_compatible' },
		{ cat: '透明转发', title: '双栈海外 IPv6 防漏护盾 & IPv6 TProxy', desc: '保留国内 IPv6 满速直连，自动阻断海外直连 IPv6 泄漏或启用 IPv6 代理', kw: 'dual-stack ipv6 leak guard ipv6 tproxy 双栈 ipv6防漏 ipv6代理 泄漏', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'ipv6_leak_guard' },
		{ cat: '透明转发', title: 'WebRTC 真实公网 IP 防漏保护', desc: '阻断浏览器 STUN 旁路探测真实宽带公网 IP', kw: 'webrtc stun leak protection 防漏 真实ip 浏览器泄漏', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'webrtc_leak_guard' },
		{ cat: '透明转发', title: '路由器本机代理与本机直连豁免服务 (DDNS / Tailscale / Samba)', desc: '控制路由器自身流量是否走代理，并豁免本机 BT/PT、DDNS、ZeroTier 等进程', kw: 'localhost proxy local bypass daemons ddns tailscale zerotier aria2 qbittorrent 本机代理 本机豁免', path: '/other?tab=forwarding', tab: 'forwarding', hl: 'localhost_proxy' },
		{ cat: '透明转发', title: '不转发端口豁免 / DSCP 与 FWMark 报文标记免代理', desc: '跳过 PT 下载端口或按 DSCP / 防火墙 fwmark 豁免特定流量', kw: 'no redir ports bypass dscp fwmark mwan3 不转发端口 端口豁免 标记', path: '/other?tab=forwarding&expand=fwd_mark', tab: 'forwarding', expand: 'fwd_mark', hl: 'tcp_no_redir_ports' },
		{ cat: '核心与抗封锁', title: '本地 Socks5 / HTTP 混合代理监听与 Clash API 面板', desc: '开启局域网显式代理端口 (Mixed Port) 或外部 Web 控制面板', kw: 'socks5 http mixed port clash api metacubexd yacd 本地代理 混合端口 显式代理 控制面板', path: '/other?tab=core', tab: 'core', hl: 'socks_enabled' },
		{ cat: '核心与抗封锁', title: 'TLS SNI 分片与伪装 (抗阻断 TLS Fragment)', desc: '切分 TLS ClientHello 握手报文对抗极端环境下的 SNI 嗅探阻断', kw: 'tls record tcp fragment sni spoof 抗封锁 分片 伪装 阻断', path: '/other?tab=core', tab: 'core', hl: 'record_fragment' },
		{ cat: '系统维护', title: '配置备份、快照回滚、恢复默认与开机延迟启动', desc: '导出完整加密配置备份包、历史快照一键回滚、进程守护与开机延迟', kw: 'backup restore snapshot reset start delay daemon 备份 恢复 快照 重置 开机延迟 进程守护', path: '/other?tab=maintain', tab: 'maintain', hl: 'start_delay' },
		{ cat: '系统维护', title: '核心与运行组件状态 & 自定义二进制路径', desc: '查看 KWall / Sing-Box / ChinaDNS-NG 本地安装版本、闪存空间及 /tmp 内存运行路径', kw: 'app update sing-box version binary path tmp memory 组件状态 核心版本 路径 内存运行', path: '/other?tab=maintain&expand=app_paths', tab: 'maintain', expand: 'app_paths', hl: '_app_version_embed' },
		{ cat: '连接与诊断', title: '实时连接监控、直连域名嗅探与一键分流固定', desc: '查看当前局域网所有活跃连接、展开完整路由链路、过滤正则并一键改分流', kw: 'live connections sniff direct pin rule regex 实时连接 活跃连接 嗅探 一键分流 正则', path: '/log?type=conns', tab: 'conns', hl: 'pw_conn_filter_inp' },
		{ cat: '连接与诊断', title: '分流故障自检、域名路由诊断、NAT 类型探测与脱敏诊断包', desc: '四步瀑布流故障定责、探测 FullCone NAT 游戏连通性及导出排障报告', kw: 'diagnostics selfcheck nat fullcone route matrix dnsmasq 诊断 自检 排障 nat类型 脱敏报告', path: '/log?type=diag', tab: 'diag', hl: '_log_fieldset' },
		{ cat: '连接与诊断', title: '运行日志与当前生效 Sing-Box 完整配置检视', desc: '实时查看服务脚本日志、Sing-Box 核心日志与当前运行 JSON 配置', kw: 'service log core log running config json 服务日志 核心日志 运行配置', path: '/log?type=main', tab: 'main', hl: 'pw_log_filter_inp' },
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
			var hiddenRow = document.querySelector('div.cbi-value[id$="-v2ray_dns_mode"].pw-adv-hidden, div.cbi-value[id$="-_basic_tcp_redir_ports"].pw-adv-hidden');
			if (hiddenRow && typeof window.pwToggleBasicUnderlay === 'function') {
				window.pwToggleBasicUnderlay();
			} else if (hiddenRow && uBtn) {
				uBtn.click();
			}
			return;
		}
		var btnMap = {
			dns_overrides: ['pw_btn_dns_overrides', 'dns_overrides'],
			fwd_mark: ['pw_btn_fwd_mark', 'bypass_dscp'],
			app_paths: ['pw_btn_app_paths', 'sing_box_file']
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
		card.style.width = 'min(580px, 100%)';

		var headRow = document.createElement('div');
		headRow.style.cssText = 'display:flex;align-items:center;justify-content:space-between;padding:12px 16px 6px 16px;';
		var h3 = document.createElement('h3');
		h3.style.cssText = 'margin:0 !important;padding:0 !important;font-size:15px;';
		h3.textContent = '🔍 ' + gsT('title', '全局设置快速直达');
		var closeBtn = document.createElement('button');
		closeBtn.type = 'button';
		closeBtn.className = 'btn cbi-button cbi-button-neutral';
		closeBtn.style.cssText = 'margin:0 !important;padding:2px 9px;font-size:12px;';
		closeBtn.textContent = '✕';

		var body = document.createElement('div');
		body.className = 'cbi-section-node pw-pad-node';
		body.style.paddingTop = '6px';

		var sWrap = document.createElement('div');
		sWrap.className = 'pw-gs-search-wrap';
		var inp = document.createElement('input');
		inp.type = 'search';
		inp.className = 'cbi-input-text';
		inp.placeholder = gsT('placeholder', '搜索任意功能或关键字（如：FakeDNS、TUN、QUIC、旁路由、AdGuard、分片、二维码）...');
		inp.autocomplete = 'off';
		sWrap.appendChild(inp);

		var listBox = document.createElement('div');
		listBox.className = 'pw-gs-list';

		var footHint = document.createElement('div');
		footHint.style.cssText = 'margin-top:8px;font-size:11.5px;opacity:0.66;display:flex;justify-content:space-between;flex-wrap:wrap;gap:6px;';
		footHint.innerHTML = '<span>↑↓ ' + gsT('nav_hint', '选择 · Enter 直达并自动展开定位 · Esc 关闭') + '</span><span>Ctrl+K / /</span>';

		headRow.appendChild(h3);
		headRow.appendChild(closeBtn);
		body.appendChild(sWrap);
		body.appendChild(listBox);
		body.appendChild(footHint);
		card.appendChild(headRow);
		card.appendChild(body);
		mask.appendChild(card);
		document.body.appendChild(mask);

		var filtered = [];
		var activeIdx = 0;

		var close = function () {
			if (mask.parentNode) mask.parentNode.removeChild(mask);
		};
		closeBtn.onclick = close;
		mask.onclick = function (ev) { if (ev.target === mask) close(); };

		function goToItem(item) {
			if (!item) return;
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
			var q = String(inp.value || '').toLowerCase().trim();
			var terms = q ? q.split(/\s+/).filter(Boolean) : [];
			var scored = [];
			for (var i = 0; i < KWALL_SETTINGS_CATALOG.length; i++) {
				var it = KWALL_SETTINGS_CATALOG[i];
				if (!terms.length) {
					scored.push({ it: it, score: 100 - i });
					continue;
				}
				var tLow = it.title.toLowerCase();
				var cLow = it.cat.toLowerCase();
				var dLow = it.desc.toLowerCase();
				var kLow = it.kw.toLowerCase();
				var allHit = true;
				var sc = 0;
				for (var t = 0; t < terms.length; t++) {
					var w = terms[t];
					if (tLow.indexOf(w) >= 0) sc += 30;
					else if (kLow.indexOf(w) >= 0) sc += 20;
					else if (cLow.indexOf(w) >= 0) sc += 12;
					else if (dLow.indexOf(w) >= 0) sc += 8;
					else { allHit = false; break; }
				}
				if (allHit) scored.push({ it: it, score: sc });
			}
			scored.sort(function (a, b) { return b.score - a.score; });
			filtered = scored.map(function (x) { return x.it; });
			activeIdx = 0;

			while (listBox.firstChild) listBox.removeChild(listBox.firstChild);
			if (!filtered.length) {
				var empty = document.createElement('div');
				empty.style.cssText = 'padding:22px 12px;text-align:center;font-size:12.5px;opacity:0.68;';
				empty.textContent = gsT('empty', '未找到匹配的设置项，请尝试输入协议或功能关键词（如 DNS、TUN、QUIC、分流）');
				listBox.appendChild(empty);
				return;
			}
			filtered.forEach(function (item, idx) {
				var btn = document.createElement('button');
				btn.type = 'button';
				btn.className = 'pw-bare-btn pw-gs-item' + (idx === 0 ? ' is-active' : '');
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
				var cat = document.createElement('span');
				cat.className = 'pw-gs-cat';
				cat.textContent = item.cat;
				btn.appendChild(main);
				btn.appendChild(cat);
				btn.addEventListener('mouseenter', function () {
					activeIdx = idx;
					syncActiveRow(false);
				});
				btn.addEventListener('click', function () {
					goToItem(item);
				});
				listBox.appendChild(btn);
			});
		}

		inp.addEventListener('input', renderList);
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
				if (filtered[activeIdx]) goToItem(filtered[activeIdx]);
			}
		});

		renderList();
		setTimeout(function () { inp.focus(); }, 20);
	};

	function isKwallPageContext() {
		if (document.getElementById('cbi-kwall') || document.getElementById('cbi-kwall-log') || document.getElementById('cbi-kwall_server')) {
			return true;
		}
		var p = (window.location && window.location.pathname) || '';
		return p.indexOf('/services/kwall') !== -1;
	}

	function pwMountGlobalSearchTrigger() {
		if (!document.body || !isKwallPageContext()) return;
		if (document.getElementById('pw_gsearch_open_btn')) return;

		var root = document.getElementById('cbi-kwall') || document.getElementById('cbi-kwall-log') || document.getElementById('cbi-kwall_server');
		if (!root) return;

		var targetTabBar = document.getElementById('pw_shunt_flat_tabs')
			|| document.getElementById('pw_log_tabs')
			|| root.querySelector('ul.cbi-tabmenu');
		if (targetTabBar && window.getComputedStyle(targetTabBar).display === 'none') {
			targetTabBar = null;
		}

		var btn = document.createElement('button');
		btn.type = 'button';
		btn.id = 'pw_gsearch_open_btn';
		btn.className = 'pw-bare-btn pw-gsearch-trigger';
		btn.title = gsT('btn_tip', '快速搜索并跳转至任意 KWall 设置项 (Ctrl+K 或按 /)');
		btn.innerHTML = '<span>🔍 ' + gsT('btn', '搜设置') + '</span><kbd>Ctrl+K</kbd>';
		btn.onclick = function (ev) {
			ev.preventDefault();
			window.pwOpenSettingsSearch();
		};

		if (targetTabBar) {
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

	document.addEventListener('keydown', function (ev) {
		if (!isKwallPageContext()) return;
		if ((ev.ctrlKey || ev.metaKey) && (ev.key === 'k' || ev.key === 'K')) {
			ev.preventDefault();
			window.pwOpenSettingsSearch();
			return;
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
			ev.preventDefault();
			window.pwOpenSettingsSearch();
		}
	});

	function pwBootGlobalSearch() {
		pwMountGlobalSearchTrigger();
		pwCheckPendingDeepLink();
	}

	document.addEventListener('luci-loaded', function () {
		setTimeout(pwMountGlobalSearchTrigger, 30);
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
			if (it.title) b.title = it.title;
			var ico = document.createElement('span');
			ico.className = 'pw-pop-menu-ico';
			ico.textContent = it.icon || '';
			var lbl = document.createElement('span');
			lbl.className = 'pw-pop-menu-lbl';
			lbl.textContent = it.label || '';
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

	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', function() { setTimeout(pwInitCompactFieldRows, 40); });
		document.addEventListener('DOMContentLoaded', boot);
	} else {
		boot();
		setTimeout(pwInitCompactFieldRows, 40);
	}
})();

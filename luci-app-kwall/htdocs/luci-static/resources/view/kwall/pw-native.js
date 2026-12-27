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
		p.style.cssText = 'font-size:13.5px;line-height:1.6;margin-bottom:14px;';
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

	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', function() { setTimeout(pwInitCompactFieldRows, 40); });
		document.addEventListener('DOMContentLoaded', boot);
	} else {
		boot();
		setTimeout(pwInitCompactFieldRows, 40);
	}
})();

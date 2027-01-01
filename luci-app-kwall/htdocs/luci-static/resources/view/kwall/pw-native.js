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

	// Patch LuCI's global cbi_submit() so "Save & Apply" (type="button" onclick="cbi_submit(this, 'cbi.apply')")
	// dispatches a real cancelable 'submit' event instead of calling form.submit() directly and bypassing validation.
	function pwInstallValidatedCbiSubmit() {
		if (window.cbi_submit && window.cbi_submit.__pwValidatedCbiSubmit) return;
		var _origCbiSubmit = (typeof window.cbi_submit === 'function') ? window.cbi_submit : null;
		var wrapped = function (elem, name, value, action) {
			var nm = (name != null) ? String(name) : '';
			var elNm = (elem && elem.name != null) ? String(elem.name) : '';
			var skipValidation = (
				nm === 'cbi.skip' || nm === 'cbi.cancel' ||
				/^cbi\.(rts|del|rns|cns|cts|sts)\./.test(nm) ||
				/^cbi\.(rts|del|rns|cns|cts|sts)\./.test(elNm)
			);
			var form = (elem && elem.form) ||
				(elem && elem.closest ? elem.closest('form') : (typeof window.findParent === 'function' ? window.findParent(elem, 'form') : null));
			if (!form) {
				return _origCbiSubmit ? _origCbiSubmit.apply(this, arguments) : false;
			}
			if (skipValidation) {
				if (_origCbiSubmit) return _origCbiSubmit.apply(this, arguments);
				if (action) form.action = action;
				if (nm) {
					var h0 = null;
					var list0 = form.querySelectorAll('input[type="hidden"]');
					for (var i0 = 0; i0 < list0.length; i0++) {
						if (list0[i0].name === nm) { h0 = list0[i0]; break; }
					}
					if (!h0) {
						h0 = document.createElement('input');
						h0.type = 'hidden';
						h0.name = nm;
						form.appendChild(h0);
					}
					h0.value = (value != null && value !== '') ? String(value) : '1';
				}
				HTMLFormElement.prototype.submit.call(form);
				return true;
			}

			var hadAction = form.hasAttribute('action');
			var prevAction = form.getAttribute('action');
			if (action) form.action = action;

			var hidden = null;
			var createdHidden = false;
			var prevHiddenVal = null;
			if (nm) {
				var hiddenList = form.querySelectorAll('input[type="hidden"]');
				for (var hi = 0; hi < hiddenList.length; hi++) {
					if (hiddenList[hi].name === nm) {
						hidden = hiddenList[hi];
						break;
					}
				}
				if (!hidden) {
					hidden = document.createElement('input');
					hidden.type = 'hidden';
					hidden.name = nm;
					createdHidden = true;
					form.appendChild(hidden);
				} else {
					prevHiddenVal = hidden.value;
				}
				hidden.value = (value != null && value !== '') ? String(value) : '1';
			}

			var rollback = function () {
				if (createdHidden && hidden && hidden.parentNode) {
					hidden.parentNode.removeChild(hidden);
				} else if (hidden && prevHiddenVal !== null) {
					hidden.value = prevHiddenVal;
				}
				if (action) {
					if (hadAction && prevAction !== null) form.setAttribute('action', prevAction);
					else form.removeAttribute('action');
				}
			};

			var ev;
			try {
				ev = new SubmitEvent('submit', { bubbles: true, cancelable: true, submitter: elem || null });
			} catch (e) {
				ev = document.createEvent('Event');
				ev.initEvent('submit', true, true);
				try { ev.submitter = elem || null; } catch (e2) {}
			}
			var allowed = form.dispatchEvent(ev);
			if (!allowed || ev.defaultPrevented) {
				rollback();
				return false;
			}

			HTMLFormElement.prototype.submit.call(form);
			return true;
		};
		wrapped.__pwValidatedCbiSubmit = true;
		window.cbi_submit = wrapped;
	}
	pwInstallValidatedCbiSubmit();
	document.addEventListener('DOMContentLoaded', pwInstallValidatedCbiSubmit);
	document.addEventListener('luci-loaded', pwInstallValidatedCbiSubmit);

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

	function isKwallPageContext() {
		if (document.getElementById('cbi-kwall') || document.getElementById('cbi-kwall-log') || document.getElementById('cbi-kwall_server')) {
			return true;
		}
		var p = (window.location && window.location.pathname) || '';
		return p.indexOf('/services/kwall') !== -1;
	}

	document.addEventListener('keydown', function (ev) {
		if (ev.isComposing || ev.keyCode === 229) return;
		if (!isKwallPageContext()) return;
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
			if (!document.querySelector('.pw-modal-mask.is-open, .pw-side-drawer-mask.is-open')) {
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
			var localInputs = document.querySelectorAll('.cbi-tabcontainer:not([style*="none"]) .pw-filter input[type="search"], #pw_conn_filter_inp, #pw_log_filter_inp, #pw_diag_inp, #kw_dev_search, #pw_sri_filter_inp, #pw_cl_search_inp');
			for (var li = 0; li < localInputs.length; li++) {
				if (localInputs[li] && localInputs[li].offsetParent !== null) {
					ev.preventDefault();
					localInputs[li].focus();
					if (localInputs[li].select) localInputs[li].select();
					return;
				}
			}
		}
	});

	document.addEventListener('luci-loaded', function () {
		setTimeout(pwCheckPendingDeepLink, 30);
	});
	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', function () {
			setTimeout(pwCheckPendingDeepLink, 50);
		});
	} else {
		setTimeout(pwCheckPendingDeepLink, 50);
	}


	/* ======================================================================
	 * r50: Reusable Body-Mounted Fixed Action Popover (Zero Table Clipping)
	 * ====================================================================== */
	var _pwActiveFloatMenu = null;
	var _pwActiveFloatAnchor = null;
	var _pwFloatListenersBound = false;

	window.pwCloseFloatingMenu = window.pwCloseFloatingMenus = function () {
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
						var dDict = window.KW_DRAFT_I18N || {};
						txt.textContent = '📝 ' + pwDecodePcdata(dDict.found || '当前会话存在未保存的编辑草稿');
						var acts = document.createElement('span');
						acts.style.cssText = 'display:inline-flex;gap:6px;';
						var rBtn = document.createElement('button');
						rBtn.type = 'button';
						rBtn.className = 'btn cbi-button cbi-button-apply';
						rBtn.style.cssText = 'margin:0 !important;padding:1px 8px;font-size:11.5px;';
						rBtn.textContent = pwDecodePcdata((window.KW_DRAFT_I18N && window.KW_DRAFT_I18N.restore) || '恢复草稿');
						rBtn.onclick = function () {
							ta.value = obj.val;
							ta.dispatchEvent(new Event('input', { bubbles: true }));
							bar.remove();
						};
						var dBtn = document.createElement('button');
						dBtn.type = 'button';
						dBtn.className = 'btn cbi-button cbi-button-neutral';
						dBtn.style.cssText = 'margin:0 !important;padding:1px 8px;font-size:11.5px;';
						dBtn.textContent = pwDecodePcdata((window.KW_DRAFT_I18N && window.KW_DRAFT_I18N.discard) || '丢弃');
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

	// Direct zero-POST GET navigation for ephemeral-draft detail tables; set cbi_state for remaining stock tblsections
	var DIRECT_DRAFT_CTS = {
		'cbi.cts.kwall.socks.': { route: '/socks_config/socks_new_', len: 5 },
		'cbi.cts.kwall_server.server.': { route: '/server_config/srv_new_', len: 6 },
		'cbi.cts.kwall_server.user.': { route: '/server_user_config/usr_new_', len: 6 }
	};
	document.addEventListener('click', function (ev) {
		if (typeof window.pwOpenSocksDrawer === 'function' && ev.target && ev.target.closest) {
			var skAdd = ev.target.closest('input[type="submit"][name="cbi.cts.kwall.socks."], button[type="submit"][name="cbi.cts.kwall.socks."]');
			if (skAdd) {
				ev.preventDefault();
				ev.stopPropagation();
				window.pwOpenSocksDrawer('');
				return;
			}
			var skEdit = ev.target.closest('#cbi-kwall-socks .cbi-button-edit');
			if (skEdit) {
				var sid = skEdit.getAttribute('data-socks-id') || '';
				if (!sid) {
					var oc = skEdit.getAttribute('onclick') || '';
					var om = oc.match(/\/socks_config\/([A-Za-z0-9_-]+)/);
					if (om) sid = om[1];
				}
				if (!sid) {
					var tr = skEdit.closest('tr[id^="cbi-kwall-"]');
					if (tr) sid = tr.id.replace(/^cbi-kwall-/, '');
				}
				if (sid) {
					ev.preventDefault();
					ev.stopPropagation();
					window.pwOpenSocksDrawer(sid);
					return;
				}
			}
		}
		if (typeof window.pwOpenServerDrawer === 'function' && ev.target && ev.target.closest) {
			var srvAdd = ev.target.closest('input[type="submit"][name="cbi.cts.kwall_server.server."], button[type="submit"][name="cbi.cts.kwall_server.server."]');
			if (srvAdd) {
				ev.preventDefault();
				ev.stopPropagation();
				window.pwOpenServerDrawer('');
				return;
			}
			var srvEdit = ev.target.closest('#cbi-kwall_server-server .cbi-button-edit');
			if (srvEdit) {
				var svId = srvEdit.getAttribute('data-server-id') || '';
				if (!svId) {
					var soc = srvEdit.getAttribute('onclick') || '';
					var som = soc.match(/\/server_config\/([A-Za-z0-9_-]+)/);
					if (som) svId = som[1];
				}
				if (!svId) {
					var str = srvEdit.closest('tr[id^="cbi-kwall_server-"]');
					if (str) svId = str.id.replace(/^cbi-kwall_server-/, '');
				}
				if (svId) {
					ev.preventDefault();
					ev.stopPropagation();
					window.pwOpenServerDrawer(svId);
					return;
				}
			}
		}
		if (typeof window.pwOpenServerUserDrawer === 'function' && ev.target && ev.target.closest) {
			var usrAdd = ev.target.closest('input[type="submit"][name="cbi.cts.kwall_server.user."], button[type="submit"][name="cbi.cts.kwall_server.user."]');
			if (usrAdd) {
				ev.preventDefault();
				ev.stopPropagation();
				window.pwOpenServerUserDrawer('');
				return;
			}
			var usrEdit = ev.target.closest('#cbi-kwall_server-user .cbi-button-edit');
			if (usrEdit) {
				var usId = usrEdit.getAttribute('data-user-id') || '';
				if (!usId) {
					var uoc = usrEdit.getAttribute('onclick') || '';
					var uom = uoc.match(/\/server_user_config\/([A-Za-z0-9_-]+)/);
					if (uom) usId = uom[1];
				}
				if (!usId) {
					var utr = usrEdit.closest('tr[id^="cbi-kwall_server-"]');
					if (utr) usId = utr.id.replace(/^cbi-kwall_server-/, '');
				}
				if (usId) {
					ev.preventDefault();
					ev.stopPropagation();
					window.pwOpenServerUserDrawer(usId);
					return;
				}
			}
		}
		var btn = ev.target && ev.target.closest ? ev.target.closest('input[type="submit"][name^="cbi.cts."], input[type="submit"][name^="cbi.rts."], button[type="submit"][name^="cbi.cts."], button[type="submit"][name^="cbi.rts."]') : null;
		if (btn && btn.name && DIRECT_DRAFT_CTS[btn.name]) {
			var spec = DIRECT_DRAFT_CTS[btn.name];
			var bm = (window.location && window.location.pathname || '').match(/^(.*\/admin\/services\/kwall)\b/);
			if (bm) {
				ev.preventDefault();
				ev.stopPropagation();
				var r = (Math.random().toString(36).slice(2, 10) + 'abcdef').slice(0, spec.len);
				window.location.href = bm[1] + spec.route + r;
				return;
			}
		}
		if (btn && btn.form && btn.name) {
			btn.form.cbi_state = (btn.name.indexOf('cbi.rts.') === 0) ? 'del-section' : 'add-section';
		}
	}, true);

	// ======================================================================
	// Shared Form & Side-Drawer Validation + UX Helpers
	// ======================================================================
	window.pwNormNetStr = function (raw, mode) {
		var v = String(raw == null ? '' : raw)
			.replace(/[\u200B-\u200D\uFEFF\u2060]/g, '')
			.replace(/\u3000/g, ' ')
			.replace(/[\uFF10-\uFF19]/g, function (c) { return String.fromCharCode(c.charCodeAt(0) - 0xFEE0); })
			.replace(/[，、]/g, ',')
			.replace(/[。．]/g, '.')
			.replace(/：/g, ':')
			.replace(/；/g, ';')
			.replace(/／/g, '/')
			.replace(/！/g, '!');
		if (mode === 'ports') {
			return v.replace(/[—–－～~\-]/g, ':').replace(/;/g, ',').replace(/\s+/g, '').replace(/,+/g, ',').replace(/^,|,$/g, '');
		}
		if (mode === 'port') {
			return v.replace(/[—–－～~]/g, '-').replace(/\s+/g, '');
		}
		return v.trim().replace(/\s+/g, '');
	};

	window.pwIsIpLiteral = function (raw) {
		var s = String(raw == null ? '' : raw).trim().replace(/^\[|\]$/g, '');
		if (!s) return false;
		var m4 = s.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
		if (m4) {
			for (var i = 1; i <= 4; i++) {
				if (parseInt(m4[i], 10) > 255) return false;
			}
			return true;
		}
		if (s.indexOf(':') !== -1 && /^[0-9a-fA-F:.]+$/.test(s)) {
			var dbl = s.split('::');
			if (dbl.length > 2) return false;
			return s.indexOf(':::') === -1;
		}
		return false;
	};

	window.pwIsValidHostOrIp = function (raw) {
		var s = String(raw == null ? '' : raw).trim().replace(/^\[|\]$/g, '');
		if (!s || s.length > 253) return false;
		if (window.pwIsIpLiteral(s)) return true;
		if (/[\s/:?#@\\]/.test(s) || s.indexOf('..') !== -1 || s.charAt(0) === '.' || s.charAt(0) === '-' || s.slice(-1) === '-') return false;
		var labels = s.split('.');
		for (var i = 0; i < labels.length; i++) {
			var lb = labels[i];
			if (!lb || lb.length > 63) return false;
			if (!/^[A-Za-z0-9_]([A-Za-z0-9_-]*[A-Za-z0-9_])?$/.test(lb)) return false;
		}
		return !/^\d+$/.test(labels[labels.length - 1]);
	};

	window.pwIsValidCidrOrIp = function (raw) {
		var s = String(raw == null ? '' : raw).trim();
		if (!s) return false;
		var slash = s.indexOf('/');
		if (slash === -1) return window.pwIsIpLiteral(s);
		var ip = s.slice(0, slash);
		var pfxStr = s.slice(slash + 1);
		if (!/^\d+$/.test(pfxStr) || !window.pwIsIpLiteral(ip)) return false;
		var pfx = parseInt(pfxStr, 10);
		return ip.indexOf(':') !== -1 ? (pfx >= 0 && pfx <= 128) : (pfx >= 0 && pfx <= 32);
	};

	window.pwIsValidMac = function (raw) {
		return /^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$/.test(String(raw == null ? '' : raw).trim());
	};

	window.pwIsValidPortSpec = function (raw) {
		var v = window.pwNormNetStr(raw, 'ports');
		if (!v) return false;
		var parts = v.split(',');
		for (var i = 0; i < parts.length; i++) {
			var p = parts[i];
			var rm = p.match(/^(\d+):(\d+)$/);
			if (rm) {
				var n1 = parseInt(rm[1], 10), n2 = parseInt(rm[2], 10);
				if (!(n1 >= 1 && n2 <= 65535 && n1 <= n2)) return false;
			} else if (/^\d+$/.test(p)) {
				var n = parseInt(p, 10);
				if (!(n >= 1 && n <= 65535)) return false;
			} else {
				return false;
			}
		}
		return true;
	};

	window.pwB64ByteLen = function (raw) {
		var s = String(raw == null ? '' : raw).trim().replace(/-/g, '+').replace(/_/g, '/');
		if (!s || /[^A-Za-z0-9+/=]/.test(s)) return -1;
		var rem = s.length % 4;
		if (rem === 1) return -1;
		if (rem > 0) s += new Array(5 - rem).join('=');
		try {
			return window.atob(s).length;
		} catch (e) {
			return -1;
		}
	};

	window.pwCheckSs2022Key = function (method, keyStr) {
		var m = String(method || '').toLowerCase();
		if (m.indexOf('2022-blake3-') !== 0) return { ok: true };
		var need = (m.indexOf('aes-128') !== -1) ? 16 : 32;
		var parts = String(keyStr == null ? '' : keyStr).trim().split(':');
		if (!parts.length || !parts[0]) return { ok: false, needBytes: need };
		for (var i = 0; i < parts.length; i++) {
			if (window.pwB64ByteLen(parts[i]) !== need) {
				return { ok: false, needBytes: need };
			}
		}
		return { ok: true, needBytes: need };
	};

	function pwResolveFieldLabel(target) {
		var el = (typeof target === 'string') ? (document.querySelector('label[for="' + target + '"]') || document.getElementById(target)) : target;
		if (!el) return null;
		if (el.tagName === 'LABEL') return el;
		if (el.id) {
			var byFor = document.querySelector('label[for="' + el.id + '"]');
			if (byFor) return byFor;
		}
		if (el.closest) {
			var sd = el.closest('.pw-sd-field, .pw-dr-field, .cbi-value');
			if (sd) {
				return sd.querySelector('.cbi-value-title, .pw-dr-lbl, label');
			}
		}
		return null;
	}

	window.pwSetReqStar = function (target, isReq, tipText) {
		var lbl = pwResolveFieldLabel(target);
		if (!lbl) return;
		var host = lbl;
		var firstSpan = (lbl.children && lbl.children.length > 0 && lbl.children[0].tagName === 'SPAN' && !lbl.children[0].classList.contains('pw-req-star')) ? lbl.children[0] : null;
		if (firstSpan && (lbl.classList.contains('pw-dr-lbl') || (lbl.style && lbl.style.justifyContent === 'space-between'))) {
			host = firstSpan;
		}
		var star = lbl.querySelector('.pw-req-star');
		if (isReq) {
			var rawTxt = (host.textContent || '').replace(/\s*\*$/, '');
			if (host.childNodes.length === 1 && host.childNodes[0].nodeType === 3 && /\*\s*$/.test(host.childNodes[0].nodeValue || '')) {
				host.childNodes[0].nodeValue = rawTxt;
			}
			if (!star) {
				star = document.createElement('span');
				star.className = 'pw-req-star';
				star.textContent = '*';
				host.appendChild(star);
			}
			star.title = tipText || '必填项';
		} else if (star) {
			star.remove();
		}
	};

	function pwFindFieldErrSlot(el) {
		if (!el || !el.parentElement) return null;
		var p = el.parentElement;
		if (p.classList && (p.classList.contains('pw-sd-field') || p.classList.contains('pw-dr-field') || p.classList.contains('cbi-value-field'))) {
			return { parent: p, after: el };
		}
		var gp = p.parentElement;
		if (gp && gp.classList && (gp.classList.contains('pw-sd-field') || gp.classList.contains('pw-dr-field') || gp.classList.contains('cbi-value-field'))) {
			return { parent: gp, after: p };
		}
		return { parent: p, after: el };
	}

	window.pwClearFieldError = function (el) {
		if (typeof el === 'string') el = document.getElementById(el);
		if (!el) return;
		el.classList.remove('pw-input-invalid');
		el.classList.remove('cbi-input-invalid');
		el.removeAttribute('aria-invalid');
		var fid = el.id || el.name || '';
		var scope = (el.closest && el.closest('.pw-sd-field, .pw-dr-field, .cbi-value-field')) || el.parentElement;
		if (scope) {
			scope.querySelectorAll('.pw-field-err-msg').forEach(function (m) {
				if (!fid || !m.getAttribute('data-for') || m.getAttribute('data-for') === fid) {
					m.remove();
				}
			});
		}
	};

	window.pwClearScopeErrors = function (rootEl, bannerElId) {
		if (typeof rootEl === 'string') rootEl = document.getElementById(rootEl);
		if (rootEl && rootEl.querySelectorAll) {
			rootEl.querySelectorAll('.pw-input-invalid, .cbi-input-invalid').forEach(function (el) {
				el.classList.remove('pw-input-invalid');
				el.classList.remove('cbi-input-invalid');
				el.removeAttribute('aria-invalid');
			});
			rootEl.querySelectorAll('.pw-field-err-msg').forEach(function (m) { m.remove(); });
		}
		if (bannerElId) {
			var b = (typeof bannerElId === 'string') ? document.getElementById(bannerElId) : bannerElId;
			if (b) { b.style.display = 'none'; b.textContent = ''; }
		}
	};

	window.pwMarkFieldError = function (el, msg, bannerElId) {
		if (typeof el === 'string') el = document.getElementById(el);
		if (!el) return;
		if (el.closest) {
			var det = el.closest('details');
			if (det && !det.open) det.open = true;
			var advRow = el.closest('.cbi-value.pw-adv-hidden');
			if (advRow && advRow.parentElement) {
				var colBtn = advRow.parentElement.querySelector('.pw-collapse-btn');
				if (colBtn) { try { colBtn.click(); } catch (e) {} }
				advRow.classList.remove('pw-adv-hidden');
			}
		}
		el.classList.add('pw-input-invalid');
		el.setAttribute('aria-invalid', 'true');
		if (msg) {
			var fid = el.id || el.name || '';
			var slot = pwFindFieldErrSlot(el);
			if (slot && slot.parent) {
				var existing = null;
				slot.parent.querySelectorAll('.pw-field-err-msg').forEach(function (m) {
					if (!fid || m.getAttribute('data-for') === fid) existing = m;
				});
				if (!existing) {
					existing = document.createElement('div');
					existing.className = 'pw-field-err-msg';
					if (fid) existing.setAttribute('data-for', fid);
					if (slot.after && slot.after.nextSibling) {
						slot.parent.insertBefore(existing, slot.after.nextSibling);
					} else {
						slot.parent.appendChild(existing);
					}
				}
				existing.textContent = pwDecodePcdata(msg);
			}
			if (bannerElId) {
				var b = (typeof bannerElId === 'string') ? document.getElementById(bannerElId) : bannerElId;
				if (b && b.style.display === 'none') {
					b.textContent = '⚠ ' + pwDecodePcdata(msg);
					b.style.display = 'block';
				}
			}
		}
	};

	window.pwFocusFieldError = function (el, msg, opts) {
		if (typeof el === 'string') el = document.getElementById(el);
		var o = opts || {};
		if (el) {
			window.pwMarkFieldError(el, msg, o.bannerId);
			try { el.scrollIntoView({ behavior: 'smooth', block: 'center' }); } catch (e) { try { el.scrollIntoView(); } catch (e2) {} }
			try { el.focus({ preventScroll: true }); } catch (e3) { try { el.focus(); } catch (e4) {} }
		} else if (o.bannerId) {
			var b = (typeof o.bannerId === 'string') ? document.getElementById(o.bannerId) : o.bannerId;
			if (b && msg) { b.textContent = '⚠ ' + pwDecodePcdata(msg); b.style.display = 'block'; }
		}
		if (msg && (o.toast || (!o.noToast && !o.bannerId)) && typeof window.pwToast === 'function') {
			window.pwToast(msg, 'warn');
		}
	};

	function pwClearInvalidOnEdit(ev) {
		var t = ev && ev.target;
		if (!t) return;
		if (t.classList && (t.classList.contains('pw-input-invalid') || t.classList.contains('cbi-input-invalid'))) {
			window.pwClearFieldError(t);
		}
		var box = t.closest ? t.closest('.cbi-value-field, .pw-sd-field, .pw-dr-field') : null;
		if (box && box.querySelector('.pw-field-err-msg, .pw-input-invalid')) {
			box.querySelectorAll('.pw-input-invalid').forEach(function (el) {
				el.classList.remove('pw-input-invalid');
				el.removeAttribute('aria-invalid');
			});
			box.querySelectorAll('.pw-field-err-msg').forEach(function (m) { m.remove(); });
		}
	}
	document.addEventListener('input', pwClearInvalidOnEdit, true);
	document.addEventListener('change', pwClearInvalidOnEdit, true);

	// Generic frontend required-star guard for CBI forms: eliminates per-page duplicate JS validators
	// while preserving 0ms empty-required-field feedback on both "Save" and "Save & Apply".
	function pwIsCbiRowVisible(row, stopAt) {
		if (!row || !document.body.contains(row)) return false;
		if (row.classList.contains('pw-hidden') || row.classList.contains('cbi-value-hidden')) return false;
		var cur = row;
		while (cur && cur !== document.body && cur !== stopAt) {
			if (cur.getAttribute && cur.getAttribute('data-tab-active') === 'false') return false;
			if (cur.style && cur.style.display === 'none') return false;
			var cs = window.getComputedStyle ? window.getComputedStyle(cur) : null;
			if (cs && cs.display === 'none') return false;
			cur = cur.parentElement;
		}
		return true;
	}

	function pwHasCbiRowValue(row) {
		var ctrls = row.querySelectorAll('input[name^="cbid."], select[name^="cbid."], textarea[name^="cbid."]');
		for (var i = 0; i < ctrls.length; i++) {
			var c = ctrls[i];
			if (c.type === 'checkbox' || c.type === 'radio') {
				if (c.checked && String(c.value || '').trim() !== '') return true;
			} else if (c.tagName === 'SELECT' && c.multiple) {
				var opts = c.selectedOptions || c.options || [];
				for (var j = 0; j < opts.length; j++) {
					if (opts[j].selected && String(opts[j].value || '').trim() !== '') return true;
				}
			} else if (String(c.value || '').trim() !== '') {
				return true;
			}
		}
		var dynItems = row.querySelectorAll('li[data-value]');
		for (var k = 0; k < dynItems.length; k++) {
			if (String(dynItems[k].getAttribute('data-value') || '').trim() !== '') return true;
		}
		var visTxt = row.querySelector('input[type="text"]:not([readonly]), input[type="password"]:not([readonly]), textarea:not([readonly])');
		return !!(visTxt && String(visTxt.value || '').trim() !== '');
	}

	document.addEventListener('submit', function (ev) {
		var form = ev && ev.target;
		if (!form || form.tagName !== 'FORM' || form.getAttribute('data-pw-custom-vld') === '1') return;
		var sub = ev.submitter || document.activeElement;
		if (sub) {
			var sn = String(sub.name || '');
			if (/^cbi\.(cts|rts|rns|cns|sts)\./.test(sn)) return;
			if (sub.classList && (sub.classList.contains('cbi-button-reset') || sub.classList.contains('cbi-button-add'))) return;
		}
		var stars = form.querySelectorAll('.cbi-value > .cbi-value-title .pw-req-star');
		if (!stars || stars.length === 0) return;

		window.pwClearScopeErrors(form);
		var errs = [];
		for (var i = 0; i < stars.length; i++) {
			var row = stars[i].closest ? stars[i].closest('.cbi-value') : null;
			if (!row || !pwIsCbiRowVisible(row, form)) continue;
			if (!pwHasCbiRowValue(row)) {
				var ttlEl = row.querySelector('.cbi-value-title');
				var lbl = String((ttlEl && ttlEl.textContent) || '').replace(/\s*\*\s*$/, '').trim();
				var tip = stars[i].getAttribute('title') || '必填项';
				var msg = lbl ? (lbl + '：' + tip) : tip;
				var target = row.querySelector('.lv-dropdown-display, .mv_list_container, .cbi-dropdown, input:not([type="hidden"]):not([type="button"]):not([type="submit"]), select, textarea')
					|| row.querySelector('.cbi-value-field') || row;
				errs.push({ el: target, msg: msg });
			}
		}
		if (errs.length > 0) {
			ev.preventDefault();
			if (ev.stopImmediatePropagation) ev.stopImmediatePropagation();
			else ev.stopPropagation();
			for (var ei = 1; ei < errs.length; ei++) {
				window.pwMarkFieldError(errs[ei].el, errs[ei].msg);
			}
			window.pwFocusFieldError(errs[0].el, errs[0].msg, { toast: true });
		}
	}, true);

	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', function() { setTimeout(pwInitEphemeralDraftGuard, 80); });
		document.addEventListener('DOMContentLoaded', boot);
	} else {
		boot();
		setTimeout(pwInitEphemeralDraftGuard, 80);
	}
})();

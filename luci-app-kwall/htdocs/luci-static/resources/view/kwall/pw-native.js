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
			var isExplicitDark = document.documentElement.getAttribute('data-darkmode') === 'true';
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

	function syncThemeMetrics() {
		var root = document.documentElement;
		if (!document.body) return;

		var sampleSec = document.querySelector('.cbi-section:not(.pw-modal-card)') || document.querySelector('#maincontent') || document.body;
		var bg = resolveCompositedBg(sampleSec);
		var explicitDark = root.getAttribute('data-darkmode') === 'true';
		var isDark = explicitDark || (bg.yiq < 128);

		if (isDark) {
			root.setAttribute('data-pw-dark', '1');
		} else {
			root.removeAttribute('data-pw-dark');
		}

		root.style.setProperty('--pw-card-bg', 'rgb(' + bg.r + ', ' + bg.g + ', ' + bg.b + ')');
		var fgEl = sampleSec || document.body;
		var fgColor = window.getComputedStyle(fgEl).color;
		if (fgColor) {
			root.style.setProperty('--pw-card-fg', fgColor);
		}

		var realSec = document.querySelector('.cbi-section:not(.pw-modal-card):not(.cbi-tblsection)') || document.querySelector('.cbi-section:not(.pw-modal-card)');
		if (realSec) {
			var scs = window.getComputedStyle(realSec);
			var padL = parseFloat(scs.paddingLeft) || 0;
			if (padL < 4) {
				root.setAttribute('data-pw-zeropad', '1');
				var refChild = realSec.querySelector('h3, .cbi-section-descr, .cbi-value');
				var childPadX = refChild ? (parseFloat(window.getComputedStyle(refChild).paddingLeft) || 16) : 16;
				root.style.setProperty('--pw-sec-pad-x', Math.max(12, Math.min(28, Math.round(childPadX))) + 'px');
			} else {
				root.removeAttribute('data-pw-zeropad');
			}
		}

		probeThemeAccent();
	}

	window.pwSyncNativeTheme = syncThemeMetrics;

	function boot() {
		syncThemeMetrics();
		setTimeout(syncThemeMetrics, 120);
		setTimeout(syncThemeMetrics, 600);

		try {
			var obs = new MutationObserver(function () {
				syncThemeMetrics();
			});
			obs.observe(document.documentElement, {
				attributes: true,
				attributeFilter: ['data-darkmode', 'class', 'style']
			});
			if (document.body) {
				obs.observe(document.body, {
					attributes: true,
					attributeFilter: ['class', 'data-theme']
				});
			}
		} catch (e) {}
	}


	/* ======================================================================
	 * Non-Blocking Toast Notifications, Inline Confirm & Form State Guards
	 * ====================================================================== */
	var toastStack = null;
	window.pwToast = function (msg, type, durationMs) {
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
		txtSpan.textContent = String(msg);
		item.appendChild(icSpan);
		item.appendChild(txtSpan);
		toastStack.appendChild(item);

		var removed = false;
		var close = function () {
			if (removed) return;
			removed = true;
			if (item.parentNode) item.parentNode.removeChild(item);
		};
		item.onclick = close;
		setTimeout(close, durationMs || (kind === 'err' ? 4800 : 3000));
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

	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', boot);
	} else {
		boot();
	}
})();

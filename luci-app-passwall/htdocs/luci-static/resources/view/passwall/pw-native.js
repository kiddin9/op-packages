/*
 * PassWall Multi-Theme Runtime Luminance, Accent & Zero-Padding Card Alignment Sync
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

	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', boot);
	} else {
		boot();
	}
})();

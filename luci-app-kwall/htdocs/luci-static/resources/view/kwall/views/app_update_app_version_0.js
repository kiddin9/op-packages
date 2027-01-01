/* KWall Static View Bundle: app_update_app_version_0 (browser-cached, named context) */
var __KWL_C_app_update_app_version_0 = (window.kwlPopCtx ? window.kwlPopCtx('app_update_app_version_0') : ((window.__KWL_Q && window.__KWL_Q.app_update_app_version_0 && window.__KWL_Q.app_update_app_version_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
	var PKG_ACTION_URL = '' + __KWL_C_app_update_app_version_0.V.url_pkg_update_action + '';
	var MANAGED_APPS = ['kwall', 'sing-box', 'chinadns-ng'];
	var pkgMeta = {};
	var pollTimer = null;
	var busyChecking = false;

	function escHtml(s) {
		return String(s == null ? '' : s)
			.replace(/&/g, '&amp;')
			.replace(/</g, '&lt;')
			.replace(/>/g, '&gt;')
			.replace(/"/g, '&quot;');
	}

	function setLog(txt, show) {
		var box = document.getElementById('pw_pkg_mgr_log');
		if (!box) return;
		if (txt != null) box.textContent = txt;
		box.style.display = show ? 'block' : 'none';
		if (show) box.scrollTop = box.scrollHeight;
	}

	function syncUpgradeAllBtn() {
		var btn = document.getElementById('pw_pkg_upg_all_btn');
		if (!btn) return;
		var upgList = MANAGED_APPS.filter(function(k) {
			return pkgMeta[k] && pkgMeta[k].has_update;
		});
		if (upgList.length > 0) {
			btn.style.display = '';
			btn.setAttribute('data-targets', upgList.join(','));
			btn.textContent = '⬆ ' + _kwlT("Upgrade All") + ' (' + upgList.length + ')';
		} else {
			btn.style.display = 'none';
			btn.removeAttribute('data-targets');
		}
	}

	function renderAppSlot(app, state, info) {
		var slot = document.getElementById('pw_pkg_slot_' + app);
		if (!slot) return;
		if (state === 'checking') {
			slot.innerHTML = '<span class="pw-pkg-state-tag" style="opacity:0.7;">⏳ ' + _kwlT("Checking...") + '</span>';
			return;
		}
		if (state === 'upgrading') {
			slot.innerHTML = '<span class="pw-pkg-state-tag" style="color:#d97706;">⏳ ' + _kwlT("Upgrading...") + '</span>';
			return;
		}
		if (!info) {
			slot.innerHTML = '<button type="button" class="pw-bare-btn pw-pkg-mini-btn" onclick="window.pwCheckOpenWrtPkgs(\'' + app + '\')">' + _kwlT("Check Update") + '</button>';
			return;
		}
		var pkgCode = document.getElementById('pw_pkg_name_' + app);
		if (pkgCode && info.pkg_name) pkgCode.textContent = info.pkg_name;

		var pill = document.getElementById('pw_ver_pill_' + app);
		if (pill && info.local_version) {
			pill.textContent = info.local_version;
			pill.className = 'pw-pill ' + (app === 'sing-box' ? 'pw-pill-blue' : 'pw-pill-green');
		}

		if (info.has_update) {
			var label = info.installed ? ('⬆ ' + _kwlT("Update") + ' ' + escHtml(info.remote_version || '')) : '⬇ ' + _kwlT("Install") + '';
			slot.innerHTML = '<button type="button" class="pw-bare-btn pw-pkg-mini-btn is-upg" onclick="window.pwUpgradeOpenWrtPkgs(\'' + app + '\')">' + label + '</button>';
		} else if (info.feed_missing && !info.installed) {
			slot.innerHTML = '<span class="pw-pkg-state-tag" style="color:#dc2626;">' + _kwlT("Not in Feeds") + '</span>';
		} else {
			slot.innerHTML = '<span class="pw-pkg-state-tag" style="color:#16a34a;">✓ ' + _kwlT("Up to Date") + '</span>';
		}
	}

	window.pwCheckOpenWrtPkgs = function(target) {
		if (busyChecking) return;
		target = target || 'all';
		var targets = (target === 'all') ? MANAGED_APPS.slice() : [target];
		busyChecking = true;
		var checkBtn = document.getElementById('pw_pkg_check_all_btn');
		if (checkBtn) checkBtn.disabled = true;
		targets.forEach(function(k) { renderAppSlot(k, 'checking'); });

		XHR.get(PKG_ACTION_URL, { act: 'check', app: target }, function(x, res) {
			busyChecking = false;
			if (checkBtn) checkBtn.disabled = false;
			if (!x || x.status !== 200 || !res || res.code !== 0) {
				var errMsg = (res && res.error) ? res.error : '' + _kwlT("Failed to check OpenWrt package feeds.") + '';
				setLog('✗ ' + errMsg, true);
				if (window.pwToast) window.pwToast(errMsg, 'err');
				targets.forEach(function(k) { renderAppSlot(k, 'idle', pkgMeta[k] || null); });
				return;
			}
			var items = res.items || {};
			var upgCnt = 0;
			targets.forEach(function(k) {
				if (items[k]) {
					pkgMeta[k] = items[k];
					if (items[k].has_update) upgCnt++;
				}
				renderAppSlot(k, 'done', pkgMeta[k]);
			});
			syncUpgradeAllBtn();
			if (res.feed_warn) {
				setLog('⚠ ' + res.feed_warn, true);
			} else {
				setLog('', false);
			}
			if (window.pwToast) {
				window.pwToast(upgCnt > 0
					? ('' + _kwlT("Found updates for") + ' ' + upgCnt + ' ' + _kwlT("package(s)") + '')
					: '' + _kwlT("All checked packages are up to date") + '', 'ok');
			}
		});
	};

	function pollUpgradeStatus(activeTargets) {
		if (pollTimer) clearTimeout(pollTimer);
		pollTimer = setTimeout(function() {
			XHR.get(PKG_ACTION_URL, { act: 'status' }, function(x, res) {
				if (!x || x.status !== 200 || !res) {
					// rpcd may briefly reload when luci-app-kwall upgrades itself; keep polling
					pollUpgradeStatus(activeTargets);
					return;
				}
				if (res.log) setLog(res.log, true);
				if (res.running) {
					pollUpgradeStatus(activeTargets);
					return;
				}
				var checkBtn = document.getElementById('pw_pkg_check_all_btn');
				var upgAllBtn = document.getElementById('pw_pkg_upg_all_btn');
				if (checkBtn) checkBtn.disabled = false;
				if (upgAllBtn) upgAllBtn.disabled = false;

				if (res.versions) {
					MANAGED_APPS.forEach(function(k) {
						if (res.versions[k]) {
							var pill = document.getElementById('pw_ver_pill_' + k);
							if (pill) {
								pill.textContent = res.versions[k];
								pill.className = 'pw-pill ' + (k === 'sing-box' ? 'pw-pill-blue' : 'pw-pill-green');
							}
							if (pkgMeta[k]) {
								pkgMeta[k].local_version = res.versions[k];
								pkgMeta[k].installed = true;
							}
						}
					});
				}

				if (res.status === 'ok') {
					activeTargets.forEach(function(k) {
						if (pkgMeta[k]) pkgMeta[k].has_update = false;
						renderAppSlot(k, 'done', pkgMeta[k] || { installed: true, has_update: false });
					});
					syncUpgradeAllBtn();
					if (window.pwToast) window.pwToast('' + _kwlT("OpenWrt package update completed") + '', 'ok');
					if (activeTargets.indexOf('kwall') !== -1) {
						setTimeout(function() { window.location.reload(); }, 1500);
					}
				} else {
					activeTargets.forEach(function(k) { renderAppSlot(k, 'done', pkgMeta[k] || null); });
					syncUpgradeAllBtn();
					if (window.pwToast) window.pwToast((res.error || '' + _kwlT("Package update failed") + ''), 'err');
				}
			});
		}, 1500);
	}

	window.pwUpgradeOpenWrtPkgs = function(target) {
		var upgAllBtn = document.getElementById('pw_pkg_upg_all_btn');
		var appParam = target;
		if (target === 'all' && upgAllBtn && upgAllBtn.getAttribute('data-targets')) {
			appParam = upgAllBtn.getAttribute('data-targets');
		}
		var activeTargets = (appParam === 'all') ? MANAGED_APPS.slice() : appParam.split(',');
		var checkBtn = document.getElementById('pw_pkg_check_all_btn');
		if (checkBtn) checkBtn.disabled = true;
		if (upgAllBtn) upgAllBtn.disabled = true;
		activeTargets.forEach(function(k) { renderAppSlot(k, 'upgrading'); });
		setLog('⏳ ' + _kwlT("Starting OpenWrt package manager upgrade...") + '', true);

		var fd = new FormData();
		fd.append('act', 'upgrade');
		fd.append('app', appParam);
		fetch(PKG_ACTION_URL, { method: 'POST', body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || res.code !== 0) {
					if (checkBtn) checkBtn.disabled = false;
					if (upgAllBtn) upgAllBtn.disabled = false;
					var msg = (res && res.error) || '' + _kwlT("Package update failed") + '';
					setLog('✗ ' + msg, true);
					activeTargets.forEach(function(k) { renderAppSlot(k, 'done', pkgMeta[k] || null); });
					if (window.pwToast) window.pwToast(msg, 'err');
					return;
				}
				pollUpgradeStatus(activeTargets);
			})
			.catch(function(err) {
				if (checkBtn) checkBtn.disabled = false;
				if (upgAllBtn) upgAllBtn.disabled = false;
				setLog('✗ ' + (err && err.message ? err.message : String(err)), true);
				activeTargets.forEach(function(k) { renderAppSlot(k, 'done', pkgMeta[k] || null); });
			});
	};

	// Resume status display automatically if a background package upgrade is already running
	document.addEventListener('DOMContentLoaded', function() {
		XHR.get(PKG_ACTION_URL, { act: 'status' }, function(x, res) {
			if (x && x.status === 200 && res && res.running) {
				var t = Array.isArray(res.targets) && res.targets.length ? res.targets : MANAGED_APPS.slice();
				t.forEach(function(k) { renderAppSlot(k, 'upgrading'); });
				if (res.log) setLog(res.log, true);
				pollUpgradeStatus(t);
			}
		});
	});
})();

'use strict';
'require baseclass';
'require ui';
'require poll';
'require daeuniverse.common as daeu';

var DOWNLOAD_MAX_TICKS = 900;

function triggerDashboardDownload(url, type, logBox, progressWrap, onFinish) {
	progressWrap.style.display = 'block';
	logBox.innerText = _('Initializing download task...\n');

	var ticks = 0, pollFn = null;
	var statusError = false, logBeforeError = '';

	function stop() {
		if (pollFn) {
			poll.remove(pollFn);
			pollFn = null;
		}
	}

	function fail(message) {
		stop();
		if (message) {
			logBox.innerText += message + '\n';
			logBox.scrollTop = logBox.scrollHeight;
		}
		if (onFinish)
			onFinish(false);
	}

	daeu.callDownloadDashboard(url, type).then(function(resp) {
		if (!resp || resp.success !== true || !resp.task_id) {
			fail(_('Failed to trigger download:') + ' ' + (resp ? daeu.msgText(resp, _('Unknown error')) : _('Unknown error')));
			return;
		}

		pollFn = function() {
			if (!document.body.contains(progressWrap)) {
				stop();
				return Promise.resolve();
			}

			if (++ticks > DOWNLOAD_MAX_TICKS) {
				fail(_('Download did not finish in time.'));
				return Promise.resolve();
			}

			return daeu.callDownloadStatus(resp.task_id).then(function(sResp) {
				if (!pollFn) return;
				if (!sResp || typeof sResp.status !== 'string' || !sResp.status)
					throw new Error(_('Unknown error'));

				if (statusError) {
					logBox.innerText = logBeforeError;
					statusError = false;
				}

				if (sResp.log) {
					logBox.innerText = sResp.log;
					logBox.scrollTop = logBox.scrollHeight;
				}

				if (sResp.status === 'SUCCESS') {
					stop();
					logBox.scrollTop = logBox.scrollHeight;
					if (onFinish)
						onFinish(true, resp.target_dir);
				} else if (sResp.status === 'FAILED') {
					fail(null);
				} else if (sResp.status === 'BUSY') {
					fail(_('A dashboard download is already running.'));
				} else if (sResp.status === 'SUPERSEDED') {
					fail(_('Download status is no longer available for this task.'));
				}
			}).catch(function(err) {
				if (!pollFn) return;
				if (!statusError) logBeforeError = logBox.innerText;
				statusError = true;
				logBox.innerText = logBeforeError + '\n' + _('Failed to fetch download status:') + ' ' +
					(err.message || err) + ' ' + _('Retrying automatically.');
				logBox.scrollTop = logBox.scrollHeight;
			});
		};

		poll.add(pollFn, 1);
	}).catch(function(err) {
		fail(_('Download error:') + ' ' + (err.message || err));
	});
}

function create(dashType, profile, modal, finishDashboardInstall) {
	var sources = [
		[profile.githubRelease, _('GitHub Release '), '(' + profile.pkgName + ')'],
		[profile.ghfastMirror, modal ? _('Mirror') : _('Mirror 1'), '(ghfast.top)']
	];
	if (!modal) {
		sources.push([profile.ghproxyMirror, _('Mirror 2'), '(ghproxy.net)']);
		sources.push(['custom', _('Custom URL'), '']);
	}
	var customInput = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'style': 'width: 100%;', 'placeholder': 'https://.../' + profile.pkgName });
	var customWrap = E('div', { 'style': 'display: none; margin-top: 8px;' }, [ customInput ]);
	var radios = [];
	var sourceList = E('div', { 'style': 'display: flex; flex-direction: column; gap: 8px;' }, sources.map(function(source, i) {
		var radio = E('input', { 'type': 'radio', 'class': 'cbi-input-radio', 'name': modal ? 'modal_dl_src' : 'dash_dl_src', 'value': source[0] });
		if (i === 0) radio.checked = true;
		radios.push(radio);
		radio.addEventListener('change', function() {
			customWrap.style.display = radio.value === 'custom' && radio.checked ? 'block' : 'none';
		});
		return E('label', { 'style': 'display: flex; align-items: center; gap: 8px; cursor: pointer;' }, [
			radio, E('span', {}, [ E('strong', {}, source[1] + (i > 0 && source[2] ? ' ' : '')), source[2] ])
		]);
	}));
	var logBox = E('div', { 'class': 'dash-log-box' });
	var status = E('div', { 'class': 'alert-message', 'style': 'display: none; margin-bottom: 8px;' });
	var progress = E('div', { 'style': modal ? 'display: none; margin-top: 12px;' : 'display: none; margin: 12px 0;' }, [
		modal ? status : E('div', { 'style': 'font-weight: bold; margin-bottom: 4px;' }, _('Preparing download...')), logBox
	]);
	var cancel = modal ? E('button', { 'type': 'button', 'class': 'btn cbi-button', 'click': ui.hideModal }, _('Cancel')) : null;
	var buttonClass = modal ? 'btn cbi-button cbi-button-action' : 'cbi-button cbi-button-apply';
	var buttonText = modal ? _('Start Update') : _('Start Download & Install Dashboard');
	var button = E('button', { 'type': 'button', 'class': buttonClass }, buttonText);

	function resetButton() {
		button.disabled = false;
		button.className = buttonClass;
		button.innerText = buttonText;
		button.onclick = start;
		if (cancel) {
			cancel.style.display = '';
			cancel.disabled = false;
		}
	}

	function finish(message) {
		resetButton();
		if (!modal) {
			if (message) daeu.showNotification(null, E('p', message), 'warning');
			return;
		}
		status.className = 'alert-message ' + (message ? 'warning' : 'success');
		status.innerText = message || _('Installation completed successfully!');
		status.style.display = 'block';
		if (message) return;
		button.className = 'btn cbi-button cbi-button-apply';
		button.innerText = _('Close');
		button.onclick = function() { ui.hideModal(); };
		cancel.style.display = 'none';
		cancel.disabled = true;
	}

	function start() {
		var selected = radios.filter(function(radio) { return radio.checked; })[0] || radios[0];
		var url = selected.value === 'custom' ? (customInput.value || '').trim() : selected.value;
		if (!url) {
			daeu.showNotification(null, E('p', _('Please enter a valid download URL')), 'error');
			return;
		}
		button.disabled = true;
		button.innerText = _('Processing...');
		if (cancel) cancel.disabled = true;
		status.style.display = 'none';
		triggerDashboardDownload(url, dashType, logBox, progress, function(success, targetDir) {
			if (!success) return finish(_('Installation failed. Please check logs.'));
			finishDashboardInstall(targetDir).then(function(res) {
				finish(res.pending ? _('Saved, but the panel files are not installed yet — download the panel first.') : null);
			}, function(err) {
				finish(err.saved ? err.message : _('Failed to switch dashboard:') + ' ' + (err.message || err));
			});
		});
	}
	button.onclick = start;
	return {
		sources: sourceList, custom: customWrap, progress: progress, button: button, cancel: cancel,
		reset: function() {
			progress.style.display = 'none';
			status.style.display = 'none';
			logBox.innerText = '';
			resetButton();
		}
	};
}

return baseclass.extend({ create: create });

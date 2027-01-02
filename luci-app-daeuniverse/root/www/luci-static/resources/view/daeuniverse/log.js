'use strict';
'require view';
'require ui';
'require uci';
'require daeuniverse.common as daeu';

function clearButton(onCleared) {
	var btnClear = E('button', {
		'type': 'button',
		'class': 'btn cbi-button cbi-button-remove',
		'click': function() {
			btnClear.disabled = true;
			return daeu.callClearLog().then(function(res) {
				if (!res || res.success !== true)
					throw new Error(daeu.msgText(res, _('Failed to clear logs')));
				onCleared();
				daeu.showNotification(null, E('p', _('Logs cleared successfully.')), 'info');
			}).catch(function(err) {
				var message = err.message || err;
				if (message !== _('Failed to clear logs')) message = _('Failed to clear logs:') + ' ' + message;
				daeu.showNotification(null, E('p', message), 'error');
			}).finally(function() { btnClear.disabled = false; });
		}
	}, _('Clear logs'));
	return btnClear;
}

return view.extend({
	load: function() {
		return uci.load('daeuniverse');
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	render: function() {
		var scrolled = false;
		var logRequest = 0;

		var logTextarea = E('textarea', {
			'id': 'log_textarea',
			'class': 'cbi-input-textarea',
			'style': 'width: 100%; height: 600px; font-family: var(--font-mono, monospace); font-size: 12px; line-height: 1.4; box-sizing: border-box; resize: vertical;',
			'rows': 25,
			'wrap': 'off',
			'readonly': 'readonly'
		});

		var btnClear = clearButton(function() {
			logRequest++;
			logTextarea.value = '';
			logTextarea.scrollTop = 0;
			scrolled = false;
		});

		var logErrorText = E('span');
		var logError = E('div', { 'class': 'alert-message warning', 'style': 'display: none;', 'role': 'status' }, [
			logErrorText, ' ',
			E('button', { 'type': 'button', 'class': 'cbi-button', 'click': updateLog }, _('Retry'))
		]);

		function updateLog() {
			var request = ++logRequest;
			return daeu.callGetLog().then(function(data) {
				if (request !== logRequest) return;
				if (!data || typeof data.log !== 'string')
					throw new Error(daeu.msgText(data, _('Unknown error')));
				logError.style.display = 'none';
				var content = data.log;
				var atBottom = !scrolled || (logTextarea.scrollHeight - logTextarea.scrollTop - logTextarea.clientHeight < 50);
				logTextarea.value = content;
				if (atBottom && content) {
					logTextarea.scrollTop = logTextarea.scrollHeight;
					scrolled = true;
				}
			}).catch(function(err) {
				if (request !== logRequest) return;
				logErrorText.innerText = _('Failed to fetch logs:') + ' ' + (err.message || err) + ' ' + _('Retrying automatically.');
				logError.style.display = 'block';
			});
		}

		updateLog();

		var onVisibilityChange;

		var logPollFn = function() {
			if (document.hidden) {
				return Promise.resolve();
			}
			return updateLog();
		};

		daeu.addElementPoll(logPollFn, logTextarea, 3, function() {
			if (onVisibilityChange) {
				document.removeEventListener('visibilitychange', onVisibilityChange);
			}
		});

		onVisibilityChange = function() {
			if (!document.body.contains(logTextarea)) {
				document.removeEventListener('visibilitychange', onVisibilityChange);
				return;
			}
			if (!document.hidden) {
				updateLog();
			}
		};

		document.addEventListener('visibilitychange', onVisibilityChange);

		return E('div', { 'class': 'cbi-section', 'id': '_log_fieldset' }, [
			E('h3', {}, _('Logs')),
			E('div', { 'class': 'cbi-section-node' }, [
				E('div', { 'style': 'margin-bottom: 10px;' }, [ btnClear ]),
				logError,
				logTextarea
			])
		]);
	}
});

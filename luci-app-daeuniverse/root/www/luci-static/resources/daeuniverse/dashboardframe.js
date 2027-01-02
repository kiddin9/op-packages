'use strict';
'require baseclass';
'require daeuniverse.dashprofiles as dash';

function probeDashboard(url) {
	return new Promise(function(resolve, reject) {
		var ctrl = (typeof AbortController === 'function') ? new AbortController() : null;
		var timer = setTimeout(function() {
			if (ctrl) ctrl.abort();
			reject(new Error('timeout'));
		}, 5000);
		var opts = { mode: 'no-cors', cache: 'no-store' };
		if (ctrl) opts.signal = ctrl.signal;
		fetch(url, opts).then(function(response) {
			// An opaque cross-origin response only proves network reachability.
			if (response.type !== 'opaque' && response.ok === false) throw new Error(String(response.status));
			clearTimeout(timer);
			resolve();
		}).catch(function(err) {
			clearTimeout(timer);
			reject(err);
		});
	});
}

function bindScale(iframe) {
	var scaleStorageKey = 'daeu_dash_scale';
	var isMobileInit = (window.innerWidth <= 768);
	var currentScale = localStorage.getItem(scaleStorageKey) || (isMobileInit ? '0.85' : '1');
	var scaleCycle = ['0.85', '1', '0.75'];

	function formatScaleLabel(s) { return Math.round(parseFloat(s) * 100) + '%'; }

	function applyScale(scaleVal) {
		if (scaleVal) {
			currentScale = scaleVal;
		}
		var s = parseFloat(currentScale);
		if (isNaN(s) || s <= 0 || s > 1.5) {
			s = 1;
		}

		if (s === 1) {
			iframe.style.width = '100%';
			iframe.style.height = '100%';
			iframe.style.transform = 'none';
		} else {
			var pct = (100 / s).toFixed(4) + '%';
			iframe.style.width = pct;
			iframe.style.height = pct;
			iframe.style.transform = 'scale(' + s + ')';
		}
	}

	var btnScale = E('button', {
		'type': 'button',
		'class': 'btn cbi-button',
		'title': _('Click to switch scale (85% / 100% / 75%)'),
		'click': function() {
			var idx = scaleCycle.indexOf(currentScale);
			var nextScale = scaleCycle[(idx + 1) % scaleCycle.length];
			currentScale = nextScale;
			localStorage.setItem(scaleStorageKey, nextScale);
			btnScale.innerText = formatScaleLabel(nextScale);
			applyScale(nextScale);
		}
	}, formatScaleLabel(currentScale));

	applyScale();

	function onResize() {
		if (!localStorage.getItem(scaleStorageKey)) {
			var mob = (window.innerWidth <= 768);
			var newScale = mob ? '0.85' : '1';
			if (newScale !== currentScale) {
				currentScale = newScale;
				btnScale.innerText = formatScaleLabel(newScale);
				applyScale();
			}
		}
	}
	window.addEventListener('resize', onResize);
	return { button: btnScale, dispose: function() { window.removeEventListener('resize', onResize); } };
}

function createOverlay(retry) {
	var loadTitle = E('div', { 'class': 'dash-load-title' });
	var loadDesc = E('div', { 'class': 'dash-load-desc' });
	var btnRetryLoad = E('button', {
		'type': 'button',
		'class': 'cbi-button cbi-button-action',
		'style': 'display: none;',
		'click': retry
	}, _('Retry'));
	var loadStateEl = E('div', { 'id': 'dash_load_state' }, [ loadTitle, loadDesc, btnRetryLoad ]);


	function showLoadOverlay(kind) {
		if (kind === 'loading') {
			loadTitle.innerText = _('Connecting to the dashboard...');
			loadDesc.innerText = '';
			btnRetryLoad.style.display = 'none';
			loadStateEl.style.display = 'flex';
		} else if (kind === 'error') {
			loadTitle.innerText = _('Dashboard is unreachable');
			loadDesc.innerText = _('The dashboard did not respond. Check that the API is listening, then retry.');
			btnRetryLoad.style.display = '';
			loadStateEl.style.display = 'flex';
		} else {
			loadStateEl.style.display = 'none';
		}
	}

	return { node: loadStateEl, show: showLoadOverlay };
}

function create(dashType) {
	var currentInfo = null;
	var loadedUrl = '';
	var loadingUrl = '';
	var loadId = 0;
	var serviceRunning = false;
	var loadState = 'idle';
	var iframe = E('iframe', { 'id': 'dash_iframe', 'src': 'about:blank', 'allow': 'fullscreen; clipboard-read; clipboard-write' });
	var scale = bindScale(iframe);

	var overlay = createOverlay(function() { loadDashboard(true); });
	var iframeWrap = E('div', { 'id': 'dash_iframe_wrap' }, [iframe, overlay.node]);

	function loadDashboard(forceFresh) {
		if (!currentInfo || !serviceRunning) return;
		var stableUrl = dash.buildUrl(dashType, currentInfo, false);
		if (loadState === 'loading' && loadingUrl === stableUrl && !forceFresh) return;
		var id = ++loadId;
		loadingUrl = stableUrl;
		var wasError = (loadState === 'error');
		var url = dash.buildUrl(dashType, currentInfo, forceFresh);
		loadState = 'loading';

		if (!wasError)
			overlay.show('loading');

		probeDashboard(url).then(function() {
			if (!serviceRunning || id !== loadId) return;
			setTimeout(function() {
				if (!serviceRunning || id !== loadId) return;
				iframe.src = url;
				loadedUrl = stableUrl;
				loadState = 'navigating';
			}, 60);
		}).catch(function() {
			if (!serviceRunning || id !== loadId) return;
			loadState = 'error';
			loadedUrl = '';
			iframe.src = 'about:blank';
			overlay.show('error');
		});
	}


	iframe.addEventListener('load', function() {
		if (loadState !== 'navigating') return;
		loadState = 'navigated';
		overlay.show('none');
	});

	function stop() {
		serviceRunning = false;
		loadId++;
		loadState = 'idle';
		if (loadedUrl) iframe.src = 'about:blank';
		loadedUrl = loadingUrl = '';
		overlay.show('none');
	}

	return {
		iframe: iframe, wrapper: iframeWrap, scaleButton: scale.button,
		update: function(info, force) {
			currentInfo = info;
			if (!info || !info.running) return stop();
			serviceRunning = true;
			if (force || loadedUrl !== dash.buildUrl(dashType, info)) loadDashboard(!!force);
		},
		reload: function() { loadDashboard(true); },
		dispose: function() { stop(); scale.dispose(); }
	};
}

return baseclass.extend({ create: create });

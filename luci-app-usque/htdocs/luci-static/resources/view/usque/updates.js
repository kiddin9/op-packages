'use strict';
'require view';
'require fs';
'require poll';
'require ui';
'require usque.shared as shared';

var FEED_SETUP = 'wget -qO- https://down.dllkids.xyz/openwrt-feed/openwrt-feed-setup.sh | sh';

function readInfo(mode) {
	return fs
		.exec('/usr/share/usque/pkg-info.sh', mode ? [mode] : [])
		.then(shared.readJSON)
		.catch(function () {
			return { unavailable: true, packages: [] };
		});
}

function readJob() {
	return fs
		.exec('/usr/share/usque/pkg-update.sh', ['log'])
		.then(shared.readJSON)
		.catch(function () {
			return { running: false, state: 'idle', log: [] };
		});
}

function isFailedState(state) {
	return !!(state && (state.indexOf('failed') === 0 || state === 'interrupted'));
}

return view.extend({
	load: function () {
		return Promise.all([shared.readStatus(), readInfo(), readJob()]);
	},

	render: function (data) {
		var self = this;
		self.state = data[0];
		self.info = data[1];
		self.job = data[2];
		self.busy = false;
		self.checking = false;
		self.wasRunning = !!(self.job && self.job.running);
		self.dismissedFailed = false;
		self.bgRefreshTimer = null;

		self.table = E('div', { class: 'usque-pkg-table' });
		self.footMsg = E('p', { class: 'usque-hint usque-foot-msg', role: 'status' });
		self.jobBox = E('pre', { class: 'usque-log' });
		self.jobState = E('p', { class: 'usque-hint' });
		self.logToggle = E(
			'button',
			{
				type: 'button',
				class: 'usque-button usque-button-link',
				click: function () {
					self.dismissedFailed = true;
					paintJob();
				}
			},
			_('Hide log')
		);
		self.jobCard = E('section', { class: 'usque-card' }, [
			E('div', { class: 'usque-job-head' }, [self.jobState, self.logToggle]),
			self.jobBox
		]);
		self.feedHint = E('div', { class: 'usque-note' });

		function isUpgradable(pkg) {
			if (typeof pkg.upgradable === 'boolean') return pkg.upgradable;
			return !!(pkg.installed && pkg.latest && pkg.installed !== pkg.latest);
		}

		function updatable(info) {
			return (info.packages || []).filter(isUpgradable);
		}

		function setFootMsg(text, isError) {
			self.footMsg.textContent = text || '';
			self.footMsg.classList.toggle('is-error', !!isError);
		}

		self.checkButton = E(
			'button',
			{
				class: 'usque-button',
				click: function () {
					var button = this;
					if (self.checking || self.busy || self.job.running) return Promise.resolve();
					self.checking = true;
					button.classList.add('is-busy');
					setFootMsg(_('Refreshing package lists…'));
					paintButtons();
					return readInfo('refresh')
						.then(function (info) {
							self.info = info;
							paintInfo();
							if (info.unavailable || info.refresh_failed) {
								setFootMsg(_('Could not refresh package lists.'), true);
							} else if (updatable(info).length > 0) {
								setFootMsg(_('Updates are available.'));
							} else if ((info.packages || []).some(function (pkg) { return !!pkg.latest; })) {
								setFootMsg(_('Packages are up to date.'));
							} else {
								setFootMsg(_('Package lists refreshed. No release found in the configured source.'));
							}
						})
						.finally(function () {
							self.checking = false;
							button.classList.remove('is-busy');
							paintButtons();
						});
				}
			},
			_('Check for updates')
		);

		self.upgradeButton = E(
			'button',
			{
				class: 'usque-button usque-button-primary',
				click: function () {
					var button = this;
					if (self.busy || self.checking) return Promise.resolve();
					self.busy = true;
					button.classList.add('is-busy');
					setFootMsg('');
					paintButtons();
					return fs
						.exec('/usr/share/usque/pkg-update.sh', ['start'])
						.then(function (result) {
							if (!result || result.code !== 0) {
								setFootMsg(
									result && (result.stdout || '').indexOf('busy') === 0
										? _('An upgrade is already running.')
										: _('The upgrade could not be started.'),
									true
								);
								return;
							}
							self.dismissedFailed = false;
							return self.refreshJob();
						})
						.finally(function () {
							self.busy = false;
							button.classList.remove('is-busy');
							paintButtons();
						});
				}
			},
			_('Upgrade now')
		);

		function paintButtons() {
			var info = self.info || {};
			self.checkButton.disabled = !info.feed || self.job.running || self.checking || self.busy;
			self.upgradeButton.disabled = !info.feed || updatable(info).length === 0 || self.job.running || self.checking || self.busy;
		}

		function paintInfo() {
			var info = self.info || {};
			self.table.innerHTML = '';
			if (info.unavailable) {
				self.table.appendChild(E('p', { class: 'usque-hint' }, _('Could not read package versions.')));
				paintButtons();
				return;
			}
			self.table.appendChild(
				E('table', { class: 'usque-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, _('Package')),
							E('th', {}, _('Installed')),
							E('th', {}, _('In repository'))
						])
					]),
					E(
						'tbody',
						{},
						(info.packages || []).map(function (pkg) {
							var state = !pkg.installed
								? _('Not installed')
								: !pkg.latest
									? info.index_state === 'running'
										? _('Refreshing package lists…')
										: _('Not in repository')
									: isUpgradable(pkg)
										? _('Update available')
										: _('Up to date');
							return E('tr', {}, [
								E('td', {}, [E('strong', {}, pkg.name), E('span', { class: 'usque-hint' }, ' · ' + state)]),
								E('td', {}, pkg.installed || '-'),
								E('td', {}, pkg.latest || '-')
							]);
						})
					)
				])
			);
			paintButtons();

			self.feedHint.innerHTML = '';
			if (!info.feed) {
				self.feedHint.appendChild(
					E('div', {}, [
						E('h3', {}, _('No package source configured')),
						E(
							'p',
							{},
							_(
								'This page only sees what the local package manager has. Add the kenzok8 feed first, then reload this page.'
							)
						),
						E('code', { class: 'usque-code' }, FEED_SETUP)
					])
				);
			} else if (info.index_state !== 'running' && (info.packages || []).every(function (pkg) { return !pkg.latest; })) {
				self.feedHint.appendChild(
					E('p', {}, _('The source is configured but has no release of these packages yet.'))
				);
			}
		}

		function paintJob() {
			var job = self.job || {};
			var running = !!job.running;
			var failed = isFailedState(job.state);
			var lines = job.log || [];

			if (running && !self.wasRunning) {
				self.dismissedFailed = false;
			} else if (!running && self.wasRunning && job.state === 'done') {
				setFootMsg(_('The last upgrade finished.'));
			}
			self.wasRunning = running;

			// 仅在升级进行中或上次升级失败时展示日志卡；升级完毕自动收起保持页面简洁
			var showCard = running || (failed && !self.dismissedFailed);
			self.jobCard.hidden = !showCard;
			self.jobBox.textContent = lines.length
				? lines.join('\n')
				: _('Nothing has been upgraded from this page yet.');
			self.jobState.textContent = running
				? _('Upgrade running. This page refreshes while it works.')
				: failed
					? _('The last upgrade failed. The log below shows why.')
					: '';
			self.logToggle.hidden = running || !failed;
		}

		function pollBgIndex(tries) {
			if (self.bgRefreshTimer) {
				window.clearTimeout(self.bgRefreshTimer);
				self.bgRefreshTimer = null;
			}
			if (tries <= 0 || self.checking || self.job.running) return;
			self.bgRefreshTimer = window.setTimeout(function () {
				self.bgRefreshTimer = null;
				if (self.checking || self.job.running) return;
				readInfo().then(function (info) {
					self.info = info;
					paintInfo();
					if (info.index_state === 'running') {
						pollBgIndex(tries - 1);
					}
				});
			}, 2000);
		}

		function triggerAutoRefresh() {
			if (!self.info || !self.info.feed || self.job.running) return;
			readInfo('refresh-bg').then(function (res) {
				if (res && res.started) {
					self.info.index_state = 'running';
					paintInfo();
					pollBgIndex(25);
				} else if (self.info.index_state === 'running') {
					pollBgIndex(25);
				}
			});
		}

		self.refreshJob = function () {
			return readJob().then(function (job) {
				self.job = job;
				paintJob();
				paintButtons();
				if (!job.running && !self.checking) return readInfo().then(function (info) {
					self.info = info;
					paintInfo();
				});
			});
		};

		var body = E('div', { class: 'usque-grid' }, [
			E('section', { class: 'usque-card' }, [
				self.table,
				self.feedHint,
				E('div', { class: 'usque-card-foot' }, [
					self.footMsg,
					E('div', { class: 'usque-foot-actions' }, [self.checkButton, self.upgradeButton])
				])
			]),
			self.jobCard
		]);

		paintInfo();
		paintJob();
		triggerAutoRefresh();
		poll.add(function () {
			return self.refreshJob();
		}, 5);

		return shared.page(self.state.ui_version, body);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});

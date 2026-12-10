/*
 *  Copyright (C) 2022-2026 Sirpdboy <herboy2008@gmail.com>
 *
 *  Licensed to the public under the Apache License 2.0
 */

'use strict';
'require poll';
'require rpc';
'require ui';
'require view';

var callPartExpAutopart = rpc.declare({
	object: 'luci.partexp',
	method: 'autopart',
	params: ['target_function', 'target_disk', 'keep_config', 'format_type', 'custom_mount', 'fs_label', 'wipe_disk']
});

var callPartExpGetLog = rpc.declare({
	object: 'luci.partexp',
	method: 'get_log',
	params: ['position']
});

var callPartExpGetDevices = rpc.declare({
	object: 'luci.partexp',
	method: 'get_devices'
});

var callPartExpGetStatus = rpc.declare({
	object: 'luci.partexp',
	method: 'get_status'
});

var callPartExpSaveConfig = rpc.declare({
	object: 'luci.partexp',
	method: 'save_config',
	params: ['target_function', 'target_disk', 'keep_config', 'format_type', 'custom_mount', 'fs_label', 'wipe_disk']
});

var callSystemReboot = rpc.declare({
	object: 'system',
	method: 'reboot'
});

var CUSTOM_MOUNT_RE = /^\/(mnt|media|srv)\/[a-zA-Z0-9_-][a-zA-Z0-9._-]*(\/[a-zA-Z0-9_-][a-zA-Z0-9._-]*)*$/;
var FS_LABEL_RE = /^[a-zA-Z0-9._-]{1,16}$/;

function makePartName(diskName, partNum) {
	return /[0-9]$/.test(diskName) ? (diskName + 'p' + partNum) : (diskName + partNum);
}

return view.extend({
	load: function() {
		return Promise.all([
			L.resolveDefault(callPartExpGetDevices(), {}),
			L.resolveDefault(callPartExpGetStatus(), {}),
			L.resolveDefault(callPartExpGetLog('0'), {})
		]);
	},

	render: function(data) {
		var self = this;
		var devResp = data[0] || {};
		var statusResp = data[1] || {};
		var logResp = data[2] || {};

		this.deviceInfo = devResp;
		this.devices = Array.isArray(devResp.devices) ? devResp.devices : [];
		this.tools = devResp.tools || { ext4: true, f2fs: true, btrfs: true, exfat: false, ntfs: false };
		this.pkgMgr = devResp.pkg_mgr || 'apk';
		this.savedConfig = Object.assign({
			target_function: '/opt',
			target_disk: '',
			keep_config: '1',
			format_type: '0',
			custom_mount: '',
			fs_label: '',
			wipe_disk: '0'
		}, devResp.config || {});

		this.isRunning = Boolean(statusResp.running);
		this.taskState = statusResp.state || 'idle';
		this.currentProgress = this.isRunning ? 10 : 0;
		this.logPosition = (logResp && logResp.position) ? String(logResp.position) : '0';
		this.rawLogBuffer = (logResp && logResp.log) ? String(logResp.log).replace(/^\s+/, '') : '';
		this.logClearOffset = 0;
		this.pollActive = false;
		this.pollInFlight = false;
		this.pollErrorCount = 0;
		this.pollingStartTime = 0;
		this.autoSaveTimer = null;

		this.pollFn = L.bind(this.pollLogTick, this);

		var styleEl = E('style', {}, [
			'.partexp-wrap { --pe-surface: var(--background-color-high, rgba(127,127,127,0.06)); --pe-border: var(--border-color-medium, rgba(127,127,127,0.22)); --pe-muted: var(--text-color-medium, #6b7280); }',
			'[data-darkmode="true"] .partexp-wrap, .dark .partexp-wrap { --pe-surface: rgba(255,255,255,0.05); --pe-border: rgba(255,255,255,0.14); --pe-muted: #9ca3af; }',
			'.partexp-banner { padding: 12px 16px; margin: 8px 0 16px; border-radius: 8px; border-left: 4px solid var(--primary-color-high, #3b82f6); background: rgba(59, 130, 246, 0.08); line-height: 1.6; }',
			'.partexp-meta { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 8px; }',
			'.partexp-pill { display: inline-flex; align-items: center; gap: 4px; padding: 2px 10px; border-radius: 999px; font-size: 12px; font-weight: 600; background: rgba(127, 127, 127, 0.15); }',
			'.partexp-pill.is-ok { background: rgba(16, 185, 129, 0.16); color: #059669; }',
			'.partexp-pill.is-blue { background: rgba(59, 130, 246, 0.16); color: #2563eb; }',
			'.partexp-pill.is-warn { background: rgba(245, 158, 11, 0.18); color: #d97706; }',
			'[data-darkmode="true"] .partexp-pill.is-ok, .dark .partexp-pill.is-ok { color: #34d399; }',
			'[data-darkmode="true"] .partexp-pill.is-blue, .dark .partexp-pill.is-blue { color: #60a5fa; }',
			'[data-darkmode="true"] .partexp-pill.is-warn, .dark .partexp-pill.is-warn { color: #fbbf24; }',
			'.partexp-cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 12px; margin-bottom: 16px; }',
			'.partexp-card { padding: 12px 14px; border-radius: 8px; border: 1px solid var(--pe-border); background: var(--pe-surface); }',
			'.partexp-card-top { display: flex; justify-content: space-between; align-items: center; margin-bottom: 6px; font-weight: 600; font-size: 13.5px; }',
			'.partexp-card-sub { font-size: 12px; color: var(--pe-muted); margin-top: 6px; display: flex; justify-content: space-between; }',
			'.partexp-mini-bar { height: 7px; width: 100%; border-radius: 999px; background: rgba(127,127,127,0.2); overflow: hidden; }',
			'.partexp-mini-fill { height: 100%; border-radius: 999px; background: #10b981; transition: width 0.3s ease; }',
			'.partexp-mini-fill.is-high { background: #f59e0b; }',
			'.partexp-mini-fill.is-crit { background: #ef4444; }',
			'.partexp-sec-head { display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; margin-bottom: 10px; }',
			'.partexp-table-wrap { overflow-x: auto; }',
			'.partexp-disk-table { width: 100%; border-collapse: collapse; font-size: 13px; }',
			'.partexp-disk-table th, .partexp-disk-table td { padding: 9px 10px; text-align: left; border-bottom: 1px solid var(--pe-border); vertical-align: middle; }',
			'.partexp-disk-table tr.is-selected { background: rgba(59, 130, 246, 0.08); }',
			'.partexp-part-list { display: flex; flex-wrap: wrap; gap: 6px; }',
			'.partexp-part-chip { display: inline-flex; align-items: center; gap: 4px; padding: 2px 8px; border-radius: 5px; font-size: 11.5px; border: 1px solid var(--pe-border); background: rgba(127,127,127,0.08); }',
			'.partexp-part-chip.is-prot { border-color: rgba(245, 158, 11, 0.45); background: rgba(245, 158, 11, 0.10); }',
			'.partexp-part-chip.is-active { border-color: rgba(16, 185, 129, 0.45); background: rgba(16, 185, 129, 0.12); }',
			'.partexp-callout { padding: 10px 14px; margin-top: 8px; border-radius: 6px; font-size: 13px; line-height: 1.55; }',
			'.partexp-callout.warn { border-left: 4px solid #f59e0b; background: rgba(245, 158, 11, 0.12); }',
			'.partexp-callout.danger { border-left: 4px solid #ef4444; background: rgba(239, 68, 68, 0.11); }',
			'.partexp-callout.info { border-left: 4px solid #10b981; background: rgba(16, 185, 129, 0.10); }',
			'.partexp-plan-box { padding: 11px 14px; margin: 4px 0 12px; border-radius: 6px; border: 1px dashed var(--pe-border); background: var(--pe-surface); font-size: 13px; line-height: 1.55; }',
			'.partexp-progress-box { margin: 12px 0 4px; padding: 13px 16px; border-radius: 7px; border: 1px solid var(--pe-border); background: var(--pe-surface); }',
			'.partexp-progress-head { display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px; font-weight: 600; font-size: 13px; }',
			'.partexp-progress-track { width: 100%; height: 16px; background: rgba(127, 127, 127, 0.22); border-radius: 999px; overflow: hidden; }',
			'.partexp-progress-fill { height: 100%; width: 0%; background: linear-gradient(90deg, #10b981, #34d399); transition: width 0.35s ease; border-radius: 999px; }',
			'.partexp-progress-fill.is-error { background: linear-gradient(90deg, #ef4444, #f87171); }',
			'.partexp-progress-fill.is-reboot { background: linear-gradient(90deg, #f59e0b, #fbbf24); }',
			'.partexp-actions { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }',
			'.partexp-log-view { width: 100%; box-sizing: border-box; font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, "Liberation Mono", monospace; font-size: 12.5px; line-height: 1.5; min-height: 270px; padding: 10px 12px; border-radius: 6px; border: 1px solid var(--pe-border); background: rgba(0, 0, 0, 0.035); color: inherit; resize: vertical; white-space: pre-wrap; }',
			'[data-darkmode="true"] .partexp-log-view, .dark .partexp-log-view { background: rgba(0, 0, 0, 0.28); }',
			'.partexp-modal-table { width: 100%; border-collapse: collapse; margin: 10px 0; }',
			'.partexp-modal-table td { padding: 7px 8px; border-bottom: 1px solid var(--pe-border); }',
			'.partexp-modal-table td:first-child { font-weight: 600; width: 35%; }'
		].join('\n'));

		var rootFsLabel = (devResp.rootfs_fstype || _('Unknown Type')).toUpperCase();
		var sysDiskLabel = devResp.system_disk || _('Not detected');

		var sysDiskPill = E('span', { 'class': 'partexp-pill is-blue' }, _('System Disk: %s').format(sysDiskLabel));
		var rootFsPill = E('span', { 'class': 'partexp-pill is-ok' }, _('Root Filesystem: %s').format(rootFsLabel));
		var pkgMgrPill = E('span', { 'class': 'partexp-pill' }, _('Package Manager: %s').format(this.pkgMgr.toUpperCase()));

		var mountsGridEl = E('div', { 'class': 'partexp-cards' });
		var diskTableWrapEl = E('div', { 'class': 'partexp-table-wrap' });

		var refreshDiskBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button',
			'click': function(ev) {
				ev.preventDefault();
				self.refreshDevices(true);
			}
		}, _('Refresh storage status'));

		var selectFunction = E('select', {
			'class': 'cbi-input-select',
			'id': 'target_function',
			'name': 'target_function'
		}, [
			E('option', { 'value': '/' }, _('Extend root partition online (EXT4 / Btrfs /)')),
			E('option', { 'value': '/overlay' }, _('Expand application space overlay (/overlay)')),
			E('option', { 'value': '/opt' }, _('Used as Docker data disk (/opt)')),
			E('option', { 'value': '/mnt' }, _('Mount as data storage (/mnt/sdX or custom path)'))
		]);

		var rootCallout = E('div', { 'style': 'display:none;' });

		var selectDisk = E('select', {
			'class': 'cbi-input-select',
			'id': 'target_disk',
			'name': 'target_disk',
			'style': 'min-width: 280px; max-width: 100%;'
		});

		var wipeCheckbox = E('input', {
			'type': 'checkbox',
			'class': 'cbi-input-checkbox',
			'id': 'wipe_disk',
			'name': 'wipe_disk',
			'value': '1'
		});

		var selectFormat = E('select', {
			'class': 'cbi-input-select',
			'id': 'format_type',
			'name': 'format_type'
		});
		var toolHintCallout = E('div', { 'style': 'display:none;' });

		var inputCustomMount = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'id': 'custom_mount',
			'name': 'custom_mount',
			'placeholder': '/mnt/sda1'
		});

		var inputFsLabel = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'id': 'fs_label',
			'name': 'fs_label',
			'maxlength': '16',
			'placeholder': _('Optional (e.g. OpenWrtData)')
		});

		var keepCheckbox = E('input', {
			'type': 'checkbox',
			'class': 'cbi-input-checkbox',
			'id': 'keep_config',
			'name': 'keep_config',
			'value': '1'
		});

		var keepDescLabel = E('label', {
			'for': 'keep_config',
			'style': 'margin-left: 6px;'
		}, _('Tick to retain existing configuration and data'));

		var planBoxEl = E('div', { 'class': 'partexp-plan-box' });

		var executeBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-apply important',
			'id': 'execute-btn',
			'click': function(ev) {
				ev.preventDefault();
				self.confirmAndExecute();
			}
		}, _('Click to execute'));

		var rebootBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-action',
			'style': (this.taskState === 'need_reboot' && !this.isRunning) ? '' : 'display:none;',
			'click': function(ev) {
				ev.preventDefault();
				self.confirmReboot();
			}
		}, _('Reboot now'));

		var progressStatusEl = E('span', {}, _('Idle / Ready'));
		var progressPercentEl = E('span', {}, '0%');
		var progressFillEl = E('div', { 'class': 'partexp-progress-fill' });
		var progressBoxEl = E('div', {
			'class': 'partexp-progress-box',
			'style': this.isRunning ? '' : 'display:none;'
		}, [
			E('div', { 'class': 'partexp-progress-head' }, [progressStatusEl, progressPercentEl]),
			E('div', { 'class': 'partexp-progress-track' }, [progressFillEl])
		]);

		var rowDisk = E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title', 'for': 'target_disk' }, _('Destination hard disk')),
			E('div', { 'class': 'cbi-value-field' }, [
				selectDisk,
				E('div', { 'class': 'cbi-value-description' }, _('You can also click "Select" on any disk row in the topology table above'))
			])
		]);

		var rowWipe = E('div', { 'class': 'cbi-value', 'style': 'display:none;' }, [
			E('label', { 'class': 'cbi-value-title', 'for': 'wipe_disk' }, _('Rebuild whole disk')),
			E('div', { 'class': 'cbi-value-field' }, [
				wipeCheckbox,
				E('label', { 'for': 'wipe_disk', 'style': 'margin-left: 6px; font-weight: 600; color: #d97706;' },
					_('Delete all existing partitions on this non-system disk and merge into one GPT partition')),
				E('div', { 'class': 'cbi-value-description' }, _('Useful for repurposing old multi-partition drives; disabled automatically on the system boot disk'))
			])
		]);

		var rowFormat = E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title', 'for': 'format_type' }, _('Filesystem Format')),
			E('div', { 'class': 'cbi-value-field' }, [
				selectFormat,
				E('div', { 'class': 'cbi-value-description' }, _('Btrfs automatically enables zstd compression; EXT4 reclaims the 5% reserved blocks for full capacity')),
				toolHintCallout
			])
		]);

		var rowCustomMount = E('div', { 'class': 'cbi-value', 'style': 'display:none;' }, [
			E('label', { 'class': 'cbi-value-title', 'for': 'custom_mount' }, _('Custom mount path')),
			E('div', { 'class': 'cbi-value-field' }, [
				inputCustomMount,
				E('div', { 'class': 'cbi-value-description' }, _('Leave empty to mount by partition name (e.g. /mnt/sda1), or specify a subdirectory under /mnt/, /media/, or /srv/'))
			])
		]);

		var rowFsLabel = E('div', { 'class': 'cbi-value', 'style': 'display:none;' }, [
			E('label', { 'class': 'cbi-value-title', 'for': 'fs_label' }, _('Volume label')),
			E('div', { 'class': 'cbi-value-field' }, [
				inputFsLabel,
				E('div', { 'class': 'cbi-value-description' }, _('Optional volume label applied when formatting (1-16 letters, digits, dots, underscores, or hyphens)'))
			])
		]);

		var rowKeep = E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title', 'for': 'keep_config' }, _('Keep configuration')),
			E('div', { 'class': 'cbi-value-field' }, [keepCheckbox, keepDescLabel])
		]);

		var rowExecute = E('div', { 'class': 'cbi-value cbi-value-last' }, [
			E('label', { 'class': 'cbi-value-title' }, _('Execution Plan & Action')),
			E('div', { 'class': 'cbi-value-field' }, [
				planBoxEl,
				E('div', { 'class': 'partexp-actions' }, [executeBtn, rebootBtn]),
				progressBoxEl
			])
		]);

		var logTextarea = E('textarea', {
			'id': 'log-view',
			'class': 'partexp-log-view',
			'readonly': 'readonly',
			'rows': '14',
			'placeholder': _('No operation logs yet.')
		});

		var copyLogBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button',
			'click': function(ev) {
				ev.preventDefault();
				self.copyLog();
			}
		}, _('Copy log'));

		var downloadLogBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button',
			'click': function(ev) {
				ev.preventDefault();
				self.downloadLog();
			}
		}, _('Download log'));

		var clearLogBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button',
			'click': function(ev) {
				ev.preventDefault();
				self.logClearOffset = self.rawLogBuffer.length;
				logTextarea.value = '';
			}
		}, _('Clear log view'));

		var container = E('div', { 'class': 'cbi-map partexp-wrap' }, [
			styleEl,
			E('h2', { 'name': 'content' }, _('One-click Partition Expansion & Mounting Tool')),
			E('div', { 'class': 'partexp-banner' }, [
				E('div', {}, _('Visual storage manager for OpenWrt 25.12+: lossless root expansion, extroot (/overlay) migration, Docker (/opt) disk setup, and persistent multi-filesystem mounting.')),
				E('div', {}, [
					_('Project documentation:'),
					' ',
					E('a', {
						'href': 'https://github.com/sirpdboy/luci-app-partexp',
						'target': '_blank',
						'rel': 'noopener noreferrer'
					}, 'GitHub @sirpdboy/luci-app-partexp')
				]),
				E('div', { 'class': 'partexp-meta' }, [rootFsPill, sysDiskPill, pkgMgrPill])
			]),
			E('div', { 'class': 'cbi-section', 'style': 'padding: 14px 18px;' }, [
				E('div', { 'class': 'partexp-sec-head' }, [
					E('strong', {}, _('Storage & Partition Topology Overview')),
					refreshDiskBtn
				]),
				mountsGridEl,
				diskTableWrapEl
			]),
			E('div', { 'class': 'cbi-section cbi-section-node' }, [
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title', 'for': 'target_function' }, _('Target Function')),
					E('div', { 'class': 'cbi-value-field' }, [
						selectFunction,
						E('div', { 'class': 'cbi-value-description' }, _('Select the expansion or mounting target')),
						rootCallout
					])
				]),
				rowDisk,
				rowWipe,
				rowFormat,
				rowCustomMount,
				rowFsLabel,
				rowKeep,
				rowExecute
			]),
			E('div', { 'class': 'cbi-section', 'style': 'padding: 14px 18px;' }, [
				E('div', { 'class': 'partexp-sec-head' }, [
					E('strong', {}, _('Operation Log')),
					E('div', { 'class': 'partexp-actions' }, [copyLogBtn, downloadLogBtn, clearLogBtn])
				]),
				logTextarea
			])
		]);

		this.container = container;
		this.dom = {
			mountsGrid: mountsGridEl,
			diskTableWrap: diskTableWrapEl,
			targetFunction: selectFunction,
			targetDisk: selectDisk,
			refreshDiskBtn: refreshDiskBtn,
			wipeDisk: wipeCheckbox,
			keepConfig: keepCheckbox,
			keepDescLabel: keepDescLabel,
			formatType: selectFormat,
			toolHintCallout: toolHintCallout,
			customMount: inputCustomMount,
			fsLabel: inputFsLabel,
			planBox: planBoxEl,
			executeBtn: executeBtn,
			rebootBtn: rebootBtn,
			progressBox: progressBoxEl,
			progressFill: progressFillEl,
			progressStatus: progressStatusEl,
			progressPercent: progressPercentEl,
			rootCallout: rootCallout,
			rowDisk: rowDisk,
			rowWipe: rowWipe,
			rowFormat: rowFormat,
			rowCustomMount: rowCustomMount,
			rowFsLabel: rowFsLabel,
			rowKeep: rowKeep,
			logView: logTextarea,
			sysDiskPill: sysDiskPill,
			rootFsPill: rootFsPill,
			pkgMgrPill: pkgMgrPill
		};

		selectFunction.value = this.savedConfig.target_function || '/opt';
		if (!selectFunction.value)
			selectFunction.value = '/opt';

		this.populateDiskOptions(this.devices, this.savedConfig.target_disk);
		this.populateFormatOptions(selectFunction.value, this.savedConfig.format_type);

		keepCheckbox.checked = (this.savedConfig.keep_config !== '0');
		wipeCheckbox.checked = (this.savedConfig.wipe_disk === '1');
		inputCustomMount.value = this.savedConfig.custom_mount || '';
		inputFsLabel.value = this.savedConfig.fs_label || '';

		this.renderMountsOverview(devResp.mounts_overview || []);
		this.renderDiskTopologyTable();

		selectFunction.addEventListener('change', function() {
			self.populateFormatOptions(selectFunction.value, self.dom.formatType.value);
			self.updateFormVisibility();
			self.scheduleAutoSave();
		});
		selectDisk.addEventListener('change', function() {
			self.dom.wipeDisk.checked = false;
			self.renderDiskTopologyTable();
			self.updateFormVisibility();
			self.scheduleAutoSave();
		});
		selectFormat.addEventListener('change', function() {
			self.updateFormVisibility();
			self.scheduleAutoSave();
		});
		wipeCheckbox.addEventListener('change', function() {
			self.updateFormVisibility();
			self.scheduleAutoSave();
		});
		keepCheckbox.addEventListener('change', function() {
			self.updatePlanPreview();
			self.scheduleAutoSave();
		});
		inputCustomMount.addEventListener('input', function() {
			self.updatePlanPreview();
			self.scheduleAutoSave();
		});
		inputFsLabel.addEventListener('input', function() {
			self.updatePlanPreview();
			self.scheduleAutoSave();
		});

		this.updateFormVisibility();

		if (this.rawLogBuffer) {
			logTextarea.value = this.rawLogBuffer.trim();
			this.scrollLogToBottom();
			this.parseAndUpdateProgress(this.rawLogBuffer, logResp.state || this.taskState);
		}

		if (this.isRunning) {
			this.setRunningUI(true);
			this.startLogPolling();
		} else if (this.taskState === 'need_reboot') {
			this.dom.progressBox.style.display = '';
			this.setProgress(100, _('Expansion completed - reboot required to take effect'), 'is-reboot');
		}

		return container;
	},

	renderMountsOverview: function(mounts) {
		var grid = this.dom.mountsGrid;
		grid.innerHTML = '';

		if (!Array.isArray(mounts) || mounts.length === 0) {
			grid.style.display = 'none';
			return;
		}
		grid.style.display = '';

		mounts.forEach(function(m) {
			var pct = Number(m.percent) || 0;
			var fillCls = 'partexp-mini-fill' + (pct >= 90 ? ' is-crit' : (pct >= 75 ? ' is-high' : ''));
			var titleText = m.mountpoint;
			if (m.mountpoint === '/')
				titleText = _('System Root (/)');
			else if (m.mountpoint === '/overlay')
				titleText = _('Application Space (/overlay)');
			else if (m.mountpoint === '/opt')
				titleText = _('Docker Space (/opt)');
			else if (m.mountpoint === '/tmp')
				titleText = _('Memory Temp (/tmp)');

			grid.appendChild(E('div', { 'class': 'partexp-card' }, [
				E('div', { 'class': 'partexp-card-top' }, [
					E('span', {}, titleText),
					E('span', { 'class': 'partexp-pill' }, (m.fstype || 'fs').toUpperCase())
				]),
				E('div', { 'class': 'partexp-mini-bar' }, [
					E('div', { 'class': fillCls, 'style': 'width:' + pct + '%;' })
				]),
				E('div', { 'class': 'partexp-card-sub' }, [
					E('span', {}, _('%s / %s (%d%%)').format(m.used_human, m.total_human, pct)),
					E('span', {}, _('Free: %s').format(m.avail_human))
				])
			]));
		});
	},

	renderDiskTopologyTable: function() {
		var self = this;
		var wrap = this.dom.diskTableWrap;
		wrap.innerHTML = '';

		if (!this.devices || this.devices.length === 0) {
			wrap.appendChild(E('div', { 'class': 'partexp-callout warn' }, _('No writable physical block disks detected.')));
			return;
		}

		var selectedName = this.dom.targetDisk.value;
		var rows = this.devices.map(function(dev) {
			var isSel = (dev.name === selectedName);
			var partChips = [];
			var plist = Array.isArray(dev.part_list) ? dev.part_list : [];

			if (plist.length === 0) {
				if (dev.raw_fstype) {
					var rawBits = [dev.name, _('Whole-disk FS'), dev.raw_fstype];
					if (dev.raw_mountpoint)
						rawBits.push(dev.raw_mountpoint);
					if (dev.has_protected)
						rawBits.push('[' + _('Protected') + ']');
					partChips.push(E('span', {
						'class': 'partexp-part-chip' + (dev.has_protected ? ' is-prot' : ' is-active')
					}, rawBits.join(' · ')));
				} else {
					partChips.push(E('span', { 'class': 'partexp-part-chip' }, _('Unpartitioned')));
				}
			} else {
				plist.forEach(function(p) {
					var cls = 'partexp-part-chip' + (p.is_active_overlay ? ' is-active' : (p.protected ? ' is-prot' : ''));
					var bits = [p.name, p.size_human];
					if (p.fstype)
						bits.push(p.fstype);
					if (p.mountpoint)
						bits.push(p.mountpoint);
					if (p.protected)
						bits.push('[' + _('Protected') + ']');
					partChips.push(E('span', { 'class': cls }, bits.join(' · ')));
				});
			}

			var badges = [E('span', { 'class': 'partexp-pill' }, dev.bus || 'DISK')];
			if (dev.is_system)
				badges.push(E('span', { 'class': 'partexp-pill is-warn', 'style': 'margin-left:4px;' }, _('System Disk')));

			var freeCell = (dev.free_mb >= 64)
				? E('span', { 'class': 'partexp-pill is-ok' }, dev.free_human)
				: E('span', { 'style': 'color: var(--pe-muted);' }, dev.free_human || '0 MB');

			var actionBtn = E('button', {
				'type': 'button',
				'class': isSel ? 'btn cbi-button cbi-button-apply' : 'btn cbi-button',
				'disabled': (self.isRunning || isSel) ? 'disabled' : null,
				'click': function(ev) {
					ev.preventDefault();
					self.dom.targetDisk.value = dev.name;
					self.dom.wipeDisk.checked = false;
					self.renderDiskTopologyTable();
					self.updateFormVisibility();
					self.scheduleAutoSave();
				}
			}, isSel ? _('Selected') : _('Select'));

			return E('tr', { 'class': isSel ? 'is-selected' : '' }, [
				E('td', {}, [
					E('div', { 'style': 'font-weight: 600;' }, dev.dev + (dev.model ? (' (' + dev.model + ')') : '')),
					E('div', { 'style': 'margin-top: 4px;' }, badges)
				]),
				E('td', {}, dev.size_human),
				E('td', {}, freeCell),
				E('td', {}, E('div', { 'class': 'partexp-part-list' }, partChips)),
				E('td', {}, actionBtn)
			]);
		});

		wrap.appendChild(E('table', { 'class': 'partexp-disk-table' }, [
			E('thead', {}, E('tr', {}, [
				E('th', {}, _('Disk Device')),
				E('th', {}, _('Total Capacity')),
				E('th', {}, _('Unallocated')),
				E('th', {}, _('Current Partitions')),
				E('th', {}, _('Action'))
			])),
			E('tbody', {}, rows)
		]));
	},

	populateFormatOptions: function(func, preferredFormat) {
		var select = this.dom.formatType;
		select.innerHTML = '';

		var opts = [];
		if (func === '/overlay') {
			opts = [
				['ext4', _('Linux standard filesystem (EXT4 - Recommended)')],
				['f2fs', _('Flash-friendly filesystem (F2FS - eMMC / SD / USB)')]
			];
		} else {
			var exfatSuffix = this.tools.exfat ? '' : (' [' + _('mkfs.exfat not installed') + ']');
			var ntfsSuffix = this.tools.ntfs ? '' : (' [' + _('mkfs.ntfs not installed') + ']');
			opts = [
				['0', _('No formatting required (keep existing filesystem)')],
				['ext4', _('Linux standard filesystem (EXT4)')],
				['f2fs', _('Flash-friendly filesystem (F2FS)')],
				['btrfs', _('Modern CoW filesystem (Btrfs + zstd)')],
				['exfat', _('Cross-platform storage (exFAT)') + exfatSuffix],
				['ntfs', _('Windows filesystem (NTFS)') + ntfsSuffix]
			];
		}

		var hasPref = false;
		opts.forEach(function(item) {
			if (item[0] === preferredFormat)
				hasPref = true;
			select.appendChild(E('option', { 'value': item[0] }, item[1]));
		});

		if (hasPref)
			select.value = preferredFormat;
		else if (func === '/overlay')
			select.value = 'ext4';
		else
			select.value = '0';
	},

	formatDiskLabel: function(device) {
		var sizeText = device.size_human || (device.size + ' MB');
		var parts = [device.name, '(' + device.dev + ', ' + sizeText];
		if (device.model)
			parts.push('- ' + device.model);
		parts[parts.length - 1] += ')';

		var tags = [];
		if (device.is_system)
			tags.push(_('System Disk'));
		if (typeof device.free_mb === 'number' && device.free_mb >= 64)
			tags.push(_('Unallocated: %s').format(device.free_human || (device.free_mb + ' MB')));

		if (tags.length > 0)
			parts.push('[' + tags.join(' · ') + ']');

		return parts.join(' ');
	},

	populateDiskOptions: function(devices, preferredDisk) {
		var select = this.dom.targetDisk;
		select.innerHTML = '';

		if (!devices || devices.length === 0) {
			select.appendChild(E('option', {
				'value': '',
				'disabled': 'disabled',
				'selected': 'selected'
			}, _('No available disk devices found')));
			return;
		}

		var hasPreferred = false;
		var firstNonSys = '';

		devices.forEach(function(dev) {
			if (preferredDisk && dev.name === preferredDisk)
				hasPreferred = true;
			if (!dev.is_system && !firstNonSys)
				firstNonSys = dev.name;

			select.appendChild(E('option', { 'value': dev.name }, this.formatDiskLabel(dev)));
		}, this);

		if (hasPreferred)
			select.value = preferredDisk;
		else if (firstNonSys)
			select.value = firstNonSys;
		else
			select.value = devices[0].name;
	},

	getSelectedDeviceObject: function() {
		var name = this.dom.targetDisk.value;
		for (var i = 0; i < this.devices.length; i++) {
			if (this.devices[i].name === name)
				return this.devices[i];
		}
		return null;
	},

	refreshDevices: function(notifyUser) {
		var self = this;
		var currentSelected = this.dom.targetDisk.value || this.savedConfig.target_disk;
		this.dom.refreshDiskBtn.disabled = true;

		return callPartExpGetDevices().then(function(resp) {
			self.dom.refreshDiskBtn.disabled = false;
			if (!resp)
				throw new Error(_('Empty response'));

			self.deviceInfo = resp;
			self.devices = Array.isArray(resp.devices) ? resp.devices : [];
			self.tools = resp.tools || self.tools;
			self.pkgMgr = resp.pkg_mgr || self.pkgMgr;

			self.populateDiskOptions(self.devices, currentSelected);
			self.populateFormatOptions(self.dom.targetFunction.value, self.dom.formatType.value);
			self.renderMountsOverview(resp.mounts_overview || []);
			self.renderDiskTopologyTable();

			var rootFsLabel = (resp.rootfs_fstype || _('Unknown Type')).toUpperCase();
			var sysDiskLabel = resp.system_disk || _('Not detected');
			self.dom.rootFsPill.textContent = _('Root Filesystem: %s').format(rootFsLabel);
			self.dom.sysDiskPill.textContent = _('System Disk: %s').format(sysDiskLabel);
			self.dom.pkgMgrPill.textContent = _('Package Manager: %s').format(self.pkgMgr.toUpperCase());

			self.updateFormVisibility();

			if (notifyUser) {
				ui.addNotification(null, E('p', _('Storage status refreshed (%d disk(s) detected)').format(self.devices.length)), 'info');
			}
		}).catch(function(err) {
			self.dom.refreshDiskBtn.disabled = false;
			ui.addNotification(null, E('p', _('Failed to load devices: %s').format(err.message || _('Unknown error'))), 'danger');
		});
	},

	updateFormVisibility: function() {
		var self = this;
		var func = this.dom.targetFunction.value;
		var canExpandRoot = Boolean(this.deviceInfo && this.deviceInfo.can_expand_root);
		var rootFsType = (this.deviceInfo && this.deviceInfo.rootfs_fstype) || '';
		var selDev = this.getSelectedDeviceObject();
		var fmt = this.dom.formatType.value;

		this.dom.toolHintCallout.style.display = 'none';

		if (func === '/') {
			this.dom.rowDisk.style.display = 'none';
			this.dom.rowWipe.style.display = 'none';
			this.dom.rowFormat.style.display = 'none';
			this.dom.rowCustomMount.style.display = 'none';
			this.dom.rowFsLabel.style.display = 'none';
			this.dom.rowKeep.style.display = 'none';

			this.dom.rootCallout.innerHTML = '';
			if (!canExpandRoot && rootFsType === 'overlay') {
				this.dom.rootCallout.className = 'partexp-callout warn';
				this.dom.rootCallout.style.display = '';
				this.dom.rootCallout.appendChild(E('div', {}, _('Current firmware uses SquashFS + OverlayFS (read-only /rom). Root directory (/) cannot be expanded directly; please use "Expand application space overlay (/overlay)" instead.')));
				this.dom.rootCallout.appendChild(E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-action',
					'style': 'margin-top: 8px;',
					'click': function(ev) {
						ev.preventDefault();
						self.dom.targetFunction.value = '/overlay';
						self.populateFormatOptions('/overlay', 'ext4');
						self.updateFormVisibility();
						self.scheduleAutoSave();
					}
				}, _('Switch to /overlay expansion')));
				if (!this.isRunning)
					this.dom.executeBtn.disabled = true;
			} else if (!canExpandRoot) {
				this.dom.rootCallout.className = 'partexp-callout warn';
				this.dom.rootCallout.style.display = '';
				this.dom.rootCallout.textContent = _('Current root filesystem (%s) does not support live mounted online expansion.').format((rootFsType || _('Unknown Type')).toUpperCase());
				if (!this.isRunning)
					this.dom.executeBtn.disabled = true;
			} else {
				this.dom.rootCallout.className = 'partexp-callout info';
				this.dom.rootCallout.style.display = '';
				this.dom.rootCallout.textContent = _('Online lossless root expansion resizes the boot partition (%s) to 100%% of unallocated space and preserves all settings automatically.').format(this.deviceInfo.system_part || this.deviceInfo.system_disk || '/dev/root');
				if (!this.isRunning)
					this.dom.executeBtn.disabled = false;
			}
			this.updatePlanPreview();
			return;
		}

		this.dom.rowDisk.style.display = '';
		this.dom.rowFormat.style.display = '';

		var canWipe = Boolean(selDev && !selDev.is_system && !selDev.has_protected && (selDev.partitions > 0 || selDev.raw_fstype));
		if (!canWipe)
			this.dom.wipeDisk.checked = false;
		this.dom.rowWipe.style.display = canWipe ? '' : 'none';

		var isNewBlankDisk = Boolean(selDev && selDev.partitions === 0 && !selDev.raw_fstype);
		var showLabelField = Boolean(fmt !== '0' || this.dom.wipeDisk.checked || isNewBlankDisk);

		if (func === '/overlay') {
			this.dom.rowCustomMount.style.display = 'none';
			this.dom.rowFsLabel.style.display = 'none';
			this.dom.rowKeep.style.display = '';
			this.dom.keepDescLabel.textContent = _('Tick to migrate existing OpenWrt settings and installed packages to the new /overlay');
			this.dom.rootCallout.className = 'partexp-callout info';
			this.dom.rootCallout.style.display = '';
			this.dom.rootCallout.textContent = _('Configures external overlay (extroot) with automatic fstab synchronization. Reboot the device after completion to activate.');
		} else if (func === '/opt') {
			this.dom.rowCustomMount.style.display = 'none';
			this.dom.rowFsLabel.style.display = showLabelField ? '' : 'none';
			this.dom.rowKeep.style.display = '';
			this.dom.keepDescLabel.textContent = _('Tick to migrate existing files in /opt (if any) before mounting the new disk');
			this.dom.rootCallout.style.display = 'none';
		} else {
			this.dom.rowCustomMount.style.display = '';
			this.dom.rowFsLabel.style.display = showLabelField ? '' : 'none';
			this.dom.rowKeep.style.display = 'none';
			this.dom.rootCallout.style.display = 'none';
		}

		var missingPkgCmd = '';
		if (fmt === 'exfat' && !this.tools.exfat) {
			missingPkgCmd = (this.pkgMgr === 'apk') ? 'apk add exfat-mkfs kmod-fs-exfat' : 'opkg update && opkg install exfat-mkfs kmod-fs-exfat';
		} else if (fmt === 'ntfs' && !this.tools.ntfs) {
			missingPkgCmd = (this.pkgMgr === 'apk') ? 'apk add ntfs-3g-utils kmod-fs-ntfs3' : 'opkg update && opkg install ntfs-3g-utils kmod-fs-ntfs3';
		}

		if (missingPkgCmd) {
			this.dom.toolHintCallout.className = 'partexp-callout danger';
			this.dom.toolHintCallout.style.display = '';
			this.dom.toolHintCallout.textContent = _('Formatting utility for %s is not installed on this firmware. Install via SSH first: %s').format(fmt.toUpperCase(), missingPkgCmd);
		}

		if (!this.isRunning)
			this.dom.executeBtn.disabled = (this.devices.length === 0 || Boolean(missingPkgCmd));

		this.updatePlanPreview();
	},

	computePredictedPlan: function() {
		var func = this.dom.targetFunction.value;
		var selDev = this.getSelectedDeviceObject();
		var fmt = this.dom.formatType.value;
		var wipe = this.dom.wipeDisk.checked;
		var keep = this.dom.keepConfig.checked;
		var customMp = (this.dom.customMount.value || '').trim().replace(/\/+$/, '');

		if (func === '/') {
			if (!this.deviceInfo.can_expand_root)
				return { blocked: true, text: _('Direct root (/) expansion is unavailable on the current root filesystem. Switch to /overlay mode above.') };
			return {
				blocked: false,
				partDev: this.deviceInfo.system_part || this.deviceInfo.system_disk || '/dev/root',
				mountTarget: '/',
				willFormat: false,
				text: _('Plan: Expand system root partition (%s) online to 100%% of trailing unallocated space and grow %s filesystem live without formatting.').format(
					this.deviceInfo.system_part || '/dev/root',
					(this.deviceInfo.rootfs_fstype || 'EXT4').toUpperCase()
				)
			};
		}

		if (!selDev) {
			return { blocked: true, text: _('No target disk selected.') };
		}

		var plist = Array.isArray(selDev.part_list) ? selDev.part_list : [];
		var lastPart = plist.length > 0 ? plist[plist.length - 1] : null;
		var nextNum = lastPart ? (lastPart.num + 1) : 1;
		var targetPartName = '';
		var actionKind = '';

		if (wipe && !selDev.is_system && !selDev.has_protected) {
			targetPartName = makePartName(selDev.name, 1);
			actionKind = 'wipe';
		} else if (selDev.is_system) {
			if (selDev.free_mb >= 100) {
				targetPartName = makePartName(selDev.name, nextNum);
				actionKind = 'new';
			} else if (lastPart && !lastPart.protected) {
				targetPartName = lastPart.name;
				actionKind = 'reuse';
			} else {
				return {
					blocked: true,
					text: _('Blocked: System disk %s has less than 100 MB of unallocated space and no reusable non-system data partition. Protected boot/root/overlay partitions will not be touched.').format(selDev.dev)
				};
			}
		} else {
			if (plist.length === 0) {
				if (selDev.has_protected) {
					return {
						blocked: true,
						text: _('Blocked: Target disk %s is currently active or protected.').format(selDev.dev)
					};
				}
				if (fmt === '0' && func !== '/overlay' && selDev.raw_fstype && selDev.raw_fstype !== 'swap') {
					targetPartName = selDev.name;
					actionKind = 'reuse_raw';
				} else {
					targetPartName = makePartName(selDev.name, 1);
					actionKind = 'new_gpt';
				}
			} else if (selDev.free_mb >= 256) {
				targetPartName = makePartName(selDev.name, nextNum);
				actionKind = 'new';
			} else if (lastPart && !lastPart.protected) {
				targetPartName = lastPart.name;
				actionKind = 'reuse';
			} else {
				return {
					blocked: true,
					text: _('Blocked: Target partition on %s is currently active or protected.').format(selDev.dev)
				};
			}
		}

		var partDev = '/dev/' + targetPartName;
		var effFmt = fmt;
		var willFormat = false;

		if (func === '/overlay') {
			willFormat = true;
			effFmt = (fmt === 'f2fs') ? 'f2fs' : 'ext4';
		} else if (actionKind === 'wipe' || actionKind === 'new' || actionKind === 'new_gpt') {
			willFormat = true;
			if (effFmt === '0')
				effFmt = 'ext4';
		} else if (fmt !== '0') {
			willFormat = true;
		}

		var mountTarget = func;
		if (func === '/mnt') {
			mountTarget = customMp || ('/mnt/' + targetPartName);
			this.dom.customMount.placeholder = '/mnt/' + targetPartName;
		}

		var summary = '';
		if (actionKind === 'wipe') {
			summary = _('Plan: Wipe %s (%d existing partition(s)) -> create single GPT partition %s (%s) -> format as %s -> mount at %s.').format(
				selDev.dev, selDev.partitions, partDev, selDev.size_human, effFmt.toUpperCase(), mountTarget
			);
		} else if (actionKind === 'new' || actionKind === 'new_gpt') {
			var availLabel = (actionKind === 'new_gpt') ? selDev.size_human : selDev.free_human;
			summary = _('Plan: Use %s (%s unallocated space) -> create new partition %s -> format as %s -> mount at %s.').format(
				selDev.dev, availLabel, partDev, effFmt.toUpperCase(), mountTarget
			);
		} else if (willFormat) {
			summary = _('Plan: Format existing partition %s as %s -> mount at %s.').format(
				partDev, effFmt.toUpperCase(), mountTarget
			);
		} else {
			summary = _('Plan: Keep existing filesystem on %s without formatting -> mount at %s.').format(
				partDev, mountTarget
			);
		}

		if (func === '/overlay')
			summary += ' ' + (keep ? _('(Existing OpenWrt settings & packages will be migrated.)') : _('(Clean initial overlay without migrating old settings.)'));

		return {
			blocked: false,
			partDev: partDev,
			mountTarget: mountTarget,
			willFormat: willFormat,
			effFmt: effFmt,
			wipe: wipe,
			text: summary
		};
	},

	updatePlanPreview: function() {
		var plan = this.computePredictedPlan();
		this.currentPlan = plan;
		this.dom.planBox.textContent = plan.text;
		this.dom.planBox.style.borderColor = plan.blocked ? '#ef4444' : '';
		if (!this.isRunning && plan.blocked)
			this.dom.executeBtn.disabled = true;
	},

	scheduleAutoSave: function() {
		var self = this;
		if (this.autoSaveTimer)
			clearTimeout(this.autoSaveTimer);

		this.autoSaveTimer = setTimeout(function() {
			self.autoSaveTimer = null;
			self.saveCurrentConfig();
		}, 600);
	},

	getCurrentFormValues: function() {
		return {
			target_function: this.dom.targetFunction.value || '/opt',
			target_disk: this.dom.targetDisk.value || '',
			keep_config: this.dom.keepConfig.checked ? '1' : '0',
			format_type: this.dom.formatType.value || '0',
			custom_mount: (this.dom.customMount.value || '').trim(),
			fs_label: (this.dom.fsLabel.value || '').trim(),
			wipe_disk: this.dom.wipeDisk.checked ? '1' : '0'
		};
	},

	saveCurrentConfig: function() {
		var vals = this.getCurrentFormValues();
		return callPartExpSaveConfig(
			vals.target_function,
			vals.target_disk,
			vals.keep_config,
			vals.format_type,
			vals.custom_mount,
			vals.fs_label,
			vals.wipe_disk
		).catch(function() {
			return null;
		});
	},

	confirmAndExecute: function() {
		var self = this;
		if (this.isRunning)
			return;

		if (this.autoSaveTimer) {
			clearTimeout(this.autoSaveTimer);
			this.autoSaveTimer = null;
		}

		var vals = this.getCurrentFormValues();
		if (vals.target_function !== '/' && !vals.target_disk) {
			ui.addNotification(null, E('p', _('Please select a target disk')), 'danger');
			return;
		}

		if (vals.target_function === '/mnt' && vals.custom_mount !== '') {
			var cm = vals.custom_mount.replace(/\/+$/, '');
			if (!CUSTOM_MOUNT_RE.test(cm)) {
				ui.addNotification(null, E('p', _('Custom mount path must be a valid subdirectory under /mnt/, /media/, or /srv/')), 'danger');
				return;
			}
		}

		if (vals.fs_label !== '' && !FS_LABEL_RE.test(vals.fs_label)) {
			ui.addNotification(null, E('p', _('Filesystem label must be 1-16 alphanumeric characters')), 'danger');
			return;
		}

		var plan = this.computePredictedPlan();
		if (plan.blocked) {
			ui.addNotification(null, E('p', plan.text), 'danger');
			return;
		}

		var rows = [
			[_('Target Function'), this.getFunctionDescription(vals.target_function)],
			[_('Target Partition'), plan.partDev],
			[_('Mount Point'), plan.mountTarget]
		];

		if (vals.target_function === '/') {
			rows.push([_('Keep configuration'), _('Yes (lossless online resize)')]);
		} else {
			rows.push([_('Filesystem Format'), plan.willFormat ? plan.effFmt.toUpperCase() : _('No formatting required (keep existing filesystem)')]);
			if (plan.willFormat && vals.fs_label)
				rows.push([_('Volume label'), vals.fs_label]);
			if (vals.target_function === '/overlay')
				rows.push([_('Keep configuration'), vals.keep_config === '1' ? _('Yes') : _('No (clean reset)')]);
			else if (vals.target_function === '/opt')
				rows.push([_('Migrate /opt data'), vals.keep_config === '1' ? _('Yes') : _('No')]);
		}

		var tableEl = E('table', { 'class': 'partexp-modal-table' },
			rows.map(function(r) {
				return E('tr', {}, [E('td', {}, r[0]), E('td', {}, r[1])]);
			})
		);

		var modalBody = [
			E('p', {}, _('Please verify the execution plan before starting:')),
			tableEl
		];

		if (plan.wipe) {
			modalBody.push(E('div', { 'class': 'alert-message danger' },
				_('CRITICAL WARNING: Whole-disk rebuild is enabled! ALL existing partitions and data on this target data disk will be permanently erased.')));
		} else if (plan.willFormat) {
			modalBody.push(E('div', { 'class': 'alert-message warning' },
				_('Warning: Formatting will erase existing data on %s. System boot and active root partitions remain protected.').format(plan.partDev)));
		}

		modalBody.push(E('div', { 'class': 'right', 'style': 'margin-top: 14px;' }, [
			E('button', { 'type': 'button', 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
			' ',
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-apply important',
				'click': function() {
					ui.hideModal();
					self.startExecution(vals);
				}
			}, _('Confirm & Execute'))
		]));

		ui.showModal(_('Confirm Partition Operation'), modalBody);
	},

	startExecution: function(vals) {
		var self = this;

		this.isRunning = true;
		this.taskState = 'running';
		this.currentProgress = 5;
		this.logPosition = '0';
		this.rawLogBuffer = '';
		this.logClearOffset = 0;
		this.dom.rebootBtn.style.display = 'none';
		this.dom.logView.value = _('Starting operation...');
		this.setRunningUI(true);
		this.setProgress(5, _('Starting operation...'), '');

		callPartExpAutopart(
			vals.target_function,
			vals.target_disk,
			vals.keep_config,
			vals.format_type,
			vals.custom_mount,
			vals.fs_label,
			vals.wipe_disk
		).then(function(resp) {
			if (resp && resp.success) {
				self.dom.logView.value = '';
				self.setProgress(10, _('Operation started, reading live logs...'), '');
				self.startLogPolling();
			} else {
				var msg = (resp && (resp.message || resp.error)) ? _(resp.message || resp.error) : _('Operation failed to start');
				self.handleExecutionFailure(msg);
			}
		}).catch(function(err) {
			self.handleExecutionFailure(_('RPC request failed: %s').format(err.message || _('Unknown error')));
		});
	},

	handleExecutionFailure: function(msg) {
		this.isRunning = false;
		this.taskState = 'error';
		this.stopLogPolling();
		this.setRunningUI(false);
		this.setProgress(100, msg, 'is-error');
		this.rawLogBuffer = (this.rawLogBuffer ? this.rawLogBuffer + '\n' : '') + msg;
		this.syncVisibleLog();
		ui.addNotification(null, E('p', msg), 'danger');
	},

	syncVisibleLog: function() {
		if (this.logClearOffset > this.rawLogBuffer.length)
			this.logClearOffset = 0;
		var visible = this.rawLogBuffer.slice(this.logClearOffset).replace(/^\s+/, '');
		this.dom.logView.value = visible;
		this.scrollLogToBottom();
	},

	setRunningUI: function(running) {
		this.dom.targetFunction.disabled = running;
		this.dom.targetDisk.disabled = running;
		this.dom.refreshDiskBtn.disabled = running;
		this.dom.wipeDisk.disabled = running;
		this.dom.keepConfig.disabled = running;
		this.dom.formatType.disabled = running;
		this.dom.customMount.disabled = running;
		this.dom.fsLabel.disabled = running;
		this.dom.executeBtn.disabled = running;
		this.dom.executeBtn.textContent = running ? _('Executing...') : _('Click to execute');
		this.renderDiskTopologyTable();
		if (running)
			this.dom.progressBox.style.display = '';
		else
			this.updateFormVisibility();
	},

	startLogPolling: function() {
		this.stopLogPolling();
		this.pollErrorCount = 0;
		this.pollingStartTime = Date.now();
		this.pollActive = true;
		poll.add(this.pollFn, 2);
		if (!poll.active())
			poll.start();
	},

	pollLogTick: function() {
		var self = this;
		if (!this.isRunning) {
			this.stopLogPolling();
			return Promise.resolve();
		}
		if (this.pollInFlight)
			return Promise.resolve();

		if (Date.now() - this.pollingStartTime > 20 * 60 * 1000) {
			this.handleExecutionFailure(_('Operation timed out after 20 minutes. Please check system logs.'));
			return Promise.resolve();
		}

		var reqPos = this.logPosition || '0';
		this.pollInFlight = true;

		return callPartExpGetLog(reqPos).then(function(resp) {
			self.pollInFlight = false;
			if (!resp)
				return;

			self.pollErrorCount = 0;
			if (resp.reset || reqPos === '0') {
				self.rawLogBuffer = resp.log ? String(resp.log) : '';
				if (resp.reset)
					self.logClearOffset = 0;
			} else if (resp.log) {
				self.rawLogBuffer += String(resp.log);
			}

			if (resp.log || resp.reset || reqPos === '0')
				self.syncVisibleLog();

			if (resp.position !== undefined)
				self.logPosition = String(resp.position);

			var st = resp.state || (resp.running ? 'running' : 'success');
			self.parseAndUpdateProgress(self.rawLogBuffer, st);

			if (resp.complete || resp.running === false) {
				self.finishPolling(st);
			}
		}).catch(function() {
			self.pollInFlight = false;
			self.pollErrorCount += 1;
			if (self.pollErrorCount > 6) {
				self.handleExecutionFailure(_('Lost connection while polling operation logs. Please refresh the page to check status.'));
			}
		});
	},

	finishPolling: function(finalState) {
		this.stopLogPolling();
		this.isRunning = false;
		this.taskState = finalState;
		this.setRunningUI(false);

		if (finalState === 'error') {
			this.setProgress(100, _('Operation aborted or failed - see log for details'), 'is-error');
		} else if (finalState === 'need_reboot') {
			this.setProgress(100, _('Expansion completed - reboot required to take effect'), 'is-reboot');
			this.dom.rebootBtn.style.display = '';
			this.refreshDevices(false);
		} else {
			this.setProgress(100, _('Operation completed successfully'), '');
			this.refreshDevices(false);
		}
	},

	parseAndUpdateProgress: function(logText, state) {
		if (!logText)
			return;

		if (state === 'error') {
			this.setProgress(100, _('Operation aborted or failed - see log for details'), 'is-error');
			return;
		}

		var matches = logText.match(/\[(\d{1,3})%\]/g);
		var pct = this.currentProgress || 10;
		if (matches && matches.length > 0) {
			var lastMatch = matches[matches.length - 1];
			var parsed = parseInt(lastMatch.replace(/[^\d]/g, ''), 10);
			if (!isNaN(parsed))
				pct = Math.max(pct, Math.min(100, parsed));
		}

		var msg = _('Operation in progress...');
		if (pct >= 100)
			msg = (state === 'need_reboot') ? _('Expansion completed - reboot required to take effect') : _('Operation completed successfully');
		else if (pct >= 85)
			msg = _('Migrating data and configuring mount points...');
		else if (pct >= 60)
			msg = _('Formatting and verifying filesystem...');
		else if (pct >= 35)
			msg = _('Creating or adjusting target partition...');
		else if (pct >= 20)
			msg = _('Inspecting disk geometry and partition table...');
		else
			msg = _('Initializing...');

		this.currentProgress = pct;
		this.setProgress(pct, msg, state === 'need_reboot' ? 'is-reboot' : '');
	},

	setProgress: function(percent, message, extraClass) {
		var pct = Math.max(0, Math.min(100, percent));
		this.dom.progressBox.style.display = '';
		this.dom.progressFill.style.width = pct + '%';
		this.dom.progressFill.className = 'partexp-progress-fill' + (extraClass ? ' ' + extraClass : '');
		this.dom.progressPercent.textContent = pct + '%';
		this.dom.progressStatus.textContent = message;
	},

	scrollLogToBottom: function() {
		var el = this.dom.logView;
		if (el)
			el.scrollTop = el.scrollHeight;
	},

	stopLogPolling: function() {
		if (this.pollActive) {
			try { poll.remove(this.pollFn); } catch (e) {}
			this.pollActive = false;
		}
		this.pollInFlight = false;
	},

	copyLog: function() {
		var self = this;
		var text = this.dom.logView.value || '';
		if (!text)
			return;

		var fallbackCopy = function() {
			try {
				self.dom.logView.focus();
				self.dom.logView.select();
				document.execCommand('copy');
				ui.addNotification(null, E('p', _('Log copied to clipboard')), 'info');
			} catch (e) {
				ui.addNotification(null, E('p', _('Unable to access clipboard automatically; please select and copy manually.')), 'warning');
			}
		};

		if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(text).then(function() {
				ui.addNotification(null, E('p', _('Log copied to clipboard')), 'info');
			}).catch(fallbackCopy);
		} else {
			fallbackCopy();
		}
	},

	downloadLog: function() {
		var text = (this.rawLogBuffer || this.dom.logView.value || '').trim();
		if (!text)
			return;
		var blob = new Blob([text + '\n'], { type: 'text/plain;charset=utf-8' });
		var url = URL.createObjectURL(blob);
		var a = E('a', {
			'href': url,
			'download': 'partexp-' + new Date().toISOString().slice(0, 19).replace(/[:T]/g, '-') + '.log'
		});
		document.body.appendChild(a);
		a.click();
		document.body.removeChild(a);
		URL.revokeObjectURL(url);
	},

	confirmReboot: function() {
		ui.showModal(_('Reboot Device'), [
			E('p', {}, _('Reboot the device now to activate the new /overlay partition?')),
			E('div', { 'class': 'right' }, [
				E('button', { 'type': 'button', 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-action important',
					'click': function() {
						ui.hideModal();
						ui.showModal(_('Rebooting...'), [
							E('p', { 'class': 'spinning' }, _('The device is rebooting. Please wait a moment and reconnect...'))
						]);
						callSystemReboot().catch(function() {});
					}
				}, _('Reboot now'))
			])
		]);
	},

	getFunctionDescription: function(func) {
		switch (func) {
			case '/': return _('Extend root partition online (/)');
			case '/overlay': return _('Expand application space overlay (/overlay)');
			case '/opt': return _('Used as Docker data disk (/opt)');
			case '/mnt': return _('Mount as data storage (/mnt)');
			default: return func;
		}
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
'use strict';
'require dom';
'require fs';
'require ui';
'require view';

/*
  Copyright 2025-2026 Rafał Wabik - IceG - From eko.one.pl forum
  Enhanced Interactive Visual Task Manager, One-Click Runner & Configurator
  Native LuCI Outer Framework + Aesthetic Multi-Theme Visual UI Edition
  MIT License
*/

const CRONTAB_PATH = '/etc/crontabs/root';
const RUNNER_PATH  = '/usr/libexec/crontab-wizard-run';
const AI_PATH      = '/usr/libexec/crontab-wizard-ai';

const MONTH_ALIASES = {
	jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6,
	jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12
};

const WEEKDAY_ALIASES = {
	sun: 0, mon: 1, tue: 2, wed: 3, thu: 4, fri: 5, sat: 6
};

const SPECIAL_MAP = {
	'@hourly':   '0 * * * *',
	'@daily':    '0 0 * * *',
	'@midnight': '0 0 * * *',
	'@weekly':   '0 0 * * 0',
	'@monthly':  '0 0 1 * *',
	'@yearly':   '0 0 1 1 *',
	'@annually': '0 0 1 1 *'
};

function notifyToast(message, severity, timeout) {
	ui.addTimeLimitedNotification(null, E('p', message), timeout || 4000, severity || 'info');
}

function parseCssRgb(str) {
	if (!str || typeof str !== 'string')
		return null;
	const m = str.match(/rgba?\(\s*(\d+(?:\.\d+)?)\s*,\s*(\d+(?:\.\d+)?)\s*,\s*(\d+(?:\.\d+)?)(?:\s*[,/]\s*(\d+(?:\.\d+)?))?\s*\)/i);
	if (!m)
		return null;
	const a = (m[4] !== undefined) ? parseFloat(m[4]) : 1;
	if (a <= 0.05)
		return null;
	return {
		r: parseFloat(m[1]),
		g: parseFloat(m[2]),
		b: parseFloat(m[3]),
		a: a
	};
}

return view.extend({
	rootEl: null,
	rawLines: [],
	tasks: [],
	editingTaskId: null,
	specialMode: null,
	fieldState: null,
	runningKeys: null,
	lastRunMap: null,
	aiConfig: null,
	aiGenerating: false,
	advancedExpanded: false,
	_themeObserver: null,

	_el: function(id) {
		return document.getElementById(id) || (this.rootEl ? this.rootEl.querySelector('#' + id) : null);
	},

	cleanLegacyMenuState: function() {
		if (typeof window === 'undefined')
			return;
		try {
			if (window.location && /\/admin\/system\/crontab\/.+/.test(window.location.pathname) &&
			    typeof L !== 'undefined' && typeof L.url === 'function' &&
			    window.history && typeof window.history.replaceState === 'function') {
				window.history.replaceState(null, '', L.url('admin/system/crontab'));
			}
		} catch (e) {}

		try {
			if (window.sessionStorage) {
				const keysToRemove = [];
				for (let i = 0; i < window.sessionStorage.length; i++) {
					const k = window.sessionStorage.key(i);
					const v = k ? window.sessionStorage.getItem(k) : '';
					if (v && v.indexOf('admin/system/crontab/wizard') !== -1)
						keysToRemove.push(k);
				}
				keysToRemove.forEach(function(k) { window.sessionStorage.removeItem(k); });
			}
		} catch (e) {}

		try {
			if (typeof document !== 'undefined' && document.querySelector) {
				['#tabmenu', '#vt-tabs', '.tabmenu', 'ul.tabs'].forEach(function(sel) {
					const bar = document.querySelector(sel);
					if (bar && bar.querySelector('a[href*="/admin/system/crontab/"]'))
						bar.style.display = 'none';
				});
			}
		} catch (e) {}
	},

	syncThemeAdaptation: function() {
		if (typeof window === 'undefined' || typeof document === 'undefined' || !window.getComputedStyle)
			return;
		const root = this.rootEl;
		if (!root || !root.isConnected)
			return;

		const htmlEl = document.documentElement;
		const explicitAttr = htmlEl.getAttribute('data-darkmode');
		let isDark = (explicitAttr === 'true');

		const sec = root.querySelector('.cbi-section');
		if (explicitAttr !== 'true' && explicitAttr !== 'false') {
			let probe = sec || root;
			let rgb = null;
			while (probe && probe !== document) {
				rgb = parseCssRgb(window.getComputedStyle(probe).backgroundColor);
				if (rgb && rgb.a >= 0.25)
					break;
				probe = probe.parentElement;
			}
			if (rgb) {
				const lum = (0.299 * rgb.r + 0.587 * rgb.g + 0.114 * rgb.b) / 255;
				isDark = lum < 0.45;
			}
		}

		const darkFlag = isDark ? 'true' : 'false';
		if (root.getAttribute('data-cw-dark') !== darkFlag)
			root.setAttribute('data-cw-dark', darkFlag);
		if (htmlEl.getAttribute('data-cw-dark') !== darkFlag)
			htmlEl.setAttribute('data-cw-dark', darkFlag);

		if (sec) {
			const secCs = window.getComputedStyle(sec);
			const secPadL = parseFloat(secCs.paddingLeft) || 0;
			const h3 = sec.querySelector('h3');
			const h3PadL = h3 ? (parseFloat(window.getComputedStyle(h3).paddingLeft) || 0) : 0;

			if (secPadL < 6) {
				root.classList.add('cw-pad-inner');
				root.style.setProperty('--cw-inner-pad-x', (h3PadL >= 10 ? h3PadL : 18) + 'px');
			} else {
				root.classList.remove('cw-pad-inner');
				root.style.removeProperty('--cw-inner-pad-x');
			}
		}

		const aiBtn = this._el('cw_nl_ai_btn');
		if (aiBtn) {
			const btnBg = parseCssRgb(window.getComputedStyle(aiBtn).backgroundColor);
			if (btnBg && btnBg.a >= 0.5) {
				const maxC = Math.max(btnBg.r, btnBg.g, btnBg.b);
				const minC = Math.min(btnBg.r, btnBg.g, btnBg.b);
				if ((maxC - minC) > 18) {
					root.style.setProperty('--cw-probed-accent', 'rgb(' + Math.round(btnBg.r) + ', ' + Math.round(btnBg.g) + ', ' + Math.round(btnBg.b) + ')');
				}
			}
		}

		if (!this._themeObserver && typeof MutationObserver !== 'undefined') {
			const self = this;
			this._themeObserver = new MutationObserver(function() {
				self.syncThemeAdaptation();
			});
			this._themeObserver.observe(htmlEl, {
				attributes: true,
				attributeFilter: ['data-darkmode', 'data-theme', 'class']
			});
		}
	},

	initDefaultState: function(useWildcard) {
		this.specialMode = null;
		if (!this.runningKeys)
			this.runningKeys = new Set();
		if (!this.lastRunMap)
			this.lastRunMap = new Map();
		this.fieldState = {
			minute:  { mode: useWildcard ? 'any' : 'select', selected: useWildcard ? new Set() : new Set([0]), step: 5, custom: '' },
			hour:    { mode: useWildcard ? 'any' : 'select', selected: useWildcard ? new Set() : new Set([4]), step: 2, custom: '' },
			day:     { mode: 'any', selected: new Set(), step: 2, custom: '' },
			month:   { mode: 'any', selected: new Set(), step: 2, custom: '' },
			weekday: { mode: 'any', selected: new Set(), step: 1, custom: '' }
		};
	},

	_fieldMeta: function(key) {
		const metas = {
			minute:  { min: 0, max: 59, defaultStep: 5, steps: [2, 3, 5, 10, 15, 20, 30], aliases: null },
			hour:    { min: 0, max: 23, defaultStep: 2, steps: [2, 3, 4, 6, 8, 12], aliases: null },
			day:     { min: 1, max: 31, defaultStep: 2, steps: [2, 3, 5, 7, 10, 15], aliases: null },
			month:   { min: 1, max: 12, defaultStep: 2, steps: [2, 3, 4, 6], aliases: MONTH_ALIASES },
			weekday: { min: 0, max: 7,  defaultStep: 1, steps: [2], aliases: WEEKDAY_ALIASES, isWeekday: true }
		};
		return metas[key];
	},

	_weekdayNames: function() {
		return [
			_('Sunday'), _('Monday'), _('Tuesday'), _('Wednesday'),
			_('Thursday'), _('Friday'), _('Saturday')
		];
	},

	_monthNames: function() {
		return [
			'', _('January'), _('February'), _('March'), _('April'), _('May'), _('June'),
			_('July'), _('August'), _('September'), _('October'), _('November'), _('December')
		];
	},

	_quickPresets: function() {
		return [
			{ expr: '*/5 * * * *',  label: _('Every 5 min') },
			{ expr: '*/15 * * * *', label: _('Every 15 min') },
			{ expr: '*/30 * * * *', label: _('Every 30 min') },
			{ expr: '0 * * * *',    label: _('Hourly') },
			{ expr: '0 */6 * * *',  label: _('Every 6 hours') },
			{ expr: '0 4 * * *',    label: _('Daily 04:00') },
			{ expr: '0 8 * * 1-5',  label: _('Weekdays 08:00') },
			{ expr: '0 4 * * 1',    label: _('Monday 04:00') },
			{ expr: '0 4 1 * *',    label: _('Monthly 1st 04:00') }
		];
	},

	_commandTemplates: function() {
		return [
			{ label: _('Reconnect WAN'),   note: _('Reconnect WAN interface'),      cmd: 'ifup wan' },
			{ label: _('Reload Wi-Fi'),    note: _('Reload wireless radio'),        cmd: 'wifi reload' },
			{ label: _('Restart Network'), note: _('Restart network service'),      cmd: '/etc/init.d/network restart' },
			{ label: _('Reload Firewall'), note: _('Reload firewall rules'),        cmd: '/etc/init.d/firewall reload' },
			{ label: _('Restart DNS'),     note: _('Restart Dnsmasq service'),      cmd: '/etc/init.d/dnsmasq restart' },
			{ label: _('Drop RAM Cache'),  note: _('Free system pagecache'),        cmd: 'sync && echo 3 > /proc/sys/vm/drop_caches' },
			{ label: _('Safe Reboot'),     note: _('Scheduled safe system reboot'), cmd: 'sleep 70 && touch /etc/banner && reboot' }
		];
	},

	_pad2: function(n) {
		return n < 10 ? '0' + n : '' + n;
	},

	_taskRunKey: function(task) {
		return 'task:' + task.lineIndex + ':' + task.command;
	},

	isHighImpactCommand: function(cmd) {
		if (!cmd) return false;
		if (/\b(reboot|poweroff|halt|sysupgrade)\b/.test(cmd))
			return true;
		if (/\/etc\/init\.d\/network\s+(restart|stop|reload)\b/.test(cmd))
			return true;
		if (/\bifdown\b/.test(cmd))
			return true;
		return false;
	},

	handleRunCommand: function(command, titleNote, runKey) {
		const self = this;
		const cmd = (command || '').trim();
		const key = runKey || '__editor_test__';

		if (!cmd) {
			ui.addNotification(null, E('p', _('Please enter the command to execute.')), 'info');
			const cmdEl = this._el('cw_cmd_input');
			if (cmdEl) cmdEl.focus();
			return;
		}

		if (this.runningKeys && this.runningKeys.has(key))
			return;

		if (!this.isHighImpactCommand(cmd))
			return this.executeCommandNow(cmd, titleNote, key, 'fg');

		const sleepRebootMatch = cmd.match(/^\s*sleep\s+\d+\s*&&\s*(.+\breboot\b.*)$/);
		const actionBtns = [
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-neutral',
				'click': ui.hideModal
			}, [ _('Cancel') ])
		];

		if (sleepRebootMatch) {
			const fastCmd = sleepRebootMatch[1].trim();
			actionBtns.push(E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-action',
				'click': function() {
					ui.hideModal();
					self.executeCommandNow(cmd, titleNote, key, 'bg');
				}
			}, [ _('Run with Original Delay') ]));
			actionBtns.push(E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-remove',
				'click': function() {
					ui.hideModal();
					self.executeCommandNow(fastCmd, titleNote, key, 'bg');
				}
			}, [ _('Skip Delay & Reboot Now') ]));
		} else {
			actionBtns.push(E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-remove',
				'click': function() {
					ui.hideModal();
					self.executeCommandNow(cmd, titleNote, key, 'bg');
				}
			}, [ _('Run Now') ]));
		}

		ui.showModal(_('Confirm Immediate Execution'), [
			E('div', { 'class': 'alert-message warning cw-alert-native', 'style': 'margin-top:0;margin-bottom:10px;' }, [
				E('span', {}, [
					_('This command contains a system reboot or network reset operation, which may temporarily disconnect your browser session. Continue?')
				])
			]),
			E('div', { 'class': 'cw-modal-codebox' }, [
				titleNote ? E('div', { 'class': 'cw-modal-note' }, [ titleNote ]) : '',
				E('code', { 'class': 'cw-cmd-code' }, [ cmd ])
			]),
			E('div', { 'class': 'right cw-modal-actions' }, actionBtns)
		]);
	},

	syncTestRunButton: function() {
		const btn = this._el('cw_test_run_btn');
		if (!btn) return;
		const isRunning = !!(this.runningKeys && this.runningKeys.has('__editor_test__'));
		btn.disabled = isRunning;
		if (isRunning)
			btn.classList.add('spinning');
		else
			btn.classList.remove('spinning');
		btn.textContent = isRunning ? _('Running...') : _('Test Run');
	},

	executeCommandNow: function(cmd, titleNote, runKey, mode) {
		const self = this;
		const execMode = mode || 'fg';
		this.runningKeys.add(runKey);
		this.renderTasksSection();
		this.syncTestRunButton();

		const t0 = Date.now();
		return fs.exec(RUNNER_PATH, [execMode, cmd]).then(function(res) {
			self.runningKeys.delete(runKey);
			const elapsed = Math.max(0.01, (Date.now() - t0) / 1000);
			const duration = elapsed >= 1 ? elapsed.toFixed(1) : elapsed.toFixed(2);
			const now = new Date();
			const timeStr = self._pad2(now.getHours()) + ':' + self._pad2(now.getMinutes()) + ':' + self._pad2(now.getSeconds());

			const code = (res && typeof res.code === 'number') ? res.code : 0;
			const stdout = (res && res.stdout) ? String(res.stdout) : '';
			const stderr = (res && res.stderr) ? String(res.stderr) : '';

			const record = {
				code: code,
				stdout: stdout,
				stderr: stderr,
				duration: duration,
				timeStr: timeStr,
				mode: execMode,
				command: cmd,
				titleNote: titleNote || ''
			};

			if (runKey !== '__editor_test__')
				self.lastRunMap.set(runKey, record);

			self.renderTasksSection();
			self.syncTestRunButton();

			if (execMode === 'bg') {
				notifyToast(_('Triggered in background: %s').format(titleNote || cmd), 'info', 4500);
				return;
			}

			if (code === 0 && !stdout.trim() && !stderr.trim()) {
				notifyToast(_('Task executed successfully (%ss, no console output)').format(duration), 'info', 3500);
				return;
			}

			self.showRunResultModal(record, runKey);
		}).catch(function(e) {
			self.runningKeys.delete(runKey);
			self.renderTasksSection();
			self.syncTestRunButton();
			ui.addNotification(null, E('p', _('Execution failed: %s').format(e && e.message ? e.message : String(e))), 'danger');
		});
	},

	showRunResultModal: function(record, runKey) {
		const self = this;
		let statusCls = 'cw-run-status-ok';
		let statusText = _('Succeeded (exit code 0, %ss)').format(record.duration);

		if (record.mode === 'bg') {
			statusCls = 'cw-run-status-bg';
			statusText = _('Dispatched in background at %s').format(record.timeStr);
		} else if (record.code === 124) {
			statusCls = 'cw-run-status-bg';
			statusText = _('Still running in background (>15s)');
		} else if (record.code !== 0) {
			statusCls = 'cw-run-status-err';
			statusText = _('Failed (exit code %d, %ss)').format(record.code, record.duration);
		}

		const outBlocks = [];
		if (record.stdout && record.stdout.length > 0) {
			outBlocks.push(E('div', { 'class': 'cw-console-label' }, [ _('Standard Output (stdout):') ]));
			outBlocks.push(E('pre', { 'class': 'cw-console-pre' }, [ record.stdout ]));
		}
		if (record.stderr && record.stderr.length > 0) {
			outBlocks.push(E('div', { 'class': 'cw-console-label is-err' }, [ _('Error Output (stderr):') ]));
			outBlocks.push(E('pre', { 'class': 'cw-console-pre is-err' }, [ record.stderr ]));
		}
		if (outBlocks.length === 0) {
			outBlocks.push(E('div', { 'class': 'cw-console-empty' }, [ _('No console output returned.') ]));
		}

		ui.showModal(_('Task Execution Result'), [
			E('div', { 'class': 'cw-modal-meta-row' }, [
				E('span', { 'class': 'cw-run-status-pill ' + statusCls }, [ statusText ]),
				E('span', { 'class': 'cw-muted-sm' }, [ record.timeStr ])
			]),
			E('div', { 'class': 'cw-modal-codebox' }, [
				record.titleNote ? E('div', { 'class': 'cw-modal-note' }, [ record.titleNote ]) : '',
				E('code', { 'class': 'cw-cmd-code' }, [ record.command ])
			]),
			E('div', {}, outBlocks),
			E('div', { 'class': 'right cw-modal-actions' }, [
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-positive',
					'click': function() {
						ui.hideModal();
						self.handleRunCommand(record.command, record.titleNote, runKey);
					}
				}, [ _('Run Again') ]),
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-neutral',
					'click': ui.hideModal
				}, [ _('Close') ])
			])
		]);
	},

	_aiProviders: function() {
		return [
			{
				id: 'ovh_free',
				name: _('Out-of-the-Box Keyless (Full DeepSeek / Qwen / 120B)'),
				shortName: 'DeepSeek/Qwen',
				endpoint: 'https://oai.endpoints.kepler.ai.cloud.ovh.net/v1/chat/completions',
				defaultModel: 'deepseek@latest',
				models: ['deepseek@latest', 'gpt-oss-120b', 'Qwen3.8-27B', 'qwen@latest'],
				needsKey: false,
				hint: _('Ready out of the box with NO registration or API key (OVHcloud public AI endpoint + Kilo 200 req/hr automatic hot-standby failover).')
			},
			{
				id: 'kilo_free',
				name: _('Kilo Free Gateway (No API Key, 200 req/hr)'),
				shortName: 'Kilo Free',
				endpoint: 'https://ai-gateway.kilo.ai/api/v1/chat/completions',
				defaultModel: 'upstage/solar-mini-4-5-free',
				models: ['upstage/solar-mini-4-5-free', 'z-ai/glm-5.3:free'],
				needsKey: false,
				hint: _('Keyless anonymous gateway allowing up to 200 free requests per hour per IP.')
			},
			{
				id: 'modelscope',
				name: _('ModelScope Community (Free Full DeepSeek-R1 / Qwen, Token Required)'),
				shortName: 'ModelScope',
				endpoint: 'https://api-inference.modelscope.cn/v1/chat/completions',
				defaultModel: 'deepseek-ai/DeepSeek-R1',
				models: ['deepseek-ai/DeepSeek-R1', 'deepseek-ai/DeepSeek-V3', 'Qwen/Qwen2.5-72B-Instruct'],
				needsKey: true,
				hint: _('Alibaba ModelScope (modelscope.cn) provides daily free full-model DeepSeek-R1 & Qwen quota; paste your ModelScope Access Token.')
			},
			{
				id: 'siliconflow',
				name: _('SiliconFlow (Free DeepSeek / Qwen 7B, Key Required)'),
				shortName: 'SiliconFlow',
				endpoint: 'https://api.siliconflow.cn/v1/chat/completions',
				defaultModel: 'deepseek-ai/DeepSeek-R1-Distill-Qwen-7B',
				models: ['deepseek-ai/DeepSeek-R1-Distill-Qwen-7B', 'Qwen/Qwen2.5-7B-Instruct', 'deepseek-ai/DeepSeek-V3'],
				needsKey: true,
				hint: _('SiliconFlow (siliconflow.cn) offers permanently free <=9B DeepSeek & Qwen models; registration & API key required.')
			},
			{
				id: 'zhipu',
				name: _('Zhipu AI (GLM-4-Flash Free, Key Required)'),
				shortName: 'GLM-4-Flash',
				endpoint: 'https://open.bigmodel.cn/api/paas/v4/chat/completions',
				defaultModel: 'glm-4-flash',
				models: ['glm-4-flash', 'glm-4-flash-250414', 'glm-4-plus'],
				needsKey: true,
				hint: _('Zhipu BigModel (open.bigmodel.cn) provides free GLM-4-Flash API; registration & API key required.')
			},
			{
				id: 'deepseek',
				name: _('DeepSeek Official Platform (Key Required)'),
				shortName: 'DeepSeek',
				endpoint: 'https://api.deepseek.com/chat/completions',
				defaultModel: 'deepseek-chat',
				models: ['deepseek-chat', 'deepseek-reasoner'],
				needsKey: true,
				hint: _('DeepSeek official OpenAI-compatible API (platform.deepseek.com).')
			},
			{
				id: 'aliyun',
				name: _('Aliyun Bailian / Qwen (Key Required)'),
				shortName: 'Qwen',
				endpoint: 'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions',
				defaultModel: 'qwen-plus',
				models: ['qwen-plus', 'qwen-turbo', 'qwen-max'],
				needsKey: true,
				hint: _('Alibaba Cloud Bailian OpenAI-compatible endpoint (90-day newcomer free quota).')
			},
			{
				id: 'ollama',
				name: _('Local Ollama (No API Key)'),
				shortName: 'Ollama',
				endpoint: 'http://192.168.1.100:11434/v1/chat/completions',
				defaultModel: 'qwen2.5:7b',
				models: ['qwen2.5:7b', 'qwen2.5:3b', 'llama3.2'],
				needsKey: false,
				hint: _('Self-hosted Ollama service on LAN; no API key required.')
			},
			{
				id: 'custom',
				name: _('Custom OpenAI-Compatible API'),
				shortName: _('Custom AI'),
				endpoint: '',
				defaultModel: '',
				models: [],
				needsKey: false,
				hint: _('Any OpenAI /v1/chat/completions compatible service.')
			}
		];
	},

	isAiConfigured: function() {
		const cfg = this.aiConfig;
		if (!cfg || !cfg.endpoint || !cfg.model)
			return false;
		if (cfg.has_key)
			return true;
		if (cfg.provider === 'ovh_free' || cfg.provider === 'kilo_free' || cfg.provider === 'ollama')
			return true;
		if (/oai\.endpoints\.kepler\.ai\.cloud\.ovh\.net|kilo\.ai|pollinations\.ai/i.test(cfg.endpoint))
			return true;
		if (/^http:\/\/(127\.|localhost|192\.168\.|10\.|172\.)/i.test(cfg.endpoint))
			return true;
		return false;
	},

	toggleAdvancedDrawer: function(forceOpen) {
		this.advancedExpanded = (typeof forceOpen === 'boolean') ? forceOpen : !this.advancedExpanded;
		const drawer = this._el('cw_advanced_drawer');
		const btn = this._el('cw_adv_toggle_btn');
		if (drawer)
			drawer.style.display = this.advancedExpanded ? '' : 'none';
		if (btn) {
			btn.textContent = this.advancedExpanded ? _('Hide Time Tuning ▴') : _('Advanced Time Tuning ▾');
			if (this.advancedExpanded)
				btn.classList.add('is-open');
			else
				btn.classList.remove('is-open');
		}
	},

	setNlFeedback: function(type, text) {
		const box = this._el('cw_nl_feedback');
		if (!box) return;
		if (!text) {
			box.style.display = 'none';
			dom.content(box, []);
			return;
		}
		box.style.display = '';
		const cls = type === 'warn' ? 'alert-message warning cw-alert-native' : 'alert-message notice cw-alert-native';
		dom.content(box, [
			E('div', { 'class': cls, 'style': 'margin-top:8px;margin-bottom:0;' }, [
				E('span', {}, [ text ])
			])
		]);
	},

	applyParsedResult: function(res, sourceLabel) {
		if (!res || !res.ok)
			return false;

		if (res.cron) {
			this.applyExprToState(res.cron);
			this.renderAllFieldCards();
		}

		const cmdEl = this._el('cw_cmd_input');
		const noteEl = this._el('cw_note_input');
		if (res.command && cmdEl)
			cmdEl.value = res.command;
		if (res.note && noteEl)
			noteEl.value = res.note;

		this.updatePreview();

		const summary = res.explanation || this.describeSchedule(
			this.fieldStateToExpr('minute'),
			this.fieldStateToExpr('hour'),
			this.fieldStateToExpr('day'),
			this.fieldStateToExpr('month'),
			this.fieldStateToExpr('weekday'),
			this.specialMode
		);

		const cmdPart = res.command ? (' | ' + _('Command: %s').format(res.command)) : '';
		this.setNlFeedback('info', _('[%s] Applied: %s (%s)%s').format(sourceLabel, summary, res.cron, cmdPart));
		return true;
	},

	syncAiStatusUI: function() {
		const badge = this._el('cw_ai_status_badge');
		const aiBtn = this._el('cw_nl_ai_btn');
		if (aiBtn) {
			aiBtn.disabled = !!this.aiGenerating;
			if (this.aiGenerating)
				aiBtn.classList.add('spinning');
			else
				aiBtn.classList.remove('spinning');
			aiBtn.textContent = this.aiGenerating ? _('AI Generating...') : _('AI Generate');
		}
		if (!badge)
			return;

		if (this.isAiConfigured()) {
			const provs = this._aiProviders();
			const found = provs.find(function(p) { return p.id === (this.aiConfig && this.aiConfig.provider); }, this);
			const label = (this.aiConfig && this.aiConfig.model) || (found ? found.shortName : 'AI');
			const isKeyless = this.aiConfig && !this.aiConfig.has_key && (this.aiConfig.provider === 'ovh_free' || this.aiConfig.provider === 'kilo_free');
			badge.className = 'cw-pill-stat is-active';
			badge.textContent = isKeyless
				? _('Keyless AI Ready: %s').format(label)
				: _('Online AI Ready: %s').format(label);
		} else {
			badge.className = 'cw-pill-stat';
			badge.textContent = _('API Key Required (Click AI API Settings)');
		}
	},

	handleNlAiGenerate: function() {
		const self = this;
		const inp = this._el('cw_nl_input');
		const text = inp ? (inp.value || '').trim() : '';

		if (!this.isAiConfigured()) {
			this.openAiSettingsModal(text);
			return;
		}

		if (!text) {
			notifyToast(_('Please enter a natural language task description first.'), 'info', 3000);
			if (inp) inp.focus();
			return;
		}

		if (this.aiGenerating)
			return;

		this.aiGenerating = true;
		this.syncAiStatusUI();
		this.setNlFeedback('info', _('Querying online AI model (%s), please wait...').format(this.aiConfig.model || 'LLM'));

		return fs.exec(AI_PATH, ['generate', text]).then(function(res) {
			self.aiGenerating = false;
			self.syncAiStatusUI();

			let data = null;
			try { data = JSON.parse((res && res.stdout) || ''); } catch (e) {}

			if (!data || !data.ok) {
				const errMsg = (data && data.message) || (res && res.stderr) || _('Unknown AI error');
				if (data && data.error === 'NO_API_KEY') {
					self.openAiSettingsModal(text);
					return;
				}
				self.setNlFeedback('warn', _('AI Generation failed: %s').format(errMsg));
				return;
			}

			if (!self.applyExprToState(data.cron)) {
				self.setNlFeedback('warn', _('AI returned an unsupported cron expression: %s').format(data.cron));
				return;
			}

			self.applyParsedResult(data, data.model ? (_('Online AI') + ' · ' + data.model) : _('Online AI'));
		}).catch(function(e) {
			self.aiGenerating = false;
			self.syncAiStatusUI();
			self.setNlFeedback('warn', _('AI call failed: %s').format(e && e.message ? e.message : String(e)));
		});
	},

	openAiSettingsModal: function(pendingPrompt) {
		const self = this;
		const providers = this._aiProviders();
		const cfg = this.aiConfig || {
			provider: 'ovh_free',
			endpoint: 'https://oai.endpoints.kepler.ai.cloud.ovh.net/v1/chat/completions',
			model: 'deepseek@latest',
			has_key: false,
			masked_key: ''
		};

		let curProvider = providers.find(function(p) { return p.id === cfg.provider; }) || providers[0];
		let clearSavedKey = false;

		const provSelect = E('select', { 'class': 'cbi-input-select cw-input-full' },
			providers.map(function(p) {
				const attrs = { 'value': p.id };
				if (p.id === curProvider.id) attrs.selected = 'selected';
				return E('option', attrs, [ p.name ]);
			})
		);

		const hintBox = E('div', { 'class': 'cbi-value-description cw-modal-hint' }, [
			curProvider.hint
		]);

		const endpointInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text cw-input-full cw-input-mono',
			'value': cfg.endpoint || curProvider.endpoint,
			'placeholder': 'https://open.bigmodel.cn/api/paas/v4/chat/completions'
		});

		const modelInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text cw-input-full cw-input-mono',
			'value': cfg.model || curProvider.defaultModel,
			'placeholder': 'glm-4-flash'
		});

		const modelChipsBox = E('div', { 'class': 'cw-modal-chips' });

		const getKeyPlaceholder = function(prov) {
			if (cfg.has_key && !clearSavedKey)
				return _('Saved key (%s) — leave blank to keep unchanged').format(cfg.masked_key || '****');
			if (!prov.needsKey)
				return _('No API key required for this provider (optional)');
			return _('Paste your API Key (stored in /etc/config/crontab_wizard with 0600 mode)');
		};

		const keyInput = E('input', {
			'type': 'password',
			'class': 'cbi-input-text cw-input-full cw-input-mono',
			'value': '',
			'autocomplete': 'new-password',
			'placeholder': getKeyPlaceholder(curProvider)
		});

		const keyStatusRow = E('div', { 'class': 'cw-key-status-row' });

		const syncKeyStatus = function() {
			if (cfg.has_key && !clearSavedKey) {
				dom.content(keyStatusRow, [
					E('span', { 'class': 'cw-key-saved' }, [
						_('Current saved key: %s').format(cfg.masked_key || '****')
					]),
					E('button', {
						'type': 'button',
						'class': 'cw-mini-link',
						'click': function() {
							clearSavedKey = true;
							keyInput.value = '';
							keyInput.setAttribute('placeholder', _('Saved key will be cleared upon saving'));
							syncKeyStatus();
						}
					}, [ _('Clear Saved Key') ])
				]);
			} else if (clearSavedKey) {
				dom.content(keyStatusRow, [
					E('span', { 'class': 'cw-key-warn' }, [ _('Saved key marked for deletion.') ])
				]);
			} else {
				dom.content(keyStatusRow, [
					E('span', {}, [ _('API requests are sent directly from the router backend (no browser CORS issues).') ])
				]);
			}
		};

		const renderModelChips = function(prov) {
			dom.content(modelChipsBox, (prov.models || []).map(function(mName) {
				return E('button', {
					'type': 'button',
					'class': 'cw-mini-link',
					'click': function() { modelInput.value = mName; }
				}, [ mName ]);
			}));
		};

		provSelect.addEventListener('change', function() {
			const nextProv = providers.find(function(p) { return p.id === provSelect.value; }) || providers[0];
			curProvider = nextProv;
			hintBox.textContent = nextProv.hint;
			if (nextProv.endpoint)
				endpointInput.value = nextProv.endpoint;
			if (nextProv.defaultModel)
				modelInput.value = nextProv.defaultModel;
			keyInput.setAttribute('placeholder', getKeyPlaceholder(nextProv));
			renderModelChips(nextProv);
		});

		renderModelChips(curProvider);
		syncKeyStatus();

		const testStatusBox = E('div', { 'style': 'display:none;margin-top:10px;' });
		const testBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-action',
			'click': function() {
				const pVal = provSelect.value;
				const eVal = (endpointInput.value || '').trim();
				const mVal = (modelInput.value || '').trim();
				const kVal = (keyInput.value || '').trim();
				const keepFlag = (!kVal && cfg.has_key && !clearSavedKey) ? '1' : '0';

				testBtn.disabled = true;
				testBtn.classList.add('spinning');
				testBtn.textContent = _('Testing...');
				testStatusBox.style.display = '';
				dom.content(testStatusBox, [
					E('div', { 'class': 'alert-message notice cw-alert-native', 'style': 'margin:0;' }, [ _('Testing connection to AI endpoint...') ])
				]);

				fs.exec(AI_PATH, ['test', pVal, eVal, mVal, kVal, keepFlag]).then(function(res) {
					testBtn.disabled = false;
					testBtn.classList.remove('spinning');
					testBtn.textContent = _('Test Connection');
					let data = null;
					try { data = JSON.parse((res && res.stdout) || ''); } catch (e) {}
					if (data && data.ok) {
						dom.content(testStatusBox, [
							E('div', { 'class': 'alert-message notice cw-alert-native', 'style': 'margin:0;' }, [
								_('Connection OK! Test output: %s -> %s').format(data.cron, data.command || '(schedule)')
							])
						]);
					} else {
						const msg = (data && data.message) || (res && res.stderr) || _('Connection failed');
						dom.content(testStatusBox, [
							E('div', { 'class': 'alert-message warning cw-alert-native', 'style': 'margin:0;' }, [
								_('Test failed: %s').format(msg)
							])
						]);
					}
				}).catch(function(err) {
					testBtn.disabled = false;
					testBtn.classList.remove('spinning');
					testBtn.textContent = _('Test Connection');
					dom.content(testStatusBox, [
						E('div', { 'class': 'alert-message warning cw-alert-native', 'style': 'margin:0;' }, [
							_('Test failed: %s').format(err && err.message ? err.message : String(err))
						])
					]);
				});
			}
		}, [ _('Test Connection') ]);

		const saveAction = function(runAfterSave) {
			const pVal = provSelect.value;
			const eVal = (endpointInput.value || '').trim();
			const mVal = (modelInput.value || '').trim();
			const kVal = (keyInput.value || '').trim();
			const keepFlag = (!kVal && cfg.has_key && !clearSavedKey) ? '1' : '0';

			if (!eVal || !mVal) {
				notifyToast(_('Please fill in both API Endpoint and Model Name.'), 'warning', 3500);
				return;
			}

			fs.exec(AI_PATH, ['save-config', pVal, eVal, mVal, kVal, keepFlag]).then(function(res) {
				let data = null;
				try { data = JSON.parse((res && res.stdout) || ''); } catch (e) {}
				if (!data || !data.ok) {
					notifyToast(_('Failed to save AI settings: %s').format((data && data.message) || 'error'), 'danger', 4000);
					return;
				}
				self.aiConfig = data;
				self.syncAiStatusUI();
				ui.hideModal();
				notifyToast(_('AI API settings saved'), 'info', 2500);
				if (runAfterSave && pendingPrompt && self.isAiConfigured())
					self.handleNlAiGenerate();
			}).catch(function(err) {
				notifyToast(_('Failed to save AI settings: %s').format(err && err.message ? err.message : String(err)), 'danger', 4000);
			});
		};

		const footerBtns = [
			testBtn,
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-neutral',
				'click': ui.hideModal
			}, [ _('Cancel') ]),
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-positive',
				'click': function() { saveAction(!!pendingPrompt); }
			}, [ pendingPrompt ? _('Save & Generate') : _('Save Settings') ])
		];

		ui.showModal(_('Online AI Natural Language Settings'), [
			E('div', { 'class': 'cw-modal-field' }, [
				E('label', { 'class': 'cw-field-label' }, [ _('AI Service Provider:') ]),
				provSelect,
				hintBox
			]),
			E('div', { 'class': 'cw-modal-field' }, [
				E('label', { 'class': 'cw-field-label' }, [ _('API Endpoint (OpenAI /v1/chat/completions compatible):') ]),
				endpointInput
			]),
			E('div', { 'class': 'cw-modal-field' }, [
				E('label', { 'class': 'cw-field-label' }, [ _('Model Name:') ]),
				modelInput,
				modelChipsBox
			]),
			E('div', { 'class': 'cw-modal-field', 'style': 'margin-bottom:6px;' }, [
				E('label', { 'class': 'cw-field-label' }, [ _('API Key:') ]),
				keyInput,
				keyStatusRow
			]),
			testStatusBox,
			E('div', { 'class': 'right cw-modal-actions' }, footerBtns)
		]);
	},

	_parseAtom: function(token, meta) {
		if (!token) return NaN;
		const low = token.toLowerCase();
		if (meta.aliases && Object.prototype.hasOwnProperty.call(meta.aliases, low))
			return meta.aliases[low];
		if (!/^\d+$/.test(token))
			return NaN;
		const v = parseInt(token, 10);
		if (v < meta.min || v > meta.max)
			return NaN;
		return v;
	},

	expandFieldToSet: function(expr, key) {
		if (!expr || typeof expr !== 'string')
			return null;
		const meta = this._fieldMeta(key);
		if (!meta)
			return null;

		const clean = expr.trim();
		if (!clean)
			return null;

		const out = new Set();
		const effectiveMax = meta.isWeekday ? 6 : meta.max;
		const parts = clean.split(',');

		for (let p = 0; p < parts.length; p++) {
			const part = parts[p].trim();
			if (!part)
				return null;

			let rangePart = part;
			let step = 1;
			const slashIdx = part.indexOf('/');
			if (slashIdx !== -1) {
				const subs = part.split('/');
				if (subs.length !== 2 || !/^\d+$/.test(subs[1]))
					return null;
				step = parseInt(subs[1], 10);
				if (step < 1 || step > 60)
					return null;
				rangePart = subs[0];
			}

			if (rangePart === '*') {
				for (let v = meta.min; v <= effectiveMax; v += step)
					out.add(meta.isWeekday && v === 7 ? 0 : v);
			} else if (rangePart.indexOf('-') !== -1) {
				const bounds = rangePart.split('-');
				if (bounds.length !== 2)
					return null;
				const a = this._parseAtom(bounds[0], meta);
				const b = this._parseAtom(bounds[1], meta);
				if (isNaN(a) || isNaN(b) || a > b)
					return null;
				for (let v = a; v <= b; v += step)
					out.add(meta.isWeekday && v === 7 ? 0 : v);
			} else {
				const v = this._parseAtom(rangePart, meta);
				if (isNaN(v))
					return null;
				if (slashIdx !== -1) {
					for (let cur = v; cur <= effectiveMax; cur += step)
						out.add(meta.isWeekday && cur === 7 ? 0 : cur);
				} else {
					out.add(meta.isWeekday && v === 7 ? 0 : v);
				}
			}
		}

		return out.size > 0 ? out : null;
	},

	isValidCron5: function(m, h, dayVal, mon, dow) {
		return !!(
			this.expandFieldToSet(m, 'minute') &&
			this.expandFieldToSet(h, 'hour') &&
			this.expandFieldToSet(dayVal, 'day') &&
			this.expandFieldToSet(mon, 'month') &&
			this.expandFieldToSet(dow, 'weekday')
		);
	},

	compressValues: function(valuesArr) {
		if (!valuesArr || valuesArr.length === 0)
			return '*';
		const nums = Array.from(new Set(valuesArr.map(function(v) { return parseInt(v, 10); })))
			.filter(function(v) { return !isNaN(v); })
			.sort(function(a, b) { return a - b; });
		if (nums.length === 0)
			return '*';
		if (nums.length === 1)
			return String(nums[0]);

		const parts = [];
		let start = nums[0];
		let prev = nums[0];

		for (let i = 1; i < nums.length; i++) {
			const cur = nums[i];
			if (cur === prev + 1) {
				prev = cur;
				continue;
			}
			if (start === prev)
				parts.push(String(start));
			else if (prev === start + 1)
				parts.push(start + ',' + prev);
			else
				parts.push(start + '-' + prev);
			start = prev = cur;
		}

		if (start === prev)
			parts.push(String(start));
		else if (prev === start + 1)
			parts.push(start + ',' + prev);
		else
			parts.push(start + '-' + prev);

		return parts.join(',');
	},

	fieldStateToExpr: function(key) {
		const st = this.fieldState[key];
		const meta = this._fieldMeta(key);
		if (!st || st.mode === 'any')
			return '*';
		if (st.mode === 'step') {
			const maxStep = meta.isWeekday ? 6 : meta.max;
			let s = parseInt(st.step, 10);
			if (isNaN(s) || s < 1) s = meta.defaultStep;
			if (s > maxStep) s = maxStep;
			return '*/' + s;
		}
		if (st.mode === 'custom') {
			const c = (st.custom || '').trim();
			return this.expandFieldToSet(c, key) ? c : '*';
		}
		if (!st.selected || st.selected.size === 0)
			return '*';
		const effectiveCount = meta.isWeekday ? 7 : (meta.max - meta.min + 1);
		if (st.selected.size >= effectiveCount)
			return '*';
		return this.compressValues(Array.from(st.selected));
	},

	exprToFieldState: function(expr, key) {
		const meta = this._fieldMeta(key);
		const clean = (expr || '*').trim();

		if (clean === '*') {
			return { mode: 'any', selected: new Set(), step: meta.defaultStep, custom: '' };
		}

		const stepMatch = clean.match(/^\*\/(\d+)$/);
		if (stepMatch) {
			const s = parseInt(stepMatch[1], 10);
			if (s >= 1 && s <= 60 && !meta.isWeekday) {
				return { mode: 'step', selected: new Set(), step: s, custom: '' };
			}
		}

		const expanded = this.expandFieldToSet(clean, key);
		if (!expanded) {
			return { mode: 'any', selected: new Set(), step: meta.defaultStep, custom: '' };
		}

		if (clean.indexOf('/') !== -1) {
			return { mode: 'custom', selected: new Set(), step: meta.defaultStep, custom: clean };
		}

		const effectiveCount = meta.isWeekday ? 7 : (meta.max - meta.min + 1);
		if (expanded.size >= effectiveCount) {
			return { mode: 'any', selected: new Set(), step: meta.defaultStep, custom: '' };
		}

		return { mode: 'select', selected: expanded, step: meta.defaultStep, custom: '' };
	},

	getCurrentScheduleExpr: function() {
		if (this.specialMode)
			return this.specialMode;
		return [
			this.fieldStateToExpr('minute'),
			this.fieldStateToExpr('hour'),
			this.fieldStateToExpr('day'),
			this.fieldStateToExpr('month'),
			this.fieldStateToExpr('weekday')
		].join(' ');
	},

	applyExprToState: function(exprStr) {
		const clean = (exprStr || '').trim();
		if (clean.charAt(0) === '@') {
			const low = clean.toLowerCase();
			if (low === '@reboot') {
				this.specialMode = '@reboot';
				return true;
			}
			if (Object.prototype.hasOwnProperty.call(SPECIAL_MAP, low)) {
				return this.applyExprToState(SPECIAL_MAP[low]);
			}
			return false;
		}

		const parts = clean.split(/\s+/);
		if (parts.length !== 5)
			return false;
		if (!this.isValidCron5(parts[0], parts[1], parts[2], parts[3], parts[4]))
			return false;

		this.specialMode = null;
		this.fieldState.minute  = this.exprToFieldState(parts[0], 'minute');
		this.fieldState.hour    = this.exprToFieldState(parts[1], 'hour');
		this.fieldState.day     = this.exprToFieldState(parts[2], 'day');
		this.fieldState.month   = this.exprToFieldState(parts[3], 'month');
		this.fieldState.weekday = this.exprToFieldState(parts[4], 'weekday');
		return true;
	},

	_parseCronBody: function(body) {
		const specialMatch = body.match(/^(@(?:reboot|yearly|annually|monthly|weekly|daily|midnight|hourly))\s+(.+)$/i);
		if (specialMatch) {
			const sp = specialMatch[1].toLowerCase();
			return {
				isSpecial: true,
				special: sp,
				minute: '*', hour: '*', day: '*', month: '*', weekday: '*',
				rawExpr: sp,
				command: specialMatch[2].trim()
			};
		}

		const m = body.match(/^(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(.+)$/);
		if (!m)
			return null;
		if (!this.isValidCron5(m[1], m[2], m[3], m[4], m[5]))
			return null;

		return {
			isSpecial: false,
			special: null,
			minute: m[1],
			hour: m[2],
			day: m[3],
			month: m[4],
			weekday: m[5],
			rawExpr: [m[1], m[2], m[3], m[4], m[5]].join(' '),
			command: m[6].trim()
		};
	},

	parseTaskLine: function(line) {
		if (!line)
			return null;
		const trimmed = line.trim();
		if (!trimmed)
			return null;

		if (trimmed.charAt(0) === '#') {
			if (/^#\s*@note:/i.test(trimmed))
				return null;
			const uncommented = trimmed.replace(/^#+\s*/, '');
			if (!uncommented)
				return null;
			const parsedDisabled = this._parseCronBody(uncommented);
			if (!parsedDisabled)
				return null;
			parsedDisabled.enabled = false;
			return parsedDisabled;
		}

		if (/^[A-Za-z_][A-Za-z0-9_]*\s*=/.test(trimmed))
			return null;

		const parsedActive = this._parseCronBody(trimmed);
		if (!parsedActive)
			return null;
		parsedActive.enabled = true;
		return parsedActive;
	},

	parseCrontabContent: function(content) {
		const normalized = (content || '').replace(/\r\n/g, '\n');
		const lines = normalized === '' ? [] : normalized.split('\n');
		if (lines.length > 0 && lines[lines.length - 1] === '')
			lines.pop();

		const tasks = [];
		let pendingNote = null;

		for (let i = 0; i < lines.length; i++) {
			const line = lines[i];
			const noteMatch = line.match(/^\s*#\s*@note:\s*(.+?)\s*$/i);
			if (noteMatch) {
				pendingNote = { lineIndex: i, text: noteMatch[1] };
				continue;
			}

			const parsed = this.parseTaskLine(line);
			if (parsed) {
				parsed.id = tasks.length;
				parsed.lineIndex = i;
				parsed.noteLineIndex = pendingNote ? pendingNote.lineIndex : -1;
				parsed.note = pendingNote ? pendingNote.text : '';
				tasks.push(parsed);
			}
			pendingNote = null;
		}

		this.rawLines = lines;
		this.tasks = tasks;
		return tasks;
	},

	serializeRawLines: function() {
		if (!this.rawLines || this.rawLines.length === 0)
			return '';
		return this.rawLines.join('\n') + '\n';
	},

	applyCronService: function() {
		return fs.exec('/etc/init.d/cron', ['restart']).then(function(res) {
			if (res && res.code !== 0)
				return fs.exec('/etc/init.d/cron', ['reload']);
			return res;
		}).catch(function() {
			return fs.exec('/etc/init.d/cron', ['reload']).catch(function() { return null; });
		});
	},

	saveLinesAndReload: function(toastMsg) {
		const self = this;
		const payload = this.serializeRawLines();
		return fs.write(CRONTAB_PATH, payload).then(function() {
			return self.applyCronService();
		}).then(function() {
			return fs.read(CRONTAB_PATH).catch(function() { return payload; });
		}).then(function(fresh) {
			self.parseCrontabContent(fresh);
			self.renderTasksSection();
			if (toastMsg)
				notifyToast(toastMsg, 'info');
		}).catch(function(e) {
			ui.addNotification(null, E('p', _('Error: %s').format(e && e.message ? e.message : String(e))), 'danger');
		});
	},

	_formatValRange: function(expr, key, labeller) {
		const clean = (expr || '').trim();
		const parts = clean.split(',');
		const out = [];
		for (let i = 0; i < parts.length; i++) {
			const p = parts[i].trim();
			if (p.indexOf('/') !== -1) {
				const sp = p.split('/');
				out.push(_('%s (every %s)').format(sp[0], sp[1]));
			} else if (p.indexOf('-') !== -1) {
				const b = p.split('-');
				const meta = this._fieldMeta(key);
				const a = this._parseAtom(b[0], meta);
				const c = this._parseAtom(b[1], meta);
				if (!isNaN(a) && !isNaN(c))
					out.push(_('%s to %s').format(labeller(a), labeller(c)));
				else
					out.push(p);
			} else {
				const meta = this._fieldMeta(key);
				const v = this._parseAtom(p, meta);
				out.push(!isNaN(v) ? labeller(v) : p);
			}
		}
		return out.join(', ');
	},

	describeSchedule: function(minExpr, hourExpr, dayExpr, monthExpr, weekdayExpr, special) {
		if (special) {
			const sp = special.toLowerCase();
			if (sp === '@reboot') return _('At system startup (@reboot)');
			if (Object.prototype.hasOwnProperty.call(SPECIAL_MAP, sp)) {
				const eq = SPECIAL_MAP[sp].split(' ');
				return this.describeSchedule(eq[0], eq[1], eq[2], eq[3], eq[4], null);
			}
			return special;
		}

		const m = (minExpr || '*').trim();
		const h = (hourExpr || '*').trim();
		const dayVal = (dayExpr || '*').trim();
		const mon = (monthExpr || '*').trim();
		const dow = (weekdayExpr || '*').trim();

		if (!this.isValidCron5(m, h, dayVal, mon, dow))
			return _('Invalid cron expression');

		if (m === '*' && h === '*' && dayVal === '*' && mon === '*' && dow === '*')
			return _('Every minute');

		const mStep = m.match(/^\*\/(\d+)$/);
		if (mStep && h === '*' && dayVal === '*' && mon === '*' && dow === '*')
			return _('Every %d minutes').format(parseInt(mStep[1], 10));

		const hStep = h.match(/^\*\/(\d+)$/);
		if (/^\d+$/.test(m) && h === '*' && dayVal === '*' && mon === '*' && dow === '*') {
			const mv = parseInt(m, 10);
			return mv === 0
				? _('Every hour on the hour')
				: _('At minute %d of every hour').format(mv);
		}
		if (/^\d+$/.test(m) && hStep && dayVal === '*' && mon === '*' && dow === '*') {
			const mv = parseInt(m, 10);
			const hv = parseInt(hStep[1], 10);
			return mv === 0
				? _('Every %d hours on the hour').format(hv)
				: _('At minute %d, every %d hours').format(mv, hv);
		}

		const self = this;
		const months = this._monthNames();
		const weekdays = this._weekdayNames();

		const dateParts = [];
		if (mon !== '*') {
			const monStep = mon.match(/^\*\/(\d+)$/);
			if (monStep)
				dateParts.push(_('Every %d months').format(parseInt(monStep[1], 10)));
			else
				dateParts.push(this._formatValRange(mon, 'month', function(v) { return months[v] || String(v); }));
		}

		let domStr = null;
		if (dayVal !== '*') {
			const domStep = dayVal.match(/^\*\/(\d+)$/);
			if (domStep) {
				domStr = _('every %d days').format(parseInt(domStep[1], 10));
			} else {
				const domList = this._formatValRange(dayVal, 'day', function(v) { return String(v); });
				domStr = mon === '*'
					? _('Monthly on day %s').format(domList)
					: _('day %s').format(domList);
			}
		}

		let dowStr = null;
		if (dow !== '*') {
			const dowSet = this.expandFieldToSet(dow, 'weekday');
			const dowArr = dowSet ? Array.from(dowSet).sort(function(a, b) { return a - b; }).join(',') : '';
			if (dowArr === '1,2,3,4,5')
				dowStr = _('Weekdays (Mon-Fri)');
			else if (dowArr === '0,6')
				dowStr = _('Weekends (Sat-Sun)');
			else
				dowStr = this._formatValRange(dow, 'weekday', function(v) { return weekdays[v === 7 ? 0 : v]; });
		}

		if (domStr && dowStr)
			dateParts.push(_('%s or %s').format(domStr, dowStr));
		else if (domStr)
			dateParts.push(domStr);
		else if (dowStr)
			dateParts.push(dowStr);

		let timeStr = '';
		const mSimple = m.indexOf('*') === -1 && m.indexOf('/') === -1;
		const hSimple = h.indexOf('*') === -1 && h.indexOf('/') === -1;
		const mSet = this.expandFieldToSet(m, 'minute');
		const hSet = this.expandFieldToSet(h, 'hour');

		if (mSimple && hSimple && mSet && hSet && (mSet.size * hSet.size <= 8)) {
			const hArr = Array.from(hSet).sort(function(a, b) { return a - b; });
			const mArr = Array.from(mSet).sort(function(a, b) { return a - b; });
			const combos = [];
			for (let i = 0; i < hArr.length; i++)
				for (let j = 0; j < mArr.length; j++)
					combos.push(self._pad2(hArr[i]) + ':' + self._pad2(mArr[j]));
			timeStr = _('at %s').format(combos.join(', '));
		} else {
			const tParts = [];
			if (h !== '*') {
				if (hStep)
					tParts.push(_('every %d hours').format(parseInt(hStep[1], 10)));
				else
					tParts.push(_('hour %s').format(this._formatValRange(h, 'hour', function(v) { return String(v); })));
			}
			if (m === '*') {
				tParts.push(_('every minute'));
			} else if (mStep) {
				tParts.push(_('every %d minutes').format(parseInt(mStep[1], 10)));
			} else {
				tParts.push(_('at minute %s').format(this._formatValRange(m, 'minute', function(v) { return String(v); })));
			}
			timeStr = tParts.join(', ');
		}

		if (dateParts.length === 0) {
			if (mSimple && hSimple)
				return _('Every day %s').format(timeStr);
			return timeStr.charAt(0).toUpperCase() + timeStr.slice(1);
		}

		return dateParts.join(' ') + ' ' + timeStr;
	},

	computeNextRuns: function(minExpr, hourExpr, dayExpr, monthExpr, weekdayExpr, count) {
		const mSet   = this.expandFieldToSet(minExpr, 'minute');
		const hSet   = this.expandFieldToSet(hourExpr, 'hour');
		const domSet = this.expandFieldToSet(dayExpr, 'day');
		const monSet = this.expandFieldToSet(monthExpr, 'month');
		const dowSet = this.expandFieldToSet(weekdayExpr, 'weekday');

		if (!mSet || !hSet || !domSet || !monSet || !dowSet)
			return [];

		const domWild = dayExpr.trim() === '*';
		const dowWild = weekdayExpr.trim() === '*';

		const now = new Date();
		const cur = new Date(now.getFullYear(), now.getMonth(), now.getDate(), now.getHours(), now.getMinutes() + 1, 0, 0);
		const maxYear = now.getFullYear() + 8;

		const results = [];
		let guard = 0;

		while (results.length < (count || 3) && cur.getFullYear() <= maxYear && guard < 15000) {
			guard++;
			const mon = cur.getMonth() + 1;
			if (!monSet.has(mon)) {
				cur.setMonth(cur.getMonth() + 1, 1);
				cur.setHours(0, 0, 0, 0);
				continue;
			}

			const dayVal = cur.getDate();
			const dow = cur.getDay();
			let dayOk = false;
			if (domWild && dowWild)
				dayOk = true;
			else if (!domWild && dowWild)
				dayOk = domSet.has(dayVal);
			else if (domWild && !dowWild)
				dayOk = dowSet.has(dow);
			else
				dayOk = domSet.has(dayVal) || dowSet.has(dow);

			if (!dayOk) {
				cur.setDate(cur.getDate() + 1);
				cur.setHours(0, 0, 0, 0);
				continue;
			}

			const hr = cur.getHours();
			if (!hSet.has(hr)) {
				cur.setHours(hr + 1, 0, 0, 0);
				continue;
			}

			const mn = cur.getMinutes();
			if (!mSet.has(mn)) {
				cur.setMinutes(mn + 1, 0, 0);
				continue;
			}

			results.push(new Date(cur.getTime()));
			cur.setMinutes(mn + 1, 0, 0);
		}

		return results;
	},

	formatDateTime: function(dt) {
		const now = new Date();
		const todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
		const targetStart = new Date(dt.getFullYear(), dt.getMonth(), dt.getDate()).getTime();
		const diffDays = Math.round((targetStart - todayStart) / 86400000);

		const ymd = dt.getFullYear() + '-' + this._pad2(dt.getMonth() + 1) + '-' + this._pad2(dt.getDate());
		const hm = this._pad2(dt.getHours()) + ':' + this._pad2(dt.getMinutes());

		if (diffDays === 0)
			return _('%s %s (Today)').format(ymd, hm);
		if (diffDays === 1)
			return _('%s %s (Tomorrow)').format(ymd, hm);
		return ymd + ' ' + hm;
	},

	addStyles: function() {
		if (document.getElementById('cw-styles'))
			return;
		const style = document.createElement('style');
		style.id = 'cw-styles';
		style.type = 'text/css';
		style.textContent = `
			:root {
				--cw-accent: var(--v-accent, var(--primary-color-high, var(--brand, var(--primary, var(--cw-probed-accent, #2563eb)))));
				--cw-subsurface: rgba(127, 127, 127, 0.055);
				--cw-surface-elev: rgba(255, 255, 255, 0.72);
				--cw-border: rgba(127, 127, 127, 0.20);
				--cw-border-strong: rgba(127, 127, 127, 0.34);
				--cw-muted: rgba(100, 116, 139, 0.92);
				--cw-tile-bg: rgba(127, 127, 127, 0.075);
				--cw-tile-hover: rgba(127, 127, 127, 0.145);
				--cw-tile-border: rgba(127, 127, 127, 0.22);
				--cw-code-bg: rgba(127, 127, 127, 0.09);
				--cw-edit-bg: rgba(37, 99, 235, 0.08);

				--cw-min-bg: #fee2e2; --cw-min-fg: #991b1b; --cw-min-accent: #e11d48;
				--cw-hour-bg: #dcfce7; --cw-hour-fg: #166534; --cw-hour-accent: #16a34a;
				--cw-day-bg: #fef3c7; --cw-day-fg: #92400e; --cw-day-accent: #b45309;
				--cw-month-bg: #dbeafe; --cw-month-fg: #1e40af; --cw-month-accent: #2563eb;
				--cw-week-bg: #ede9fe; --cw-week-fg: #5b21b6; --cw-week-accent: #7c3aed;

				--cw-warn-fg: #b45309; --cw-warn-border: rgba(245, 158, 11, 0.48);
				--cw-info-bg: rgba(59, 130, 246, 0.12); --cw-info-border: rgba(59, 130, 246, 0.38); --cw-info-fg: #1d4ed8;
				--cw-err-bg: rgba(239, 68, 68, 0.11);  --cw-err-border: rgba(239, 68, 68, 0.38);  --cw-err-fg: #b91c1c;
			}

			html[data-darkmode="true"],
			html[data-cw-dark="true"],
			.cw-map[data-cw-dark="true"] {
				--cw-subsurface: rgba(255, 255, 255, 0.042);
				--cw-surface-elev: rgba(255, 255, 255, 0.055);
				--cw-border: rgba(255, 255, 255, 0.13);
				--cw-border-strong: rgba(255, 255, 255, 0.25);
				--cw-muted: rgba(160, 174, 192, 0.88);
				--cw-tile-bg: rgba(255, 255, 255, 0.072);
				--cw-tile-hover: rgba(255, 255, 255, 0.14);
				--cw-tile-border: rgba(255, 255, 255, 0.15);
				--cw-code-bg: rgba(0, 0, 0, 0.26);
				--cw-edit-bg: rgba(59, 130, 246, 0.15);

				--cw-min-bg: rgba(225, 29, 72, 0.22);  --cw-min-fg: #fecdd3;   --cw-min-accent: #e11d48;
				--cw-hour-bg: rgba(22, 163, 74, 0.22); --cw-hour-fg: #bbf7d0;  --cw-hour-accent: #16a34a;
				--cw-day-bg: rgba(217, 119, 6, 0.22);  --cw-day-fg: #fde68a;   --cw-day-accent: #d97706;
				--cw-month-bg: rgba(37, 99, 235, 0.24); --cw-month-fg: #bfdbfe; --cw-month-accent: #2563eb;
				--cw-week-bg: rgba(124, 58, 237, 0.24); --cw-week-fg: #ddd6fe; --cw-week-accent: #7c3aed;

				--cw-warn-fg: #fcd34d; --cw-warn-border: rgba(245, 158, 11, 0.48);
				--cw-info-bg: rgba(59, 130, 246, 0.18); --cw-info-border: rgba(59, 130, 246, 0.42); --cw-info-fg: #bfdbfe;
				--cw-err-bg: rgba(239, 68, 68, 0.18);   --cw-err-border: rgba(239, 68, 68, 0.42);   --cw-err-fg: #fecaca;
			}

			/* Reset bare button leakage on custom inner chips/tiles while leaving native .btn.cbi-button untouched */
			.cw-chip,
			.cw-tile,
			.cw-mode-btn,
			.cw-mini-link,
			.cw-status-btn,
			.cw-lastrun-tag {
				appearance: none;
				-webkit-appearance: none;
				min-width: 0;
				min-height: 0;
				height: auto;
				margin: 0;
				box-shadow: none;
				background-image: none;
				font-family: inherit;
				text-transform: none;
				letter-spacing: normal;
			}

			/* Adaptive alignment for zero-padding card themes (e.g. Argon / Material) */
			.cw-map.cw-pad-inner .cw-sec-headbar {
				padding-left: var(--cw-inner-pad-x, 18px);
				padding-right: var(--cw-inner-pad-x, 18px);
			}
			.cw-map.cw-pad-inner .cw-section-body {
				padding: 12px var(--cw-inner-pad-x, 18px) 16px var(--cw-inner-pad-x, 18px);
			}
			.cw-section-body {
				padding-top: 4px;
			}

			.cw-editor-section.is-editing {
				outline: 2px solid var(--cw-accent);
				outline-offset: -1px;
			}

			/* Section sub-header bar (stats + toolbar) */
			.cw-sec-headbar {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 10px;
				margin-bottom: 10px;
			}
			.cw-stats-bar {
				display: inline-flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 6px;
			}
			.cw-toolbar {
				display: inline-flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 6px;
			}
			.cw-h3-badge {
				display: inline-flex;
				align-items: center;
				vertical-align: middle;
				margin-left: 8px;
			}

			.cw-pill-stat {
				display: inline-flex;
				align-items: center;
				gap: 5px;
				font-size: 12px;
				font-weight: 600;
				line-height: 1.4;
				padding: 2px 10px;
				border-radius: 999px;
				background: var(--cw-tile-bg);
				color: var(--cw-muted);
				border: 1px solid var(--cw-border);
			}
			.cw-pill-stat.is-active {
				background: var(--cw-hour-bg);
				color: var(--cw-hour-fg);
				border-color: rgba(22, 163, 74, 0.28);
			}
			.cw-pill-stat.is-edit {
				background: var(--cw-month-bg);
				color: var(--cw-month-fg);
				border-color: rgba(37, 99, 235, 0.28);
			}

			/* Native LuCI Table inner cell alignment & visual polish */
			#cbi-crontab-tasks .table .th,
			#cbi-crontab-tasks .table .td {
				vertical-align: middle;
				text-align: left;
			}
			#cbi-crontab-tasks .table .th.cbi-section-actions,
			#cbi-crontab-tasks .table .td.cbi-section-actions {
				text-align: right;
			}
			#cbi-crontab-tasks .cbi-section-actions > div {
				display: inline-flex;
				flex-wrap: nowrap;
				align-items: center;
				justify-content: flex-end;
				gap: 6px;
			}
			#cbi-crontab-tasks tr.tr.placeholder > td.td {
				padding: 22px 14px !important;
				text-align: center !important;
				color: var(--cw-muted);
			}
			.cw-task-row.is-paused > .td {
				opacity: 0.72;
			}
			.cw-task-row.is-paused > .td.cbi-section-actions {
				opacity: 1;
			}
			.cw-task-row.is-editing-row > .td {
				background-color: var(--cw-edit-bg) !important;
			}

			.cw-status-btn {
				display: inline-flex;
				align-items: center;
				gap: 6px;
				padding: 4px 11px;
				border-radius: 999px;
				font-size: 12px;
				font-weight: 600;
				cursor: pointer;
				border: 1px solid var(--cw-border);
				background: var(--cw-tile-bg);
				color: var(--cw-muted);
				transition: transform 0.12s ease, filter 0.15s ease, border-color 0.15s ease;
				white-space: nowrap;
			}
			.cw-status-btn:hover {
				border-color: var(--cw-border-strong);
				filter: brightness(0.97);
			}
			.cw-status-btn.is-on {
				background: var(--cw-hour-bg);
				color: var(--cw-hour-fg);
				border-color: rgba(22, 163, 74, 0.35);
			}
			.cw-status-dot {
				width: 7px;
				height: 7px;
				border-radius: 50%;
				background: currentColor;
				flex-shrink: 0;
			}

			.cw-sched-human {
				font-weight: 600;
				color: inherit;
				margin-bottom: 5px;
				line-height: 1.4;
			}
			.cw-next-tag {
				display: inline-block;
				margin-left: 6px;
				padding: 1px 7px;
				border-radius: 4px;
				font-size: 11px;
				font-weight: 500;
				background: var(--cw-subsurface);
				border: 1px solid var(--cw-border);
				color: var(--cw-muted);
				vertical-align: middle;
			}
			.cw-next-tag.is-warn {
				color: var(--cw-warn-fg);
				border-color: var(--cw-warn-border);
			}

			.cw-badges-line {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 4px;
				font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
			}
			.cw-badge {
				display: inline-flex;
				align-items: center;
				gap: 3px;
				padding: 2px 7px;
				border-radius: 5px;
				font-size: 12px;
				font-weight: 600;
				border: 1px solid rgba(127, 127, 127, 0.15);
				line-height: 1.35;
			}
			.cw-badge-lbl {
				font-size: 10px;
				font-weight: 500;
				opacity: 0.8;
			}
			.cw-badge-minute  { background: var(--cw-min-bg);   color: var(--cw-min-fg); }
			.cw-badge-hour    { background: var(--cw-hour-bg);  color: var(--cw-hour-fg); }
			.cw-badge-day     { background: var(--cw-day-bg);   color: var(--cw-day-fg); }
			.cw-badge-month   { background: var(--cw-month-bg); color: var(--cw-month-fg); }
			.cw-badge-weekday { background: var(--cw-week-bg);  color: var(--cw-week-fg); }
			.cw-badge-muted   { background: var(--cw-tile-bg);  color: var(--cw-muted); font-weight: 500; }
			.cw-badge-cmd     { background: var(--cw-code-bg);  color: inherit; border-color: var(--cw-border); word-break: break-all; }

			.cw-task-note {
				font-size: 12.5px;
				font-weight: 600;
				color: inherit;
				margin-bottom: 4px;
			}
			.cw-cmd-code {
				display: inline-block;
				padding: 3px 8px;
				border-radius: 5px;
				background: var(--cw-code-bg);
				border: 1px solid var(--cw-border);
				color: inherit;
				font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
				font-size: 12px;
				line-height: 1.45;
				word-break: break-all;
				max-width: 100%;
			}

			.cw-lastrun-tag {
				display: inline-flex;
				align-items: center;
				gap: 4px;
				margin-top: 5px;
				padding: 2px 8px;
				border-radius: 4px;
				font-size: 11px;
				font-weight: 600;
				cursor: pointer;
				border: 1px solid transparent;
			}
			.cw-lastrun-ok {
				background: var(--cw-hour-bg);
				color: var(--cw-hour-fg);
			}
			.cw-lastrun-bg {
				background: var(--cw-info-bg);
				color: var(--cw-info-fg);
				border-color: var(--cw-info-border);
			}
			.cw-lastrun-err {
				background: var(--cw-err-bg);
				color: var(--cw-err-fg);
				border-color: var(--cw-err-border);
			}

			.cw-run-status-pill {
				display: inline-block;
				padding: 3px 10px;
				border-radius: 999px;
				font-size: 12px;
				font-weight: 700;
			}
			.cw-run-status-ok  { background: var(--cw-hour-bg); color: var(--cw-hour-fg); }
			.cw-run-status-bg  { background: var(--cw-info-bg); color: var(--cw-info-fg); border: 1px solid var(--cw-info-border); }
			.cw-run-status-err { background: var(--cw-err-bg);  color: var(--cw-err-fg);  border: 1px solid var(--cw-err-border); }

			/* Native alert-message flow & flex alignment guard inside page and modals */
			.cw-map .alert-message,
			.cw-alert-native.alert-message {
				position: static !important;
				transform: none !important;
				animation: none !important;
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 8px;
				margin: 9px 0 0 0;
				padding: 9px 12px;
				font-size: 12.5px;
				line-height: 1.45;
			}

			/* Inner Visual Subpanels (AI Box & Live Preview) */
			.cw-subpanel {
				padding: 13px 15px;
				border-radius: 8px;
				background: var(--cw-subsurface);
				border: 1px solid var(--cw-border);
			}
			.cw-nl-box {
				margin-bottom: 18px;
			}
			.cw-nl-head {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 8px;
				margin-bottom: 10px;
			}
			.cw-nl-title {
				display: inline-flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 8px;
				font-size: 13.5px;
				font-weight: 700;
				color: inherit;
			}
			.cw-nl-row,
			.cw-cmd-input-row {
				display: grid;
				grid-template-columns: minmax(0, 1fr) auto;
				gap: 8px;
				align-items: center;
			}
			@media (max-width: 560px) {
				.cw-nl-row,
				.cw-cmd-input-row {
					grid-template-columns: 1fr;
				}
			}
			.cw-nl-examples {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 6px;
				margin-top: 8px;
				font-size: 11.5px;
				color: var(--cw-muted);
			}

			/* Step Headings & Pill Chip Bars */
			.cw-step-label {
				font-size: 13.5px;
				font-weight: 700;
				color: inherit;
				margin: 6px 0 9px 0;
				display: flex;
				align-items: center;
				justify-content: space-between;
				flex-wrap: wrap;
				gap: 8px;
			}
			.cw-chip-bar {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 6px;
				margin-bottom: 14px;
			}
			.cw-chip-bar-title {
				font-size: 12px;
				font-weight: 600;
				color: var(--cw-muted);
				margin-right: 2px;
			}
			.cw-chip {
				padding: 4px 11px;
				border-radius: 999px;
				font-size: 12px;
				font-weight: 500;
				background: var(--cw-tile-bg);
				color: inherit;
				border: 1px solid var(--cw-tile-border);
				cursor: pointer;
				transition: background 0.14s ease, border-color 0.14s ease, color 0.14s ease;
				line-height: 1.35;
			}
			.cw-chip:hover {
				background: var(--cw-tile-hover);
				border-color: var(--cw-border-strong);
			}
			.cw-chip.is-active {
				background: var(--cw-accent);
				color: #ffffff;
				border-color: var(--cw-accent);
				font-weight: 600;
			}

			/* 5-Field Interactive Grid Layout */
			.cw-fields-row-top {
				display: grid;
				grid-template-columns: 3fr 2fr;
				gap: 12px;
				margin-bottom: 12px;
			}
			.cw-fields-row-bottom {
				display: grid;
				grid-template-columns: 1.3fr 1fr 1fr;
				gap: 12px;
				margin-bottom: 16px;
			}
			@media (max-width: 960px) {
				.cw-fields-row-top,
				.cw-fields-row-bottom {
					grid-template-columns: 1fr;
				}
			}

			.cw-field-box {
				border: 1px solid var(--cw-border);
				border-radius: 8px;
				background: var(--cw-subsurface);
				overflow: hidden;
				display: flex;
				flex-direction: column;
			}
			.cw-field-head {
				display: flex;
				align-items: center;
				justify-content: space-between;
				padding: 7px 11px;
				font-weight: 700;
				font-size: 13px;
			}
			.cw-field-head-minute  { background: var(--cw-min-bg);   color: var(--cw-min-fg); }
			.cw-field-head-hour    { background: var(--cw-hour-bg);  color: var(--cw-hour-fg); }
			.cw-field-head-day     { background: var(--cw-day-bg);   color: var(--cw-day-fg); }
			.cw-field-head-month   { background: var(--cw-month-bg); color: var(--cw-month-fg); }
			.cw-field-head-weekday { background: var(--cw-week-bg);  color: var(--cw-week-fg); }

			.cw-field-expr-pill {
				font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
				font-size: 12px;
				padding: 1px 7px;
				border-radius: 4px;
				background: rgba(255, 255, 255, 0.55);
				color: inherit;
				max-width: 140px;
				overflow: hidden;
				text-overflow: ellipsis;
				white-space: nowrap;
			}
			html[data-darkmode="true"] .cw-field-expr-pill,
			html[data-cw-dark="true"] .cw-field-expr-pill,
			.cw-map[data-cw-dark="true"] .cw-field-expr-pill {
				background: rgba(0, 0, 0, 0.32);
			}

			.cw-field-modes {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 4px;
				padding: 6px 8px;
				border-bottom: 1px solid var(--cw-border);
				background: var(--cw-surface-elev);
			}
			.cw-mode-tabs {
				display: inline-flex;
				gap: 3px;
			}
			.cw-mode-btn {
				padding: 2px 8px;
				font-size: 11px;
				font-weight: 600;
				border-radius: 5px;
				border: 1px solid transparent;
				background: transparent;
				color: var(--cw-muted);
				cursor: pointer;
			}
			.cw-mode-btn:hover {
				background: var(--cw-tile-bg);
				color: inherit;
			}
			.cw-mode-btn.is-active {
				background: var(--cw-tile-bg);
				border-color: var(--cw-border-strong);
				color: inherit;
			}
			.cw-quick-links {
				display: inline-flex;
				gap: 4px;
				flex-wrap: wrap;
			}
			.cw-mini-link {
				font-size: 11px;
				padding: 2px 7px;
				border-radius: 4px;
				border: 1px dashed var(--cw-border-strong);
				background: transparent;
				color: var(--cw-muted);
				cursor: pointer;
				line-height: 1.35;
			}
			.cw-mini-link:hover {
				color: inherit;
				background: var(--cw-tile-bg);
				border-style: solid;
			}

			.cw-field-body {
				padding: 8px;
				flex: 1;
			}
			.cw-grid-minute  { display: grid; grid-template-columns: repeat(10, 1fr); gap: 3px; }
			.cw-grid-hour    { display: grid; grid-template-columns: repeat(6, 1fr);  gap: 4px; }
			.cw-grid-day     { display: grid; grid-template-columns: repeat(7, 1fr);  gap: 4px; }
			.cw-grid-month   { display: grid; grid-template-columns: repeat(3, 1fr);  gap: 5px; }
			.cw-grid-weekday { display: grid; grid-template-columns: repeat(2, 1fr);  gap: 5px; }
			@media (max-width: 520px) {
				.cw-grid-minute { grid-template-columns: repeat(6, 1fr); }
			}

			.cw-tile {
				padding: 4px 2px;
				text-align: center;
				font-size: 12px;
				font-weight: 500;
				border-radius: 5px;
				border: 1px solid var(--cw-tile-border);
				background: var(--cw-surface-elev);
				color: inherit;
				cursor: pointer;
				user-select: none;
				transition: background 0.1s ease, color 0.1s ease, border-color 0.1s ease;
				line-height: 1.35;
			}
			.cw-tile:hover {
				background: var(--cw-tile-hover);
				border-color: var(--cw-border-strong);
			}
			.cw-field-box.is-any-mode .cw-tile {
				opacity: 0.74;
			}
			.cw-field-box.is-any-mode .cw-tile:hover {
				opacity: 1;
			}
			.cw-tile.is-selected-minute  { background: var(--cw-min-accent)   !important; color: #ffffff !important; border-color: var(--cw-min-accent)   !important; font-weight: 700; opacity: 1 !important; }
			.cw-tile.is-selected-hour    { background: var(--cw-hour-accent)  !important; color: #ffffff !important; border-color: var(--cw-hour-accent)  !important; font-weight: 700; opacity: 1 !important; }
			.cw-tile.is-selected-day     { background: var(--cw-day-accent)   !important; color: #ffffff !important; border-color: var(--cw-day-accent)   !important; font-weight: 700; opacity: 1 !important; }
			.cw-tile.is-selected-month   { background: var(--cw-month-accent) !important; color: #ffffff !important; border-color: var(--cw-month-accent) !important; font-weight: 700; opacity: 1 !important; }
			.cw-tile.is-selected-weekday { background: var(--cw-week-accent)  !important; color: #ffffff !important; border-color: var(--cw-week-accent)  !important; font-weight: 700; opacity: 1 !important; }

			.cw-step-panel {
				display: flex;
				flex-direction: column;
				gap: 8px;
				padding: 4px 2px;
			}
			.cw-step-chips {
				display: flex;
				flex-wrap: wrap;
				gap: 5px;
			}
			.cw-step-input-row {
				display: flex;
				align-items: center;
				gap: 6px;
				font-size: 12px;
				color: inherit;
			}
			.cw-step-input-row input[type="number"] {
				width: 72px !important;
				min-width: 72px !important;
				text-align: center !important;
			}

			/* Command, Note & Native Checkbox Layout */
			.cw-form-grid {
				display: grid;
				grid-template-columns: minmax(0, 1fr) auto;
				gap: 14px;
				align-items: end;
				margin-top: 10px;
			}
			@media (max-width: 680px) {
				.cw-form-grid { grid-template-columns: 1fr; }
			}
			.cw-field-label {
				display: block;
				font-size: 12px;
				font-weight: 600;
				color: var(--cw-muted);
				margin-bottom: 5px;
			}
			.cw-input-full {
				width: 100% !important;
				max-width: 100% !important;
				box-sizing: border-box;
				text-align: left !important;
			}
			.cw-input-mono {
				font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace !important;
			}
			.cw-enable-wrap {
				display: inline-flex;
				align-items: center;
				gap: 7px;
				padding: 6px 2px;
				cursor: pointer;
			}
			.cw-enable-text {
				font-size: 13px;
				font-weight: 600;
				cursor: pointer;
				margin: 0;
			}

			/* Schedule Preview Panel */
			.cw-preview-panel {
				margin-top: 16px;
			}
			.cw-preview-grid {
				display: grid;
				grid-template-columns: minmax(0, 1fr) auto;
				gap: 8px;
				align-items: end;
				margin-top: 12px;
			}
			@media (max-width: 640px) {
				.cw-preview-grid { grid-template-columns: 1fr; }
			}
			.cw-next-runs-list {
				display: flex;
				flex-wrap: wrap;
				gap: 6px;
				margin-top: 6px;
			}
			.cw-run-pill {
				font-size: 12px;
				font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
				padding: 2px 9px;
				border-radius: 5px;
				background: var(--cw-surface-elev);
				border: 1px solid var(--cw-border);
				color: inherit;
			}
			.cw-run-pill.is-warn {
				color: var(--cw-warn-fg);
				border-color: var(--cw-warn-border);
			}

			.cw-actions-footer {
				margin-top: 16px;
				padding-top: 12px;
				border-top: 1px solid var(--cw-border);
				display: flex;
				flex-wrap: wrap;
				justify-content: flex-end;
				gap: 8px;
			}

			/* Console & Modal helpers */
			.cw-modal-meta-row {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 8px;
				margin-bottom: 10px;
			}
			.cw-modal-codebox {
				padding: 10px 12px;
				border-radius: 6px;
				background: var(--cw-subsurface);
				border: 1px solid var(--cw-border);
				margin: 10px 0;
			}
			.cw-modal-note {
				font-weight: 700;
				font-size: 12.5px;
				margin-bottom: 5px;
			}
			.cw-modal-field {
				margin-bottom: 11px;
			}
			.cw-modal-hint {
				font-size: 12px;
				color: var(--cw-muted);
				margin: 5px 0 2px 0;
				line-height: 1.45;
			}
			.cw-modal-chips {
				display: flex;
				flex-wrap: wrap;
				gap: 5px;
				margin-top: 6px;
			}
			.cw-key-status-row {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 6px;
				margin-top: 5px;
				font-size: 11.5px;
				color: var(--cw-muted);
			}
			.cw-key-saved {
				color: var(--cw-hour-fg);
				font-weight: 600;
			}
			.cw-key-warn {
				color: var(--cw-warn-fg);
			}
			.cw-modal-actions {
				margin-top: 15px;
				display: flex;
				flex-wrap: wrap;
				justify-content: flex-end;
				gap: 8px;
			}
			.cw-muted-sm {
				font-size: 12px;
				color: var(--cw-muted);
			}
			.cw-console-label {
				font-size: 12px;
				font-weight: 700;
				color: var(--cw-muted);
				margin: 8px 0 4px 0;
			}
			.cw-console-label.is-err {
				color: var(--cw-err-fg);
			}
			.cw-console-pre {
				margin: 0 0 8px 0;
				padding: 10px 12px;
				border-radius: 6px;
				background: var(--cw-code-bg);
				border: 1px solid var(--cw-border);
				color: inherit;
				font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
				font-size: 12px;
				line-height: 1.45;
				max-height: 280px;
				overflow: auto;
				white-space: pre-wrap;
				word-break: break-all;
			}
			.cw-console-pre.is-err {
				background: var(--cw-err-bg);
				border-color: var(--cw-err-border);
				color: var(--cw-err-fg);
			}
			.cw-console-empty {
				padding: 14px;
				text-align: center;
				font-size: 12px;
				color: var(--cw-muted);
				background: var(--cw-subsurface);
				border: 1px dashed var(--cw-border);
				border-radius: 6px;
			}
		`;
		document.head.appendChild(style);
	},

	renderCronBadges: function(m, h, dayVal, mon, dow, special, cmdText) {
		if (special) {
			const nodes = [
				E('span', { 'class': 'cw-badge cw-badge-month' }, [ special ])
			];
			if (cmdText)
				nodes.push(E('span', { 'class': 'cw-badge cw-badge-cmd' }, [ cmdText ]));
			return E('div', { 'class': 'cw-badges-line' }, nodes);
		}

		const defs = [
			{ key: 'minute',  lbl: _('Min:'),   val: m },
			{ key: 'hour',    lbl: _('Hour:'),  val: h },
			{ key: 'day',     lbl: _('Day:'),   val: dayVal },
			{ key: 'month',   lbl: _('Month:'), val: mon },
			{ key: 'weekday', lbl: _('Week:'),  val: dow }
		];

		const els = defs.map(function(d) {
			const isWild = d.val === '*';
			return E('span', {
				'class': 'cw-badge ' + (isWild ? 'cw-badge-muted' : ('cw-badge-' + d.key))
			}, [
				E('span', { 'class': 'cw-badge-lbl' }, [ d.lbl ]),
				E('span', {}, [ d.val ])
			]);
		});

		if (cmdText)
			els.push(E('span', { 'class': 'cw-badge cw-badge-cmd' }, [ cmdText ]));

		return E('div', { 'class': 'cw-badges-line' }, els);
	},

	renderTasksSection: function() {
		const container = this._el('cw_tasks_body');
		const statsBox  = this._el('cw_tasks_stats');
		if (!container)
			return;

		const self = this;
		const total = this.tasks.length;
		const activeCount = this.tasks.filter(function(t) { return t.enabled; }).length;
		const pausedCount = total - activeCount;

		if (statsBox) {
			const statNodes = [
				E('span', { 'class': 'cw-pill-stat' }, [ _('Total: %d').format(total) ])
			];
			if (total > 0) {
				statNodes.push(E('span', { 'class': 'cw-pill-stat is-active' }, [ _('Active: %d').format(activeCount) ]));
				if (pausedCount > 0)
					statNodes.push(E('span', { 'class': 'cw-pill-stat' }, [ _('Paused: %d').format(pausedCount) ]));
			}
			dom.content(statsBox, statNodes);
		}

		const colStatus   = _('Status');
		const colSchedule = _('Schedule & Expression');
		const colCommand  = _('Task Note & Command');
		const colActions  = _('Actions');

		let tbodyRows = [];

		if (total === 0) {
			tbodyRows.push(E('tr', { 'class': 'tr placeholder' }, [
				E('td', { 'class': 'td', 'colspan': '4' }, [
					E('em', {}, [
						_('No scheduled tasks configured yet. Use the visual configurator below to add your first task.')
					])
				])
			]));
		} else {
			tbodyRows = this.tasks.map(function(task, idx) {
				const isEditing = self.editingTaskId === task.id;
				const runKey = self._taskRunKey(task);
				const isRunning = !!(self.runningKeys && self.runningKeys.has(runKey));
				const lastRun = self.lastRunMap ? self.lastRunMap.get(runKey) : null;

				const human = self.describeSchedule(
					task.minute, task.hour, task.day, task.month, task.weekday,
					task.isSpecial ? task.special : null
				);

				let nextNode = null;
				if (!task.enabled) {
					nextNode = E('span', { 'class': 'cw-next-tag' }, [ _('Paused') ]);
				} else if (!task.isSpecial) {
					const runs = self.computeNextRuns(task.minute, task.hour, task.day, task.month, task.weekday, 1);
					if (runs.length > 0)
						nextNode = E('span', { 'class': 'cw-next-tag' }, [ _('Next: %s').format(self.formatDateTime(runs[0])) ]);
					else
						nextNode = E('span', { 'class': 'cw-next-tag is-warn' }, [ _('Never triggers') ]);
				}

				let lastRunNode = '';
				if (lastRun) {
					let lrCls = 'cw-lastrun-ok';
					let lrLabel = _('Last run %s: OK (%ss)').format(lastRun.timeStr, lastRun.duration);
					if (lastRun.mode === 'bg' || lastRun.code === 124) {
						lrCls = 'cw-lastrun-bg';
						lrLabel = _('Last run %s: Running in background').format(lastRun.timeStr);
					} else if (lastRun.code !== 0) {
						lrCls = 'cw-lastrun-err';
						lrLabel = _('Last run %s: Exit %d').format(lastRun.timeStr, lastRun.code);
					}
					lastRunNode = E('div', {}, [
						E('button', {
							'type': 'button',
							'class': 'cw-lastrun-tag ' + lrCls,
							'title': _('Click to view execution result'),
							'click': function() { self.showRunResultModal(lastRun, runKey); }
						}, [ lrLabel ])
					]);
				}

				const rowCls = [
					'tr',
					'cbi-section-table-row',
					(idx % 2 === 0) ? 'cbi-rowstyle-1' : 'cbi-rowstyle-2',
					'cw-task-row'
				];
				if (!task.enabled) rowCls.push('is-paused');
				if (isEditing) rowCls.push('is-editing-row');

				const runBtnAttrs = {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-positive' + (isRunning ? ' spinning' : ''),
					'title': _('Execute this task command immediately'),
					'click': function() { self.handleRunCommand(task.command, task.note, runKey); }
				};
				if (isRunning)
					runBtnAttrs.disabled = 'disabled';

				return E('tr', { 'class': rowCls.join(' ') }, [
					E('td', { 'class': 'td cbi-value-field', 'data-title': colStatus, 'style': 'width:106px' }, [
						E('button', {
							'type': 'button',
							'class': 'cw-status-btn' + (task.enabled ? ' is-on' : ''),
							'title': _('Click to enable or pause this task'),
							'click': function() { self.handleToggleTask(task); }
						}, [
							E('span', { 'class': 'cw-status-dot' }),
							E('span', {}, [ task.enabled ? _('Enabled') : _('Paused') ])
						])
					]),
					E('td', { 'class': 'td cbi-value-field', 'data-title': colSchedule }, [
						E('div', { 'class': 'cw-sched-human' }, [
							E('span', {}, [ human ]),
							nextNode || ''
						]),
						self.renderCronBadges(
							task.minute, task.hour, task.day, task.month, task.weekday,
							task.isSpecial ? task.special : null,
							null
						)
					]),
					E('td', { 'class': 'td cbi-value-field', 'data-title': colCommand }, [
						task.note ? E('div', { 'class': 'cw-task-note' }, [ task.note ]) : '',
						E('code', { 'class': 'cw-cmd-code' }, [ task.command ]),
						lastRunNode
					]),
					E('td', { 'class': 'td cbi-section-table-cell nowrap cbi-section-actions', 'data-title': colActions }, [
						E('div', {}, [
							E('button', runBtnAttrs, [ isRunning ? _('Running...') : _('Run') ]),
							E('button', {
								'type': 'button',
								'class': 'btn cbi-button cbi-button-action',
								'click': function() { self.startEditTask(task); }
							}, [ isEditing ? _('Editing') : _('Edit') ]),
							E('button', {
								'type': 'button',
								'class': 'btn cbi-button cbi-button-remove',
								'click': function() { self.confirmDeleteTask(task); }
							}, [ _('Delete') ])
						])
					])
				]);
			});
		}

		dom.content(container, [
			E('table', { 'class': 'table cbi-section-table' }, [
				E('thead', {}, [
					E('tr', { 'class': 'tr table-titles' }, [
						E('th', { 'class': 'th cbi-section-table-cell', 'style': 'width:106px' }, [ colStatus ]),
						E('th', { 'class': 'th cbi-section-table-cell' }, [ colSchedule ]),
						E('th', { 'class': 'th cbi-section-table-cell' }, [ colCommand ]),
						E('th', { 'class': 'th cbi-section-table-cell nowrap cbi-section-actions' }, [ colActions ])
					])
				]),
				E('tbody', {}, tbodyRows)
			])
		]);
	},

	handleToggleTask: function(task) {
		const newEnabled = !task.enabled;
		const newLine = (newEnabled ? '' : '# ') + task.rawExpr + ' ' + task.command;
		this.rawLines[task.lineIndex] = newLine;
		if (this.editingTaskId === task.id) {
			const enableCb = this._el('cw_enable_checkbox');
			if (enableCb) enableCb.checked = newEnabled;
		}
		return this.saveLinesAndReload(newEnabled ? _('Task enabled') : _('Task paused'));
	},

	confirmDeleteTask: function(task) {
		const self = this;
		const human = this.describeSchedule(
			task.minute, task.hour, task.day, task.month, task.weekday,
			task.isSpecial ? task.special : null
		);

		ui.showModal(_('Delete Scheduled Task'), [
			E('p', {}, [ _('Are you sure you want to delete this scheduled task?') ]),
			E('div', { 'class': 'cw-modal-codebox' }, [
				task.note ? E('div', { 'class': 'cw-modal-note' }, [ task.note ]) : '',
				E('div', { 'style': 'font-size:13px;margin-bottom:6px;' }, [ human ]),
				E('code', { 'class': 'cw-cmd-code' }, [ task.rawExpr + ' ' + task.command ])
			]),
			E('div', { 'class': 'right cw-modal-actions' }, [
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-neutral',
					'click': ui.hideModal
				}, [ _('Cancel') ]),
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-remove',
					'click': function() {
						ui.hideModal();
						self.executeDeleteTask(task);
					}
				}, [ _('Confirm Delete') ])
			])
		]);
	},

	executeDeleteTask: function(task) {
		if (this.editingTaskId === task.id)
			this.exitEditMode(true);
		else if (this.editingTaskId !== null && this.editingTaskId > task.id)
			this.editingTaskId--;

		if (this.lastRunMap)
			this.lastRunMap.delete(this._taskRunKey(task));

		const indices = [task.lineIndex];
		if (task.noteLineIndex >= 0)
			indices.push(task.noteLineIndex);
		indices.sort(function(a, b) { return b - a; });

		for (let i = 0; i < indices.length; i++)
			this.rawLines.splice(indices[i], 1);

		return this.saveLinesAndReload(_('Scheduled task deleted'));
	},

	openRawModal: function() {
		const self = this;
		const ta = E('textarea', {
			'class': 'cbi-input-textarea cw-input-full cw-input-mono',
			'style': 'min-height:240px;resize:vertical;font-size:12px;line-height:1.5;',
			'spellcheck': 'false'
		}, [ this.serializeRawLines() ]);

		ui.showModal(_('Edit Raw Crontab File (/etc/crontabs/root)'), [
			E('p', { 'class': 'cw-muted-sm', 'style': 'margin-top:0;' }, [
				_('Directly view or edit /etc/crontabs/root. Environment variables and comments are preserved.')
			]),
			ta,
			E('div', { 'class': 'right cw-modal-actions' }, [
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-neutral',
					'click': ui.hideModal
				}, [ _('Cancel') ]),
				E('button', {
					'type': 'button',
					'class': 'btn cbi-button cbi-button-positive',
					'click': function() {
						const val = (ta.value || '').replace(/\r\n/g, '\n');
						ui.hideModal();
						self.exitEditMode(true);
						self.parseCrontabContent(val);
						self.saveLinesAndReload(_('Crontab file saved'));
					}
				}, [ _('Save File') ])
			])
		]);
	},

	startEditTask: function(task) {
		this.editingTaskId = task.id;
		this.applyExprToState(task.rawExpr);

		const cmdEl = this._el('cw_cmd_input');
		const noteEl = this._el('cw_note_input');
		const enableEl = this._el('cw_enable_checkbox');

		if (cmdEl) cmdEl.value = task.command || '';
		if (noteEl) noteEl.value = task.note || '';
		if (enableEl) enableEl.checked = !!task.enabled;

		this.syncEditorHeader();
		this.renderAllFieldCards();
		this.updatePreview();
		this.syncAiStatusUI();
		this.renderTasksSection();

		const card = this._el('cw_editor_card');
		if (card && card.scrollIntoView)
			card.scrollIntoView({ behavior: 'smooth', block: 'start' });
	},

	exitEditMode: function(resetForm) {
		this.editingTaskId = null;
		if (resetForm) {
			this.initDefaultState(false);
			const cmdEl = this._el('cw_cmd_input');
			const noteEl = this._el('cw_note_input');
			const enableEl = this._el('cw_enable_checkbox');
			if (cmdEl) cmdEl.value = '';
			if (noteEl) noteEl.value = '';
			if (enableEl) enableEl.checked = true;
			const nlEl = this._el('cw_nl_input');
			if (nlEl) nlEl.value = '';
			this.setNlFeedback(null, '');
			this.renderAllFieldCards();
		}
		this.syncEditorHeader();
		this.updatePreview();
		this.renderTasksSection();
	},

	syncEditorHeader: function() {
		const card = this._el('cw_editor_card');
		const titleBox = this._el('cw_editor_title');
		const editBanner = this._el('cw_edit_banner');
		const footerBox = this._el('cw_editor_footer');

		const self = this;
		const isEdit = this.editingTaskId !== null;

		if (card) {
			if (isEdit) card.classList.add('is-editing');
			else card.classList.remove('is-editing');
		}

		if (titleBox) {
			dom.content(titleBox, isEdit ? [
				E('span', {}, [ _('Edit Scheduled Task') ]),
				E('span', { 'class': 'cw-pill-stat is-edit cw-h3-badge' }, [ '#' + (this.editingTaskId + 1) ])
			] : [
				E('span', {}, [ _('Create Scheduled Task') ])
			]);
		}

		if (editBanner) {
			if (isEdit) {
				editBanner.style.display = '';
				dom.content(editBanner, [
					E('div', { 'class': 'alert-message notice cw-alert-native', 'style': 'margin-top:0;margin-bottom:14px;' }, [
						E('span', {}, [
							_('Currently editing task #%d. Modify the settings below and click Save Changes.').format(this.editingTaskId + 1)
						]),
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button cbi-button-neutral',
							'click': function() { self.exitEditMode(true); }
						}, [ _('Cancel Edit') ])
					])
				]);
			} else {
				editBanner.style.display = 'none';
				dom.content(editBanner, []);
			}
		}

		if (footerBox) {
			if (isEdit) {
				dom.content(footerBox, [
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-positive',
						'click': function() { self.handleSubmitTask(false); }
					}, [ _('Save Changes') ]),
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-action',
						'click': function() { self.handleSubmitTask(true); }
					}, [ _('Save as New Task') ]),
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-neutral',
						'click': function() { self.exitEditMode(true); }
					}, [ _('Cancel Edit') ])
				]);
			} else {
				dom.content(footerBox, [
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-positive',
						'click': function() { self.handleSubmitTask(true); }
					}, [ _('Add Scheduled Task') ]),
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-neutral',
						'click': function() { self.handleResetForm(); }
					}, [ _('Reset') ])
				]);
			}
		}
	},

	handleResetForm: function() {
		this.initDefaultState(false);
		const cmdEl = this._el('cw_cmd_input');
		const noteEl = this._el('cw_note_input');
		const enableEl = this._el('cw_enable_checkbox');
		if (cmdEl) cmdEl.value = '';
		if (noteEl) noteEl.value = '';
		if (enableEl) enableEl.checked = true;
		const nlEl = this._el('cw_nl_input');
		if (nlEl) nlEl.value = '';
		this.setNlFeedback(null, '');
		this.renderAllFieldCards();
		this.updatePreview();
	},

	renderFieldCard: function(key) {
		const box = this._el('cw_field_' + key);
		if (!box)
			return;

		const self = this;
		const st = this.fieldState[key];
		const meta = this._fieldMeta(key);
		const expr = this.fieldStateToExpr(key);

		const titles = {
			minute:  _('Minute (0-59)'),
			hour:    _('Hour (0-23)'),
			day:     _('Day of Month (1-31)'),
			month:   _('Month (1-12)'),
			weekday: _('Day of Week')
		};

		const stepUnits = {
			minute:  _('minutes'),
			hour:    _('hours'),
			day:     _('days'),
			month:   _('months'),
			weekday: _('days')
		};

		if (st.mode === 'any') box.classList.add('is-any-mode');
		else box.classList.remove('is-any-mode');

		const modeTabs = [
			E('button', {
				'type': 'button',
				'class': 'cw-mode-btn' + (st.mode === 'any' ? ' is-active' : ''),
				'click': function() {
					self.specialMode = null;
					st.mode = 'any';
					st.selected.clear();
					self.renderFieldCard(key);
					self.updatePreview();
				}
			}, [ _('Every (*)') ]),
			E('button', {
				'type': 'button',
				'class': 'cw-mode-btn' + (st.mode === 'select' ? ' is-active' : ''),
				'click': function() {
					self.specialMode = null;
					st.mode = 'select';
					if (st.selected.size === 0)
						st.selected.add(key === 'hour' ? 4 : meta.min);
					self.renderFieldCard(key);
					self.updatePreview();
				}
			}, [ _('Specific') ])
		];

		if (!meta.isWeekday) {
			modeTabs.push(E('button', {
				'type': 'button',
				'class': 'cw-mode-btn' + (st.mode === 'step' ? ' is-active' : ''),
				'click': function() {
					self.specialMode = null;
					st.mode = 'step';
					self.renderFieldCard(key);
					self.updatePreview();
				}
			}, [ _('Interval (*/N)') ]));
		}

		const quickHelpers = [];
		if (key === 'minute') {
			quickHelpers.push(E('button', {
				'type': 'button', 'class': 'cw-mini-link',
				'click': function() {
					self.specialMode = null;
					st.mode = 'select'; st.selected = new Set([0]);
					self.renderFieldCard(key); self.updatePreview();
				}
			}, [ ':00' ]));
			quickHelpers.push(E('button', {
				'type': 'button', 'class': 'cw-mini-link',
				'click': function() {
					self.specialMode = null;
					st.mode = 'select'; st.selected = new Set([0, 30]);
					self.renderFieldCard(key); self.updatePreview();
				}
			}, [ ':00/:30' ]));
		} else if (key === 'weekday') {
			quickHelpers.push(E('button', {
				'type': 'button', 'class': 'cw-mini-link',
				'click': function() {
					self.specialMode = null;
					st.mode = 'select'; st.selected = new Set([1, 2, 3, 4, 5]);
					self.renderFieldCard(key); self.updatePreview();
				}
			}, [ _('Mon-Fri') ]));
			quickHelpers.push(E('button', {
				'type': 'button', 'class': 'cw-mini-link',
				'click': function() {
					self.specialMode = null;
					st.mode = 'select'; st.selected = new Set([0, 6]);
					self.renderFieldCard(key); self.updatePreview();
				}
			}, [ _('Sat-Sun') ]));
		}

		let bodyContent = null;
		if (st.mode === 'step') {
			const stepChips = meta.steps.map(function(n) {
				return E('button', {
					'type': 'button',
					'class': 'cw-chip' + (st.step === n ? ' is-active' : ''),
					'click': function() {
						st.step = n;
						self.renderFieldCard(key);
						self.updatePreview();
					}
				}, [ _('Every %d').format(n) ]);
			});

			bodyContent = E('div', { 'class': 'cw-step-panel' }, [
				E('div', { 'class': 'cw-step-chips' }, stepChips),
				E('div', { 'class': 'cw-step-input-row' }, [
					E('span', {}, [ _('Run every') ]),
					E('input', {
						'type': 'number',
						'class': 'cbi-input-text',
						'min': '1',
						'max': String(meta.max),
						'value': String(st.step),
						'input': function(ev) {
							const v = parseInt(ev.target.value, 10);
							if (!isNaN(v) && v >= 1 && v <= meta.max) {
								st.step = v;
								self.updatePreview();
								const pill = box.querySelector('.cw-field-expr-pill');
								if (pill) pill.textContent = self.fieldStateToExpr(key);
							}
						}
					}),
					E('span', {}, [ stepUnits[key] ])
				])
			]);
		} else if (st.mode === 'custom') {
			bodyContent = E('div', { 'class': 'cw-step-panel' }, [
				E('div', { 'class': 'cw-muted-sm' }, [ _('Advanced field expression:') ]),
				E('input', {
					'type': 'text',
					'class': 'cbi-input-text cw-input-full cw-input-mono',
					'value': st.custom,
					'input': function(ev) {
						st.custom = ev.target.value;
						self.updatePreview();
						const pill = box.querySelector('.cw-field-expr-pill');
						if (pill) pill.textContent = self.fieldStateToExpr(key);
					}
				})
			]);
		} else {
			const items = [];
			if (key === 'minute') {
				for (let i = 0; i <= 59; i++)
					items.push({ val: i, label: this._pad2(i) });
			} else if (key === 'hour') {
				for (let i = 0; i <= 23; i++)
					items.push({ val: i, label: this._pad2(i) });
			} else if (key === 'day') {
				for (let i = 1; i <= 31; i++)
					items.push({ val: i, label: String(i) });
			} else if (key === 'month') {
				const mn = this._monthNames();
				for (let i = 1; i <= 12; i++)
					items.push({ val: i, label: mn[i] });
			} else if (key === 'weekday') {
				const wd = this._weekdayNames();
				const order = [1, 2, 3, 4, 5, 6, 0];
				for (let idx = 0; idx < order.length; idx++) {
					const v = order[idx];
					items.push({ val: v, label: wd[v] });
				}
			}

			const tiles = items.map(function(item) {
				const isSel = st.mode === 'select' && st.selected.has(item.val);
				return E('button', {
					'type': 'button',
					'class': 'cw-tile' + (isSel ? (' is-selected-' + key) : ''),
					'click': function() {
						self.specialMode = null;
						if (st.mode !== 'select') {
							st.mode = 'select';
							st.selected = new Set([item.val]);
						} else {
							if (st.selected.has(item.val))
								st.selected.delete(item.val);
							else
								st.selected.add(item.val);
							if (st.selected.size === 0)
								st.mode = 'any';
						}
						self.renderFieldCard(key);
						self.updatePreview();
					}
				}, [ item.label ]);
			});

			bodyContent = E('div', { 'class': 'cw-grid-' + key }, tiles);
		}

		dom.content(box, [
			E('div', { 'class': 'cw-field-head cw-field-head-' + key }, [
				E('span', {}, [ titles[key] ]),
				E('span', { 'class': 'cw-field-expr-pill' }, [ expr ])
			]),
			E('div', { 'class': 'cw-field-modes' }, [
				E('div', { 'class': 'cw-mode-tabs' }, modeTabs),
				quickHelpers.length > 0 ? E('div', { 'class': 'cw-quick-links' }, quickHelpers) : ''
			]),
			E('div', { 'class': 'cw-field-body' }, [ bodyContent ])
		]);
	},

	renderAllFieldCards: function() {
		const fieldsGrid = this._el('cw_fields_wrapper');
		const specialBanner = this._el('cw_special_banner');
		const self = this;

		if (this.specialMode) {
			if (fieldsGrid) fieldsGrid.style.display = 'none';
			if (specialBanner) {
				specialBanner.style.display = '';
				dom.content(specialBanner, [
					E('div', { 'class': 'alert-message notice cw-alert-native', 'style': 'margin-top:0;margin-bottom:14px;' }, [
						E('span', {}, [ _('Special trigger "%s" is selected (runs once at system boot).').format(this.specialMode) ]),
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button cbi-button-action',
							'click': function() {
								self.initDefaultState(false);
								self.renderAllFieldCards();
								self.updatePreview();
							}
						}, [ _('Switch to Time Schedule') ])
					])
				]);
			}
			return;
		}

		if (specialBanner) specialBanner.style.display = 'none';
		if (fieldsGrid) fieldsGrid.style.display = '';

		['minute', 'hour', 'day', 'month', 'weekday'].forEach(function(k) {
			self.renderFieldCard(k);
		});
	},

	syncPresetHighlight: function(currentExpr) {
		const bar = this._el('cw_preset_bar');
		if (!bar)
			return;
		Array.from(bar.querySelectorAll('.cw-chip[data-expr]')).forEach(function(btn) {
			if (btn.getAttribute('data-expr') === currentExpr)
				btn.classList.add('is-active');
			else
				btn.classList.remove('is-active');
		});
	},

	updatePreview: function(skipExprInputSync) {
		const self = this;
		const m   = this.fieldStateToExpr('minute');
		const h   = this.fieldStateToExpr('hour');
		const dayVal = this.fieldStateToExpr('day');
		const mon = this.fieldStateToExpr('month');
		const dow = this.fieldStateToExpr('weekday');

		const schedExpr = this.getCurrentScheduleExpr();
		this.syncPresetHighlight(schedExpr);

		const cmdInput = this._el('cw_cmd_input');
		const command  = cmdInput ? (cmdInput.value || '').trim() : '';

		const exprInput = this._el('cw_expr_input');
		if (exprInput && !skipExprInputSync)
			exprInput.value = schedExpr;

		const badgeBox = this._el('cw_preview_badges');
		if (badgeBox) {
			dom.content(badgeBox, [
				this.renderCronBadges(
					m, h, dayVal, mon, dow,
					this.specialMode,
					command || _('Please enter command...')
				)
			]);
		}

		const humanBox = this._el('cw_preview_human');
		if (humanBox) {
			humanBox.textContent = this.describeSchedule(m, h, dayVal, mon, dow, this.specialMode);
		}

		const nextBox = this._el('cw_preview_next');
		const alertsBox = this._el('cw_preview_alerts');
		const alerts = [];

		if (nextBox) {
			if (this.specialMode) {
				dom.content(nextBox, [
					E('span', { 'class': 'cw-run-pill' }, [ _('Triggered on system boot') ])
				]);
			} else {
				const runs = this.computeNextRuns(m, h, dayVal, mon, dow, 3);
				if (runs.length > 0) {
					dom.content(nextBox, runs.map(function(d) {
						return E('span', { 'class': 'cw-run-pill' }, [ self.formatDateTime(d) ]);
					}));
				} else {
					dom.content(nextBox, [
						E('span', { 'class': 'cw-run-pill is-warn' }, [
							_('No matching calendar date found')
						])
					]);
					alerts.push(E('div', { 'class': 'alert-message warning cw-alert-native' }, [
						E('span', {}, [ _('Warning: The selected day and month combination never occurs (e.g. Feb 31). This task will never run.') ])
					]));
				}
			}
		}

		if (!this.specialMode) {
			if (m === '*' && h !== '*') {
				alerts.push(E('div', { 'class': 'alert-message warning cw-alert-native' }, [
					E('span', {}, [ _('Notice: Minute is set to Every (*), so the command will execute 60 times (once every minute) during the selected hour(s).') ]),
					E('button', {
						'type': 'button',
						'class': 'btn cbi-button cbi-button-action',
						'click': function() {
							self.fieldState.minute.mode = 'select';
							self.fieldState.minute.selected = new Set([0]);
							self.renderFieldCard('minute');
							self.updatePreview();
						}
					}, [ _('Set Minute to 00') ])
				]));
			}

			if (dayVal !== '*' && dow !== '*') {
				alerts.push(E('div', { 'class': 'alert-message notice cw-alert-native' }, [
					E('span', {}, [ _('Tip: When both Day of Month and Day of Week are restricted, standard Cron triggers when EITHER condition matches (OR logic).') ])
				]));
			}

			if (/\breboot\b/.test(command)) {
				if (m === '*' || /^\*\/\d+$/.test(m)) {
					alerts.push(E('div', { 'class': 'alert-message warning cw-alert-native' }, [
						E('span', {}, [ _('Warning: Running a reboot command every minute or every few minutes may put the router into a reboot loop!') ])
					]));
				} else if (command === 'reboot') {
					alerts.push(E('div', { 'class': 'alert-message notice cw-alert-native' }, [
						E('span', {}, [ _('Tip: On routers without a hardware RTC clock, bare "reboot" in cron can cause a boot loop. Adding sleep and updating /etc/banner prevents this.') ]),
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button cbi-button-action',
							'click': function() {
								if (cmdInput) {
									cmdInput.value = 'sleep 70 && touch /etc/banner && reboot';
									self.updatePreview();
								}
							}
						}, [ _('Use Safe Reboot Command') ])
					]));
				}
			}
		}

		if (alertsBox)
			dom.content(alertsBox, alerts);
	},

	handleExprManualInput: function(rawVal) {
		const trimmed = (rawVal || '').trim();
		if (!trimmed)
			return;

		const fullTask = this._parseCronBody(trimmed);
		if (fullTask) {
			this.applyExprToState(fullTask.rawExpr);
			const cmdEl = this._el('cw_cmd_input');
			if (cmdEl)
				cmdEl.value = fullTask.command;
			this.renderAllFieldCards();
			this.updatePreview(false);
			return;
		}

		if (this.applyExprToState(trimmed)) {
			this.renderAllFieldCards();
			this.updatePreview(true);
		}
	},

	handleCopyExpression: function() {
		const cmdEl = this._el('cw_cmd_input');
		const cmd = cmdEl ? (cmdEl.value || '').trim() : '';
		const full = this.getCurrentScheduleExpr() + (cmd ? (' ' + cmd) : '');

		if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(full).then(function() {
				notifyToast(_('Copied to clipboard: %s').format(full), 'info', 3000);
			}).catch(function() {
				notifyToast(full, 'info', 4000);
			});
		} else {
			const tmp = document.createElement('textarea');
			tmp.value = full;
			document.body.appendChild(tmp);
			tmp.select();
			try { document.execCommand('copy'); } catch (e) {}
			document.body.removeChild(tmp);
			notifyToast(_('Copied to clipboard: %s').format(full), 'info', 3000);
		}
	},

	handleSubmitTask: function(asNew) {
		const exprInput = this._el('cw_expr_input');
		const cmdInput  = this._el('cw_cmd_input');
		const noteInput = this._el('cw_note_input');
		const enableCb  = this._el('cw_enable_checkbox');

		const rawExpr = exprInput ? (exprInput.value || '').trim() : this.getCurrentScheduleExpr();
		const command = cmdInput ? (cmdInput.value || '').trim() : '';
		const note    = noteInput ? (noteInput.value || '').trim().replace(/[\r\n]+/g, ' ') : '';
		const enabled = enableCb ? !!enableCb.checked : true;

		if (!this.applyExprToState(rawExpr)) {
			ui.addNotification(null, E('p', _('Invalid cron schedule expression. Please check the 5 time fields.')), 'warning');
			return;
		}

		if (!command) {
			ui.addNotification(null, E('p', _('Please enter the command to execute.')), 'info');
			if (cmdInput) cmdInput.focus();
			return;
		}

		const normalizedExpr = this.getCurrentScheduleExpr();
		const taskLine = (enabled ? '' : '# ') + normalizedExpr + ' ' + command;

		if (!asNew && this.editingTaskId !== null) {
			const target = this.tasks[this.editingTaskId];
			if (!target) {
				this.exitEditMode(false);
				return this.handleSubmitTask(true);
			}

			if (note) {
				const noteLine = '# @note: ' + note;
				if (target.noteLineIndex >= 0) {
					this.rawLines[target.noteLineIndex] = noteLine;
					this.rawLines[target.lineIndex] = taskLine;
				} else {
					this.rawLines.splice(target.lineIndex, 1, noteLine, taskLine);
				}
			} else {
				this.rawLines[target.lineIndex] = taskLine;
				if (target.noteLineIndex >= 0)
					this.rawLines.splice(target.noteLineIndex, 1);
			}

			this.editingTaskId = null;
			this.handleResetForm();
			this.syncEditorHeader();
			return this.saveLinesAndReload(_('Scheduled task updated'));
		}

		const duplicate = this.tasks.some(function(t) {
			return t.rawExpr === normalizedExpr && t.command === command;
		});
		if (duplicate) {
			ui.addNotification(null, E('p', _('This scheduled task already exists: %s').format(normalizedExpr + ' ' + command)), 'info');
			return;
		}

		if (note)
			this.rawLines.push('# @note: ' + note);
		this.rawLines.push(taskLine);

		if (this.editingTaskId !== null)
			this.editingTaskId = null;
		this.handleResetForm();
		this.syncEditorHeader();
		return this.saveLinesAndReload(_('Added entry to cron') + ': ' + normalizedExpr + ' ' + command);
	},

	load: function() {
		return Promise.all([
			fs.read(CRONTAB_PATH).catch(function() { return ''; }),
			fs.exec(AI_PATH, ['get-config']).then(function(r) {
				try { return JSON.parse((r && r.stdout) || ''); } catch (e) { return null; }
			}).catch(function() { return null; })
		]);
	},

	render: function(loadData) {
		const initialContent = Array.isArray(loadData) ? loadData[0] : (loadData || '');
		this.aiConfig = (Array.isArray(loadData) && loadData[1] && loadData[1].ok) ? loadData[1] : {
			provider: 'ovh_free',
			endpoint: 'https://oai.endpoints.kepler.ai.cloud.ovh.net/v1/chat/completions',
			model: 'deepseek@latest',
			has_key: false,
			masked_key: ''
		};
		this.cleanLegacyMenuState();
		this.addStyles();
		this.initDefaultState(false);
		this.parseCrontabContent(initialContent || '');

		const self = this;

		const presetButtons = this._quickPresets().map(function(p) {
			return E('button', {
				'type': 'button',
				'class': 'cw-chip',
				'data-expr': p.expr,
				'click': function() {
					self.applyExprToState(p.expr);
					self.renderAllFieldCards();
					self.updatePreview();
				}
			}, [ p.label ]);
		});

		const templateNotes = new Set(this._commandTemplates().map(function(t) { return t.note; }));
		const cmdChips = this._commandTemplates().map(function(t) {
			return E('button', {
				'type': 'button',
				'class': 'cw-chip',
				'title': t.cmd,
				'click': function() {
					const cmdEl = self._el('cw_cmd_input');
					const noteEl = self._el('cw_note_input');
					if (cmdEl) cmdEl.value = t.cmd;
					if (noteEl && (!noteEl.value.trim() || templateNotes.has(noteEl.value.trim())))
						noteEl.value = t.note;
					self.updatePreview();
				}
			}, [ t.label ]);
		});

		const root = E('div', { 'id': 'cbi-crontab-wizard', 'class': 'cbi-map cw-map' }, [
			E('h2', { 'name': 'content' }, [ _('Scheduled Tasks') ]),
			E('div', { 'class': 'cbi-map-descr' }, [
				_('This is the system crontab in which scheduled tasks can be defined. Visually manage, edit, and run tasks below, or edit the raw crontab file directly.')
			]),

			/* Outer Section 1: Native LuCI cbi-section cbi-tblsection */
			E('div', { 'id': 'cbi-crontab-tasks', 'class': 'cbi-section cbi-tblsection' }, [
				E('h3', {}, [ _('Configured Scheduled Tasks') ]),
				E('div', { 'class': 'cbi-section-descr cw-sec-headbar' }, [
					E('div', { 'id': 'cw_tasks_stats', 'class': 'cw-stats-bar' }),
					E('div', { 'class': 'cw-toolbar' }, [
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button cbi-button-add',
							'click': function() {
								self.exitEditMode(true);
								const editor = self._el('cw_editor_card');
								if (editor && editor.scrollIntoView)
									editor.scrollIntoView({ behavior: 'smooth', block: 'start' });
							}
						}, [ _('+ New Task') ]),
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button cbi-button-neutral',
							'click': function() { self.openRawModal(); }
						}, [ _('Edit Raw Crontab') ]),
						E('button', {
							'type': 'button',
							'class': 'btn cbi-button cbi-button-neutral',
							'click': function() {
								fs.read(CRONTAB_PATH).catch(function() { return ''; }).then(function(txt) {
									self.parseCrontabContent(txt);
									self.renderTasksSection();
									notifyToast(_('Task list refreshed'), 'info', 2500);
								});
							}
						}, [ _('Refresh') ])
					])
				]),
				E('div', { 'id': 'cw_tasks_body', 'class': 'cbi-section-node' })
			]),

			/* Outer Section 2: Native LuCI cbi-section + Aesthetic Visual Configurator */
			E('div', { 'id': 'cw_editor_card', 'class': 'cbi-section cw-editor-section' }, [
				E('h3', { 'id': 'cw_editor_title' }, [
					E('span', {}, [ _('Create Scheduled Task') ])
				]),
				E('div', { 'class': 'cbi-section-node' }, [
					E('div', { 'class': 'cw-section-body' }, [
						E('div', { 'id': 'cw_edit_banner', 'style': 'display:none;' }),

						/* Smart Natural Language & Online AI Generator */
						E('div', { 'class': 'cw-subpanel cw-nl-box' }, [
							E('div', { 'class': 'cw-nl-head' }, [
								E('div', { 'class': 'cw-nl-title' }, [
									E('span', {}, [ _('Smart Natural Language Generator') ]),
									E('span', { 'id': 'cw_ai_status_badge', 'class': 'cw-pill-stat' })
								]),
								E('button', {
									'type': 'button',
									'class': 'btn cbi-button cbi-button-neutral',
									'click': function() {
										const inp = self._el('cw_nl_input');
										self.openAiSettingsModal(inp ? inp.value.trim() : '');
									}
								}, [ _('AI API Settings') ])
							]),
							E('div', { 'class': 'cw-nl-row' }, [
								E('input', {
									'id': 'cw_nl_input',
									'type': 'text',
									'class': 'cbi-input-text cw-input-full',
									'placeholder': _('Describe in Chinese, e.g. "每周一三五凌晨4点半重连WAN" or "每天凌晨3点检测ping不通223.5.5.5就重连wan"'),
									'keydown': function(ev) {
										if (ev.key === 'Enter') {
											ev.preventDefault();
											self.handleNlAiGenerate();
										}
									}
								}),
								E('button', {
									'id': 'cw_nl_ai_btn',
									'type': 'button',
									'class': 'btn cbi-button cbi-button-action important',
									'title': _('Out-of-the-box online AI generation for schedule and complex OpenWrt commands'),
									'click': function() { self.handleNlAiGenerate(); }
								}, [ _('AI Generate') ])
							]),
							E('div', { 'class': 'cw-nl-examples' }, [
								E('span', {}, [ _('Try examples:') ]),
								E('button', {
									'type': 'button', 'class': 'cw-mini-link',
									'click': function() {
										const inp = self._el('cw_nl_input');
										if (inp) inp.value = _('Every Mon, Wed, Fri at 4:30 AM reconnect WAN');
										self.handleNlAiGenerate();
									}
								}, [ _('Every Mon, Wed, Fri at 4:30 AM reconnect WAN') ]),
								E('button', {
									'type': 'button', 'class': 'cw-mini-link',
									'click': function() {
										const inp = self._el('cw_nl_input');
										if (inp) inp.value = _('Every 10 minutes check if ping 223.5.5.5 fails then reconnect WAN');
										self.handleNlAiGenerate();
									}
								}, [ _('Every 10 minutes check if ping 223.5.5.5 fails then reconnect WAN') ]),
								E('button', {
									'type': 'button', 'class': 'cw-mini-link',
									'click': function() {
										const inp = self._el('cw_nl_input');
										if (inp) inp.value = _('Monthly on 1st and 15th at 3:00 AM drop RAM cache');
										self.handleNlAiGenerate();
									}
								}, [ _('Monthly on 1st and 15th at 3:00 AM drop RAM cache') ])
							]),
							E('div', { 'id': 'cw_nl_feedback', 'style': 'display:none;' })
						]),

						/* Step 1: Minimalist Presets + Default-Collapsed Advanced Time Tuning Drawer */
						E('div', { 'class': 'cw-step-label' }, [
							E('span', {}, [ _('1. Choose Execution Schedule') ]),
							E('button', {
								'id': 'cw_adv_toggle_btn',
								'type': 'button',
								'class': 'btn cbi-button cbi-button-neutral',
								'click': function() { self.toggleAdvancedDrawer(); }
							}, [ _('Advanced Time Tuning ▾') ])
						]),
						E('div', { 'id': 'cw_preset_bar', 'class': 'cw-chip-bar' }, [
							E('span', { 'class': 'cw-chip-bar-title' }, [ _('Quick Presets:') ])
						].concat(presetButtons)),

						E('div', { 'id': 'cw_special_banner', 'style': 'display:none;' }),

						E('div', { 'id': 'cw_advanced_drawer', 'style': 'display:none;' }, [
							E('div', { 'class': 'cw-muted-sm', 'style': 'margin-bottom:8px;' }, [
								_('Click tiles directly to select single or multiple values without holding Ctrl')
							]),
							E('div', { 'id': 'cw_fields_wrapper' }, [
								E('div', { 'class': 'cw-fields-row-top' }, [
									E('div', { 'id': 'cw_field_minute', 'class': 'cw-field-box' }),
									E('div', { 'id': 'cw_field_hour',   'class': 'cw-field-box' })
								]),
								E('div', { 'class': 'cw-fields-row-bottom' }, [
									E('div', { 'id': 'cw_field_day',     'class': 'cw-field-box' }),
									E('div', { 'id': 'cw_field_month',   'class': 'cw-field-box' }),
									E('div', { 'id': 'cw_field_weekday', 'class': 'cw-field-box' })
								])
							])
						]),

						/* Step 2: Command & Note */
						E('div', { 'class': 'cw-step-label' }, [
							E('span', {}, [ _('2. Set Command & Note') ])
						]),
						E('div', { 'class': 'cw-chip-bar' }, [
							E('span', { 'class': 'cw-chip-bar-title' }, [ _('Common Commands:') ])
						].concat(cmdChips)),

						E('div', {}, [
							E('label', { 'class': 'cw-field-label', 'for': 'cw_cmd_input' }, [ _('Command to execute:') ]),
							E('div', { 'class': 'cw-cmd-input-row' }, [
								E('input', {
									'id': 'cw_cmd_input',
									'type': 'text',
									'class': 'cbi-input-text cw-input-full cw-input-mono',
									'placeholder': _('Enter shell command or script path, e.g. /usr/bin/backup.sh or ifup wan'),
									'input': function() { self.updatePreview(); }
								}),
								E('button', {
									'id': 'cw_test_run_btn',
									'type': 'button',
									'class': 'btn cbi-button cbi-button-positive',
									'title': _('Execute the command above right now to test it'),
									'click': function() {
										const cmdEl = self._el('cw_cmd_input');
										const noteEl = self._el('cw_note_input');
										self.handleRunCommand(
											cmdEl ? cmdEl.value : '',
											noteEl ? noteEl.value.trim() : '',
											'__editor_test__'
										);
									}
								}, [ _('Test Run') ])
							])
						]),

						E('div', { 'class': 'cw-form-grid' }, [
							E('div', {}, [
								E('label', { 'class': 'cw-field-label', 'for': 'cw_note_input' }, [ _('Task note (optional):') ]),
								E('input', {
									'id': 'cw_note_input',
									'type': 'text',
									'class': 'cbi-input-text cw-input-full',
									'placeholder': _('Optional remark to identify what this task does')
								})
							]),
							E('div', { 'class': 'cw-enable-wrap' }, [
								E('span', { 'class': 'cbi-checkbox' }, [
									E('input', { 'id': 'cw_enable_checkbox', 'type': 'checkbox', 'checked': true }),
									E('label', { 'for': 'cw_enable_checkbox' })
								]),
								E('label', { 'for': 'cw_enable_checkbox', 'class': 'cw-enable-text' }, [ _('Enable this task') ])
							])
						]),

						/* Step 3: Live Schedule Preview & Expression */
						E('div', { 'class': 'cw-subpanel cw-preview-panel' }, [
							E('div', { 'class': 'cw-step-label', 'style': 'margin-top:0;' }, [
								E('span', {}, [ _('3. Schedule Preview & Expression') ])
							]),
							E('div', { 'id': 'cw_preview_badges', 'style': 'margin-bottom:8px;' }),
							E('div', { 'style': 'font-size:13px;margin-bottom:8px;' }, [
								E('span', { 'style': 'color:var(--cw-muted);font-weight:600;margin-right:6px;' }, [ _('Rule Summary:') ]),
								E('span', { 'id': 'cw_preview_human', 'style': 'font-weight:700;' })
							]),
							E('div', {}, [
								E('span', { 'style': 'font-size:12px;color:var(--cw-muted);font-weight:600;' }, [ _('Upcoming Executions:') ]),
								E('div', { 'id': 'cw_preview_next', 'class': 'cw-next-runs-list' })
							]),
							E('div', { 'id': 'cw_preview_alerts' }),

							E('div', { 'class': 'cw-preview-grid' }, [
								E('div', {}, [
									E('label', { 'class': 'cw-field-label', 'for': 'cw_expr_input' }, [
										_('Cron Schedule Expression (5 fields, editable or paste a full cron line):')
									]),
									E('input', {
										'id': 'cw_expr_input',
										'type': 'text',
										'class': 'cbi-input-text cw-input-full cw-input-mono',
										'value': '0 4 * * *',
										'input': function(ev) { self.handleExprManualInput(ev.target.value); }
									})
								]),
								E('div', {}, [
									E('button', {
										'type': 'button',
										'class': 'btn cbi-button cbi-button-neutral',
										'click': function() { self.handleCopyExpression(); }
									}, [ _('Copy Cron Line') ])
								])
							])
						]),

						E('div', { 'id': 'cw_editor_footer', 'class': 'right cw-actions-footer' })
					])
				])
			])
		]);

		this.rootEl = root;
		this.renderTasksSection();
		this.syncEditorHeader();
		this.renderAllFieldCards();
		this.updatePreview();
		this.syncAiStatusUI();

		if (typeof window !== 'undefined' && typeof window.requestAnimationFrame === 'function') {
			window.requestAnimationFrame(function() {
				self.cleanLegacyMenuState();
				self.syncThemeAdaptation();
			});
		}

		return root;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});

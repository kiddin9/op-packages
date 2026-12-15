'use strict';
'require dom';
'require fs';
'require ui';
'require view';

/*
  Copyright 2025-2026 Rafał Wabik - IceG - From eko.one.pl forum
  Enhanced Interactive Visual Task Manager, One-Click Runner & Configurator
  Self-contained Vantage visual style with full cross-theme CSS isolation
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
			if (typeof document !== 'undefined' && document.querySelectorAll) {
				const tabContainers = ['#vt-tabs', '#tabmenu', '.tabmenu', 'ul.tabs'];
				tabContainers.forEach(function(sel) {
					document.querySelectorAll(sel).forEach(function(nav) {
						if (nav.querySelector('a[href*="/admin/system/crontab/wizard"]'))
							nav.style.display = 'none';
					});
				});
			}
		} catch (e) {}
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
				'class': 'cw-btn',
				'click': ui.hideModal
			}, [ _('Cancel') ])
		];

		if (sleepRebootMatch) {
			const fastCmd = sleepRebootMatch[1].trim();
			actionBtns.push(E('button', {
				'type': 'button',
				'class': 'cw-btn cw-btn-accent',
				'click': function() {
					ui.hideModal();
					self.executeCommandNow(cmd, titleNote, key, 'bg');
				}
			}, [ _('Run with Original Delay') ]));
			actionBtns.push(E('button', {
				'type': 'button',
				'class': 'cw-btn cw-btn-danger-solid',
				'click': function() {
					ui.hideModal();
					self.executeCommandNow(fastCmd, titleNote, key, 'bg');
				}
			}, [ _('Skip Delay & Reboot Now') ]));
		} else {
			actionBtns.push(E('button', {
				'type': 'button',
				'class': 'cw-btn cw-btn-danger-solid',
				'click': function() {
					ui.hideModal();
					self.executeCommandNow(cmd, titleNote, key, 'bg');
				}
			}, [ _('Run Now') ]));
		}

		ui.showModal(_('Confirm Immediate Execution'), [
			E('div', { 'class': 'cw-modal-scope' }, [
				E('p', { 'class': 'cw-modal-p' }, [
					_('This command contains a system reboot or network reset operation, which may temporarily disconnect your browser session. Continue?')
				]),
				E('div', { 'class': 'cw-modal-codebox' }, [
					titleNote ? E('div', { 'class': 'cw-modal-note' }, [ titleNote ]) : '',
					E('code', { 'class': 'cw-cmd-code' }, [ cmd ])
				]),
				E('div', { 'class': 'cw-modal-foot' }, actionBtns)
			])
		]);
	},

	syncTestRunButton: function() {
		const btn = this._el('cw_test_run_btn');
		if (!btn) return;
		const isRunning = this.runningKeys && this.runningKeys.has('__editor_test__');
		btn.disabled = !!isRunning;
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
			E('div', { 'class': 'cw-modal-scope' }, [
				E('div', { 'class': 'cw-modal-meta-row' }, [
					E('span', { 'class': 'cw-run-status-pill ' + statusCls }, [ statusText ]),
					E('span', { 'class': 'cw-modal-time' }, [ record.timeStr ])
				]),
				E('div', { 'class': 'cw-modal-codebox' }, [
					record.titleNote ? E('div', { 'class': 'cw-modal-note' }, [ record.titleNote ]) : '',
					E('code', { 'class': 'cw-cmd-code' }, [ record.command ])
				]),
				E('div', {}, outBlocks),
				E('div', { 'class': 'cw-modal-foot' }, [
					E('button', {
						'type': 'button',
						'class': 'cw-btn cw-btn-run',
						'click': function() {
							ui.hideModal();
							self.handleRunCommand(record.command, record.titleNote, runKey);
						}
					}, [ _('Run Again') ]),
					E('button', {
						'type': 'button',
						'class': 'cw-btn',
						'click': ui.hideModal
					}, [ _('Close') ])
				])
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
			if (this.advancedExpanded) btn.classList.add('is-open');
			else btn.classList.remove('is-open');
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
		let cls = 'cw-alert cw-alert-info';
		if (type === 'warn') cls = 'cw-alert cw-alert-warn';
		else if (type === 'ok') cls = 'cw-alert cw-alert-ok';
		dom.content(box, [
			E('div', { 'class': cls, 'style': 'margin-top:10px;margin-bottom:0;' }, [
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
		this.setNlFeedback('ok', _('[%s] Applied: %s (%s)%s').format(sourceLabel, summary, res.cron, cmdPart));
		return true;
	},

	syncAiStatusUI: function() {
		const badge = this._el('cw_ai_status_badge');
		const aiBtn = this._el('cw_nl_ai_btn');
		if (aiBtn) {
			aiBtn.disabled = !!this.aiGenerating;
			aiBtn.textContent = this.aiGenerating ? _('AI Generating...') : _('AI Generate');
		}
		if (!badge)
			return;

		if (this.isAiConfigured()) {
			const provs = this._aiProviders();
			const found = provs.find(function(p) { return p.id === (this.aiConfig && this.aiConfig.provider); }, this);
			const label = (this.aiConfig && this.aiConfig.model) || (found ? found.shortName : 'AI');
			const isKeyless = this.aiConfig && !this.aiConfig.has_key && (this.aiConfig.provider === 'ovh_free' || this.aiConfig.provider === 'kilo_free');
			badge.className = 'cw-pill-stat is-accent';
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

		const provSelect = E('select', { 'class': 'cw-select' },
			providers.map(function(p) {
				const attrs = { 'value': p.id };
				if (p.id === curProvider.id) attrs.selected = 'selected';
				return E('option', attrs, [ p.name ]);
			})
		);

		const hintBox = E('div', { 'class': 'cw-hint-text' }, [
			curProvider.hint
		]);

		const endpointInput = E('input', {
			'type': 'text',
			'class': 'cw-input cw-input-mono',
			'value': cfg.endpoint || curProvider.endpoint,
			'placeholder': 'https://open.bigmodel.cn/api/paas/v4/chat/completions'
		});

		const modelInput = E('input', {
			'type': 'text',
			'class': 'cw-input cw-input-mono',
			'value': cfg.model || curProvider.defaultModel,
			'placeholder': 'glm-4-flash'
		});

		const modelChipsBox = E('div', { 'class': 'cw-model-chips' });

		const getKeyPlaceholder = function(prov) {
			if (cfg.has_key && !clearSavedKey)
				return _('Saved key (%s) — leave blank to keep unchanged').format(cfg.masked_key || '****');
			if (!prov.needsKey)
				return _('No API key required for this provider (optional)');
			return _('Paste your API Key (stored in /etc/config/crontab_wizard with 0600 mode)');
		};

		const keyInput = E('input', {
			'type': 'password',
			'class': 'cw-input cw-input-mono',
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
					'class': 'cw-mini-link cw-mono-chip',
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
			'class': 'cw-btn cw-btn-accent',
			'click': function() {
				const pVal = provSelect.value;
				const eVal = (endpointInput.value || '').trim();
				const mVal = (modelInput.value || '').trim();
				const kVal = (keyInput.value || '').trim();
				const keepFlag = (!kVal && cfg.has_key && !clearSavedKey) ? '1' : '0';

				testBtn.disabled = true;
				testBtn.textContent = _('Testing...');
				testStatusBox.style.display = '';
				dom.content(testStatusBox, [
					E('div', { 'class': 'cw-alert cw-alert-info', 'style': 'margin:0;' }, [ _('Testing connection to AI endpoint...') ])
				]);

				fs.exec(AI_PATH, ['test', pVal, eVal, mVal, kVal, keepFlag]).then(function(res) {
					testBtn.disabled = false;
					testBtn.textContent = _('Test Connection');
					let data = null;
					try { data = JSON.parse((res && res.stdout) || ''); } catch (e) {}
					if (data && data.ok) {
						dom.content(testStatusBox, [
							E('div', { 'class': 'cw-alert cw-alert-ok', 'style': 'margin:0;' }, [
								_('Connection OK! Test output: %s -> %s').format(data.cron, data.command || '(schedule)')
							])
						]);
					} else {
						const msg = (data && data.message) || (res && res.stderr) || _('Connection failed');
						dom.content(testStatusBox, [
							E('div', { 'class': 'cw-alert cw-alert-warn', 'style': 'margin:0;' }, [
								_('Test failed: %s').format(msg)
							])
						]);
					}
				}).catch(function(err) {
					testBtn.disabled = false;
					testBtn.textContent = _('Test Connection');
					dom.content(testStatusBox, [
						E('div', { 'class': 'cw-alert cw-alert-warn', 'style': 'margin:0;' }, [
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
				'class': 'cw-btn',
				'click': ui.hideModal
			}, [ _('Cancel') ]),
			E('button', {
				'type': 'button',
				'class': 'cw-btn cw-btn-primary',
				'click': function() { saveAction(!!pendingPrompt); }
			}, [ pendingPrompt ? _('Save & Generate') : _('Save Settings') ])
		];

		ui.showModal(_('Online AI Natural Language Settings'), [
			E('div', { 'class': 'cw-modal-scope' }, [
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
				E('div', { 'class': 'cw-modal-field', 'style': 'margin-bottom:4px;' }, [
					E('label', { 'class': 'cw-field-label' }, [ _('API Key:') ]),
					keyInput,
					keyStatusRow
				]),
				testStatusBox,
				E('div', { 'class': 'cw-modal-foot' }, footerBtns)
			])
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
				--cw-font: system-ui, -apple-system, "Segoe UI", Roboto, Inter, "Helvetica Neue", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", Arial, sans-serif;
				--cw-mono: "JetBrains Mono", ui-monospace, "SFMono-Regular", "Cascadia Mono", system-ui, Menlo, Consolas, monospace;

				--cw-s1: #f8f9fa;
				--cw-s2: #ffffff;
				--cw-s3: #eef0f3;
				--cw-s4: #e1e4e8;
				--cw-line: #d6dade;
				--cw-line-2: #c1c7ce;
				--cw-text: #14171a;
				--cw-text-2: #4a515a;
				--cw-text-3: #5f666f;

				--cw-accent: #c8f031;
				--cw-accent-hover: #b9e421;
				--cw-accent-ink: #151b00;
				--cw-accent-text: #4b6600;
				--cw-accent-soft: rgba(122, 163, 0, 0.13);
				--cw-accent-soft-hover: rgba(122, 163, 0, 0.21);
				--cw-accent-line: #8db20f;
				--cw-focus: #4b6600;

				--cw-ok: #0b7f6c;
				--cw-ok-text: #0a7262;
				--cw-ok-soft: rgba(11, 127, 108, 0.11);
				--cw-ok-soft-hover: rgba(11, 127, 108, 0.18);
				--cw-ok-line: rgba(11, 127, 108, 0.34);

				--cw-warn: #9a5b00;
				--cw-warn-text: #875000;
				--cw-warn-soft: rgba(214, 138, 0, 0.14);
				--cw-warn-line: rgba(154, 91, 0, 0.34);

				--cw-err: #c42b2b;
				--cw-err-text: #b02525;
				--cw-err-soft: rgba(196, 43, 43, 0.10);
				--cw-err-soft-hover: rgba(196, 43, 43, 0.16);
				--cw-err-line: rgba(196, 43, 43, 0.36);
				--cw-err-ink: #ffffff;

				--cw-info: #1c64c4;
				--cw-info-text: #1a5cb5;
				--cw-info-soft: rgba(28, 100, 196, 0.10);
				--cw-info-line: rgba(28, 100, 196, 0.34);

				--cw-hover: rgba(238, 240, 243, 0.72);
				--cw-seg-bg: #eef0f3;
				--cw-seg-on: #ffffff;
				--cw-shadow: 0 1px 2px rgba(20, 23, 26, 0.06), 0 1px 0 rgba(20, 23, 26, 0.03);
				--cw-chevron: #5f666f;

				--cw-min-dot: #6f9c00;   --cw-min-bg: rgba(122, 163, 0, 0.14);   --cw-min-fg: #3f5700;   --cw-min-line: rgba(122, 163, 0, 0.36);   --cw-min-fill: #c8f031; --cw-min-ink: #151b00;
				--cw-hour-dot: #2a78d6;  --cw-hour-bg: rgba(42, 120, 214, 0.11); --cw-hour-fg: #1958a6;  --cw-hour-line: rgba(42, 120, 214, 0.32); --cw-hour-fill: #1d68c4; --cw-hour-ink: #ffffff;
				--cw-day-dot: #e0632f;   --cw-day-bg: rgba(224, 99, 47, 0.11);    --cw-day-fg: #9c3b11;   --cw-day-line: rgba(224, 99, 47, 0.32);   --cw-day-fill: #c24918; --cw-day-ink: #ffffff;
				--cw-month-dot: #0f9fb0; --cw-month-bg: rgba(15, 159, 176, 0.11);--cw-month-fg: #08646e; --cw-month-line: rgba(15, 159, 176, 0.32);--cw-month-fill: #0a7785; --cw-month-ink: #ffffff;
				--cw-week-dot: #8b5cf6;  --cw-week-bg: rgba(139, 92, 246, 0.11); --cw-week-fg: #5b32b8;  --cw-week-line: rgba(139, 92, 246, 0.32); --cw-week-fill: #6d3df2; --cw-week-ink: #ffffff;
			}

			html[data-darkmode="true"] {
				--cw-s1: #15171a;
				--cw-s2: #1b1d21;
				--cw-s3: #22252a;
				--cw-s4: #2b2f35;
				--cw-line: #262a2f;
				--cw-line-2: #353a41;
				--cw-text: #e8eaed;
				--cw-text-2: #a9afb7;
				--cw-text-3: #8a9099;

				--cw-accent: #c8f031;
				--cw-accent-hover: #d6fb4c;
				--cw-accent-ink: #141a00;
				--cw-accent-text: #c8f031;
				--cw-accent-soft: rgba(200, 240, 49, 0.10);
				--cw-accent-soft-hover: rgba(200, 240, 49, 0.17);
				--cw-accent-line: rgba(200, 240, 49, 0.50);
				--cw-focus: #c8f031;

				--cw-ok: #2dd4bf;
				--cw-ok-text: #2dd4bf;
				--cw-ok-soft: rgba(45, 212, 191, 0.12);
				--cw-ok-soft-hover: rgba(45, 212, 191, 0.20);
				--cw-ok-line: rgba(45, 212, 191, 0.36);

				--cw-warn: #f5b84a;
				--cw-warn-text: #f5b84a;
				--cw-warn-soft: rgba(245, 184, 74, 0.13);
				--cw-warn-line: rgba(245, 184, 74, 0.38);

				--cw-err: #ff6b6b;
				--cw-err-text: #ff6b6b;
				--cw-err-soft: rgba(255, 107, 107, 0.12);
				--cw-err-soft-hover: rgba(255, 107, 107, 0.20);
				--cw-err-line: rgba(255, 107, 107, 0.40);
				--cw-err-ink: #1a0505;

				--cw-info: #6cb4ff;
				--cw-info-text: #6cb4ff;
				--cw-info-soft: rgba(108, 180, 255, 0.12);
				--cw-info-line: rgba(108, 180, 255, 0.38);

				--cw-hover: rgba(34, 37, 42, 0.58);
				--cw-seg-bg: #0d0e10;
				--cw-seg-on: #22252a;
				--cw-shadow: 0 1px 0 rgba(0, 0, 0, 0.35);
				--cw-chevron: #8a9099;

				--cw-min-dot: #c8f031;   --cw-min-bg: rgba(200, 240, 49, 0.12);  --cw-min-fg: #c8f031;   --cw-min-line: rgba(200, 240, 49, 0.42);  --cw-min-fill: #c8f031; --cw-min-ink: #141a00;
				--cw-hour-dot: #3f8fe8;  --cw-hour-bg: rgba(63, 143, 232, 0.15); --cw-hour-fg: #8cc4ff;  --cw-hour-line: rgba(63, 143, 232, 0.40); --cw-hour-fill: #5aa3f2; --cw-hour-ink: #071320;
				--cw-day-dot: #de6d33;   --cw-day-bg: rgba(222, 109, 51, 0.16);  --cw-day-fg: #ffb188;   --cw-day-line: rgba(222, 109, 51, 0.40);  --cw-day-fill: #f0854d; --cw-day-ink: #1b0a02;
				--cw-month-dot: #1aa6b8; --cw-month-bg: rgba(26, 166, 184, 0.16);--cw-month-fg: #6ee7f5; --cw-month-line: rgba(26, 166, 184, 0.40);--cw-month-fill: #26c6da; --cw-month-ink: #03191d;
				--cw-week-dot: #9a7cf2;  --cw-week-bg: rgba(154, 124, 242, 0.16);--cw-week-fg: #c9b8ff;  --cw-week-line: rgba(154, 124, 242, 0.40);--cw-week-fill: #a68bf7; --cw-week-ink: #120a28;
			}

			/* Base & Scoped Cross-Theme Resets */
			.cw-wrap, .cw-wrap *, .cw-wrap *::before, .cw-wrap *::after,
			.cw-modal-scope, .cw-modal-scope *, .cw-modal-scope *::before, .cw-modal-scope *::after {
				box-sizing: border-box;
			}
			.cw-wrap, .cw-modal-scope {
				font-family: var(--cw-font);
				font-size: 13px;
				line-height: 1.5;
				color: var(--cw-text);
				font-variant-numeric: tabular-nums;
				-webkit-font-smoothing: antialiased;
			}
			.cw-wrap {
				margin-bottom: 24px;
			}

			.cw-page-head {
				margin-bottom: 18px;
			}
			.cw-page-title {
				margin: 0 0 6px 0;
				padding: 0;
				border: 0;
				background: none;
				font-family: var(--cw-font);
				font-size: 22px;
				font-weight: 600;
				line-height: 1.25;
				letter-spacing: -0.02em;
				color: var(--cw-text);
			}
			.cw-page-desc {
				margin: 0;
				padding: 0;
				font-size: 13px;
				line-height: 1.55;
				color: var(--cw-text-2);
			}

			/* Vantage Cards */
			.cw-card {
				background: var(--cw-s1);
				border: 1px solid var(--cw-line);
				border-radius: 8px;
				padding: 16px 20px;
				margin-bottom: 16px;
				box-shadow: var(--cw-shadow);
				min-width: 0;
			}
			.cw-card.is-editing {
				border-color: var(--cw-accent-line);
				box-shadow: 0 0 0 1px var(--cw-accent-line), 0 0 0 4px var(--cw-accent-soft);
			}
			.cw-section-head {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 10px;
				min-height: 48px;
				margin: -16px -20px 16px -20px;
				padding: 10px 20px;
				border-bottom: 1px solid var(--cw-line);
			}
			.cw-section-title {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 8px;
				margin: 0;
				font-size: 14px;
				font-weight: 600;
				letter-spacing: -0.005em;
				color: var(--cw-text);
			}
			.cw-toolbar {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 8px;
			}
			@media (max-width: 600px) {
				.cw-card { padding: 14px 14px; }
				.cw-section-head { margin: -14px -14px 14px -14px; padding: 10px 14px; }
			}

			/* Isolated Vantage Buttons */
			.cw-wrap button, .cw-modal-scope button {
				appearance: none !important;
				-webkit-appearance: none !important;
				background-image: none !important;
				box-shadow: none !important;
				text-shadow: none !important;
				font-family: var(--cw-font) !important;
				text-transform: none !important;
				letter-spacing: normal !important;
				margin: 0 !important;
			}
			.cw-wrap .cw-btn, .cw-modal-scope .cw-btn {
				display: inline-flex !important;
				align-items: center !important;
				justify-content: center !important;
				gap: 6px !important;
				height: 34px !important;
				min-height: 34px !important;
				padding: 0 12px !important;
				border-radius: 6px !important;
				border: 1px solid var(--cw-line-2) !important;
				background-color: var(--cw-s3) !important;
				color: var(--cw-text) !important;
				font-size: 13px !important;
				font-weight: 500 !important;
				line-height: 1 !important;
				white-space: nowrap !important;
				cursor: pointer !important;
				user-select: none !important;
				text-decoration: none !important;
				vertical-align: middle !important;
				transition: background-color 0.12s ease, border-color 0.12s ease, color 0.12s ease !important;
			}
			.cw-wrap .cw-btn:hover:not([disabled]), .cw-modal-scope .cw-btn:hover:not([disabled]) {
				background-color: var(--cw-s4) !important;
				border-color: var(--cw-text-3) !important;
			}
			.cw-wrap .cw-btn:active:not([disabled]), .cw-modal-scope .cw-btn:active:not([disabled]) {
				transform: translateY(0.5px);
			}
			.cw-wrap .cw-btn:focus-visible, .cw-modal-scope .cw-btn:focus-visible {
				outline: 2px solid var(--cw-focus) !important;
				outline-offset: 2px !important;
			}
			.cw-wrap .cw-btn[disabled], .cw-modal-scope .cw-btn[disabled] {
				opacity: 0.45 !important;
				cursor: not-allowed !important;
				pointer-events: none !important;
			}
			.cw-wrap .cw-btn.cw-btn-sm, .cw-modal-scope .cw-btn.cw-btn-sm {
				height: 30px !important;
				min-height: 30px !important;
				padding: 0 10px !important;
				font-size: 12px !important;
			}
			/* Primary Lime Signal CTA */
			.cw-wrap .cw-btn.cw-btn-primary, .cw-modal-scope .cw-btn.cw-btn-primary {
				background-color: var(--cw-accent) !important;
				border-color: var(--cw-accent-line) !important;
				color: var(--cw-accent-ink) !important;
				font-weight: 600 !important;
			}
			.cw-wrap .cw-btn.cw-btn-primary:hover:not([disabled]), .cw-modal-scope .cw-btn.cw-btn-primary:hover:not([disabled]) {
				background-color: var(--cw-accent-hover) !important;
				border-color: var(--cw-accent-line) !important;
				color: var(--cw-accent-ink) !important;
			}
			/* Secondary Accent Outline / Signal */
			.cw-wrap .cw-btn.cw-btn-accent, .cw-modal-scope .cw-btn.cw-btn-accent {
				background-color: var(--cw-accent-soft) !important;
				border-color: var(--cw-accent-line) !important;
				color: var(--cw-accent-text) !important;
				font-weight: 600 !important;
			}
			.cw-wrap .cw-btn.cw-btn-accent:hover:not([disabled]), .cw-modal-scope .cw-btn.cw-btn-accent:hover:not([disabled]) {
				background-color: var(--cw-accent-soft-hover) !important;
				border-color: var(--cw-accent-line) !important;
				color: var(--cw-accent-text) !important;
			}
			/* AI Generate Button */
			.cw-wrap .cw-btn.cw-btn-ai {
				background-color: var(--cw-accent-soft) !important;
				border-color: var(--cw-accent-line) !important;
				color: var(--cw-accent-text) !important;
				font-weight: 600 !important;
				height: 36px !important;
				min-height: 36px !important;
				padding: 0 14px !important;
			}
			.cw-wrap .cw-btn.cw-btn-ai:hover:not([disabled]) {
				background-color: var(--cw-accent) !important;
				border-color: var(--cw-accent-line) !important;
				color: var(--cw-accent-ink) !important;
			}
			/* Run / Execute Button */
			.cw-wrap .cw-btn.cw-btn-run, .cw-modal-scope .cw-btn.cw-btn-run {
				background-color: var(--cw-ok-soft) !important;
				border-color: var(--cw-ok-line) !important;
				color: var(--cw-ok-text) !important;
				font-weight: 600 !important;
			}
			.cw-wrap .cw-btn.cw-btn-run:hover:not([disabled]), .cw-modal-scope .cw-btn.cw-btn-run:hover:not([disabled]) {
				background-color: var(--cw-ok-soft-hover) !important;
				border-color: var(--cw-ok) !important;
			}
			#cw_test_run_btn.cw-btn {
				height: 36px !important;
				min-height: 36px !important;
				padding: 0 14px !important;
			}
			/* Danger Outline & Solid */
			.cw-wrap .cw-btn.cw-btn-danger, .cw-modal-scope .cw-btn.cw-btn-danger {
				background-color: transparent !important;
				border-color: var(--cw-err-line) !important;
				color: var(--cw-err-text) !important;
			}
			.cw-wrap .cw-btn.cw-btn-danger:hover:not([disabled]), .cw-modal-scope .cw-btn.cw-btn-danger:hover:not([disabled]) {
				background-color: var(--cw-err-soft) !important;
				border-color: var(--cw-err) !important;
				color: var(--cw-err-text) !important;
			}
			.cw-wrap .cw-btn.cw-btn-danger-solid, .cw-modal-scope .cw-btn.cw-btn-danger-solid {
				background-color: var(--cw-err) !important;
				border-color: var(--cw-err) !important;
				color: var(--cw-err-ink) !important;
				font-weight: 600 !important;
			}
			.cw-wrap .cw-btn.cw-btn-danger-solid:hover:not([disabled]), .cw-modal-scope .cw-btn.cw-btn-danger-solid:hover:not([disabled]) {
				filter: brightness(0.95);
			}

			/* Isolated Vantage Inputs, Selects, Textareas & Checkbox */
			.cw-wrap input.cw-input, .cw-modal-scope input.cw-input,
			.cw-wrap select.cw-select, .cw-modal-scope select.cw-select,
			.cw-wrap textarea.cw-textarea, .cw-modal-scope textarea.cw-textarea {
				appearance: none !important;
				-webkit-appearance: none !important;
				display: block !important;
				width: 100% !important;
				max-width: none !important;
				min-width: 0 !important;
				height: 36px !important;
				min-height: 36px !important;
				margin: 0 !important;
				padding: 0 11px !important;
				background-color: var(--cw-s2) !important;
				color: var(--cw-text) !important;
				border: 1px solid var(--cw-line-2) !important;
				border-radius: 6px !important;
				box-shadow: none !important;
				font-family: var(--cw-font) !important;
				font-size: 13px !important;
				font-weight: 400 !important;
				line-height: 20px !important;
				text-align: left !important;
				transition: border-color 0.12s ease, box-shadow 0.12s ease !important;
			}
			.cw-wrap select.cw-select, .cw-modal-scope select.cw-select {
				padding-right: 30px !important;
				background-image: linear-gradient(45deg, transparent 50%, var(--cw-chevron) 50%), linear-gradient(135deg, var(--cw-chevron) 50%, transparent 50%) !important;
				background-position: calc(100% - 15px) 50%, calc(100% - 10px) 50% !important;
				background-size: 5px 5px, 5px 5px !important;
				background-repeat: no-repeat !important;
				cursor: pointer !important;
			}
			.cw-wrap select.cw-select::picker-icon, .cw-modal-scope select.cw-select::picker-icon {
				display: none !important;
			}
			.cw-wrap select.cw-select option, .cw-modal-scope select.cw-select option {
				background-color: var(--cw-s2);
				color: var(--cw-text);
			}
			.cw-wrap textarea.cw-textarea, .cw-modal-scope textarea.cw-textarea {
				height: auto !important;
				min-height: 240px !important;
				padding: 10px 12px !important;
				font-size: 12px !important;
				line-height: 1.55 !important;
				resize: vertical !important;
			}
			.cw-wrap input.cw-input-mono, .cw-modal-scope input.cw-input-mono,
			.cw-wrap textarea.cw-input-mono, .cw-modal-scope textarea.cw-input-mono {
				font-family: var(--cw-mono) !important;
				font-variant-numeric: tabular-nums slashed-zero !important;
			}
			.cw-wrap input.cw-input.cw-input-num {
				display: inline-block !important;
				width: 74px !important;
				min-width: 74px !important;
				height: 32px !important;
				min-height: 32px !important;
				padding: 0 8px !important;
				text-align: center !important;
				font-family: var(--cw-mono) !important;
			}
			.cw-wrap input.cw-input::placeholder, .cw-modal-scope input.cw-input::placeholder,
			.cw-wrap textarea.cw-textarea::placeholder, .cw-modal-scope textarea.cw-textarea::placeholder {
				color: var(--cw-text-3) !important;
				opacity: 1 !important;
			}
			.cw-wrap input.cw-input:hover:not([disabled]), .cw-modal-scope input.cw-input:hover:not([disabled]),
			.cw-wrap select.cw-select:hover:not([disabled]), .cw-modal-scope select.cw-select:hover:not([disabled]),
			.cw-wrap textarea.cw-textarea:hover:not([disabled]), .cw-modal-scope textarea.cw-textarea:hover:not([disabled]) {
				border-color: var(--cw-text-3) !important;
			}
			.cw-wrap input.cw-input:focus, .cw-modal-scope input.cw-input:focus,
			.cw-wrap select.cw-select:focus, .cw-modal-scope select.cw-select:focus,
			.cw-wrap textarea.cw-textarea:focus, .cw-modal-scope textarea.cw-textarea:focus {
				outline: none !important;
				border-color: var(--cw-focus) !important;
				box-shadow: 0 0 0 1px var(--cw-focus), 0 0 0 4px var(--cw-accent-soft) !important;
			}

			/* Vantage Lime Checkmark Checkbox */
			.cw-wrap .cw-check-label {
				display: inline-flex !important;
				align-items: center !important;
				gap: 8px !important;
				height: 36px !important;
				padding: 0 4px !important;
				margin: 0 !important;
				cursor: pointer !important;
				font-size: 13px !important;
				font-weight: 500 !important;
				color: var(--cw-text) !important;
				user-select: none !important;
			}
			.cw-wrap input[type="checkbox"].cw-check {
				appearance: none !important;
				-webkit-appearance: none !important;
				width: 16px !important;
				height: 16px !important;
				min-height: 16px !important;
				max-width: 16px !important;
				margin: 0 !important;
				padding: 0 !important;
				flex: none !important;
				display: inline-grid !important;
				place-content: center !important;
				background-color: var(--cw-s2) !important;
				border: 1px solid var(--cw-line-2) !important;
				border-radius: 4px !important;
				box-shadow: none !important;
				cursor: pointer !important;
				transition: background-color 0.12s ease, border-color 0.12s ease !important;
			}
			.cw-wrap input[type="checkbox"].cw-check:hover {
				border-color: var(--cw-text-3) !important;
			}
			.cw-wrap input[type="checkbox"].cw-check:checked {
				background-color: var(--cw-accent) !important;
				border-color: var(--cw-accent-line) !important;
			}
			.cw-wrap input[type="checkbox"].cw-check:checked::before {
				content: "";
				width: 9px;
				height: 5px;
				border: solid var(--cw-accent-ink);
				border-width: 0 0 2px 2px;
				transform: translateY(-1px) rotate(-45deg);
			}
			.cw-wrap input[type="checkbox"].cw-check:focus-visible {
				outline: 2px solid var(--cw-focus) !important;
				outline-offset: 2px !important;
			}

			/* Status & Counter Pills */
			.cw-pill-stat {
				display: inline-flex;
				align-items: center;
				gap: 5px;
				height: 22px;
				padding: 0 9px;
				border-radius: 999px;
				font-size: 11px;
				font-weight: 600;
				line-height: 1;
				background: var(--cw-s3);
				color: var(--cw-text-3);
				border: 1px solid var(--cw-line);
				white-space: nowrap;
			}
			.cw-pill-stat.is-active {
				background: var(--cw-ok-soft);
				color: var(--cw-ok-text);
				border-color: var(--cw-ok-line);
			}
			.cw-pill-stat.is-accent,
			.cw-pill-stat.is-edit {
				background: var(--cw-accent-soft);
				color: var(--cw-accent-text);
				border-color: var(--cw-accent-line);
			}
			.cw-pill-stat.is-accent::before {
				content: "";
				width: 6px;
				height: 6px;
				border-radius: 50%;
				background: currentColor;
				flex: none;
			}

			/* Edge-to-Edge Vantage Task Table */
			.cw-table-wrap {
				width: calc(100% + 40px);
				margin: -16px -20px -16px -20px;
				overflow-x: auto;
			}
			@media (max-width: 600px) {
				.cw-table-wrap {
					width: calc(100% + 28px);
					margin: -14px -14px -14px -14px;
				}
			}
			.cw-wrap table.cw-task-table {
				width: 100% !important;
				border-collapse: separate !important;
				border-spacing: 0 !important;
				margin: 0 !important;
				border: 0 !important;
				background: transparent !important;
				font-size: 13px !important;
			}
			.cw-wrap table.cw-task-table thead tr,
			.cw-wrap table.cw-task-table tbody tr {
				background: transparent !important;
				border: 0 !important;
			}
			.cw-wrap table.cw-task-table th {
				height: 36px;
				padding: 6px 12px !important;
				background: var(--cw-s1) !important;
				color: var(--cw-text-3) !important;
				font-size: 11px !important;
				font-weight: 600 !important;
				letter-spacing: 0.06em !important;
				text-transform: uppercase !important;
				text-align: left !important;
				border-top: 0 !important;
				border-left: 0 !important;
				border-right: 0 !important;
				border-bottom: 1px solid var(--cw-line-2) !important;
				white-space: nowrap !important;
				vertical-align: middle !important;
			}
			.cw-wrap table.cw-task-table td {
				padding: 12px 12px !important;
				background: transparent !important;
				color: var(--cw-text) !important;
				border-top: 0 !important;
				border-left: 0 !important;
				border-right: 0 !important;
				border-bottom: 1px solid var(--cw-line) !important;
				vertical-align: middle !important;
				line-height: 1.45 !important;
			}
			.cw-wrap table.cw-task-table th:first-child,
			.cw-wrap table.cw-task-table td:first-child {
				padding-left: 20px !important;
			}
			.cw-wrap table.cw-task-table th:last-child,
			.cw-wrap table.cw-task-table td:last-child {
				padding-right: 20px !important;
			}
			@media (max-width: 600px) {
				.cw-wrap table.cw-task-table th:first-child,
				.cw-wrap table.cw-task-table td:first-child { padding-left: 14px !important; }
				.cw-wrap table.cw-task-table th:last-child,
				.cw-wrap table.cw-task-table td:last-child { padding-right: 14px !important; }
			}
			.cw-wrap table.cw-task-table tbody tr:last-child td {
				border-bottom: 0 !important;
			}
			.cw-wrap table.cw-task-table tbody tr.cw-task-row:hover td {
				background: var(--cw-hover) !important;
			}
			.cw-wrap table.cw-task-table tbody tr.cw-task-row.is-paused {
				opacity: 0.68;
			}
			.cw-wrap table.cw-task-table tbody tr.cw-task-row.is-editing-row td {
				background: var(--cw-accent-soft) !important;
				opacity: 1;
			}
			.cw-wrap table.cw-task-table tbody tr.cw-task-row.is-editing-row td:first-child {
				box-shadow: inset 3px 0 0 var(--cw-accent-line) !important;
			}

			.cw-wrap .cw-status-btn {
				display: inline-flex !important;
				align-items: center !important;
				gap: 6px !important;
				height: 26px !important;
				padding: 0 10px !important;
				border-radius: 999px !important;
				font-size: 12px !important;
				font-weight: 600 !important;
				cursor: pointer !important;
				border: 1px solid var(--cw-line-2) !important;
				background-color: var(--cw-s3) !important;
				color: var(--cw-text-3) !important;
				transition: all 0.12s ease !important;
				white-space: nowrap !important;
			}
			.cw-wrap .cw-status-btn:hover {
				background-color: var(--cw-s4) !important;
				border-color: var(--cw-text-3) !important;
				color: var(--cw-text) !important;
			}
			.cw-wrap .cw-status-btn.is-on {
				background-color: var(--cw-ok-soft) !important;
				color: var(--cw-ok-text) !important;
				border-color: var(--cw-ok-line) !important;
			}
			.cw-wrap .cw-status-btn.is-on:hover {
				background-color: var(--cw-ok-soft-hover) !important;
				border-color: var(--cw-ok) !important;
			}
			.cw-status-dot {
				width: 7px;
				height: 7px;
				border-radius: 50%;
				background: currentColor;
				flex: none;
			}
			.cw-status-btn:not(.is-on) .cw-status-dot {
				background: transparent;
				box-shadow: inset 0 0 0 1.5px currentColor;
			}

			.cw-sched-human {
				font-weight: 600;
				color: var(--cw-text);
				margin-bottom: 6px;
				line-height: 1.35;
			}
			.cw-next-tag {
				display: inline-block;
				margin-left: 7px;
				padding: 1px 7px;
				border-radius: 4px;
				font-family: var(--cw-mono);
				font-size: 11px;
				font-weight: 500;
				background: var(--cw-s2);
				border: 1px solid var(--cw-line);
				color: var(--cw-text-2);
				vertical-align: middle;
			}
			.cw-next-tag.is-warn {
				background: var(--cw-warn-soft);
				border-color: var(--cw-warn-line);
				color: var(--cw-warn-text);
			}

			/* Cron 5-Field Categorical Badges */
			.cw-badges-line {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 5px;
				font-family: var(--cw-mono);
				font-variant-numeric: tabular-nums slashed-zero;
			}
			.cw-badge {
				display: inline-flex;
				align-items: center;
				gap: 4px;
				padding: 2px 7px;
				border-radius: 4px;
				font-size: 12px;
				font-weight: 600;
				border: 1px solid transparent;
				line-height: 1.3;
			}
			.cw-badge-lbl {
				font-family: var(--cw-font);
				font-size: 10px;
				font-weight: 500;
				opacity: 0.82;
			}
			.cw-badge-minute  { background: var(--cw-min-bg);   color: var(--cw-min-fg);   border-color: var(--cw-min-line); }
			.cw-badge-hour    { background: var(--cw-hour-bg);  color: var(--cw-hour-fg);  border-color: var(--cw-hour-line); }
			.cw-badge-day     { background: var(--cw-day-bg);   color: var(--cw-day-fg);   border-color: var(--cw-day-line); }
			.cw-badge-month   { background: var(--cw-month-bg); color: var(--cw-month-fg); border-color: var(--cw-month-line); }
			.cw-badge-weekday { background: var(--cw-week-bg);  color: var(--cw-week-fg);  border-color: var(--cw-week-line); }
			.cw-badge-muted   { background: var(--cw-s3);       color: var(--cw-text-3);   border-color: var(--cw-line); font-weight: 500; }
			.cw-badge-cmd     { background: var(--cw-s1);       color: var(--cw-text);     border-color: var(--cw-line-2); word-break: break-all; font-weight: 500; }

			.cw-task-note {
				font-size: 12px;
				font-weight: 600;
				color: var(--cw-text);
				margin-bottom: 4px;
			}
			.cw-wrap code.cw-cmd-code, .cw-modal-scope code.cw-cmd-code {
				display: inline-block;
				padding: 3px 8px !important;
				border-radius: 4px !important;
				background: var(--cw-s2) !important;
				border: 1px solid var(--cw-line) !important;
				color: var(--cw-text) !important;
				font-family: var(--cw-mono) !important;
				font-variant-numeric: tabular-nums slashed-zero !important;
				font-size: 12px !important;
				line-height: 1.45 !important;
				word-break: break-all !important;
				max-width: 100% !important;
				text-shadow: none !important;
			}
			.cw-row-actions {
				display: flex;
				align-items: center;
				justify-content: flex-end;
				gap: 6px;
				white-space: nowrap;
			}
			.cw-wrap .cw-lastrun-tag {
				display: inline-flex !important;
				align-items: center !important;
				gap: 4px !important;
				margin-top: 6px !important;
				padding: 2px 8px !important;
				border-radius: 4px !important;
				font-size: 11px !important;
				font-weight: 600 !important;
				cursor: pointer !important;
				border: 1px solid transparent !important;
			}
			.cw-wrap .cw-lastrun-ok {
				background-color: var(--cw-ok-soft) !important;
				color: var(--cw-ok-text) !important;
				border-color: var(--cw-ok-line) !important;
			}
			.cw-wrap .cw-lastrun-bg {
				background-color: var(--cw-info-soft) !important;
				color: var(--cw-info-text) !important;
				border-color: var(--cw-info-line) !important;
			}
			.cw-wrap .cw-lastrun-err {
				background-color: var(--cw-err-soft) !important;
				color: var(--cw-err-text) !important;
				border-color: var(--cw-err-line) !important;
			}

			.cw-empty {
				text-align: center;
				padding: 28px 16px;
				color: var(--cw-text-3);
				background: var(--cw-s2);
				border: 1px dashed var(--cw-line-2);
				border-radius: 6px;
				font-size: 13px;
			}

			/* Natural Language AI Panel */
			.cw-nl-box {
				padding: 14px 16px;
				margin-bottom: 18px;
				border-radius: 8px;
				background: var(--cw-s2);
				border: 1px solid var(--cw-line);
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
				font-size: 13px;
				font-weight: 600;
				color: var(--cw-text);
			}
			.cw-nl-row {
				display: grid;
				grid-template-columns: 1fr auto;
				gap: 8px;
				align-items: center;
			}
			@media (max-width: 560px) {
				.cw-nl-row { grid-template-columns: 1fr; }
			}
			.cw-nl-examples {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 6px;
				margin-top: 9px;
				font-size: 11px;
				color: var(--cw-text-3);
			}

			/* Step Headings, Chips & Quick Links */
			.cw-step-label {
				font-size: 13px;
				font-weight: 600;
				color: var(--cw-text);
				margin: 6px 0 10px 0;
				display: flex;
				align-items: center;
				justify-content: space-between;
				flex-wrap: wrap;
				gap: 8px;
			}
			.cw-wrap .cw-adv-toggle {
				display: inline-flex !important;
				align-items: center !important;
				height: 28px !important;
				padding: 0 10px !important;
				border-radius: 6px !important;
				background-color: var(--cw-s3) !important;
				border: 1px solid var(--cw-line-2) !important;
				color: var(--cw-text-2) !important;
				font-size: 12px !important;
				font-weight: 600 !important;
				cursor: pointer !important;
				transition: all 0.12s ease !important;
			}
			.cw-wrap .cw-adv-toggle:hover {
				background-color: var(--cw-s4) !important;
				border-color: var(--cw-text-3) !important;
				color: var(--cw-text) !important;
			}
			.cw-wrap .cw-adv-toggle.is-open {
				background-color: var(--cw-accent-soft) !important;
				border-color: var(--cw-accent-line) !important;
				color: var(--cw-accent-text) !important;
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
				font-weight: 500;
				color: var(--cw-text-3);
				margin-right: 2px;
			}
			.cw-wrap .cw-chip {
				display: inline-flex !important;
				align-items: center !important;
				height: 28px !important;
				padding: 0 11px !important;
				border-radius: 999px !important;
				font-size: 12px !important;
				font-weight: 500 !important;
				background-color: var(--cw-s2) !important;
				color: var(--cw-text) !important;
				border: 1px solid var(--cw-line-2) !important;
				cursor: pointer !important;
				transition: background-color 0.12s ease, border-color 0.12s ease, color 0.12s ease !important;
				line-height: 1 !important;
			}
			.cw-wrap .cw-chip:hover {
				background-color: var(--cw-s3) !important;
				border-color: var(--cw-text-3) !important;
			}
			.cw-wrap .cw-chip.is-active {
				background-color: var(--cw-accent) !important;
				color: var(--cw-accent-ink) !important;
				border-color: var(--cw-accent-line) !important;
				font-weight: 600 !important;
			}

			.cw-wrap .cw-mini-link, .cw-modal-scope .cw-mini-link {
				display: inline-flex !important;
				align-items: center !important;
				height: 22px !important;
				padding: 0 8px !important;
				border-radius: 4px !important;
				font-size: 11px !important;
				font-weight: 500 !important;
				border: 1px solid var(--cw-line) !important;
				background-color: var(--cw-s3) !important;
				color: var(--cw-text-2) !important;
				cursor: pointer !important;
				transition: all 0.12s ease !important;
			}
			.cw-wrap .cw-mini-link:hover, .cw-modal-scope .cw-mini-link:hover {
				background-color: var(--cw-s4) !important;
				border-color: var(--cw-line-2) !important;
				color: var(--cw-text) !important;
			}
			.cw-modal-scope .cw-mini-link.cw-mono-chip {
				font-family: var(--cw-mono) !important;
			}

			/* Advanced 5-Field Time Tuning Grid */
			.cw-adv-hint {
				font-size: 12px;
				color: var(--cw-text-3);
				margin-bottom: 10px;
			}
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
				margin-bottom: 18px;
			}
			@media (max-width: 960px) {
				.cw-fields-row-top,
				.cw-fields-row-bottom {
					grid-template-columns: 1fr;
				}
			}

			.cw-field-box {
				border: 1px solid var(--cw-line);
				border-radius: 8px;
				background: var(--cw-s2);
				overflow: hidden;
				display: flex;
				flex-direction: column;
			}
			.cw-field-head {
				display: flex;
				align-items: center;
				justify-content: space-between;
				gap: 8px;
				padding: 8px 12px;
				background: var(--cw-s1);
				border-bottom: 1px solid var(--cw-line);
				font-weight: 600;
				font-size: 12px;
				color: var(--cw-text);
			}
			.cw-field-title-wrap {
				display: inline-flex;
				align-items: center;
				gap: 7px;
				min-width: 0;
			}
			.cw-field-dot {
				width: 8px;
				height: 8px;
				border-radius: 50%;
				flex: none;
			}
			.cw-field-dot-minute  { background: var(--cw-min-dot); }
			.cw-field-dot-hour    { background: var(--cw-hour-dot); }
			.cw-field-dot-day     { background: var(--cw-day-dot); }
			.cw-field-dot-month   { background: var(--cw-month-dot); }
			.cw-field-dot-weekday { background: var(--cw-week-dot); }

			.cw-field-expr-pill {
				font-family: var(--cw-mono);
				font-variant-numeric: tabular-nums slashed-zero;
				font-size: 11px;
				font-weight: 600;
				padding: 1px 7px;
				border-radius: 4px;
				background: var(--cw-s3);
				border: 1px solid var(--cw-line);
				color: var(--cw-text-3);
				max-width: 140px;
				overflow: hidden;
				text-overflow: ellipsis;
				white-space: nowrap;
			}
			.cw-field-expr-pill.is-active-minute  { background: var(--cw-min-bg);   color: var(--cw-min-fg);   border-color: var(--cw-min-line); }
			.cw-field-expr-pill.is-active-hour    { background: var(--cw-hour-bg);  color: var(--cw-hour-fg);  border-color: var(--cw-hour-line); }
			.cw-field-expr-pill.is-active-day     { background: var(--cw-day-bg);   color: var(--cw-day-fg);   border-color: var(--cw-day-line); }
			.cw-field-expr-pill.is-active-month   { background: var(--cw-month-bg); color: var(--cw-month-fg); border-color: var(--cw-month-line); }
			.cw-field-expr-pill.is-active-weekday { background: var(--cw-week-bg);  color: var(--cw-week-fg);  border-color: var(--cw-week-line); }

			/* Vantage Segmented Mode Switcher */
			.cw-field-modes {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 6px;
				padding: 6px 10px;
				border-bottom: 1px solid var(--cw-line);
				background: var(--cw-s2);
			}
			.cw-mode-tabs {
				display: inline-flex;
				align-items: center;
				gap: 2px;
				padding: 2px;
				border-radius: 6px;
				background: var(--cw-seg-bg);
				border: 1px solid var(--cw-line);
			}
			.cw-wrap .cw-mode-btn {
				display: inline-flex !important;
				align-items: center !important;
				height: 22px !important;
				padding: 0 8px !important;
				font-size: 11px !important;
				font-weight: 500 !important;
				border-radius: 4px !important;
				border: 0 !important;
				background-color: transparent !important;
				color: var(--cw-text-2) !important;
				cursor: pointer !important;
				transition: all 0.12s ease !important;
			}
			.cw-wrap .cw-mode-btn:hover {
				color: var(--cw-text) !important;
			}
			.cw-wrap .cw-mode-btn.is-active {
				background-color: var(--cw-seg-on) !important;
				color: var(--cw-accent-text) !important;
				font-weight: 600 !important;
				box-shadow: inset 0 0 0 1px var(--cw-accent-line) !important;
			}
			.cw-quick-links {
				display: inline-flex;
				gap: 4px;
				flex-wrap: wrap;
			}

			.cw-field-body {
				padding: 10px;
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

			.cw-wrap .cw-tile {
				display: inline-flex !important;
				align-items: center !important;
				justify-content: center !important;
				min-height: 26px !important;
				padding: 3px 2px !important;
				text-align: center !important;
				font-size: 12px !important;
				font-weight: 500 !important;
				border-radius: 4px !important;
				border: 1px solid var(--cw-line) !important;
				background-color: var(--cw-s1) !important;
				color: var(--cw-text) !important;
				cursor: pointer !important;
				user-select: none !important;
				transition: background-color 0.1s ease, color 0.1s ease, border-color 0.1s ease !important;
				line-height: 1.25 !important;
			}
			.cw-grid-minute .cw-tile,
			.cw-grid-hour .cw-tile,
			.cw-grid-day .cw-tile {
				font-family: var(--cw-mono) !important;
				font-variant-numeric: tabular-nums slashed-zero !important;
			}
			.cw-wrap .cw-tile:hover {
				background-color: var(--cw-s3) !important;
				border-color: var(--cw-line-2) !important;
			}
			.cw-field-box.is-any-mode .cw-tile {
				opacity: 0.76;
			}
			.cw-field-box.is-any-mode .cw-tile:hover {
				opacity: 1;
			}
			.cw-wrap .cw-tile.is-selected-minute  { background-color: var(--cw-min-fill)   !important; color: var(--cw-min-ink)   !important; border-color: var(--cw-min-line)   !important; font-weight: 700 !important; opacity: 1 !important; }
			.cw-wrap .cw-tile.is-selected-hour    { background-color: var(--cw-hour-fill)  !important; color: var(--cw-hour-ink)  !important; border-color: var(--cw-hour-line)  !important; font-weight: 700 !important; opacity: 1 !important; }
			.cw-wrap .cw-tile.is-selected-day     { background-color: var(--cw-day-fill)   !important; color: var(--cw-day-ink)   !important; border-color: var(--cw-day-line)   !important; font-weight: 700 !important; opacity: 1 !important; }
			.cw-wrap .cw-tile.is-selected-month   { background-color: var(--cw-month-fill) !important; color: var(--cw-month-ink) !important; border-color: var(--cw-month-line) !important; font-weight: 700 !important; opacity: 1 !important; }
			.cw-wrap .cw-tile.is-selected-weekday { background-color: var(--cw-week-fill)  !important; color: var(--cw-week-ink)  !important; border-color: var(--cw-week-line)  !important; font-weight: 700 !important; opacity: 1 !important; }

			.cw-step-panel {
				display: flex;
				flex-direction: column;
				gap: 10px;
				padding: 2px;
			}
			.cw-step-chips {
				display: flex;
				flex-wrap: wrap;
				gap: 6px;
			}
			.cw-step-input-row {
				display: flex;
				align-items: center;
				gap: 8px;
				font-size: 12px;
				color: var(--cw-text-2);
			}

			/* Command & Note Form Layout */
			.cw-cmd-input-row {
				display: grid;
				grid-template-columns: 1fr auto;
				gap: 8px;
				align-items: center;
			}
			@media (max-width: 560px) {
				.cw-cmd-input-row { grid-template-columns: 1fr; }
			}
			.cw-form-grid {
				display: grid;
				grid-template-columns: 1fr auto;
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
				font-weight: 500;
				color: var(--cw-text-2);
				margin: 0 0 5px 0;
			}

			/* Preview & Expression Panel */
			.cw-preview-panel {
				margin-top: 18px;
				padding: 14px 16px;
				border-radius: 8px;
				background: var(--cw-s2);
				border: 1px solid var(--cw-line);
			}
			.cw-preview-summary-row {
				font-size: 13px;
				margin-bottom: 8px;
			}
			.cw-preview-muted {
				color: var(--cw-text-3);
				font-weight: 500;
				margin-right: 6px;
			}
			.cw-preview-grid {
				display: grid;
				grid-template-columns: 1fr auto;
				gap: 8px;
				align-items: end;
				margin-top: 12px;
				padding-top: 12px;
				border-top: 1px solid var(--cw-line);
			}
			@media (max-width: 640px) {
				.cw-preview-grid { grid-template-columns: 1fr; }
			}
			.cw-preview-grid .cw-btn {
				height: 36px !important;
				min-height: 36px !important;
			}
			.cw-next-runs-list {
				display: flex;
				flex-wrap: wrap;
				gap: 6px;
				margin-top: 6px;
			}
			.cw-run-pill {
				font-size: 12px;
				font-family: var(--cw-mono);
				font-variant-numeric: tabular-nums slashed-zero;
				padding: 2px 9px;
				border-radius: 4px;
				background: var(--cw-s1);
				border: 1px solid var(--cw-line);
				color: var(--cw-text);
			}
			.cw-run-pill.is-warn {
				background: var(--cw-warn-soft);
				border-color: var(--cw-warn-line);
				color: var(--cw-warn-text);
			}

			/* Vantage Left-Accent Alerts */
			.cw-alert {
				margin-top: 10px;
				padding: 9px 12px;
				border-radius: 6px;
				font-size: 12px;
				line-height: 1.5;
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 8px;
				background: var(--cw-s1);
				border: 1px solid var(--cw-line-2);
				border-left-width: 3px;
				color: var(--cw-text);
			}
			.cw-alert-warn {
				border-left-color: var(--cw-warn);
				background: var(--cw-warn-soft);
				border-color: var(--cw-warn-line);
				border-left: 3px solid var(--cw-warn);
				color: var(--cw-text);
			}
			.cw-alert-info {
				border-color: var(--cw-info-line);
				border-left: 3px solid var(--cw-info);
				background: var(--cw-info-soft);
				color: var(--cw-text);
			}
			.cw-alert-ok {
				border-color: var(--cw-ok-line);
				border-left: 3px solid var(--cw-ok);
				background: var(--cw-ok-soft);
				color: var(--cw-text);
			}

			.cw-actions-footer {
				margin-top: 16px;
				padding-top: 14px;
				border-top: 1px solid var(--cw-line);
				display: flex;
				flex-wrap: wrap;
				justify-content: flex-end;
				gap: 8px;
			}

			/* Isolated Modal Scope */
			.cw-modal-p {
				margin: 0 0 10px 0;
				color: var(--cw-text-2);
				font-size: 13px;
				line-height: 1.55;
			}
			.cw-modal-codebox {
				padding: 10px 12px;
				border-radius: 6px;
				background: var(--cw-s2);
				border: 1px solid var(--cw-line);
				margin: 10px 0;
			}
			.cw-modal-note {
				font-weight: 600;
				font-size: 12px;
				color: var(--cw-text);
				margin-bottom: 5px;
			}
			.cw-modal-sched {
				font-size: 13px;
				color: var(--cw-text-2);
				margin-bottom: 6px;
			}
			.cw-modal-meta-row {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 8px;
				margin-bottom: 10px;
			}
			.cw-modal-time {
				font-family: var(--cw-mono);
				font-size: 12px;
				color: var(--cw-text-3);
			}
			.cw-modal-field {
				margin-bottom: 12px;
			}
			.cw-hint-text {
				font-size: 12px;
				color: var(--cw-text-2);
				margin: 6px 0 2px 0;
				line-height: 1.45;
			}
			.cw-model-chips {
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
				margin-top: 6px;
				font-size: 11px;
				color: var(--cw-text-3);
			}
			.cw-key-saved {
				color: var(--cw-ok-text);
				font-weight: 600;
			}
			.cw-key-warn {
				color: var(--cw-warn-text);
				font-weight: 600;
			}
			.cw-modal-foot {
				margin-top: 16px;
				padding-top: 12px;
				border-top: 1px solid var(--cw-line);
				display: flex;
				flex-wrap: wrap;
				justify-content: flex-end;
				gap: 8px;
			}

			.cw-run-status-pill {
				display: inline-flex;
				align-items: center;
				height: 24px;
				padding: 0 10px;
				border-radius: 999px;
				font-size: 12px;
				font-weight: 600;
				border: 1px solid transparent;
			}
			.cw-run-status-ok  { background: var(--cw-ok-soft);   color: var(--cw-ok-text);   border-color: var(--cw-ok-line); }
			.cw-run-status-bg  { background: var(--cw-info-soft); color: var(--cw-info-text); border-color: var(--cw-info-line); }
			.cw-run-status-err { background: var(--cw-err-soft);  color: var(--cw-err-text);  border-color: var(--cw-err-line); }

			.cw-console-label {
				font-size: 12px;
				font-weight: 600;
				color: var(--cw-text-2);
				margin: 10px 0 5px 0;
			}
			.cw-console-label.is-err {
				color: var(--cw-err-text);
			}
			.cw-modal-scope pre.cw-console-pre {
				margin: 0 0 8px 0 !important;
				padding: 10px 12px !important;
				border-radius: 6px !important;
				background: var(--cw-s2) !important;
				border: 1px solid var(--cw-line) !important;
				color: var(--cw-text) !important;
				font-family: var(--cw-mono) !important;
				font-variant-numeric: tabular-nums slashed-zero !important;
				font-size: 12px !important;
				line-height: 1.5 !important;
				max-height: 280px !important;
				overflow: auto !important;
				white-space: pre-wrap !important;
				word-break: break-all !important;
				text-shadow: none !important;
			}
			.cw-modal-scope pre.cw-console-pre.is-err {
				background: var(--cw-err-soft) !important;
				border-color: var(--cw-err-line) !important;
				color: var(--cw-err-text) !important;
			}
			.cw-console-empty {
				padding: 14px;
				text-align: center;
				font-size: 12px;
				color: var(--cw-text-3);
				background: var(--cw-s2);
				border: 1px dashed var(--cw-line-2);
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

		if (total === 0) {
			dom.content(container, [
				E('div', { 'class': 'cw-empty' }, [
					_('No scheduled tasks configured yet. Use the visual configurator below to add your first task.')
				])
			]);
			return;
		}

		const rows = this.tasks.map(function(task) {
			const isEditing = self.editingTaskId === task.id;
			const runKey = self._taskRunKey(task);
			const isRunning = self.runningKeys && self.runningKeys.has(runKey);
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

			const rowCls = ['cw-task-row'];
			if (!task.enabled) rowCls.push('is-paused');
			if (isEditing) rowCls.push('is-editing-row');

			const runBtnAttrs = {
				'type': 'button',
				'class': 'cw-btn cw-btn-sm cw-btn-run',
				'title': _('Execute this task command immediately'),
				'click': function() { self.handleRunCommand(task.command, task.note, runKey); }
			};
			if (isRunning)
				runBtnAttrs.disabled = 'disabled';

			return E('tr', { 'class': rowCls.join(' ') }, [
				E('td', { 'style': 'width:96px' }, [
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
				E('td', {}, [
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
				E('td', {}, [
					task.note ? E('div', { 'class': 'cw-task-note' }, [ task.note ]) : '',
					E('code', { 'class': 'cw-cmd-code' }, [ task.command ]),
					lastRunNode
				]),
				E('td', { 'style': 'width:206px;text-align:right;' }, [
					E('div', { 'class': 'cw-row-actions' }, [
						E('button', runBtnAttrs, [ isRunning ? _('Running...') : _('Run') ]),
						E('button', {
							'type': 'button',
							'class': 'cw-btn cw-btn-sm ' + (isEditing ? 'cw-btn-primary' : 'cw-btn-accent'),
							'click': function() { self.startEditTask(task); }
						}, [ isEditing ? _('Editing') : _('Edit') ]),
						E('button', {
							'type': 'button',
							'class': 'cw-btn cw-btn-sm cw-btn-danger',
							'click': function() { self.confirmDeleteTask(task); }
						}, [ _('Delete') ])
					])
				])
			]);
		});

		dom.content(container, [
			E('div', { 'class': 'cw-table-wrap' }, [
				E('table', { 'class': 'cw-task-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, [ _('Status') ]),
							E('th', {}, [ _('Schedule & Expression') ]),
							E('th', {}, [ _('Task Note & Command') ]),
							E('th', { 'style': 'text-align:right;' }, [ _('Actions') ])
						])
					]),
					E('tbody', {}, rows)
				])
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
			E('div', { 'class': 'cw-modal-scope' }, [
				E('p', { 'class': 'cw-modal-p' }, [ _('Are you sure you want to delete this scheduled task?') ]),
				E('div', { 'class': 'cw-modal-codebox' }, [
					task.note ? E('div', { 'class': 'cw-modal-note' }, [ task.note ]) : '',
					E('div', { 'class': 'cw-modal-sched' }, [ human ]),
					E('code', { 'class': 'cw-cmd-code' }, [ task.rawExpr + ' ' + task.command ])
				]),
				E('div', { 'class': 'cw-modal-foot' }, [
					E('button', {
						'type': 'button',
						'class': 'cw-btn',
						'click': ui.hideModal
					}, [ _('Cancel') ]),
					E('button', {
						'type': 'button',
						'class': 'cw-btn cw-btn-danger-solid',
						'click': function() {
							ui.hideModal();
							self.executeDeleteTask(task);
						}
					}, [ _('Confirm Delete') ])
				])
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
			'class': 'cw-textarea cw-input-mono',
			'spellcheck': 'false'
		}, [ this.serializeRawLines() ]);

		ui.showModal(_('Edit Raw Crontab File (/etc/crontabs/root)'), [
			E('div', { 'class': 'cw-modal-scope' }, [
				E('p', { 'class': 'cw-modal-p' }, [
					_('Directly view or edit /etc/crontabs/root. Environment variables and comments are preserved.')
				]),
				ta,
				E('div', { 'class': 'cw-modal-foot' }, [
					E('button', {
						'type': 'button',
						'class': 'cw-btn',
						'click': ui.hideModal
					}, [ _('Cancel') ]),
					E('button', {
						'type': 'button',
						'class': 'cw-btn cw-btn-primary',
						'click': function() {
							const val = (ta.value || '').replace(/\r\n/g, '\n');
							ui.hideModal();
							self.exitEditMode(true);
							self.parseCrontabContent(val);
							self.saveLinesAndReload(_('Crontab file saved'));
						}
					}, [ _('Save File') ])
				])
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
		const headTools = this._el('cw_editor_head_tools');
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
				E('span', { 'class': 'cw-pill-stat is-edit' }, [ '#' + (this.editingTaskId + 1) ])
			] : [
				E('span', {}, [ _('Create Scheduled Task') ])
			]);
		}

		if (headTools) {
			dom.content(headTools, isEdit ? [
				E('button', {
					'type': 'button',
					'class': 'cw-btn cw-btn-sm',
					'click': function() { self.exitEditMode(true); }
				}, [ _('Cancel Edit') ])
			] : []);
		}

		if (footerBox) {
			if (isEdit) {
				dom.content(footerBox, [
					E('button', {
						'type': 'button',
						'class': 'cw-btn cw-btn-primary',
						'click': function() { self.handleSubmitTask(false); }
					}, [ _('Save Changes') ]),
					E('button', {
						'type': 'button',
						'class': 'cw-btn cw-btn-accent',
						'click': function() { self.handleSubmitTask(true); }
					}, [ _('Save as New Task') ]),
					E('button', {
						'type': 'button',
						'class': 'cw-btn',
						'click': function() { self.exitEditMode(true); }
					}, [ _('Cancel Edit') ])
				]);
			} else {
				dom.content(footerBox, [
					E('button', {
						'type': 'button',
						'class': 'cw-btn cw-btn-primary',
						'click': function() { self.handleSubmitTask(true); }
					}, [ _('Add Scheduled Task') ]),
					E('button', {
						'type': 'button',
						'class': 'cw-btn',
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

		const syncExprPill = function() {
			const pill = box.querySelector('.cw-field-expr-pill');
			if (!pill) return;
			const curExpr = self.fieldStateToExpr(key);
			pill.textContent = curExpr;
			pill.className = 'cw-field-expr-pill' + (curExpr !== '*' ? (' is-active-' + key) : '');
		};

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
						'class': 'cw-input cw-input-num',
						'min': '1',
						'max': String(meta.max),
						'value': String(st.step),
						'input': function(ev) {
							const v = parseInt(ev.target.value, 10);
							if (!isNaN(v) && v >= 1 && v <= meta.max) {
								st.step = v;
								self.updatePreview();
								syncExprPill();
							}
						}
					}),
					E('span', {}, [ stepUnits[key] ])
				])
			]);
		} else if (st.mode === 'custom') {
			bodyContent = E('div', { 'class': 'cw-step-panel' }, [
				E('div', { 'style': 'font-size:12px;color:var(--cw-text-3);' }, [ _('Advanced field expression:') ]),
				E('input', {
					'type': 'text',
					'class': 'cw-input cw-input-mono',
					'value': st.custom,
					'input': function(ev) {
						st.custom = ev.target.value;
						self.updatePreview();
						syncExprPill();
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
				E('span', { 'class': 'cw-field-title-wrap' }, [
					E('span', { 'class': 'cw-field-dot cw-field-dot-' + key }),
					E('span', {}, [ titles[key] ])
				]),
				E('span', { 'class': 'cw-field-expr-pill' + (expr !== '*' ? (' is-active-' + key) : '') }, [ expr ])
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
					E('div', { 'class': 'cw-alert cw-alert-info', 'style': 'margin-top:0;margin-bottom:14px;' }, [
						E('span', {}, [ _('Special trigger "%s" is selected (runs once at system boot).').format(this.specialMode) ]),
						E('button', {
							'type': 'button',
							'class': 'cw-btn cw-btn-sm cw-btn-accent',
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
					alerts.push(E('div', { 'class': 'cw-alert cw-alert-warn' }, [
						E('span', {}, [ _('Warning: The selected day and month combination never occurs (e.g. Feb 31). This task will never run.') ])
					]));
				}
			}
		}

		if (!this.specialMode) {
			if (m === '*' && h !== '*') {
				alerts.push(E('div', { 'class': 'cw-alert cw-alert-warn' }, [
					E('span', {}, [ _('Notice: Minute is set to Every (*), so the command will execute 60 times (once every minute) during the selected hour(s).') ]),
					E('button', {
						'type': 'button',
						'class': 'cw-btn cw-btn-sm cw-btn-accent',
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
				alerts.push(E('div', { 'class': 'cw-alert cw-alert-info' }, [
					E('span', {}, [ _('Tip: When both Day of Month and Day of Week are restricted, standard Cron triggers when EITHER condition matches (OR logic).') ])
				]));
			}

			if (/\breboot\b/.test(command)) {
				if (m === '*' || /^\*\/\d+$/.test(m)) {
					alerts.push(E('div', { 'class': 'cw-alert cw-alert-warn' }, [
						E('span', {}, [ _('Warning: Running a reboot command every minute or every few minutes may put the router into a reboot loop!') ])
					]));
				} else if (command === 'reboot') {
					alerts.push(E('div', { 'class': 'cw-alert cw-alert-info' }, [
						E('span', {}, [ _('Tip: On routers without a hardware RTC clock, bare "reboot" in cron can cause a boot loop. Adding sleep and updating /etc/banner prevents this.') ]),
						E('button', {
							'type': 'button',
							'class': 'cw-btn cw-btn-sm cw-btn-accent',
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

		const root = E('div', { 'class': 'cw-wrap' }, [
			E('div', { 'class': 'cw-page-head' }, [
				E('h2', { 'class': 'cw-page-title' }, [ _('Scheduled Tasks') ]),
				E('p', { 'class': 'cw-page-desc' }, [
					_('This is the system crontab in which scheduled tasks can be defined. Visually manage, edit, and run tasks below, or edit the raw crontab file directly.')
				])
			]),

			/* Section 1: Visual Task List */
			E('div', { 'class': 'cw-card' }, [
				E('div', { 'class': 'cw-section-head' }, [
					E('div', { 'class': 'cw-section-title' }, [
						E('span', {}, [ _('Configured Scheduled Tasks') ]),
						E('span', { 'id': 'cw_tasks_stats', 'style': 'display:inline-flex;gap:6px;flex-wrap:wrap;' })
					]),
					E('div', { 'class': 'cw-toolbar' }, [
						E('button', {
							'type': 'button',
							'class': 'cw-btn cw-btn-primary',
							'click': function() {
								self.exitEditMode(true);
								const editor = self._el('cw_editor_card');
								if (editor && editor.scrollIntoView)
									editor.scrollIntoView({ behavior: 'smooth', block: 'start' });
							}
						}, [ _('+ New Task') ]),
						E('button', {
							'type': 'button',
							'class': 'cw-btn',
							'click': function() { self.openRawModal(); }
						}, [ _('Edit Raw Crontab') ]),
						E('button', {
							'type': 'button',
							'class': 'cw-btn',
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
				E('div', { 'id': 'cw_tasks_body' })
			]),

			/* Section 2: Interactive Visual Configurator */
			E('div', { 'id': 'cw_editor_card', 'class': 'cw-card' }, [
				E('div', { 'class': 'cw-section-head' }, [
					E('div', { 'id': 'cw_editor_title', 'class': 'cw-section-title' }, [
						E('span', {}, [ _('Create Scheduled Task') ])
					]),
					E('div', { 'id': 'cw_editor_head_tools', 'class': 'cw-toolbar' })
				]),

				/* Smart Natural Language & Online AI Generator */
				E('div', { 'class': 'cw-nl-box' }, [
					E('div', { 'class': 'cw-nl-head' }, [
						E('div', { 'class': 'cw-nl-title' }, [
							E('span', {}, [ _('Smart Natural Language Generator') ]),
							E('span', { 'id': 'cw_ai_status_badge', 'class': 'cw-pill-stat' })
						]),
						E('button', {
							'type': 'button',
							'class': 'cw-btn cw-btn-sm',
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
							'class': 'cw-input',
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
							'class': 'cw-btn cw-btn-ai',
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
						'class': 'cw-adv-toggle',
						'click': function() { self.toggleAdvancedDrawer(); }
					}, [ _('Advanced Time Tuning ▾') ])
				]),
				E('div', { 'id': 'cw_preset_bar', 'class': 'cw-chip-bar' }, [
					E('span', { 'class': 'cw-chip-bar-title' }, [ _('Quick Presets:') ])
				].concat(presetButtons)),

				E('div', { 'id': 'cw_special_banner', 'style': 'display:none;' }),

				E('div', { 'id': 'cw_advanced_drawer', 'style': 'display:none;' }, [
					E('div', { 'class': 'cw-adv-hint' }, [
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

				/* Step 2 */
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
							'class': 'cw-input cw-input-mono',
							'placeholder': _('Enter shell command or script path, e.g. /usr/bin/backup.sh or ifup wan'),
							'input': function() { self.updatePreview(); }
						}),
						E('button', {
							'id': 'cw_test_run_btn',
							'type': 'button',
							'class': 'cw-btn cw-btn-run',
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
							'class': 'cw-input',
							'placeholder': _('Optional remark to identify what this task does')
						})
					]),
					E('label', { 'class': 'cw-check-label' }, [
						E('input', { 'id': 'cw_enable_checkbox', 'class': 'cw-check', 'type': 'checkbox', 'checked': true }),
						E('span', {}, [ _('Enable this task') ])
					])
				]),

				/* Step 3 */
				E('div', { 'class': 'cw-preview-panel' }, [
					E('div', { 'class': 'cw-step-label', 'style': 'margin-top:0;' }, [
						E('span', {}, [ _('3. Schedule Preview & Expression') ])
					]),
					E('div', { 'id': 'cw_preview_badges', 'style': 'margin-bottom:8px;' }),
					E('div', { 'class': 'cw-preview-summary-row' }, [
						E('span', { 'class': 'cw-preview-muted' }, [ _('Rule Summary:') ]),
						E('span', { 'id': 'cw_preview_human', 'style': 'font-weight:600;' })
					]),
					E('div', {}, [
						E('span', { 'class': 'cw-preview-muted', 'style': 'font-size:12px;' }, [ _('Upcoming Executions:') ]),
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
								'class': 'cw-input cw-input-mono',
								'value': '0 4 * * *',
								'input': function(ev) { self.handleExprManualInput(ev.target.value); }
							})
						]),
						E('div', {}, [
							E('button', {
								'type': 'button',
								'class': 'cw-btn',
								'click': function() { self.handleCopyExpression(); }
							}, [ _('Copy Cron Line') ])
						])
					])
				]),

				E('div', { 'id': 'cw_editor_footer', 'class': 'cw-actions-footer' })
			])
		]);

		this.rootEl = root;
		this.renderTasksSection();
		this.syncEditorHeader();
		this.renderAllFieldCards();
		this.updatePreview();
		this.syncAiStatusUI();

		return root;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});

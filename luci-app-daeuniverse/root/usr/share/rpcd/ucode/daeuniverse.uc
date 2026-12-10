#!/usr/bin/ucode

'use strict';

// Keep rpcd argument schemas and request defaults at the transport boundary.
import {
	get_status,
	get_cores,
	prepare_core_switch,
	validate_config,
	run_service,
	get_log,
	clear_log
} from 'daeuniverse_runtime';
import {
	save_config,
	get_dashboard_info,
	download_dashboard,
	download_status,
	switch_dashboard_api
} from 'daeuniverse_management';
let layout_module;

function call_layout(method, mode) {
	try {
		if (!layout_module) {
			let initialize = loadstring("import { get_honk_layout, convert_honk_layout } from 'daeuniverse_layout'; return { get_honk_layout, convert_honk_layout };");
			layout_module = initialize();
		}
	} catch (e) {
		return { success: false, supported: false, code: "layout_unavailable",
			message: "Unable to load configuration layout support: " + e.message };
	}
	return layout_module[method](mode);
};

return {
	"luci.daeuniverse": {
		status: {
			call: get_status
		},

		get_cores: {
			call: get_cores
		},

		prepare_core_switch: {
			args: { core: "string" },
			call: function(req) {
				let c = req.args ? req.args.core : "honk";
				return prepare_core_switch(c);
			}
		},

		validate_config: {
			args: { core: "string" },
			call: function(req) {
				return validate_config(req.args ? req.args.core : null);
			}
		},

		reload: {
			call: function(req) {
				return run_service("hot_reload");
			}
		},

		restart: {
			call: function(req) {
				return run_service("restart");
			}
		},

		get_log: {
			call: get_log
		},

		get_honk_layout: {
			call: function(req) {
				return call_layout("get_honk_layout");
			}
		},

		convert_honk_layout: {
			args: { mode: "string" },
			call: function(req) {
				return call_layout("convert_honk_layout", req.args ? req.args.mode : null);
			}
		},

		save_config: {
			args: { core: "string", files: [] },
			call: function(req) {
				return save_config(req.args ? req.args.core : null, req.args ? req.args.files : null);
			}
		},

		clear_log: {
			call: clear_log
		},

		get_dashboard_info: {
			args: { type: "string" },
			call: function(req) {
				return get_dashboard_info((req && req.args) ? req.args.type : null);
			}
		},

		download_dashboard: {
			args: { url: "string", type: "string" },
			call: function(req) {
				return download_dashboard((req && req.args) ? req.args.type : null, (req && req.args) ? req.args.url : null);
			}
		},

		download_status: {
			args: { task_id: "string" },
			call: function(req) {
				return download_status(req && req.args ? req.args.task_id : null);
			}
		},

		switch_dashboard_api: {
			args: { type: "string", defer_apply: true, core: "string", ui_dir: "string" },
			call: function(req) {
				let t = req.args ? req.args.type : "none";
				let defer_apply = !!(req.args && req.args.defer_apply);
				return switch_dashboard_api(t, defer_apply, req.args ? req.args.core : null, req.args ? req.args.ui_dir : null);
			}
		}
	}
};

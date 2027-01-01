/* KWall Static View Bundle: global_backup_0 (browser-cached, named context) */
var __KWL_C_global_backup_0 = (window.kwlPopCtx ? window.kwlPopCtx('global_backup_0') : ((window.__KWL_Q && window.__KWL_Q.global_backup_0 && window.__KWL_Q.global_backup_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
var pwStagedToken = "";
	var lastSummary = null;

	function pwBkEsc(s) {
		return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
			return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
		});
	}

	function pwFmtBkSize(b) {
		b = Number(b) || 0;
		if (b >= 1048576) return (b / 1048576).toFixed(1) + " MB";
		if (b >= 1024) return (b / 1024).toFixed(1) + " KB";
		return b + " B";
	}

	function pwGetSelectedExportMods() {
		var out = [];
		document.querySelectorAll(".pw-exp-mod:checked").forEach(function(el) { out.push(el.value); });
		return out.length ? out.join(",") : "all";
	}

	function pwGetSelectedRestoreMods() {
		var out = [];
		document.querySelectorAll(".pw-res-mod:checked").forEach(function(el) { out.push(el.value); });
		return out.join(",");
	}

	function pwToggleBkExportOpts() {
		var box = document.getElementById("pw_bk_export_opts");
		if (box) box.style.display = (box.style.display === "none") ? "block" : "none";
	}

	function pwEnsureUploadModalInBody() {
		var modal = document.getElementById("upload-modal");
		if (modal && modal.parentNode && modal.parentNode !== document.body) {
			document.body.appendChild(modal);
		}
		return modal;
	}

	function pwOpenStagedRestoreModal(titleText, stageToken, summary) {
		if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
		var modal = pwEnsureUploadModalInBody();
		pwStagedToken = stageToken || "";
		var ttl = document.getElementById("pw_restore_modal_title");
		if (ttl) ttl.textContent = titleText || "" + _kwlT("Restore Backup File") + "";
		var fbox = document.getElementById("pw_restore_file_box");
		if (fbox) fbox.style.display = stageToken ? "none" : "";
		pwRenderRestoreSummary(summary);
		if (modal) modal.classList.add("is-open");
	}

	function pwRenderRestoreSummary(s) {
		lastSummary = s || null;
		var sbox = document.getElementById("pw_restore_summary_box");
		if (!sbox || !s) return;
		sbox.style.display = "block";
		var badges = [];
		if (s.version) badges.push('<span class="pw-pill pw-pill-slate">v' + pwBkEsc(s.version) + '</span>');
		var mCnt = (typeof s.manual_nodes_count === "number") ? s.manual_nodes_count : (s.nodes_count || 0);
		var subNCnt = (typeof s.sub_nodes_count === "number") ? s.sub_nodes_count : 0;
		badges.push('<span class="pw-pill pw-pill-blue">' + _kwlT("Manual Nodes") + ': ' + mCnt + ' · ' + _kwlT("Subscriptions") + ': ' + (s.subs_count || 0) + (subNCnt > 0 ? (' (' + subNCnt + ' ' + _kwlT("Nodes") + ')') : '') + '</span>');
		badges.push('<span class="pw-pill pw-pill-green">' + _kwlT("Shunt Rules") + ': ' + (s.shunt_rules_count || 0) + (s.acl_count ? (' · ' + _kwlT("Device Rules") + ': ' + s.acl_count) : '') + '</span>');
		if (s.has_server) badges.push('<span class="pw-pill pw-pill-purple">' + _kwlT("Server-Side") + '</span>');
		if (s.is_redacted) badges.push('<span class="pw-pill pw-pill-amber">🛡 ' + _kwlT("Redacted Backup") + '</span>');

		var diffHtml = "";
		if (s.diff) {
			var d = s.diff;
			var dRows = [];
			if ((s.nodes_count || 0) > 0 || (d.cur_nodes || 0) > 0) {
				dRows.push('<span>' + _kwlT("Nodes") + ': <b>+' + (d.nodes_added || 0) + '</b> / <span style="opacity:0.8;">-' + (d.nodes_removed || 0) + '</span> (' + _kwlT("unchanged") + ' ' + (d.nodes_kept || 0) + ')</span>');
			}
			if ((s.subs_count || 0) > 0 || (d.cur_subs || 0) > 0) {
				dRows.push('<span>' + _kwlT("Subscriptions") + ': <b>+' + (d.subs_added || 0) + '</b> / <span style="opacity:0.8;">-' + (d.subs_removed || 0) + '</span></span>');
			}
			if ((s.shunt_rules_count || 0) > 0 || (d.cur_shunt || 0) > 0) {
				dRows.push('<span>' + _kwlT("Shunt Channels") + ': <b>+' + (d.shunt_added || 0) + '</b> / <span style="opacity:0.8;">-' + (d.shunt_removed || 0) + '</span></span>');
			}
			if (s.has_rule_files || (d.cur_rule_lines || 0) > 0) {
				var deltaLines = (d.bk_rule_lines || 0) - (d.cur_rule_lines || 0);
				var deltaStr = (deltaLines >= 0 ? ("+" + deltaLines) : String(deltaLines));
				dRows.push('<span>' + _kwlT("Custom Rule Lines") + ': ' + (d.cur_rule_lines || 0) + ' → <b>' + (d.bk_rule_lines || 0) + '</b> (' + deltaStr + ')</span>');
			}
			if (dRows.length > 0) {
				diffHtml = '<div style="margin-top:7px;padding-top:7px;border-top:1px dashed rgba(127,127,127,0.22);font-size:11.5px;display:flex;flex-wrap:wrap;gap:6px 14px;">'
					+ '<span style="font-weight:700;opacity:0.82;">' + _kwlT("Preview Diff vs Current") + ':</span> '
					+ dRows.join(" · ")
					+ '</div>';
			}
			if (Array.isArray(s.diff_items) && s.diff_items.length > 0) {
				var itemPills = s.diff_items.map(function(it) {
					var pCls = (it.op === "add") ? "pw-pill-green" : ((it.op === "del") ? "pw-pill-red" : "pw-pill-amber");
					var sym = (it.op === "add") ? "+" : ((it.op === "del") ? "−" : "~");
					return '<span class="pw-pill ' + pCls + '" style="font-size:10.5px;">' + sym + ' ' + pwBkEsc(it.cat) + ': ' + pwBkEsc(it.label) + '</span>';
				}).join("");
				diffHtml += '<div style="margin-top:5px;display:flex;flex-wrap:wrap;gap:4px 6px;">' + itemPills + '</div>';
			}
		}
		var redactWarn = s.is_redacted
			? '<div style="margin-top:6px;color:#d97706;font-size:11.5px;font-weight:600;">⚠ ' + _kwlT("This archive is a redacted export (passwords & subscription URLs were stripped). Restore Shunt/DNS rules only, or choose Merge mode.") + '</div>'
			: '';
		var uciErrHtml = (s.uci_valid === false)
			? '<div style="margin-top:7px;padding:6px 9px;border-radius:6px;background:rgba(217,83,79,0.13);color:#c5221f;font-size:12px;font-weight:600;">⛔ ' + _kwlT("UCI Syntax Pre-Check Failed (current config untouched):") + ' <code>' + pwBkEsc(s.uci_error || "Parse error") + '</code></div>'
			: '';
		sbox.innerHTML = '<div style="display:flex;flex-wrap:wrap;gap:6px;align-items:center;">' + badges.join(" ") + '</div>' + diffHtml + redactWarn + uciErrHtml;
		var upBtn = document.getElementById("upload-btn");
		if (upBtn) upBtn.disabled = (s.uci_valid === false);

		document.querySelectorAll(".pw-res-mod").forEach(function(chk) {
			if (chk.value === "manual_nodes") chk.checked = ((typeof s.manual_nodes_count === "number") ? s.manual_nodes_count : (s.nodes_count || 0)) > 0;
			else if (chk.value === "subscriptions") chk.checked = ((s.subs_count || 0) + (s.sub_nodes_count || 0)) > 0;
			else if (chk.value === "shunt_rules") chk.checked = ((s.shunt_rules_count || 0) + (s.acl_count || 0)) > 0 || !!s.has_rule_files;
			else if (chk.value === "dns_system") chk.checked = !!s.has_dns_system;
			else if (chk.value === "server") chk.checked = !!s.has_server;
		});
	}

	function show_upload_win() {
		var modal = pwEnsureUploadModalInBody();
		pwStagedToken = "";
		var ttl = document.getElementById("pw_restore_modal_title");
		if (ttl) ttl.textContent = "" + _kwlT("Restore Backup File") + "";
		var fbox = document.getElementById("pw_restore_file_box");
		if (fbox) fbox.style.display = "";
		document.getElementById("pw_restore_summary_box").style.display = "none";
		if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
		if (modal) {
			modal.classList.add("is-open");
			var f = document.getElementById("ulfile");
			if (f) { f.value = ""; f.focus(); }
		}
	}

	function close_upload_win() {
		pwStagedToken = "";
		var f = document.getElementById("ulfile");
		if (f) f.value = "";
		var modal = document.getElementById("upload-modal");
		if (modal) modal.classList.remove("is-open");
	}

	document.addEventListener("keydown", function(ev) {
		if (ev.key === "Escape") {
			var modal = document.getElementById("upload-modal");
			if (modal && modal.classList.contains("is-open")) close_upload_win();
		}
	});

	function arrayBufferToBase64(buffer) {
		var binary = '';
		var bytes = new Uint8Array(buffer);
		for (var i = 0; i < bytes.byteLength; i++) binary += String.fromCharCode(bytes[i]);
		return btoa(binary);
	}

	async function pwInspectSelectedFile() {
		var fileInput = document.getElementById("ulfile");
		var file = fileInput && fileInput.files && fileInput.files[0];
		if (!file) return;
		if (!/\.tar\.gz$/i.test(file.name)) {
			alert("" + _kwlT("Invalid file type. Please upload a .tar.gz file.") + "");
			fileInput.value = "";
			return;
		}
		var btn = document.getElementById("upload-btn");
		if (btn) btn.disabled = true;
		var chunkSize = 65536;
		var totalChunks = Math.max(1, Math.ceil(file.size / chunkSize));
		var uploadId = "";
		try {
			for (var idx = 0; idx < totalChunks; idx++) {
				var slice = file.slice(idx * chunkSize, Math.min(file.size, (idx + 1) * chunkSize));
				var buf = await slice.arrayBuffer();
				var fd = new FormData();
				fd.append("filename", file.name);
				fd.append("chunk", arrayBufferToBase64(buf));
				fd.append("chunk_index", idx);
				fd.append("total_chunks", totalChunks);
				if (uploadId) fd.append("upload_id", uploadId);
				var resp = await fetch('' + __KWL_C_global_backup_0.V.url_inspect_backup + '', { method: "POST", body: fd });
				var res = await resp.json();
				if (res && res.stage_token) uploadId = res.stage_token;
				if (res.status === "chunk") continue;
				if (res.status === "ready") {
					pwStagedToken = res.stage_token || uploadId;
					pwRenderRestoreSummary(res.summary);
					break;
				} else {
					alert((res && res.message) || "" + _kwlT("Backup inspection failed.") + "");
					fileInput.value = "";
					break;
				}
			}
		} catch (e) {
			alert(e.message || "" + _kwlT("Error") + "");
		} finally {
			if (btn) btn.disabled = !!(lastSummary && lastSummary.uci_valid === false);
		}
	}

	function do_upload() {
		var mods = pwGetSelectedRestoreMods();
		if (!mods) {
			alert("" + _kwlT("Select at least one module to restore.") + "");
			return;
		}
		if (!pwStagedToken) {
			alert("" + _kwlT("Please select a backup file first.") + "");
			return;
		}
		var nmEl = document.querySelector('input[name="pw_res_node_mode"]:checked');
		var nodeMode = nmEl ? nmEl.value : "replace";
		var btn = document.getElementById("upload-btn");
		if (btn) { btn.disabled = true; btn.value = "" + _kwlT("Restoring...") + ""; }
		var fd = new FormData();
		fd.append("stage_token", pwStagedToken);
		fd.append("mods", mods);
		fd.append("node_mode", nodeMode);
		fetch('' + __KWL_C_global_backup_0.V.url_restore_backup + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.status === "success") {
					close_upload_win();
					var extraNote = "";
					if (res.report) {
						if (Array.isArray(res.report.skipped_empty_cats) && res.report.skipped_empty_cats.length > 0) {
							extraNote += " · " + _kwlT("Preserved non-empty local modules for empty archive sections") + "";
						}
						if (res.report.repairs && res.report.repairs.global_node) {
							extraNote += " · " + _kwlT("Auto-repaired dangling active node") + " → " + res.report.repairs.global_node.to;
						}
					}
					if (window.pwToast) window.pwToast("" + _kwlT("Backup restored successfully! KWall is reloading in the background.") + "" + extraNote, "ok");
					window.location.href = '' + __KWL_C_global_backup_0.V.url_settings + '';
				} else {
					throw new Error((res && res.message) || "" + _kwlT("Restore failed") + "");
				}
			})
			.catch(function(e) {
				if (window.pwToast) window.pwToast(e.message, "err"); else alert(e.message);
				if (btn) { btn.disabled = false; btn.value = "" + _kwlT("Start Restore") + ""; }
			});
	}

	function dl_backup(btn) {
		var mods = pwGetSelectedExportMods();
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("mods", mods);
		var redChk = document.getElementById("pw_exp_redact_chk");
		if (redChk && redChk.checked) fd.append("redact", "1");
		fetch('' + __KWL_C_global_backup_0.V.url_create_backup + '', { method: 'POST', body: fd })
			.then(function(response) {
				if (!response.ok) {
					return response.json().then(function(j) { throw new Error((j && j.message) || "" + _kwlT("Backup failed!") + ""); });
				}
				var filename = response.headers.get("X-Backup-Filename") || "kwall-backup.tar.gz";
				return response.blob().then(function(blob) { return { blob: blob, filename: filename }; });
			})
			.then(function(result) {
				var url = window.URL.createObjectURL(result.blob);
				var a = document.createElement("a");
				a.href = url;
				a.download = result.filename;
				document.body.appendChild(a);
				a.click();
				a.remove();
				window.URL.revokeObjectURL(url);
			})
			.catch(function(err) { if (window.pwToast) window.pwToast(err.message, "err"); else alert(err.message); })
			.finally(function() { if (btn) btn.disabled = false; });
	}

	function dl_redacted_diagnostics(btn) {
		if (btn) btn.disabled = true;
		fetch('' + __KWL_C_global_backup_0.V.url_export_diagnostics + '', { method: 'POST' })
		.then(function(response) {
			if (!response.ok) throw new Error("" + _kwlT("Failed to generate diagnostics package!") + "");
			var filename = response.headers.get("X-Backup-Filename") || "kwall-diagnostics.tar.gz";
			return response.blob().then(function(blob) { return { blob: blob, filename: filename }; });
		})
		.then(function(result) {
			var url = window.URL.createObjectURL(result.blob);
			var a = document.createElement("a");
			a.href = url;
			a.download = result.filename;
			document.body.appendChild(a);
			a.click();
			a.remove();
			window.URL.revokeObjectURL(url);
		})
		.catch(function(err) { if (window.pwToast) window.pwToast(err.message, "err"); else alert(err.message); })
		.finally(function() { if (btn) btn.disabled = false; });
	}

	function pwRenderSnapshots(list) {
		var box = document.getElementById("pw_snap_list_box");
		if (!box) return;
		if (!list || !list.length) {
			box.innerHTML = '<div style="font-size:12px;opacity:0.65;">' + _kwlT("No local snapshots yet. Snapshots are created automatically before restore/reset or via the button above.") + '</div>';
			return;
		}
		var reasonMap = {
			manual: "" + _kwlT("Manual") + "",
			pre_restore: "" + _kwlT("Pre-Restore") + "",
			pre_reset_client: "" + _kwlT("Pre-Reset") + "",
			pre_reset_server: "" + _kwlT("Pre-Reset") + "",
			pre_clear_nodes: "" + _kwlT("Pre-Clear") + "",
			pre_dedup: "" + _kwlT("Pre-Dedup") + ""
		};
		box.innerHTML = list.map(function(s) {
			var rlbl = reasonMap[s.reason] || s.reason;
			return '<div class="pw-snap-item">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:7px;">'
				+ '<b>' + pwBkEsc(s.date_str) + '</b>'
				+ '<span class="pw-pill pw-pill-slate" style="font-size:11px;">' + pwBkEsc(rlbl) + '</span>'
				+ '<span style="opacity:0.68;font-size:11.5px;">' + pwFmtBkSize(s.size) + '</span>'
				+ '</div>'
				+ '<div style="display:inline-flex;gap:6px;">'
				+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:1px 9px;font-size:12px;" data-sn="' + pwBkEsc(s.name) + '" onclick="pwStageSnapshot(this.getAttribute(\'data-sn\'))">' + _kwlT("Restore…") + '</button>'
				+ '<button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;padding:1px 8px;font-size:12px;" data-sn="' + pwBkEsc(s.name) + '" onclick="pwDeleteSnapshot(this.getAttribute(\'data-sn\'))">×</button>'
				+ '</div></div>';
		}).join("");
	}

	var pwWdLoaded = false;
	function pwAppendWdFormCreds(fd) {
		var u = document.getElementById("pw_wd_url");
		var d = document.getElementById("pw_wd_dir");
		var usr = document.getElementById("pw_wd_user");
		var pwd = document.getElementById("pw_wd_pass");
		if (u && u.value.trim()) fd.append("webdav_url", u.value.trim());
		if (d && d.value.trim()) fd.append("webdav_dir", d.value.trim());
		if (usr && usr.value.trim()) fd.append("webdav_user", usr.value.trim());
		if (pwd && pwd.value) fd.append("webdav_password", pwd.value);
	}

	function pwLoadWebdavConfig() {
		XHR.get('' + __KWL_C_global_backup_0.V.url_webdav_action + '', { act: "get_config" }, function(x, res) {
			if (!x || x.status !== 200 || !res || !res.ok) return;
			pwWdLoaded = true;
			var u = document.getElementById("pw_wd_url");
			var d = document.getElementById("pw_wd_dir");
			var usr = document.getElementById("pw_wd_user");
			var pwd = document.getElementById("pw_wd_pass");
			var pill = document.getElementById("pw_wd_status_pill");
			if (u) u.value = res.webdav_url || "";
			if (d) d.value = res.webdav_dir || "KWall_Backup";
			if (usr) usr.value = res.webdav_user || "";
			if (pwd && res.has_password) {
				pwd.value = "";
				pwd.placeholder = "" + _kwlT("Saved (leave blank to keep existing)") + "";
			}
			if (pill && res.webdav_url) {
				pill.style.display = "inline-flex";
				pill.className = "pw-pill pw-pill-green";
				pill.textContent = "✓ " + (res.webdav_dir || "KWall_Backup");
			}
		});
	}

	window.pwToggleWebdavCfg = function() {
		var box = document.getElementById("pw_wd_cfg_box");
		if (!box) return;
		if (!pwWdLoaded) pwLoadWebdavConfig();
		box.style.display = (box.style.display === "none") ? "block" : "none";
	};

	window.pwRenderCloudBackups = function(list) {
		var box = document.getElementById("pw_wd_cloud_list");
		if (!box) return;
		box.style.display = "flex";
		if (!list || !list.length) {
			box.innerHTML = '<div style="font-size:12px;opacity:0.7;">' + _kwlT("No cloud backup archives found in this WebDAV directory yet.") + '</div>';
			return;
		}
		box.innerHTML = list.map(function(it) {
			return '<div class="pw-snap-item">'
				+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:7px;">'
				+ '<b>☁ ' + pwBkEsc(it.name) + '</b>'
				+ (it.size > 0 ? ('<span style="opacity:0.68;font-size:11.5px;">' + pwFmtBkSize(it.size) + '</span>') : '')
				+ (it.last_modified ? ('<span style="opacity:0.62;font-size:11px;">' + pwBkEsc(it.last_modified) + '</span>') : '')
				+ '</div>'
				+ '<div style="display:inline-flex;gap:6px;">'
				+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0 !important;padding:1px 9px;font-size:12px;" data-cn="' + pwBkEsc(it.name) + '" onclick="pwStageCloudBackup(this.getAttribute(\'data-cn\'), this)">' + _kwlT("Restore…") + '</button>'
				+ '<button type="button" class="btn cbi-button cbi-button-remove" style="margin:0 !important;padding:1px 8px;font-size:12px;" data-cn="' + pwBkEsc(it.name) + '" onclick="pwDeleteCloudBackup(this.getAttribute(\'data-cn\'))">×</button>'
				+ '</div></div>';
		}).join("");
	};

	window.pwWebdavSaveAndTest = function(btn) {
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("act", "save_and_test");
		pwAppendWdFormCreds(fd);
		fetch('' + __KWL_C_global_backup_0.V.url_webdav_action + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					if (window.pwToast) window.pwToast("☁ " + (res.message || "OK"), "ok");
					pwLoadWebdavConfig();
				} else {
					var em = (res && res.message) || "" + _kwlT("Error") + "";
					if (window.pwToast) window.pwToast(em, "err"); else alert(em);
				}
			})
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window.pwWebdavUploadNow = function(btn) {
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("act", "upload");
		pwAppendWdFormCreds(fd);
		fetch('' + __KWL_C_global_backup_0.V.url_webdav_action + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					if (window.pwToast) window.pwToast("☁ " + _kwlT("Uploaded to WebDAV") + ": " + (res.uploaded || ""), "ok");
					if (Array.isArray(res.list)) window.pwRenderCloudBackups(res.list);
				} else {
					var cfgBox = document.getElementById("pw_wd_cfg_box");
					if (cfgBox && cfgBox.style.display === "none") cfgBox.style.display = "block";
					var em = (res && res.message) || "" + _kwlT("Error") + "";
					if (window.pwToast) window.pwToast(em, "warn"); else alert(em);
				}
			})
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window.pwWebdavRefreshList = function(btn) {
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("act", "list");
		pwAppendWdFormCreds(fd);
		fetch('' + __KWL_C_global_backup_0.V.url_webdav_action + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) {
					window.pwRenderCloudBackups(res.list || []);
				} else {
					var cfgBox = document.getElementById("pw_wd_cfg_box");
					if (cfgBox && cfgBox.style.display === "none") cfgBox.style.display = "block";
					var em = (res && res.message) || "" + _kwlT("Error") + "";
					if (window.pwToast) window.pwToast(em, "warn"); else alert(em);
				}
			})
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window.pwStageCloudBackup = function(name, btn) {
		if (!name) return;
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("act", "stage_cloud");
		fd.append("name", name);
		pwAppendWdFormCreds(fd);
		fetch('' + __KWL_C_global_backup_0.V.url_webdav_action + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok && res.status === "ready") {
					pwOpenStagedRestoreModal("☁ " + _kwlT("Restore from WebDAV Cloud") + " · " + name, res.stage_token, res.summary);
				} else {
					var em = (res && res.message) || "" + _kwlT("Error") + "";
					if (window.pwToast) window.pwToast(em, "err"); else alert(em);
				}
			})
			.finally(function() { if (btn) btn.disabled = false; });
	};

	window.pwDeleteCloudBackup = function(name) {
		if (!name) return;
		var doDel = function() {
			var fd = new FormData();
			fd.append("act", "delete_cloud");
			fd.append("name", name);
			pwAppendWdFormCreds(fd);
			fetch('' + __KWL_C_global_backup_0.V.url_webdav_action + '', { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (res && res.ok) {
						if (window.pwToast) window.pwToast("" + _kwlT("Cloud backup deleted.") + "", "ok");
						window.pwWebdavRefreshList();
					} else {
						var em = (res && res.message) || "" + _kwlT("Error") + "";
						if (window.pwToast) window.pwToast(em, "err");
					}
				});
		};
		if (window.pwConfirmModal) {
			window.pwConfirmModal({ title: "" + _kwlT("Delete this cloud backup from WebDAV?") + "", message: name, confirmText: "" + _kwlT("Delete") + "", cancelText: "" + _kwlT("Cancel") + "", danger: true, onConfirm: doDel });
		} else if (confirm("" + _kwlT("Delete this cloud backup from WebDAV?") + " " + name)) {
			doDel();
		}
	};

	document.addEventListener("DOMContentLoaded", function() { setTimeout(pwLoadWebdavConfig, 120); });

	function pwLoadSnapshots() {
		XHR.get('' + __KWL_C_global_backup_0.V.url_snapshot_action + '', { act: "list" }, function(x, res) {
			if (x && x.status === 200 && res && res.ok) pwRenderSnapshots(res.list);
		});
	}

	function pwCreateSnapshot(btn) {
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("act", "create");
		fetch('' + __KWL_C_global_backup_0.V.url_snapshot_action + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok) { pwRenderSnapshots(res.list); if (window.pwToast) window.pwToast("" + _kwlT("Snapshot created.") + "", "ok"); }
				else alert((res && res.message) || "" + _kwlT("Error") + "");
			})
			.finally(function() { if (btn) btn.disabled = false; });
	}

	function pwDeleteSnapshot(name) {
		var execDelSnap = function() {
			var fd = new FormData(); fd.append("act", "delete"); fd.append("name", name);
			fetch('' + __KWL_C_global_backup_0.V.url_snapshot_action + '', { method: "POST", body: fd }).then(function(r){return r.json();}).then(function(res){ if(res&&res.ok){ pwRenderSnapshots(res.list); if(window.pwToast)window.pwToast("" + _kwlT("Snapshot deleted.") + "","ok"); } });
		};
		if (window.pwConfirmModal) { window.pwConfirmModal({ title: "" + _kwlT("Delete this local snapshot?") + "", message: name, confirmText: "" + _kwlT("Delete") + "", cancelText: "" + _kwlT("Cancel") + "", danger: true, onConfirm: execDelSnap }); return; }
		if (!confirm("" + _kwlT("Delete this local snapshot?") + "")) return;
		execDelSnap();
	}

	function pwStageSnapshot(name) {
		var fd = new FormData();
		fd.append("act", "stage");
		fd.append("name", name);
		fetch('' + __KWL_C_global_backup_0.V.url_snapshot_action + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (res && res.ok && res.status === "ready") {
					pwOpenStagedRestoreModal("" + _kwlT("Restore from Local Snapshot") + "", res.stage_token, res.summary);
				} else {
					alert((res && res.message) || "" + _kwlT("Error") + "");
				}
			});
	}

	function do_reset(type) {
		if (type !== "client" && type !== "server") return;
		var name = type === "client" ? "" + _kwlT("Client") + "" : "" + _kwlT("Server") + "";
		var redirect = type === "client" ? '' + __KWL_C_global_backup_0.V.url_settings + '' : '' + __KWL_C_global_backup_0.V.url_server + '';
		var confirm_message = "" + __KWL_C_global_backup_0.V.i18n_are_you_sure_you + "".replace("%s", name);
		if (typeof window.pwConfirmModal === "function") {
			window.pwConfirmModal({
				title: confirm_message,
				message: "" + _kwlT("Automatically saves up to 5 non-empty rollback points before restore, reset, or bulk clear.") + "",
				confirmText: "" + _kwlT("Do Reset") + "",
				cancelText: "" + _kwlT("Cancel") + "",
				danger: true,
				onConfirm: function() {
					fetch('' + __KWL_C_global_backup_0.V.url_reset_config + '?type=' + encodeURIComponent(type)).finally(function() {
						window.location.href = redirect;
					});
				}
			});
		} else if (confirm(confirm_message)) {
			fetch('' + __KWL_C_global_backup_0.V.url_reset_config + '?type=' + encodeURIComponent(type)).finally(function() {
				window.location.href = redirect;
			});
		}
	}

	document.addEventListener("DOMContentLoaded", function() {
		pwEnsureUploadModalInBody();
		pwLoadSnapshots();
	});

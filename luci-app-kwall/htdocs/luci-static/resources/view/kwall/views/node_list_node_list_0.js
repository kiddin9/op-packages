/* KWall Static View Bundle: node_list_node_list_0 (browser-cached, named context) */
var __KWL_C_node_list_node_list_0 = (window.kwlPopCtx ? window.kwlPopCtx('node_list_node_list_0') : ((window.__KWL_Q && window.__KWL_Q.node_list_node_list_0 && window.__KWL_Q.node_list_node_list_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
const PW_LS_AUTO_TCPING = "kwl_nl_auto_tcping";
	const PW_LS_VIEW_MODE = "kwl_nl_view_mode";
	function pwReadLocalPref(key, defVal) {
		try {
			const v = window.localStorage && localStorage.getItem(key);
			return (v === "0" || v === "1") ? v : defVal;
		} catch (e) {
			return defVal;
		}
	}
	function pwWriteLocalPref(key, val) {
		try {
			if (window.localStorage) localStorage.setItem(key, val);
		} catch (e) {}
	}
	let auto_detection_time = (pwReadLocalPref(PW_LS_AUTO_TCPING, "1") === "1") ? "tcping" : "0";
	let nl_view_mode = "" + __KWL_C_node_list_node_list_0.V.init_nl_view_mode + "";
	let nl_saved_view_mode = nl_view_mode;

	function pwScheduleTableFilterSync(dom) {
		if (!dom || !window.pwNodeSort || typeof window.pwNodeSort.isHideTmoActive !== "function" || !window.pwNodeSort.isHideTmoActive()) return;
		var tbl = dom.closest ? dom.closest("table.cbi-section-table") : null;
		if (!tbl) return;
		clearTimeout(tbl._pwTmoSyncTimer);
		tbl._pwTmoSyncTimer = setTimeout(function() {
			if (window.pwNodeSort && typeof window.pwNodeSort.refreshTable === "function") {
				window.pwNodeSort.refreshTable(tbl);
			}
		}, 120);
	}

	function pwSetLatencyPill(dom, text, state) {
		if (!dom) return;
		dom.innerText = text;
		dom.style.color = "";
		dom.className = "pw-lat-link" + (state ? (" " + state) : "");
		if (state === "is-err" || state === "is-fast" || state === "is-mid") {
			pwScheduleTableFilterSync(dom);
		}
	}

	var ajax = {
		list: [],
		epoch: 0,
		post: function(url, data, fn_success, timeout, fn_timeout) {
			var self = this;
			var xhr = new XMLHttpRequest();
			var code = ajax.encode(data);
			xhr.open("POST", url, true);
			xhr.setRequestHeader("Content-Type", "application/x-www-form-urlencoded");

			var removeSelf = function() {
				var idx = self.list.indexOf(xhr);
				if (idx !== -1) self.list.splice(idx, 1);
			};

			if (timeout && timeout > 1000) {
				xhr.timeout = timeout;
			}
			if (fn_timeout) {
				xhr.ontimeout = function() {
					removeSelf();
					fn_timeout(xhr);
				}
			}
			xhr.onabort = removeSelf;
			xhr.onerror = removeSelf;
			xhr.onreadystatechange = function() {
				if (xhr.readyState == 4) {
					removeSelf();
					if (xhr.status == 200 || xhr.status == 304) {
						var json = null;
						if (xhr.getResponseHeader("Content-Type") == "application/json") {
							try {
								json = JSON.parse(xhr.responseText);
							}
							catch(e) {
								json = null;
							}
						}
						fn_success(xhr, json);
					}
				}
			};
			this.list.push(xhr);
			xhr.send(code);
		},
		encode: function(obj) {
			obj = obj ? obj : { };
			obj['_'] = Math.random();

			if (typeof obj == 'object')
			{
				var code = '';
				for (var k in obj)
					code += (code ? '&' : '') +
						k + '=' + encodeURIComponent(obj[k]);
				return code;
			}
			return obj;
		},
		abortAll: function() {
			this.epoch++;
			var pending = this.list.slice();
			this.list = [];
			pending.forEach(function(xhr) {
				try { xhr.abort(); } catch (e) {}
			});
		}
	};

	function node_action(action, cbi_id, a) {
		ajax.abortAll();
		switch (action) {
			case "add":
				const master = document.getElementById("node_list");
				const dom = master ? master.getElementsByClassName("cbi-tab")[0] : null;
				const current_group = (cbi_id && String(cbi_id).trim() !== "") ? String(cbi_id).trim() : (dom ? (dom.getAttribute("group_name") || "default") : "default");
				if (typeof window.pwOpenNodeCreateDrawer === "function") {
					window.pwOpenNodeCreateDrawer(current_group);
				} else {
					window.location.href='' + __KWL_C_node_list_node_list_0.V.url_add_node + '?redirect=1&group=' + encodeURIComponent(current_group);
				}
				break;
			case "copy":
				window.pwSaveNodeListReturnState && window.pwSaveNodeListReturnState(cbi_id);
				fetch('' + __KWL_C_node_list_node_list_0.V.url_copy_node + '', {
					method: "POST",
					body: new URLSearchParams({ section: cbi_id, ajax: "1" })
				}).then(function(r) { return r.json(); }).then(function(res) {
					if (res && res.ok && res.id) {
						if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev();
						if (window.pwToast) window.pwToast("" + _kwlT("Node duplicated.") + "", "ok");
						if (typeof window.pwRefreshNodeListInPlace === "function") window.pwRefreshNodeListInPlace("default");
						if (typeof window.pwLoadNodeOverview === "function") window.pwLoadNodeOverview(true);
						if (typeof window.pwOpenNodeQuickDrawer === "function") {
							setTimeout(function() { window.pwOpenNodeQuickDrawer(res.id); }, 220);
						}
					} else {
						window.location.href = '' + __KWL_C_node_list_node_list_0.V.url_copy_node + '' + "?section=" + cbi_id;
					}
				}).catch(function() {
					window.location.href = '' + __KWL_C_node_list_node_list_0.V.url_copy_node + '' + "?section=" + cbi_id;
				});
				break;
			case "edit":
				if (typeof window.pwOpenNodeQuickDrawer === "function") {
					window.pwOpenNodeQuickDrawer(cbi_id);
				} else {
					window.location.href = '' + __KWL_C_node_list_node_list_0.V.url_node_config + '/' + cbi_id;
				}
				break;
			case "del":
				pwExecuteDeleteNodes([cbi_id], a && a.btn, false);
				break;
			case "row_top":
				let btn = a.btn;
				let group = a.group;
				const row = btn.closest("tr");
				if (!row) return;
				const parent = row.parentNode;
				let firstDataRow = parent.querySelector("tr:not(.cbi-section-table-titles)");
				if (firstDataRow && firstDataRow !== row) {
					parent.insertBefore(row, firstDataRow);
					set_order(group);
				}
				break;
			case "del_all":
				if (typeof window.pwConfirmModal === "function") {
					window.pwConfirmModal({
						title: "" + _kwlT("Clear all nodes") + "",
						message: "" + _kwlT("Are you sure to clear all nodes?") + " (" + _kwlT("A local safety snapshot will be saved automatically before clearing.") + ")",
						confirmText: "" + _kwlT("Clear all nodes") + "",
						cancelText: "" + _kwlT("Cancel") + "",
						danger: true,
						onConfirm: function() {
							XHR.get('' + __KWL_C_node_list_node_list_0.V.url_clear_all_nodes + '', null, function(x) {
								if (x && x.status == 200) {
									if (window.pwToast) window.pwToast("" + _kwlT("All nodes cleared.") + "", "ok");
									window.pwRefreshNodeListInPlace();
									if (window.pwLoadNodeOverview) window.pwLoadNodeOverview(true);
								} else if (window.pwToast) {
									window.pwToast("" + _kwlT("Error") + "", "err");
								}
							});
						}
					});
				}
				break;
			default:
		}
	}

	function node_row_visible(el) {
		if (window.pwNodeSort && typeof pwNodeSort.rowVisible === "function")
			return pwNodeSort.rowVisible(el);
		var row = el && el.closest ? el.closest("tr") : null;
		return !row || !row.classList.contains("pw-row-hidden");
	}

	function set_select_all_state(sectionChecked) {
		var visibleContainer = document.querySelector('#cbi-kwall-nodes > .cbi-tabcontainer[style*="display:block"], #cbi-kwall-nodes > .cbi-tabcontainer[style*="display: block"]');
		if (!visibleContainer) return;
		var nodes = visibleContainer.getElementsByClassName("nodes_select");
		var selectAllChk = visibleContainer.querySelector(".nodes_select_all");
		var selectAllBtn = document.getElementById("select_all_btn");
		var visibleCount = 0;
		for (var i = 0; i < nodes.length; i++) {
			if (!node_row_visible(nodes[i])) {
				nodes[i].checked = false;
				continue;
			}
			nodes[i].checked = sectionChecked;
			visibleCount++;
		}
		sectionChecked = sectionChecked && visibleCount > 0;
		if (selectAllChk) {
			selectAllChk.checked = sectionChecked;
			selectAllChk.title = sectionChecked ? "" + _kwlT("DeSelect all") + "" : "" + _kwlT("Select all") + "";
			selectAllChk.setAttribute("onclick", sectionChecked ? "dechecked_all_node(this)" : "checked_all_node(this)");
		}
		if (selectAllBtn) {
			selectAllBtn.value = sectionChecked ? "" + _kwlT("DeSelect all") + "" : "" + _kwlT("Select all") + "";
			selectAllBtn.setAttribute("onclick", sectionChecked ? "dechecked_all_node(this)" : "checked_all_node(this)");
		}
		if (typeof window.pwSyncBatchFloatBar === "function") window.pwSyncBatchFloatBar(sectionChecked ? visibleCount : 0);
	}

	function checked_all_node(btn) {
		if (typeof window.pwEnsureActiveGroupFullyMounted === "function") window.pwEnsureActiveGroupFullyMounted();
		set_select_all_state(true);
	}

	function dechecked_all_node(btn) {
		set_select_all_state(false);
	}

	function update_select_state() {
		var visibleContainer = document.querySelector('#cbi-kwall-nodes > .cbi-tabcontainer[style*="display:block"], #cbi-kwall-nodes > .cbi-tabcontainer[style*="display: block"]');
		if (!visibleContainer) return;
		var nodes = visibleContainer.getElementsByClassName("nodes_select");
		if (!nodes.length) return;
		var selectAllChk = visibleContainer.querySelector(".nodes_select_all");
		var selectAllBtn = document.getElementById("select_all_btn");
		var checkedCount = 0;
		var visibleCount = 0;
		for (var i = 0; i < nodes.length; i++) {
			if (!node_row_visible(nodes[i])) continue;
			visibleCount++;
			if (nodes[i].checked) checkedCount++;
		}
		var allChecked = visibleCount > 0 && checkedCount === visibleCount;
		var title = allChecked ? "" + _kwlT("DeSelect all") + "" : "" + _kwlT("Select all") + "";
		var onclickFunc = allChecked ? "dechecked_all_node(this)" : "checked_all_node(this)";

		function updateElement(el) {
			if (!el) return;
			if ("checked" in el) el.checked = allChecked;
			if ("title" in el) el.title = title;
			if ("value" in el) el.value = title;
			el.setAttribute("onclick", onclickFunc);
		}

		updateElement(selectAllChk);
		updateElement(selectAllBtn);
		if (typeof window.pwSyncBatchFloatBar === "function") window.pwSyncBatchFloatBar(checkedCount);
	}

	function pwExecuteDeleteNodes(ids, btn, isBatch, forceConfirmed) {
		if (!Array.isArray(ids) || !ids.length) return;
		if (btn) {
			if (!forceConfirmed && btn.dataset && btn.dataset.pwDeleting === "1") return;
			if (btn.dataset) btn.dataset.pwDeleting = "1";
			btn.disabled = true;
		}
		var releaseBtn = function() {
			if (btn) {
				if (btn.dataset) delete btn.dataset.pwDeleting;
				btn.disabled = false;
			}
		};
		ajax.abortAll();
		var params = { ids: ids.join(",") };
		if (forceConfirmed) params.force = "1";
		fetch('' + __KWL_C_node_list_node_list_0.V.url_delete_select_nodes + '', {
			method: "POST",
			body: new URLSearchParams(params)
		}).then(function(r) {
			if (!r.ok) throw new Error(r.status);
			return r.json().catch(function() { return { ok: true }; });
		}).then(function(res) {
			if (res && res.need_confirm && Array.isArray(res.ref_items) && res.ref_items.length > 0) {
				releaseBtn();
				var lines = ["" + _kwlT("The following nodes are currently referenced by active routing or chain policies:") + "", ""];
				res.ref_items.slice(0, 8).forEach(function(it) {
					lines.push("• " + (it.remark || it.id) + " → " + (Array.isArray(it.roles) ? it.roles.join(" / ") : ""));
				});
				if (res.ref_items.length > 8) {
					lines.push("… (+" + (res.ref_items.length - 8) + ")");
				}
				lines.push("");
				lines.push("" + _kwlT("Deleting will automatically unbind these references (chain proxy unbinds, shunt slots fall back to default outbound). Continue deleting?") + "");
				var msgText = lines.join("\n");
				if (typeof window.pwConfirmModal === "function") {
					window.pwConfirmModal({
						title: "⚠ " + _kwlT("Node Reference Warning") + "",
						message: msgText,
						confirmText: "" + _kwlT("Unbind & Delete") + "",
						cancelText: "" + _kwlT("Cancel") + "",
						danger: true,
						onConfirm: function() {
							pwExecuteDeleteNodes(ids, btn, isBatch, true);
						}
					});
				} else if (window.confirm(msgText)) {
					pwExecuteDeleteNodes(ids, btn, isBatch, true);
				}
				return;
			}
			releaseBtn();
			var affectedGroupEmpty = false;
			ids.forEach(function(nid) {
				var tr = document.getElementById("cbi-kwall-" + nid);
				var secEl = tr && tr.closest ? tr.closest(".cbi-tabcontainer") : null;
				if (tr) tr.remove();
				if (window._pwNodeByIdMap) delete window._pwNodeByIdMap[nid];
				if (secEl) {
					var grpKey = (secEl.id || "").replace(/^cbi-kwall-nodes-/, "").replace(/_section$/, "");
					var remRows = secEl.querySelectorAll("tr.cbi-section-table-row[id^='cbi-kwall-']").length;
					var tabLi = grpKey ? document.querySelector('#node_list .cbi-tabmenu > li[group_name="' + grpKey.replace(/"/g, '\\"') + '"]') : null;
					var bEl = tabLi ? tabLi.querySelector(".pw-nm-badge") : null;
					if (bEl) bEl.textContent = String(remRows);
					if (remRows === 0) affectedGroupEmpty = true;
				}
			});
			var topNb = document.getElementById("pw_nm_node_badge");
			if (topNb) {
				var curTotal = parseInt(topNb.textContent, 10);
				if (!isNaN(curTotal)) topNb.textContent = String(Math.max(0, curTotal - ids.length));
			}
			if (isBatch && window.pwSyncBatchFloatBar) window.pwSyncBatchFloatBar(0);
			update_select_state();
			if (window.pwNodeSort && typeof window.pwNodeSort.refreshAll === "function") {
				window.pwNodeSort.refreshAll();
			}
			if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev();
			if (res && typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
				try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
			}
			if (affectedGroupEmpty && typeof window.pwRefreshNodeListInPlace === "function") {
				window.pwRefreshNodeListInPlace();
			}
			if (window.pwToast) {
				window.pwToast(isBatch ? ("" + _kwlT("Deleted") + " (" + ids.length + ")") : "" + _kwlT("Node deleted.") + "", "ok");
			}
			if (window.pwLoadNodeOverview) window.pwLoadNodeOverview(true);
		}).catch(function() {
			releaseBtn();
			if (window.pwToast) window.pwToast("" + _kwlT("Error") + "", "err");
		});
	}

	function delete_select_nodes() {
		const ids = [];
		const visibleContainer = document.querySelector('#cbi-kwall-nodes > .cbi-tabcontainer[style*="display:block"], #cbi-kwall-nodes > .cbi-tabcontainer[style*="display: block"]');
		if (!visibleContainer) return;
		const doms = visibleContainer.getElementsByClassName("nodes_select");
		for (let i = 0; i < doms.length; i++) {
			if (doms[i].checked && node_row_visible(doms[i])) {
				ids.push(doms[i].getAttribute("cbid"));
			}
		}
		if (!ids.length) {
			if (window.pwToast) window.pwToast("" + _kwlT("You no select nodes !") + "", "warn");
			return;
		}
		pwExecuteDeleteNodes(ids, null, true, false);
	}

	function get_address_full(id) {
		var address = (document.getElementById("cbid.kwall." + id + ".address") || {}).value || "";
		var port = (document.getElementById("cbid.kwall." + id + ".port") || {}).value || "";
		var reg = /[\u4E00-\u9FFF]+/;
		address = !reg.test(address) ? address : "";
		return { address: address, port: port };
	}

	function pwCollectLosslessGroupIds(group, rows) {
		var ids = [];
		var seen = {};
		if (rows && rows.length > 0) {
			rows.forEach(function(row) {
				var id = (row.id || "").replace("cbi-kwall-", "");
				if (id && !seen[id]) {
					seen[id] = true;
					ids.push(id);
				}
			});
		}
		if (window._pwNodeGroupsMap && Array.isArray(window._pwNodeGroupsMap[group])) {
			window._pwNodeGroupsMap[group].forEach(function(n) {
				var nid = n && n[".name"];
				if (nid && window._pwNodeByIdMap && window._pwNodeByIdMap[nid] && !seen[nid]) {
					seen[nid] = true;
					ids.push(nid);
				}
			});
		}
		return ids;
	}

	function get_node_order(group) {
		let table = document.getElementById("cbi-kwall-nodes-" + group + "-table");
		if (!table) {
			return;
		}
		let rows = table.querySelectorAll("tr.cbi-section-table-row");
		var ids = pwCollectLosslessGroupIds(group, rows);
		return ids.length > 0 ? ids : undefined;
	}

	function set_order(group) {
		let table = document.getElementById("cbi-kwall-nodes-" + group + "-table");
		if (!table) {
			return;
		}
		let rows = table.querySelectorAll("tr.cbi-section-table-row");
		let ids = pwCollectLosslessGroupIds(group, rows);
		if (ids.length === 0) {
			return;
		}
		const input_order = document.getElementsByName(`group.order.${group}`)[0];
		if (input_order) input_order.value = ids.join(" ");
		if (typeof window.pwMarkFormDirty === "function") window.pwMarkFormDirty("group.order." + group);
	}

	function pwApplyActiveNodeHighlight(res) {
		window._pwNowUseMeta = res || {};
		var targetId = (res && (res.active_node || res.global || res.configured_node)) || "";
		var isRunning = !!(res && (res.is_running || res.global));
		var shuntSt = window._pwShuntModalState || {};
		var isShuntActive = !!shuntSt.is_shunt_active;
		document.querySelectorAll("#node_list tr._now_use_bg").forEach(function(oldTr) {
			if (oldTr.id !== ("cbi-kwall-" + targetId)) {
				oldTr.classList.remove("_now_use_bg");
				oldTr.removeAttribute("title");
				var oldPill = oldTr.querySelector(".pw-inuse-pill");
				if (oldPill) oldPill.remove();
				var oldBtn = oldTr.querySelector('input[id^="apply_"]');
				if (oldBtn) {
					oldBtn.value = "" + _kwlT("Use") + "";
					oldBtn.className = "btn cbi-button cbi-button-apply important";
				}
			}
		});
		if (!targetId) return;
		var dom = document.getElementById("cbi-kwall-" + targetId);
		if (dom) {
			dom.title = isRunning ? "" + _kwlT("Currently using node") + "" : "" + _kwlT("Selected node (Service stopped)") + "";
			dom.classList.add("_now_use_bg");
			var actBtn = document.getElementById("apply_" + targetId);
			if (actBtn) {
				if (isShuntActive && targetId !== (shuntSt.shunt_id || "simpleshunt")) {
					actBtn.value = "" + _kwlT("Use") + "";
					actBtn.className = "btn cbi-button cbi-button-action";
				} else {
					actBtn.value = isRunning ? "✓ " + _kwlT("In Use") + "" : "✓ " + _kwlT("Selected") + "";
					actBtn.className = "btn cbi-button cbi-button-action pw-btn-inuse";
				}
			}
			var mainRow = dom.querySelector(".pw-remark-main");
			if (mainRow) {
				var pill = mainRow.querySelector(".pw-inuse-pill");
				if (!pill) {
					pill = document.createElement("span");
					mainRow.appendChild(pill);
				}
				pill.className = "pw-pill " + (isRunning ? "pw-pill-green" : "pw-pill-slate") + " pw-inuse-pill";
				pill.innerHTML = isRunning ? '<span class="pw-pill-dot"></span>' + _kwlT("Using...") + '' : '' + _kwlT("Selected") + '';
			}
		}
	}

	function get_now_use_node(cb) {
		XHR.get('' + __KWL_C_node_list_node_list_0.V.url_get_now_use_node + '', null,
			function(x, result) {
				if (x && x.status === 200 && result) {
					pwApplyActiveNodeHighlight(result);
				}
				if (typeof cb === "function") cb(result);
			}
		);
	}

	window.pwSetNodeListViewMode = function(mode, persistConfig) {
		var nextMode = (mode === "table") ? "table" : "grid";
		var changed = (nextMode !== nl_saved_view_mode);
		nl_view_mode = nextMode;
		pwWriteLocalPref(PW_LS_VIEW_MODE, nl_view_mode);
		var hidInp = document.getElementById("pw_nl_view_mode_inp");
		if (hidInp) hidInp.value = nl_view_mode;
		var root = document.getElementById("node_list");
		if (root) root.classList.toggle("pw-nl-grid-mode", nl_view_mode === "grid");
		var bGrd = document.getElementById("pw_nl_view_grid_btn");
		var bTbl = document.getElementById("pw_nl_view_table_btn");
		if (bGrd) bGrd.classList.toggle("is-on", nl_view_mode === "grid");
		if (bTbl) bTbl.classList.toggle("is-on", nl_view_mode === "table");
		if (persistConfig && changed) {
			var reqMode = nextMode;
			nl_saved_view_mode = reqMode;
			var fd = new FormData();
			fd.append("view_mode", reqMode);
			fetch('' + __KWL_C_node_list_node_list_0.V.url_save_node_list_pref + '', { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (res && res.ok) {
						if (typeof res.uci_changes_count === "number" && window.L && window.L.ui && window.L.ui.changes && typeof window.L.ui.changes.setIndicator === "function") {
							try { window.L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
						}
						var savedMode = (res.view_mode === "table" || res.view_mode === "grid") ? res.view_mode : reqMode;
						if (window.pwToast && reqMode === nl_view_mode) {
							window.pwToast("✓ " + (savedMode === "grid"
								? "" + _kwlT("Default view saved to config: Card Mode") + ""
								: "" + _kwlT("Default view saved to config: Table Mode") + ""), "ok");
						}
					} else if (window.pwToast) {
						window.pwToast((res && res.message) || "" + _kwlT("Save failed") + "", "warn");
					}
				})
				.catch(function() {});
		}
	};

	
	window.pwOpenNodeRowMenu = function(btn, ev) {
		if (!btn || typeof window.pwOpenFloatingMenu !== "function") return;
		var nid = btn.getAttribute("data-nid") || "";
		var grp = btn.getAttribute("data-grp") || "";
		var proto = btn.getAttribute("data-proto") || "";
		if (!nid) return;
		var nodeObj = window._pwNodeByIdMap && window._pwNodeByIdMap[nid];
		var isVirtual = (String(proto).charAt(0) === "_");
		var items = [];
		if (!isVirtual) {
			items.push({
				icon: "📱",
				label: "" + _kwlT("Share / QR Code") + "",
				onClick: function() { window.pwOpenNodeShareModal(nid); }
			});
		}
		if (String(proto) !== "_shunt") {
			items.push({
				icon: "{ }",
				label: "" + _kwlT("Inspect Sing-Box JSON") + "",
				onClick: function() { window.pwOpenNodeJsonModal(nid); }
			});
		}
		if (!isVirtual) {
			items.push({
				icon: "🎮",
				label: "" + _kwlT("True UDP Connectivity Probe") + "",
				onClick: function() { window.pwProbeNodesUdp([nid], btn); }
			});
			items.push({
				icon: "🚀",
				label: "" + _kwlT("Speed Micro-Test (2MB)") + "",
				onClick: function() { window.pwProbeNodeSpeedMicro(nid, btn); }
			});
			items.push({
				icon: "🎬",
				label: "" + _kwlT("Streaming & AI Unlock Probe") + "",
				onClick: function() { pwProbeNodeUnlock(nid, btn); }
			});
		}
		items.push({
			icon: "⬆",
			label: "" + _kwlT("To Top") + "",
			onClick: function() { node_action("row_top", null, { btn: btn, group: grp }); }
		});
		items.push({
			icon: "📄",
			label: "" + _kwlT("Copy") + "",
			onClick: function() { node_action("copy", nid); }
		});
		items.push({ divider: true });
		items.push({
			icon: "🗑",
			label: "" + _kwlT("Delete") + "",
			danger: true,
			onClick: function() { node_action("del", nid, { btn: btn }); }
		});
		window.pwOpenFloatingMenu(btn, "pw_nl_row_menu", items, ev);
	};

	window.pwRenderRowSpeedBadge = function(row, srec, isCached) {
		if (!row) return;
		var mainRow = row.querySelector(".pw-remark-main");
		if (!mainRow) return;
		var oldPill = mainRow.querySelector(".pw-speed-pill");
		if (!srec) {
			if (oldPill) oldPill.remove();
			return;
		}
		if (!oldPill) {
			oldPill = document.createElement("span");
			mainRow.appendChild(oldPill);
		}
		oldPill.style.fontSize = "10.5px";
		oldPill.style.opacity = isCached ? "0.68" : "1";
		oldPill.style.fontVariantNumeric = "tabular-nums";
		if (srec.busy) {
			oldPill.className = "pw-pill pw-pill-slate pw-speed-pill";
			oldPill.style.opacity = "1";
			oldPill.textContent = "↓ ...";
			oldPill.title = (window.pwDecodePcdata || String)("" + _kwlT("Running <=4MB / 5s steady-state throughput & 4-sample jitter micro-test...") + "");
		} else if (srec.ok && srec.mbps_str) {
			var cls = srec.tier === "green" ? "pw-pill-green" : (srec.tier === "amber" ? "pw-pill-amber" : "pw-pill-red");
			oldPill.className = "pw-pill " + cls + " pw-speed-pill";
			var hasJit = (typeof srec.jitter_ms === "number" && srec.jitter_ms >= 0);
			var hasMed = (typeof srec.median_ms === "number" && srec.median_ms > 0);
			oldPill.textContent = "↓ " + srec.mbps_str + " Mbps" + (hasJit ? (" · ±" + srec.jitter_ms + "ms") : "");
			var tipLines = [(window.pwDecodePcdata || String)("" + _kwlT("Steady-state post-handshake throughput (<=4MB / 5s micro-probe)") + "" + (isCached ? " · " + _kwlT("Cached") + "" : ""))];
			if (hasMed || hasJit) {
				tipLines.push("" + _kwlT("4-sample median RTT") + ": " + (hasMed ? (srec.median_ms + " ms") : "--") + (hasJit ? (" · " + _kwlT("Jitter") + ": ±" + srec.jitter_ms + " ms") : ""));
			}
			oldPill.title = tipLines.join("\n");
		} else {
			oldPill.className = "pw-pill pw-pill-red pw-speed-pill";
			oldPill.textContent = "↓ ✕";
			oldPill.title = srec.error || "" + _kwlT("Throughput test timed out or blocked") + "";
		}
	};

	var _inFlightSpeedMap = {};
	window.pwProbeNodeSpeedMicro = function(nid, triggerBtn) {
		if (!nid || _inFlightSpeedMap[nid]) return;
		_inFlightSpeedMap[nid] = true;
		window._pwNodeOverviewMeta = window._pwNodeOverviewMeta || { delays: {}, detects: {}, udps: {}, speeds: {}, security: {}, loc: {}, locked: {}, unlocks: {} };
		window._pwNodeOverviewMeta.speeds = window._pwNodeOverviewMeta.speeds || {};
		var row = document.getElementById("cbi-kwall-" + nid);
		if (row) window.pwRenderRowSpeedBadge(row, { busy: true }, false);
		if (triggerBtn) triggerBtn.disabled = true;
		var fd = new FormData();
		fd.append("id", nid);
		fetch('' + __KWL_C_node_list_node_list_0.V.url_node_speed_microtest + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				window._pwNodeOverviewMeta.speeds[nid] = res;
				var rEl = document.getElementById("cbi-kwall-" + nid);
				if (rEl) window.pwRenderRowSpeedBadge(rEl, res, false);
				if (res && res.ok) {
					var jitSuffix = (typeof res.median_ms === "number" && res.median_ms > 0)
						? (" · " + res.median_ms + "ms" + (typeof res.jitter_ms === "number" ? (" ±" + res.jitter_ms + "ms") : ""))
						: ((typeof res.jitter_ms === "number") ? (" · ±" + res.jitter_ms + "ms") : "");
					pwShowNodeToast("🚀 " + res.mbps_str + " Mbps" + jitSuffix, false);
				} else {
					pwShowNodeToast("⚠ " + ((res && res.error) || "" + _kwlT("Throughput test timed out or blocked") + ""), true);
				}
			})
			.catch(function() {
				var rEl = document.getElementById("cbi-kwall-" + nid);
				if (rEl) window.pwRenderRowSpeedBadge(rEl, { ok: false }, false);
			})
			.finally(function() {
				delete _inFlightSpeedMap[nid];
				if (triggerBtn) triggerBtn.disabled = false;
			});
	};

	window.pwRenderRowUdpBadge = function(row, urec) {
		if (!row) return;
		var mainRow = row.querySelector(".pw-remark-main");
		if (!mainRow) return;
		var oldPill = mainRow.querySelector(".pw-udp-pill");
		if (!urec) {
			if (oldPill) oldPill.remove();
			return;
		}
		if (!oldPill) {
			oldPill = document.createElement("span");
			mainRow.appendChild(oldPill);
		}
		oldPill.style.fontSize = "10.5px";
		if (urec.busy) {
			oldPill.className = "pw-pill pw-pill-slate pw-udp-pill";
			oldPill.textContent = "UDP ...";
			oldPill.title = "" + _kwlT("Probing true UDP relay via SOCKS5 UDP Associate...") + "";
		} else if (urec.ok && urec.ms) {
			var cls = urec.ms < 160 ? "pw-pill-green" : "pw-pill-blue";
			oldPill.className = "pw-pill " + cls + " pw-udp-pill";
			oldPill.textContent = "UDP " + urec.ms + "ms";
			oldPill.title = "" + _kwlT("True UDP relay verified") + "" + (urec.mode ? (" (" + urec.mode + ")") : "");
		} else {
			oldPill.className = "pw-pill pw-pill-red pw-udp-pill";
			oldPill.textContent = "UDP ✕";
			oldPill.title = urec.error || "" + _kwlT("UDP relay blocked or timed out") + "";
		}
	};

	window.pwProbeNodesUdp = function(ids, triggerBtn) {
		if (!Array.isArray(ids) || !ids.length) return;
		window._pwNodeOverviewMeta = window._pwNodeOverviewMeta || { delays: {}, detects: {}, udps: {}, security: {}, loc: {}, locked: {}, unlocks: {} };
		window._pwNodeOverviewMeta.udps = window._pwNodeOverviewMeta.udps || {};
		ids.forEach(function(nid) {
			var row = document.getElementById("cbi-kwall-" + nid);
			if (row) window.pwRenderRowUdpBadge(row, { busy: true });
		});
		if (triggerBtn) triggerBtn.disabled = true;
		var cursor = 0;
		var okCnt = 0;
		function nextBatch() {
			if (cursor >= ids.length) {
				if (triggerBtn) triggerBtn.disabled = false;
				if (window.pwToast) {
					window.pwToast("🎮 " + _kwlT("UDP probe finished") + ": " + okCnt + " / " + ids.length + " " + _kwlT("UDP reachable") + "", okCnt > 0 ? "ok" : "warn");
				}
				return;
			}
			var slice = ids.slice(cursor, cursor + 6);
			cursor += slice.length;
			var fd = new FormData();
			fd.append("ids", slice.join(","));
			fetch('' + __KWL_C_node_list_node_list_0.V.url_udp_test_nodes + '', { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					var rmap = (res && res.results) || {};
					slice.forEach(function(nid) {
						var urec = rmap[nid] || { ok: false, error: "" + _kwlT("UDP Timeout") + "" };
						if (urec.ok) okCnt++;
						window._pwNodeOverviewMeta.udps[nid] = urec;
						var row = document.getElementById("cbi-kwall-" + nid);
						if (row) window.pwRenderRowUdpBadge(row, urec);
					});
					nextBatch();
				})
				.catch(function() {
					slice.forEach(function(nid) {
						var row = document.getElementById("cbi-kwall-" + nid);
						if (row) window.pwRenderRowUdpBadge(row, { ok: false, error: "" + _kwlT("Network Error") + "" });
					});
					nextBatch();
				});
		}
		nextBatch();
	};

	window.pwBatchProbeSelectedUdp = function(btn) {
		var visibleContainer = document.querySelector('#cbi-kwall-nodes > .cbi-tabcontainer[style*="display:block"], #cbi-kwall-nodes > .cbi-tabcontainer[style*="display: block"]') || document;
		var chks = visibleContainer.querySelectorAll(".nodes_select:checked");
		var ids = [];
		for (var i = 0; i < chks.length; i++) {
			var nid = chks[i].getAttribute("cbid");
			var tr = chks[i].closest("tr");
			if (nid && (!tr || tr.getAttribute("data-pw-virtual") !== "1")) ids.push(nid);
		}
		if (!ids.length) {
			if (window.pwToast) window.pwToast("" + _kwlT("Select at least one normal node first.") + "", "warn");
			return;
		}
		window.pwProbeNodesUdp(ids, btn);
	};

	window.pwSelectFailedNodes = function() {
		if (typeof window.pwEnsureActiveGroupFullyMounted === "function") window.pwEnsureActiveGroupFullyMounted();
		var visibleContainer = document.querySelector('#cbi-kwall-nodes > .cbi-tabcontainer[style*="display:block"], #cbi-kwall-nodes > .cbi-tabcontainer[style*="display: block"]');
		if (!visibleContainer) return;
		var chks = visibleContainer.getElementsByClassName("nodes_select");
		var hitCnt = 0;
		for (var i = 0; i < chks.length; i++) {
			var cb = chks[i];
			if (!node_row_visible(cb)) { cb.checked = false; continue; }
			var tr = cb.closest("tr");
			if (!tr || tr.getAttribute("data-pw-virtual") === "1") { cb.checked = false; continue; }
			var uErr = tr.querySelector("td.pw-urltest a.pw-lat-link.is-err");
			var tErr = tr.querySelector("td.pw-tcping a.pw-lat-link.is-err");
			var uOk = tr.querySelector("td.pw-urltest a.pw-lat-link.is-fast, td.pw-urltest a.pw-lat-link.is-mid");
			var isFail = (!uOk && !!(uErr || tErr));
			cb.checked = isFail;
			if (isFail) hitCnt++;
		}
		update_select_state();
		if (typeof window.pwSyncBatchFloatBar === "function") window.pwSyncBatchFloatBar(hitCnt);
		if (window.pwToast) {
			if (hitCnt > 0) window.pwToast("✓ " + _kwlT("Selected failed / timed-out nodes") + ": " + hitCnt, "ok");
			else window.pwToast("" + _kwlT("No failed or timed-out nodes in the current group (run Batch URL Test or TCPing first).") + "", "info");
		}
	};

	window.pwExecBatchAssignUrltest = function(gid, act) {
		var ids = [];
		document.querySelectorAll("#node_list input.nodes_select:checked").forEach(function(cb) {
			var tr = cb.closest("tr");
			if (tr && !tr.classList.contains("pw-row-hidden") && tr.getAttribute("data-pw-virtual") !== "1") {
				var id = cb.getAttribute("cbid");
				if (id) ids.push(id);
			}
		});
		if (!ids.length) return;
		var fd = new FormData();
		fd.append("group_id", gid);
		fd.append("act", act);
		fd.append("ids", ids.join(","));
		fetch('' + __KWL_C_node_list_node_list_0.V.url_batch_assign_urltest_group + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) {
					if (window.pwToast) window.pwToast((res && res.message) || "" + _kwlT("Error") + "", "warn");
					return;
				}
				if (window._pwNodeByIdMap && window._pwNodeByIdMap[gid] && Array.isArray(res.urltest_node)) {
					window._pwNodeByIdMap[gid].urltest_node = res.urltest_node;
				}
				if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && L.ui.changes.setIndicator) {
					try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
				}
				var msg = (act === "remove" ? "✓ " + _kwlT("Removed from policy group") + "" : "✓ " + _kwlT("Added to policy group") + "")
					+ " [" + (res.group_remark || gid) + "]: " + (res.changed_count || 0);
				if (Array.isArray(res.skipped_cycle) && res.skipped_cycle.length > 0) {
					msg += " (⚠ " + _kwlT("Skipped cycle") + ": " + res.skipped_cycle.length + ")";
				}
				if (window.pwToast) window.pwToast(msg, "ok");
			})
			.catch(function() { if (window.pwToast) window.pwToast("" + _kwlT("Network Error") + "", "err"); });
	};

	window.pwOpenBatchUrltestMenu = function(btn, ev) {
		if (!btn || typeof window.pwOpenFloatingMenu !== "function") return;
		var utGroups = [];
		Object.keys(window._pwNodeByIdMap || {}).forEach(function(k) {
			var n = window._pwNodeByIdMap[k];
			if (n && String(n.protocol || "") === "_urltest" && String(n.node_add_mode || "") !== "batch") {
				utGroups.push({ id: k, remark: n.remarks || k });
			}
		});
		if (!utGroups.length) {
			if (window.pwToast) window.pwToast("" + _kwlT("No manual URLTest / Fallback policy groups found. Create a _urltest node first.") + "", "info");
			return;
		}
		var items = [];
		utGroups.forEach(function(g) {
			items.push({
				icon: "➕",
				label: "" + _kwlT("Add to") + ": " + g.remark,
				onClick: function() { window.pwExecBatchAssignUrltest(g.id, "add"); }
			});
		});
		utGroups.forEach(function(g) {
			items.push({
				icon: "➖",
				label: "" + _kwlT("Remove from") + ": " + g.remark,
				onClick: function() { window.pwExecBatchAssignUrltest(g.id, "remove"); }
			});
		});
		window.pwOpenFloatingMenu(btn, items, ev);
	};

	window.pwCleanTimeoutNodes = function(btn) {
		if (btn && btn.disabled) return;
		var clientTimeoutIds = [];
		document.querySelectorAll('#cbi-kwall-nodes tr.cbi-section-table-row').forEach(function(tr) {
			if (tr.getAttribute("data-pw-virtual") === "1") return;
			var nid = (tr.id || "").replace("cbi-kwall-", "");
			if (!nid) return;
			var uErr = tr.querySelector("td.pw-urltest a.pw-lat-link.is-err");
			var tErr = tr.querySelector("td.pw-tcping a.pw-lat-link.is-err");
			var uOk = tr.querySelector("td.pw-urltest a.pw-lat-link.is-fast, td.pw-urltest a.pw-lat-link.is-mid");
			if (!uOk && (uErr || tErr)) clientTimeoutIds.push(nid);
		});
		if (btn) btn.disabled = true;
		var fd = new FormData();
		fd.append("mode", "preview");
		fd.append("client_timeout_ids", clientTimeoutIds.join(","));
		fetch('' + __KWL_C_node_list_node_list_0.V.url_clean_timeout_nodes + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (btn) btn.disabled = false;
				if (!res || !res.ok || !res.count) {
					var msg = "" + _kwlT("No removable timed-out nodes found (run Batch URL Test / TCPing first; active and ★ favorite nodes are protected).") + "";
					if (window.pwToast) window.pwToast(msg, "info"); else alert(msg);
					return;
				}
				var protNote = [];
				if (res.protected_fav > 0) protNote.push("★ " + _kwlT("Favorites protected") + ": " + res.protected_fav);
				if (res.protected_ref > 0) protNote.push("" + _kwlT("In-use references protected") + ": " + res.protected_ref);
				var detailMsg = "" + _kwlT("Clean") + " " + res.count + " " + _kwlT("timed-out nodes") + "?"
					+ (res.samples && res.samples.length ? ("\n\n" + res.samples.join(" · ") + (res.count > res.samples.length ? " ..." : "")) : "")
					+ (protNote.length ? ("\n\n(" + protNote.join(" | ") + ")") : "");
				var doApply = function() {
					var fd2 = new FormData();
					fd2.append("mode", "apply");
					fd2.append("client_timeout_ids", clientTimeoutIds.join(","));
					fetch('' + __KWL_C_node_list_node_list_0.V.url_clean_timeout_nodes + '', { method: "POST", body: fd2 })
						.then(function(r) { return r.json(); })
						.then(function(r2) {
							if (r2 && r2.ok) {
								if (typeof r2.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && L.ui.changes.setIndicator) {
									try { L.ui.changes.setIndicator(r2.uci_changes_count); } catch (e) {}
								}
								if (window.pwToast) window.pwToast("🧹 " + _kwlT("Cleaned timed-out nodes") + ": " + (r2.deleted || 0), "ok");
								if (typeof window.pwRefreshNodeListInPlace === "function") window.pwRefreshNodeListInPlace();
								else window.location.reload();
							}
						});
				};
				if (typeof window.pwConfirmModal === "function") {
					window.pwConfirmModal({
						title: "🧹 " + _kwlT("Clean Timed-Out Nodes") + "",
						message: detailMsg,
						confirmText: "" + _kwlT("Clean Now") + " (" + res.count + ")",
						cancelText: "" + _kwlT("Cancel") + "",
						danger: true,
						onConfirm: doApply
					});
				} else if (confirm(detailMsg)) {
					doApply();
				}
			})
			.catch(function() {
				if (btn) btn.disabled = false;
			});
	};

	window.pwLocateActiveNode = function() {
		var doLocate = function(meta) {
			var targetId = (meta && (meta.active_node || meta.configured_node || meta.global)) || "";
			var nodeObj = (targetId && window._pwNodeByIdMap) ? window._pwNodeByIdMap[targetId] : null;
			if (!nodeObj) {
				if (window.pwToast) window.pwToast("" + _kwlT("No active proxy node is currently selected (Direct or empty).") + "", "warn");
				return;
			}
			var grp = nodeObj.group || "default";
			var curTab = document.querySelector("#node_list .cbi-tabmenu > li.cbi-tab");
			var curGrp = curTab ? curTab.getAttribute("group_name") : "";
			if (curGrp !== grp) {
				cbi_t_switch("kwall.nodes", grp);
			}
			var gArr = (window._pwNodeGroupsMap && window._pwNodeGroupsMap[grp]) || [];
			var targetIdx = -1;
			for (var i = 0; i < gArr.length; i++) {
				if (gArr[i] && gArr[i][".name"] === targetId) {
					targetIdx = i;
					break;
				}
			}
			var curMounted = (window._pwGroupMountCursor && window._pwGroupMountCursor[grp]) || 0;
			if (targetIdx >= curMounted && typeof window.pwMountMoreGroupRows === "function") {
				window.pwMountMoreGroupRows(grp, (targetIdx - curMounted) + 24);
			}
			pwApplyActiveNodeHighlight(meta);
			var tr = document.getElementById("cbi-kwall-" + targetId);
			if (!tr) return;
			if (tr.classList.contains("pw-row-hidden")) {
				var tbl = tr.closest("table.cbi-section-table");
				var rstBtn = tbl && tbl.parentElement ? tbl.parentElement.querySelector("[data-pw-reset]") : null;
				if (rstBtn) rstBtn.click();
				tr.classList.remove("pw-row-hidden");
				if (window.pwToast) window.pwToast("" + _kwlT("Reset group filter to reveal the active node.") + "", "ok");
			}
			tr.classList.remove("pw-focus-pulse");
			void tr.offsetWidth;
			tr.classList.add("pw-focus-pulse");
			try {
				tr.scrollIntoView({ behavior: "smooth", block: "center" });
			} catch (e) {
				tr.scrollIntoView();
			}
		};
		get_now_use_node(function(res) {
			doLocate(res || window._pwNowUseMeta || {});
		});
	};

	var _inFlightUrlTestCbs = {};
	function urltest_node(cbi_id, dom, onDone) {
		if (!cbi_id || !dom) {
			if (typeof onDone === "function") onDone();
			return;
		}
		if (_inFlightUrlTestCbs[cbi_id]) {
			if (typeof onDone === "function") _inFlightUrlTestCbs[cbi_id].push(onDone);
			return;
		}
		_inFlightUrlTestCbs[cbi_id] = (typeof onDone === "function") ? [onDone] : [];
		dom.dataset.busy = "1";
		dom.title = "" + _kwlT("HTTP request latency, for reference only") + "";
		pwSetLatencyPill(dom, "" + _kwlT("Check...") + "", "");
		XHR.get('' + __KWL_C_node_list_node_list_0.V.url_urltest_node + '', {
				id: cbi_id
			},
			function(x, result) {
				let state = "is-err";
				let text = "" + _kwlT("Error") + "";
				if (x && x.status == 200 && result) {
					if (result.use_time == null || String(result.use_time).trim() == "") {
						text = result.error_label || (result.http_code >= 400 ? ("HTTP " + result.http_code) : "" + _kwlT("Timeout") + "");
						if (result.error_raw) {
							dom.title = text + " — " + result.error_raw;
						}
						if (window._pwNodeOverviewMeta && window._pwNodeOverviewMeta.delays) {
							window._pwNodeOverviewMeta.delays[cbi_id] = { code: result.error_code || "failed", label: text, raw: result.error_raw || "", ts: result.tested_at || Math.floor(Date.now() / 1000) };
						}
					} else {
						let use_time = parseInt(result.use_time);
						if (use_time < 1000)
							state = "is-fast";
						else if (use_time < 2000)
							state = "is-mid";
						text = use_time + " ms";
						if (result.handshake_time != null && String(result.handshake_time).trim() !== "") {
							dom.title += "\n" + _kwlT("Initial handshake time") + ": " + result.handshake_time + " ms";
						} else if (result.unified_delay) {
							dom.title += "\n" + _kwlT("Unified Delay (RTT without handshake)") + "";
						}
						if (window._pwNodeOverviewMeta && window._pwNodeOverviewMeta.delays) {
							window._pwNodeOverviewMeta.delays[cbi_id] = { ms: use_time, code: "ok", ts: result.tested_at || Math.floor(Date.now() / 1000) };
						}
					}
				}
				pwSetLatencyPill(dom, text, state);
				dom.style.opacity = "";
				dom.dataset.busy = "0";
				var cbs = _inFlightUrlTestCbs[cbi_id] || [];
				delete _inFlightUrlTestCbs[cbi_id];
				for (var ci = 0; ci < cbs.length; ci++) {
					try { cbs[ci](); } catch (e) {}
				}
			}
		);
	}

	let _batchUrlTestState = null;
	document.addEventListener("keydown", function(ev) {
		if (ev.key === "Escape" && _batchUrlTestState && _batchUrlTestState.running) {
			_batchUrlTestState.stop = true;
		}
	});

	function pwApplyBatchUrlTestItem(cbi_id, dom, result) {
		if (!dom) return;
		let state = "is-err";
		let text = "" + _kwlT("Error") + "";
		dom.title = "" + _kwlT("HTTP request latency, for reference only") + "";
		if (result) {
			if (!result.ok || result.use_time == null || String(result.use_time).trim() === "") {
				text = result.error_label || result.label || (result.http_code >= 400 ? ("HTTP " + result.http_code) : "" + _kwlT("Timeout") + "");
				if (result.error_raw || result.raw) {
					dom.title = text + " — " + (result.error_raw || result.raw);
				}
				if (window._pwNodeOverviewMeta && window._pwNodeOverviewMeta.delays) {
					window._pwNodeOverviewMeta.delays[cbi_id] = { code: result.error_code || result.code || "failed", label: text, raw: result.error_raw || result.raw || "", ts: result.tested_at || Math.floor(Date.now() / 1000) };
				}
			} else {
				let use_time = parseInt(result.use_time, 10);
				if (use_time < 1000) state = "is-fast";
				else if (use_time < 2000) state = "is-mid";
				text = use_time + " ms";
				if (result.handshake_time != null && String(result.handshake_time).trim() !== "") {
					dom.title += "\n" + _kwlT("Initial handshake time") + ": " + result.handshake_time + " ms";
				} else if (result.unified_delay) {
					dom.title += "\n" + _kwlT("Unified Delay (RTT without handshake)") + "";
				}
				if (window._pwNodeOverviewMeta && window._pwNodeOverviewMeta.delays) {
					window._pwNodeOverviewMeta.delays[cbi_id] = { ms: use_time, code: "ok", ts: result.tested_at || Math.floor(Date.now() / 1000) };
				}
			}
		}
		pwSetLatencyPill(dom, text, state);
		dom.style.opacity = "";
		dom.dataset.busy = "0";
	}

	function urltest_visible_nodes(btn) {
		if (_batchUrlTestState && _batchUrlTestState.running) {
			_batchUrlTestState.stop = true;
			return;
		}
		if (typeof window.pwEnsureActiveGroupFullyMounted === "function") window.pwEnsureActiveGroupFullyMounted();
		const visibleContainer = document.querySelector('#cbi-kwall-nodes > .cbi-tabcontainer[style*="display:block"], #cbi-kwall-nodes > .cbi-tabcontainer[style*="display: block"]');
		if (!visibleContainer) return;
		const rows = Array.from(visibleContainer.querySelectorAll("tr.cbi-section-table-row")).filter(r => !r.classList.contains("pw-row-hidden"));
		const checkedRows = rows.filter(r => {
			const chk = r.querySelector(".nodes_select");
			return chk && chk.checked;
		});
		const targetRows = checkedRows.length > 0 ? checkedRows : rows;
		const tasks = [];
		targetRows.forEach(r => {
			const id = r.id.replace("cbi-kwall-", "");
			const link = r.querySelector("td.pw-urltest a");
			if (id && link && link.dataset.busy !== "1") tasks.push({ id: id, dom: link });
		});
		if (tasks.length === 0) return;
		const isInputBtn = (btn && btn.tagName === "INPUT");
		const origLabel = btn ? (btn.dataset.origLabel || (isInputBtn ? btn.value : btn.textContent)) : "";
		if (btn) btn.dataset.origLabel = origLabel;
		const setBtnText = (txt) => {
			if (!btn) return;
			if (isInputBtn) btn.value = txt; else btn.textContent = txt;
		};
		const CHUNK_SIZE = 18;
		const survivors = [];
		const state = { running: true, stop: false, done: 0, total: tasks.length, cursor: 0 };
		_batchUrlTestState = state;
		const updateBtn = () => setBtnText("" + _kwlT("Stop Test") + " (" + state.done + "/" + state.total + ")");

		const finishAll = () => {
			state.running = false;
			setBtnText(origLabel);
			if (window.pwHydrateNodeMetaBadges) window.pwHydrateNodeMetaBadges(visibleContainer);
			if (window.pwNodeSort && typeof window.pwNodeSort.refreshAll === "function") window.pwNodeSort.refreshAll();
		};

		const runStallStage = () => {
			if (state.stop || survivors.length === 0) {
				finishAll();
				return;
			}
			survivors.sort((a, b) => a.ms - b.ms);
			const topSurvivors = survivors.slice(0, 10);
			setBtnText("" + _kwlT("Stop Test") + " · 32KB (" + topSurvivors.length + ")...");
			const fd2 = new FormData();
			fd2.append("stage", "stall");
			fd2.append("top_k", "10");
			fd2.append("ids", topSurvivors.map(s => s.id).join(","));
			fetch('' + __KWL_C_node_list_node_list_0.V.url_compound_node_check + '', { method: "POST", body: fd2 })
				.then(r => r.json())
				.then(res => {
					if (state.stop) {
						finishAll();
						return;
					}
					if (res && res.wan_flapped) {
						if (window.pwToast) window.pwToast("🛡 " + _kwlT("Physical WAN link flapped during probe; skipped marking nodes Stalled to prevent false positives.") + "", "warn");
						finishAll();
						return;
					}
					const rmap = (res && res.results) || {};
					window._pwNodeOverviewMeta = window._pwNodeOverviewMeta || {};
					window._pwNodeOverviewMeta.stalls = window._pwNodeOverviewMeta.stalls || {};
					let stallCnt = 0;
					Object.keys(rmap).forEach(nid => {
						const rec = rmap[nid];
						if (rec && rec.stalled) {
							stallCnt++;
							window._pwNodeOverviewMeta.stalls[nid] = rec;
						} else {
							delete window._pwNodeOverviewMeta.stalls[nid];
						}
					});
					if (stallCnt > 0 && window.pwToast) {
						window.pwToast("🩺 " + _kwlT("Compound Check Complete") + ": ⚠ " + stallCnt + " " + _kwlT("Stalled") + "", "warn");
					}
					finishAll();
				})
				.catch(() => finishAll());
		};

		const runNextChunk = () => {
			if (state.stop) {
				finishAll();
				return;
			}
			if (state.cursor >= state.total) {
				runStallStage();
				return;
			}
			const chunk = tasks.slice(state.cursor, state.cursor + CHUNK_SIZE);
			state.cursor += chunk.length;
			chunk.forEach(it => {
				it.dom.dataset.busy = "1";
				pwSetLatencyPill(it.dom, "" + _kwlT("Check...") + "", "");
			});
			const fd = new FormData();
			fd.append("ids", chunk.map(it => it.id).join(","));
			fetch('' + __KWL_C_node_list_node_list_0.V.url_batch_urltest + '', { method: "POST", body: fd })
				.then(r => r.json())
				.then(res => {
					const rmap = (res && res.results) || {};
					chunk.forEach(it => {
						const rec = rmap[it.id];
						pwApplyBatchUrlTestItem(it.id, it.dom, rec);
						const obj = window._pwNodeByIdMap && window._pwNodeByIdMap[it.id];
						const isNormal = !obj || String(obj.protocol || "").indexOf("_") !== 0;
						const ms = rec && rec.use_time != null ? parseInt(rec.use_time, 10) : 0;
						if (isNormal && ms > 0) survivors.push({ id: it.id, ms: ms });
						state.done++;
					});
					if (state.running) updateBtn();
					runNextChunk();
				})
				.catch(() => {
					chunk.forEach(it => {
						it.dom.dataset.busy = "0";
						pwSetLatencyPill(it.dom, "" + _kwlT("Error") + "", "is-err");
						state.done++;
					});
					if (state.running) updateBtn();
					runNextChunk();
				});
		};
		updateBtn();
		runNextChunk();
	}

	function readCachedTcping(address, port) {
		if (!address || !port) return null;
		try {
			const raw = window.localStorage && localStorage.getItem("tcping:" + address + ":" + port);
			if (!raw) return null;
			const obj = JSON.parse(raw);
			if (obj && obj.savetime && (Date.now() - obj.timestamp) < obj.savetime) {
				return obj;
			}
			localStorage.removeItem("tcping:" + address + ":" + port);
		} catch (e) {}
		return null;
	}

	function saveCachedPing(type, address, port, val) {
		if ((type !== "tcping" && type !== "icmp") || !address) return;
		try {
			if (!window.localStorage) return;
			localStorage.setItem(type + ":" + address + ":" + port, JSON.stringify({
				timestamp: Date.now(),
				savetime: (val >= 0 ? 150 : 60) * 1000,
				value: val
			}));
		} catch (e) {}
	}

	var _inFlightPingCbs = {};
	function ping_node(cbi_id, dom, type, onDone) {
		if (!dom || !cbi_id) {
			if (typeof onDone === "function") onDone();
			return;
		}
		if (type === "tcping" && dom.dataset.udpDelegate === "1") {
			var trRow = dom.closest && dom.closest("tr");
			var uDom = trRow && trRow.querySelector("td.pw-urltest a.pw-lat-link");
			return urltest_node(cbi_id, uDom || dom, onDone);
		}
		var inflightKey = String(type || "tcping") + ":" + cbi_id;
		if (_inFlightPingCbs[inflightKey]) {
			if (typeof onDone === "function") _inFlightPingCbs[inflightKey].push(onDone);
			return;
		}
		const full = get_address_full(cbi_id);
		const nObj = window._pwNodeByIdMap && window._pwNodeByIdMap[cbi_id];
		const hasNodeRef = !!(nObj && (nObj.address || nObj.protocol === "warp" || nObj.protocol === "masque"));
		if ((type == "icmp" && full.address != "") || (type == "tcping" && ((full.address != "" && full.port != "") || hasNodeRef))) {
			_inFlightPingCbs[inflightKey] = (typeof onDone === "function") ? [onDone] : [];
			dom.dataset.busy = "1";
			dom.style.opacity = "";
			pwSetLatencyPill(dom, "" + _kwlT("Check...") + "", "");
			XHR.get('' + __KWL_C_node_list_node_list_0.V.url_ping_node + '', {
					id: cbi_id,
					address: full.address,
					port: full.port,
					type: type
				},
				function(x, result) {
					let state = "is-err";
					let text = "" + _kwlT("Error") + "";
					if (x && x.status == 200 && result) {
						var pmode = result.probe_mode || (type === "icmp" ? "ICMP" : "TCP");
						if (result.udp_only && (result.ping == null || String(result.ping).trim() === "")) {
							state = "is-mid";
							text = "UDP · " + _kwlT("URL Test") + "";
							dom.dataset.udpDelegate = "1";
							dom.title = "" + _kwlT("UDP/QUIC protocol (no TCP port); click to run real tunnel URL test") + "";
						} else if (result.ping == null || String(result.ping).trim() == "") {
							dom.dataset.udpDelegate = "0";
							if (result.cdn_error) {
								text = "CDN " + result.cdn_error;
								dom.title = "" + _kwlT("CDN edge reachable, but origin backend returned HTTP") + " " + result.cdn_error;
							} else if (result.error_label) {
								text = result.error_label;
							} else {
								text = "" + _kwlT("Timeout") + "";
							}
							if (full.address) saveCachedPing(type, full.address, full.port, -1);
							if (window._pwNodeOverviewMeta && window._pwNodeOverviewMeta.detects) {
								window._pwNodeOverviewMeta.detects[cbi_id] = { ping: -1, mode: pmode, err: result.cdn_error ? ("CDN " + result.cdn_error) : "", ts: Math.floor(Date.now() / 1000) };
							}
						} else {
							dom.dataset.udpDelegate = "0";
							var ping = parseInt(result.ping, 10);
							var isL7Mode = (pmode === "WS" || pmode === "XHTTP" || pmode === "HTTP" || pmode === "TLS" || pmode === "QUIC" || pmode === "CORE");
							var fastCeil = isL7Mode ? 220 : 100;
							var midCeil = isL7Mode ? 450 : 200;
							if (ping < fastCeil)
								state = "is-fast";
							else if (ping < midCeil)
								state = "is-mid";
							text = ping + " ms";
							if (result.ws_upgraded) {
								dom.title = "WS HTTP 101 " + _kwlT("origin protocol upgrade verified") + " · " + ping + " ms · " + _kwlT("Click to retest") + "";
							} else if (result.http_code && result.http_code !== 101 && (nObj && (nObj.transport === "ws" || nObj.transport === "httpupgrade"))) {
								dom.title = pmode + " " + _kwlT("handshake latency") + " (HTTP " + result.http_code + " · " + _kwlT("non-101 response, click URL Test to verify tunnel") + ")";
							} else {
								dom.title = pmode + " " + _kwlT("handshake latency") + " · " + _kwlT("Click to retest") + "";
							}
							if (full.address) saveCachedPing(type, full.address, full.port, ping);
							if (window._pwNodeOverviewMeta && window._pwNodeOverviewMeta.detects) {
								window._pwNodeOverviewMeta.detects[cbi_id] = { ping: ping, mode: pmode, ok: true, ts: Math.floor(Date.now() / 1000) };
							}
						}
					}
					pwSetLatencyPill(dom, text, state);
					dom.dataset.busy = "0";
					var cbs = _inFlightPingCbs[inflightKey] || [];
					delete _inFlightPingCbs[inflightKey];
					for (var ci = 0; ci < cbs.length; ci++) {
						try { cbs[ci](); } catch (e) {}
					}
				}
			);
		} else {
			if (typeof onDone === "function") onDone();
		}
	}

	let _batchTcpingState = null;
	function tcping_visible_nodes(btn, ev) {
		if (ev) {
			ev.preventDefault();
			ev.stopPropagation();
		}
		if (_batchTcpingState && _batchTcpingState.running) {
			_batchTcpingState.stop = true;
			return;
		}
		if (typeof window.pwEnsureActiveGroupFullyMounted === "function") window.pwEnsureActiveGroupFullyMounted();
		const visibleContainer = document.querySelector('#cbi-kwall-nodes > .cbi-tabcontainer[style*="display:block"], #cbi-kwall-nodes > .cbi-tabcontainer[style*="display: block"]');
		if (!visibleContainer) return;
		const rows = Array.from(visibleContainer.querySelectorAll("tr.cbi-section-table-row")).filter(r => !r.classList.contains("pw-row-hidden"));
		const checkedRows = rows.filter(r => {
			const chk = r.querySelector(".nodes_select");
			return chk && chk.checked;
		});
		const targetRows = checkedRows.length > 0 ? checkedRows : rows;
		const tasks = [];
		targetRows.forEach(r => {
			const id = r.id.replace("cbi-kwall-", "");
			const full = get_address_full(id);
			const link = r.querySelector("td.pw-tcping a");
			if (id && full.address && full.port && link) {
				tasks.push({ id: id, dom: link });
			}
		});
		if (tasks.length === 0) return;
		const isIconBtn = !!(btn && btn.classList && btn.classList.contains("pw-th-tcping-btn"));
		const isInputBtn = !!(btn && btn.tagName === "INPUT");
		const origLabel = btn ? (btn.dataset.origLabel || (isIconBtn ? (btn.title || "" + _kwlT("Batch TCPing") + "") : (isInputBtn ? btn.value : btn.textContent))) : "";
		if (btn) btn.dataset.origLabel = origLabel;
		const state = { running: true, stop: false, done: 0, total: tasks.length, idx: 0, active: 0 };
		_batchTcpingState = state;
		const updateBtn = () => {
			if (!btn) return;
			const progTxt = "" + _kwlT("Stop Test") + " (" + state.done + "/" + state.total + ")";
			if (isIconBtn) {
				btn.classList.add("is-spinning");
				btn.title = progTxt;
			} else if (isInputBtn) {
				btn.value = progTxt;
			} else {
				btn.textContent = progTxt;
			}
		};
		const finishIfDone = () => {
			if (state.active === 0 && (state.stop || state.idx >= state.total)) {
				state.running = false;
				if (!btn) return;
				if (isIconBtn) {
					btn.classList.remove("is-spinning");
					btn.title = origLabel;
				} else if (isInputBtn) {
					btn.value = origLabel;
				} else {
					btn.textContent = origLabel;
				}
			}
		};
		const nextTask = () => {
			if (state.stop || state.idx >= state.total) {
				finishIfDone();
				return;
			}
			const item = tasks[state.idx++];
			state.active++;
			ping_node(item.id, item.dom, "tcping", function() {
				state.active--;
				state.done++;
				if (state.running) updateBtn();
				nextTask();
			});
		};
		updateBtn();
		const workers = Math.min(8, tasks.length);
		for (let w = 0; w < workers; w++) {
			nextTask();
		}
	}

	function toggle_auto_tcping(chk) {
		const on = !!(chk && chk.checked);
		pwWriteLocalPref(PW_LS_AUTO_TCPING, on ? "1" : "0");
		auto_detection_time = on ? "tcping" : "0";
		if (on) {
			const spans = document.getElementsByClassName("tcping_value");
			for (let i = 0; i < spans.length; i++) {
				const a = spans[i].firstElementChild;
				if (a && a.innerText.trim() === "" + _kwlT("Test") + "") {
					pwSetLatencyPill(a, "---", "");
				}
			}
			pingAllNodes();
		} else {
			ajax.abortAll();
			const spans = document.getElementsByClassName("tcping_value");
			for (let i = 0; i < spans.length; i++) {
				const cbi_id = spans[i].getAttribute("cbiid");
				const a = spans[i].firstElementChild;
				if (a && a.innerText.trim() === "---") {
					pwSetLatencyPill(a, "" + _kwlT("Test") + "", "");
					a.onclick = function () {
						ping_node(cbi_id, this, "tcping");
					};
				}
			}
		}
	}

	function pingAllNodes(scopeGroup) {
		if (auto_detection_time == "icmp" || auto_detection_time == "tcping") {
			const now = Date.now();
			const nodes = [];
			let scopeRoot = document;
			if (scopeGroup) {
				scopeRoot = document.getElementById("container.kwall.nodes." + scopeGroup) || document;
			}
			const ping_value = scopeRoot.getElementsByClassName(auto_detection_time == "tcping" ? 'tcping_value' : 'ping_value');
			for (let i = 0; i < ping_value.length; i++) {
				const cbi_id = ping_value[i].getAttribute("cbiid");
				const full = get_address_full(cbi_id);
				if ((auto_detection_time == "icmp" && full.address != "" ) || (auto_detection_time == "tcping" && full.address != "" && full.port != "")) {
					let flag = false;
					for (let j = 0; j < nodes.length; j++) {
						if (nodes[j].address == full.address && nodes[j].port == full.port) {
							nodes[j].indexs = nodes[j].indexs + "," + i;
							flag = true;
							break;
						}
					}
					if (flag)
						continue;

					const cacheData = JSON.parse(localStorage.getItem(auto_detection_time + ":" + full.address + ":" + full.port));
					if (cacheData && cacheData.savetime && (now - cacheData.timestamp) < cacheData.savetime) {
						const a = ping_value[i].firstElementChild;
						let state = "is-err";
						let txt = "" + _kwlT("Timeout") + "";
						if (cacheData.value >= 0) {
							txt = cacheData.value + " ms";
							if (cacheData.value < 100)
								state = "is-fast";
							else if (cacheData.value < 200)
								state = "is-mid";
						}
						pwSetLatencyPill(a, txt, state);
						a.onclick = function () {
							ping_node(cbi_id, this, auto_detection_time);
						};
					} else {
						localStorage.removeItem(auto_detection_time + ":" + full.address + ":" + full.port);
						nodes.push({
							indexs: i + "",
							address: full.address,
							port: full.port
						});
					}
				}
			}

			const _xhr = (index) => {
				return new Promise((res) => {
					const dom = nodes[index];
					if (!dom) { res(); return; }
					ajax.post('' + __KWL_C_node_list_node_list_0.V.url_ping_node + '', {
						index: dom.indexs,
						address: dom.address,
						port: dom.port,
						type: auto_detection_time
					},
					function(x, result) {
						if (x && x.status == 200 && result) {
							let strs = dom.indexs.split(",");
							for (let i = 0; i < strs.length; i++) {
								const a = ping_value[strs[i]].firstElementChild;
								const cbi_id = ping_value[strs[i]].getAttribute("cbiid");
								let state = "is-err";
								let text = "" + _kwlT("Timeout") + "";
								if (result.ping !== null && result.ping.trim() !== "") {
									let ping = parseInt(result.ping);
									const cache_data = {
										dom_id: strs[i],
										timestamp: Date.now(),
										savetime: 150 * 1000,
										value: ping
									};
									localStorage.setItem(auto_detection_time + ":" + dom.address + ":" + dom.port, JSON.stringify(cache_data));
									text = result.ping + " ms";
									if (ping < 100)
										state = "is-fast";
									else if (ping < 200)
										state = "is-mid";
								} else {
									const cache_data = {
										dom_id: strs[i],
										timestamp: Date.now(),
										savetime: 60 * 1000,
										value: -1
									};
									localStorage.setItem(auto_detection_time + ":" + dom.address + ":" + dom.port, JSON.stringify(cache_data));
								}
								pwSetLatencyPill(a, text, state);
								a.onclick = function () {
									ping_node(cbi_id, this, auto_detection_time);
								};
							}
						}
						res();
					},
					5000,
					function(x) {
						let strs = dom.indexs.split(",");
						for (let i = 0; i < strs.length; i++) {
							const a = ping_value[strs[i]].firstElementChild;
							const cbi_id = ping_value[strs[i]].getAttribute("cbiid");
							pwSetLatencyPill(a, "" + _kwlT("Timeout") + "", "is-err");
							a.onclick = function () {
								ping_node(cbi_id, this, auto_detection_time);
							};
						}
						res();
					}
				);
				})
			}

			const myEpoch = ajax.epoch;
			let task = -1;
			const thread = () => {
				if (myEpoch !== ajax.epoch) return;
				task = task + 1;
				if (nodes[task]) {
					_xhr(task).then(thread);
				}
			};
			const workers = Math.min(2, nodes.length);
			for (let i = 0; i < workers; i++) {
				thread();
			}
		}
	}

	function initSortableForTable(table) {
		if (!table) return null;
		let group = table.id.replace("cbi-kwall-nodes-", "").replace("-table", "")
		var root = table.querySelector('tbody') || table;
		if (root._sortable_initialized) return root._sortable_instance;
		root._sortable_initialized = true;
		var opts = {
			handle: ".drag-handle",
			draggable: "tr.cbi-section-table-row",
			animation: 150,
			ghostClass: "dragging-row",
			fallbackOnBody: true,
			forceFallback: false,
			swapThreshold: 0.65,
			disabled: !!table._pwDragLocked,
			onEnd: function (evt) {
				if (table._pwDragLocked) return;
				set_order(group);
			}
		};
		try {
			var instance = Sortable.create(root, opts);
			root._sortable_instance = instance;
			return instance;
		} catch (err) {
			root._sortable_initialized = false;
			console.error("Sortable init failed:", err);
			return null;
		}
	}

	function escape_html(s) {
		return String(s == null ? "" : s).replace(/[&<>"']/g, c => ({
			"&":"&amp;", "<":"&lt;", ">":"&gt;", '"':"&quot;", "'":"&#39;"
		}[c]));
	}

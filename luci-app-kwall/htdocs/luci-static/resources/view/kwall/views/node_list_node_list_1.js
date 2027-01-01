/* KWall Static View Bundle: node_list_node_list_1 (browser-cached, named context) */
var __KWL_C_node_list_node_list_1 = (window.kwlPopCtx ? window.kwlPopCtx('node_list_node_list_1') : ((window.__KWL_Q && window.__KWL_Q.node_list_node_list_1 && window.__KWL_Q.node_list_node_list_1.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
function normalize_group_name(value, groups) {
		const name = value.trim();
		return groups.find(group => group.toLowerCase() === name.toLowerCase()) || name;
	}

	function init_group_dropdown(div_id) {
		const container = document.getElementById(div_id);
		if (!container || container._group_ready || container._group_loading) return;
		const tabs = document.querySelector("#node_list .cbi-tabmenu");
		if (!tabs) {
			setTimeout(() => init_group_dropdown(div_id), 50);
			return;
		}

		const choices = { "default": "" + _kwlT("default") + "" };
		const groups = ["default"];
		tabs.querySelectorAll("li[group_name]").forEach(function(tab) {
			const group = tab.getAttribute("group_name");
			if (group !== "default" && !groups.includes(group)) {
				choices[group] = group;
				groups.push(group);
			}
		});
		const input = container.querySelector("input");
		if ((__KWL_C_node_list_node_list_1.R.is_js_luci)) {
		container._group_loading = true;
		L.require("ui").then(function(ui) {
			const widget = new ui.Dropdown("default", choices, {
				id: input.id,
				name: input.name,
				multiple: false,
				optional: false,
				create: true,
				sort: groups,
				custom_placeholder: "-- " + _kwlT("custom") + " --"
			});
			const dropdown = widget.render();
			dropdown.addEventListener("keydown", function(e) {
				if (!e.target.classList.contains("create-item-input") ||
					(e.key !== "Enter" && e.keyCode !== 13)) return;
				if (e.isComposing) {
					e.stopPropagation();
					return;
				}
				const values = Array.from(dropdown.querySelectorAll("ul.dropdown > li[data-value]:not([unselectable])"), li => li.dataset.value);
				e.target.value = normalize_group_name(e.target.value, values);
				if (!e.target.value) {
					e.preventDefault();
					e.stopPropagation();
				}
			}, true);
			const customInput = dropdown.querySelector(".create-item-input");
			customInput.parentNode.removeAttribute("data-value");
			customInput.setAttribute("inputmode", "text");
			customInput.setAttribute("enterkeyhint", "done");
			dropdown.addEventListener("cbi-dropdown-change", function() {
				customInput.value = "";
			});
			container.replaceChild(dropdown, input);
			container._group_widget = widget;
			container._group_ready = true;
			container._group_loading = false;
		}).catch(function(error) {
			container._group_loading = false;
			console.error("Group dropdown init failed:", error);
			alert("" + _kwlT("Error") + "");
		});
		} else {
		input.disabled = false;
		input.addEventListener("blur", function() {
			input.value = normalize_group_name(input.value, groups) || "default";
		});
		input.addEventListener("keydown", function(e) {
			if ((e.key === "Enter" || e.keyCode === 13) && !e.isComposing) {
				e.preventDefault();
				e.stopPropagation();
				input.blur();
			}
		});
		cbi_combobox_init(input.id, choices, "" + _kwlT("default") + "", "-- " + _kwlT("custom") + " --");
		container._group_ready = true;
		}
	}

	function get_group_value(div_id) {
		const container = document.getElementById(div_id);
		return (container._group_widget ? container._group_widget.getValue() : container.querySelector("input").value) || "default";
	}

	function close_group_dropdown(div_id) {
		const container = document.getElementById(div_id);
		if (!container) return;
		const dropdown = container.querySelector(".cbi-dropdown[open]");
		if (dropdown) dropdown.dispatchEvent(new CustomEvent("cbi-dropdown-close"));
		const input = container.querySelector(".create-item-input");
		if (input) input.value = "";
	}

	let pwOmniTimer = null;
	let pwOmniClassified = null;

	window.pwOpenOmniboxImport = function() {
		add_link_div.open();
	};

	const add_link_div = {
		open() {
			if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
			const wrap = document.getElementById("add_link_modal_mask");
			if (wrap) wrap.classList.add("is-open");
			document.body.style.overflow = "hidden";
			init_group_dropdown("addlink_group_custom");
			const qrBtn = document.getElementById("pw_omni_qr_btn");
			if (qrBtn && window.pwHasNativeQrDecoder && window.pwHasNativeQrDecoder()) {
				qrBtn.style.display = "inline-flex";
			}
			const ta = document.getElementById("nodes_link");
			if (ta) {
				if (!ta.dataset.qrPasteBound) {
					ta.dataset.qrPasteBound = "1";
					ta.addEventListener("paste", function(ev) {
						var items = ev.clipboardData && ev.clipboardData.items;
						if (!items) return;
						for (var i = 0; i < items.length; i++) {
							if (items[i].type && items[i].type.indexOf("image/") === 0) {
								var blob = items[i].getAsFile();
								if (blob) {
									ev.preventDefault();
									add_link_div.loadQrImage(blob);
									return;
								}
							}
						}
					});
				}
				ta.focus();
				this.schedulePreview();
			}
		},
		close() {
			close_group_dropdown("addlink_group_custom");
			const wrap = document.getElementById("add_link_modal_mask");
			if (wrap) wrap.classList.remove("is-open");
			document.body.style.overflow = "";
		},
		loadQrImage(file) {
			if (!file || typeof window.pwDecodeQrImageFile !== "function") return;
			window.pwDecodeQrImageFile(file, function(ok, text) {
				if (!ok) {
					var msg = (text === "UNSUPPORTED")
						? "" + _kwlT("Current browser does not support native QR decoding; please paste the share link directly.") + ""
						: "" + _kwlT("No QR code detected in this image; please try a clearer screenshot.") + "";
					if (window.pwToast) window.pwToast(msg, "warn"); else alert(msg);
					return;
				}
				const ta = document.getElementById("nodes_link");
				if (ta) {
					ta.value = (ta.value.trim() ? (ta.value.trim() + "\n") : "") + text;
					add_link_div.schedulePreview();
					if (window.pwToast) window.pwToast("📷 " + _kwlT("QR code decoded successfully") + "", "ok");
				}
			});
		},
		loadFile(file) {
			if (!file) return;
			if (file.type && file.type.indexOf("image/") === 0) {
				this.loadQrImage(file);
				return;
			}
			const reader = new FileReader();
			reader.onload = function(ev) {
				const ta = document.getElementById("nodes_link");
				if (ta) {
					ta.value = String(ev.target.result || "");
					add_link_div.schedulePreview();
				}
			};
			reader.readAsText(file);
		},
		schedulePreview() {
			if (pwOmniTimer) clearTimeout(pwOmniTimer);
			pwOmniTimer = setTimeout(function() { add_link_div.runPreview(); }, 220);
		},
		runPreview() {
			const ta = document.getElementById("nodes_link");
			const badgeBox = document.getElementById("pw_omni_preview_bar");
			const subNameRow = document.getElementById("pw_omni_sub_remark_row");
			const grpRow = document.getElementById("pw_omni_group_row");
			if (!ta || !badgeBox) return;
			const txt = ta.value.trim();
			if (!txt) {
				pwOmniClassified = null;
				badgeBox.style.display = "none";
				if (subNameRow) subNameRow.style.display = "none";
				if (grpRow) grpRow.style.display = "";
				return;
			}
			const fd = new FormData();
			fd.append("mode", "preview");
			fd.append("content", txt);
			fetch('' + __KWL_C_node_list_node_list_1.V.url_smart_import + '', { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					pwOmniClassified = res;
					badgeBox.style.display = "block";
					if (res && res.ok && res.kind === "subscription") {
						const subCnt = Number(res.count || 1);
						const cntTag = subCnt > 1 ? (' ×' + subCnt) : '';
						badgeBox.innerHTML = '<span class="pw-pill pw-pill-blue">📡 ' + _kwlT("Detected Subscription URL") + '' + cntTag + (res.unwrapped ? ' (' + _kwlT("Protocol Unwrapped") + ')' : '') + '</span> '
							+ '<code style="font-size:11.5px;word-break:break-all;">' + escape_html(res.url) + (subCnt > 1 ? ' …' : '') + '</code>';
						if (subNameRow) {
							subNameRow.style.display = (subCnt > 1) ? "none" : "";
							const rInp = document.getElementById("pw_omni_sub_remark");
							if (rInp && !rInp.dataset.userEdited) rInp.value = (subCnt > 1) ? "" : (res.name || "");
						}
						if (grpRow) grpRow.style.display = "none";
					} else if (res && res.ok && res.kind === "nodes") {
						let extra = (res.provider_count > 0) ? (' + ' + res.provider_count + ' proxy-providers') : '';
						let protoInfo = (Array.isArray(res.protocols) && res.protocols.length) ? (' <span style="font-size:11.5px;opacity:0.82;">[' + escape_html(res.protocols.slice(0, 3).join(" · ")) + ']</span>') : '';
						badgeBox.innerHTML = '<span class="pw-pill pw-pill-green">🧩 ' + escape_html(res.format || "Nodes") + ' · ' + (res.count || 0) + ' ' + _kwlT("nodes") + '' + escape_html(extra) + '</span>'
							+ protoInfo
							+ (res.samples && res.samples.length ? (' <span style="font-size:11.5px;opacity:0.75;">(' + escape_html(res.samples.slice(0, 3).join(", ")) + (res.count > 3 ? "…" : "") + ')</span>') : '');
						if (subNameRow) subNameRow.style.display = "none";
						if (grpRow) grpRow.style.display = "";
					} else {
						badgeBox.innerHTML = '<span class="pw-pill pw-pill-amber">' + escape_html((res && res.message) || "" + _kwlT("Unrecognized format") + "") + '</span>';
					}
				})
				.catch(function() {});
		},
		add_node() {
			const rawInput = document.getElementById("nodes_link").value.replace(/\r\n|\r/g, "\n").trim();
			if (!rawInput) {
				document.getElementById("nodes_link").focus();
				return;
			}
			const rInp = document.getElementById("pw_omni_sub_remark");
			const subRemark = (pwOmniClassified && pwOmniClassified.kind === "subscription" && Number(pwOmniClassified.count || 1) === 1)
				? ((rInp && rInp.value.trim()) || pwOmniClassified.name || "")
				: "";
			const group = get_group_value("addlink_group_custom");
			this.uploadUnifiedChunks(rawInput, group, subRemark);
		},
		uploadUnifiedChunks(payload, group, subRemark) {
			const dom = document.getElementById('modal-mask');
			dom.classList.add('is-open');
			const renderProgress = function(stepTxt) {
				dom.innerHTML = '<div class="cbi-section pw-modal-card" style="width:auto;padding:16px 24px;font-weight:600;">' + _kwlT("Processing, please wait…") + '' + (stepTxt ? (' ' + escape_html(stepTxt)) : '') + '</div>';
			};
			renderProgress("");
			const chunkSize = 32768;
			const totalChunks = Math.max(1, Math.ceil(payload.length / chunkSize));
			const uploadId = Date.now().toString(36) + "_" + Math.random().toString(36).slice(2, 9);
			let idx = 0;

			function sendChunk() {
				if (totalChunks > 1) renderProgress("(" + (idx + 1) + "/" + totalChunks + ")");
				const fd = new FormData();
				fd.append("mode", "apply");
				fd.append("upload_id", uploadId);
				fd.append("chunk", payload.substring(idx * chunkSize, (idx + 1) * chunkSize));
				fd.append("chunk_index", idx);
				fd.append("total_chunks", totalChunks);
				fd.append("group", group || "");
				if (subRemark) fd.append("remark", subRemark);
				fd.append("auto_start", "0");
				fetch('' + __KWL_C_node_list_node_list_1.V.url_smart_import + '', { method: "POST", body: fd })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (!res || !res.ok) {
							dom.innerHTML = '';
							dom.classList.remove('is-open');
							const msg = (res && (res.message || (res.data && res.data.message))) || "" + _kwlT("Error") + "";
							if (window.pwToast) window.pwToast(msg, "err"); else alert(msg);
							return;
						}
						idx++;
						if (idx < totalChunks) {
							sendChunk();
							return;
						}
						dom.innerHTML = '';
						dom.classList.remove('is-open');
						if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && L.ui.changes.setIndicator) {
							try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
						}
						if (typeof window.pwBumpStateRev === "function") window.pwBumpStateRev();

						if (res.kind === "subscription" || res.mode === "subscribe") {
							const subsArr = Array.isArray(res.subs) && res.subs.length ? res.subs : (res.sub_id ? [{ id: res.sub_id, remark: res.remark || subRemark, url: res.url || payload }] : []);
							window._pwOvSubsCache = Array.isArray(window._pwOvSubsCache) ? window._pwOvSubsCache : [];
							subsArr.forEach(function(sItem) {
								if (!sItem || !sItem.id) return;
								let found = false;
								for (let si = 0; si < window._pwOvSubsCache.length; si++) {
									if (window._pwOvSubsCache[si].id === sItem.id) {
										window._pwOvSubsCache[si].remark = sItem.remark || window._pwOvSubsCache[si].remark;
										window._pwOvSubsCache[si].url = sItem.url || window._pwOvSubsCache[si].url;
										found = true;
										break;
									}
								}
								if (!found) {
									window._pwOvSubsCache.push({ id: sItem.id, remark: sItem.remark || "", url: sItem.url || "" });
								}
							});
							if (typeof window.pwLoadNodeOverview === "function") window.pwLoadNodeOverview(true);
							add_link_div.close();

							if (!res.triggered && subsArr.length === 1 && typeof window.ManualSubscribe === "function") {
								window.ManualSubscribe(subsArr[0].id);
								return;
							}
							if (!res.triggered && subsArr.length === 1) {
								XHR.get('' + __KWL_C_node_list_node_list_1.V.url_subscribe_manual + '', { section: subsArr[0].id }, function() {
									if (window.pwOpenSubscribeModal) {
										window.pwOpenSubscribeModal({ redirectUrl: '' + __KWL_C_node_list_node_list_1.V.url_node_list + '', onClose: function() { window.location.href = '' + __KWL_C_node_list_node_list_1.V.url_node_list + ''; } });
									} else {
										window.location.href = '' + __KWL_C_node_list_node_list_1.V.url_node_list + '';
									}
								});
								return;
							}
							if (window.pwOpenSubscribeModal) {
								const qsWasOv = (window.pwNodeMgrActiveTab === "overview");
								let qsRefreshed = false;
								window.pwOpenSubscribeModal({
									redirectUrl: res.redirect || '' + __KWL_C_node_list_node_list_1.V.url_node_list + '',
									goText: "" + _kwlT("View Node List") + "",
									doneTpl: qsWasOv ? "" + _kwlT("Subscription completed, refreshing Subscription Overview in %s seconds...") + "" : "" + _kwlT("Subscription completed, opening Node List in %s seconds...") + "",
									warnTpl: qsWasOv ? "" + _kwlT("Subscription finished with warnings, refreshing Subscription Overview in %s seconds...") + "" : "" + _kwlT("Subscription finished with warnings, opening Node List in %s seconds...") + "",
									onFinish: function() {
										qsRefreshed = true;
										if (window.pwLoadNodeOverview) window.pwLoadNodeOverview(true);
										if (window.pwRefreshNodeListInPlace) window.pwRefreshNodeListInPlace();
									},
									onGoClick: function(r, closeFn) {
										if (typeof window.pwSwitchNodeMgrTab === "function") {
											closeFn();
											window.pwSwitchNodeMgrTab("list");
											return true;
										}
										return false;
									},
									onCountdownDone: function(r, closeFn) {
										if (typeof window.pwRefreshNodeListInPlace === "function") {
											closeFn();
											if (!qsWasOv && typeof window.pwSwitchNodeMgrTab === "function") window.pwSwitchNodeMgrTab("list");
											return true;
										}
										return false;
									},
									onClose: function(done) {
										if (done && !qsRefreshed) {
											if (window.pwLoadNodeOverview) window.pwLoadNodeOverview(true);
											if (window.pwRefreshNodeListInPlace) window.pwRefreshNodeListInPlace();
											else location.reload();
										}
									}
								});
							}
							return;
						}

						add_link_div.close();
						const impCnt = (typeof res.imported_count === "number") ? res.imported_count : (res.count || 0);
						if (window.pwToast) {
							window.pwToast("" + _kwlT("Nodes imported.") + " (" + impCnt + ")", "ok");
						}
						if (typeof window.pwRefreshNodeListInPlace === "function") {
							window.pwRefreshNodeListInPlace(res.group || group || undefined);
							if (window.pwLoadNodeOverview) window.pwLoadNodeOverview(true);
						} else {
							window.location.href = res.redirect || '' + __KWL_C_node_list_node_list_1.V.url_node_list + '';
						}
					})
					.catch(function(e) {
						dom.innerHTML = '';
						dom.classList.remove('is-open');
						const msg = (e && e.message) ? e.message : "" + _kwlT("Network Error") + "";
						if (window.pwToast) window.pwToast(msg, "err"); else alert(msg);
					});
			}
			sendChunk();
		}
	};

	const reassign_group_div = {
		open() {
			const ids = [];
			const visibleContainer = document.querySelector('#cbi-kwall-nodes > .cbi-tabcontainer[style*="display:block"], #cbi-kwall-nodes > .cbi-tabcontainer[style*="display: block"]');
			if (!visibleContainer) return;
			const doms = visibleContainer.getElementsByClassName("nodes_select");
			if (doms && doms.length > 0) {
				for (let i = 0 ; i < doms.length; i++) {
					if (doms[i].checked && node_row_visible(doms[i])) {
						ids.push(doms[i].getAttribute("cbid"))
					}
				}
				if (ids.length > 0) {
					if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
					const wrap = document.getElementById("reassign_group_modal_mask");
					if (wrap) wrap.classList.add("is-open");
					document.body.style.overflow = "hidden";
					init_group_dropdown("reassign_group_custom");
				} else {
					if (window.pwToast) window.pwToast("" + _kwlT("You no select nodes !") + "", "warn");
				}
			}
		},
		close() {
			close_group_dropdown("reassign_group_custom");
			const wrap = document.getElementById("reassign_group_modal_mask");
			if (wrap) wrap.classList.remove("is-open");
			document.body.style.overflow = "";
		},
		action() {
			const ids = [];
			const group = get_group_value("reassign_group_custom");
			const visibleContainer = document.querySelector('#cbi-kwall-nodes > .cbi-tabcontainer[style*="display:block"], #cbi-kwall-nodes > .cbi-tabcontainer[style*="display: block"]');
			if (!visibleContainer) return;
			const doms = visibleContainer.getElementsByClassName("nodes_select");
			if (doms && doms.length > 0) {
				for (let i = 0 ; i < doms.length; i++) {
					if (doms[i].checked && node_row_visible(doms[i])) {
						ids.push(doms[i].getAttribute("cbid"))
					}
				}
				if (ids.length > 0) {
					ajax.abortAll();
					XHR.get('' + __KWL_C_node_list_node_list_1.V.url_reassign_group + '', {
						group: group,
						ids: ids.join(",")
					},
					function(x, data) {
						if (x && x.status == 200) {
							reassign_group_div.close();
							if (window.pwSyncBatchFloatBar) window.pwSyncBatchFloatBar(0);
							if (window.pwToast) window.pwToast("" + _kwlT("Group updated.") + "", "ok");
							window.pwRefreshNodeListInPlace(group);
							if (window.pwLoadNodeOverview) window.pwLoadNodeOverview(true);
						} else if (window.pwToast) {
							window.pwToast("" + _kwlT("Error") + "", "err");
						}
					});
				}
			}
		}
	};

	window._pwNodeListGlobalEnabled = (__KWL_C_node_list_node_list_1.R.global_enabled);

	const dup_nodes_div = {
		open() {
			if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
			const wrap = document.getElementById("dup_nodes_modal_mask");
			const body = document.getElementById("dup_nodes_modal_body");
			const btn = document.getElementById("dup_nodes_confirm_btn");
			if (!wrap || !body) return;
			wrap.classList.add("is-open");
			if (btn) btn.style.display = "none";
			body.innerHTML = '<div style="padding:10px 0;opacity:0.78;">' + _kwlT("Scanning nodes by canonical connection fingerprint...") + '</div>';
			XHR.get('' + __KWL_C_node_list_node_list_1.V.url_find_dup_nodes + '', null, function(x, res) {
				if (!x || x.status !== 200 || !res || !res.ok) {
					body.innerHTML = '<div class="pw-text-danger">' + _kwlT("Failed to scan duplicate nodes.") + '</div>';
					return;
				}
				if (!res.drop_count || !Array.isArray(res.sets) || res.sets.length === 0) {
					body.innerHTML = '<div style="padding:8px 0;" class="pw-text-ok">✓ ' + _kwlT("No duplicate nodes found. Every node has distinct connection parameters.") + '</div>';
					return;
				}
				if (btn) {
					btn.style.display = "";
					btn.disabled = false;
					btn.value = (window.pwDecodePcdata || String)("" + _kwlT("Merge & Remove Duplicates") + "") + " (" + res.drop_count + ")";
				}
				let html = '<div style="font-size:12.5px;margin-bottom:8px;opacity:0.86;">'
					+ '' + _kwlT("Nodes with identical protocol, address, port, credentials, and TLS/transport parameters are grouped below. Subscription nodes are kept first so provider updates continue seamlessly, a local safety snapshot is saved automatically, and all shunt/group references are migrated.") + ''
					+ '</div><div style="max-height:320px;overflow-y:auto;display:flex;flex-direction:column;gap:8px;">';
				res.sets.forEach(function(s) {
					const drops = (s.drop || []).map(function(d) {
						return '<span class="pw-pill pw-pill-slate" style="font-size:11.5px;">[' + escape_html(d.group) + '] ' + escape_html(d.remarks) + '</span>';
					}).join(" ");
					html += '<div style="padding:9px 11px;border-radius:7px;border:1px solid rgba(127,127,127,0.22);background:rgba(127,127,127,0.05);font-size:12.5px;">'
						+ '<div style="font-weight:700;margin-bottom:4px;"><span class="pw-pill pw-pill-green" style="font-size:11px;">' + _kwlT("Keep") + '</span> [' + escape_html(s.keep.group) + '] ' + escape_html(s.keep.remarks) + (s.keep.in_use ? ' <span class="pw-pill pw-pill-blue" style="font-size:10.5px;">' + _kwlT("In Use") + '</span>' : '') + '</div>'
						+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:4px;"><span style="font-size:11.5px;opacity:0.72;">' + _kwlT("Remove copies") + ':</span> ' + drops + '</div>'
						+ '</div>';
				});
				html += '</div>';
				body.innerHTML = html;
			});
		},
		close() {
			const wrap = document.getElementById("dup_nodes_modal_mask");
			if (wrap) wrap.classList.remove("is-open");
		},
		confirm(btn) {
			if (btn) btn.disabled = true;
			fetch('' + __KWL_C_node_list_node_list_1.V.url_delete_dup_nodes + '', { method: "POST" })
				.then(function(r) { return r.json(); })
				.then(function(res) {
					if (!res || !res.ok) throw new Error("" + _kwlT("Error") + "");
					dup_nodes_div.close();
					if (window.pwToast) window.pwToast("" + _kwlT("Duplicate nodes merged & cleaned.") + " (" + (res.removed || 0) + ")", "ok");
					window.pwRefreshNodeListInPlace();
					if (window.pwLoadNodeOverview) window.pwLoadNodeOverview(true);
				})
				.catch(function(e) {
					if (btn) btn.disabled = false;
					alert(e.message || "" + _kwlT("Error") + "");
				});
		}
	};

	window._pwShuntModalState = (__KWL_C_node_list_node_list_1.R.shunt_modal_json);
	function pwShowNodeToast(msg, isWarn) {
		let el = document.getElementById("pw_nl_toast");
		if (!el) {
			el = document.createElement("div");
			el.id = "pw_nl_toast";
			el.style.cssText = "position:fixed;bottom:22px;right:22px;z-index:10050;padding:9px 15px;border-radius:9px;font-size:13px;font-weight:600;box-shadow:0 8px 24px rgba(0,0,0,0.22);transition:opacity 0.2s ease;pointer-events:none;";
			document.body.appendChild(el);
		}
		el.style.background = isWarn ? "#d97706" : "#16a34a";
		el.style.color = "#ffffff";
		el.textContent = msg;
		el.style.opacity = "1";
		el.style.display = "block";
		clearTimeout(window._pwNlToastTimer);
		window._pwNlToastTimer = setTimeout(function() { el.style.opacity = "0"; setTimeout(function(){ el.style.display = "none"; }, 220); }, 3400);
	}
	function pwEscHtml(s) {
		return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
			return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
		});
	}

	const set_node_div = {
		section: '',
		protocol: '',
		node_name: '',
		renderSlots() {
			const st = window._pwShuntModalState || {};
			const isShuntNodeSelf = (this.protocol === "_shunt");
			const titleEl = document.getElementById("set_node_modal_title");
			const shuntBox = document.getElementById("set_node_shunt_box");
			const primaryGlobalFooter = document.getElementById("set_node_global_footer");
			const secondaryGlobalWrap = document.getElementById("set_node_exit_shunt_wrap");
			if (!shuntBox) return;

			if (isShuntNodeSelf) {
				if (titleEl) titleEl.textContent = "" + _kwlT("Set as the main proxy node:") + "";
				shuntBox.style.display = "none";
				if (primaryGlobalFooter) primaryGlobalFooter.style.display = "";
				if (secondaryGlobalWrap) secondaryGlobalWrap.style.display = "none";
				return;
			}

			const slots = Array.isArray(st.slots) ? st.slots : [];
			const buildGridHtml = () => {
				let h = '<div class="pw-set-slot-grid">';
				const isCurDef = (st.default_node === this.section);
				h += '<button type="button" class="pw-bare-btn pw-slot-pick-btn is-def' + (isCurDef ? ' is-current' : '') + '" data-scope="shunt_default" data-rid="" data-lbl="' + _kwlT("Default Outbound") + '" onclick="set_node_div.assignSlotBtn(this)">'
					+ '<div class="pw-spb-top"><span>🛡 ' + _kwlT("Default Outbound") + '</span>' + (isCurDef ? '<span class="pw-spb-tag">' + _kwlT("Current") + '</span>' : '') + '</div>'
					+ '<div class="pw-spb-sub">' + _kwlT("Current") + ': ' + pwEscHtml(st.default_label || st.default_node || "-") + '</div>'
					+ '</button>';
				slots.forEach((sl) => {
					const isCur = (sl.node === this.section);
					h += '<button type="button" class="pw-bare-btn pw-slot-pick-btn' + (isCur ? ' is-current' : '') + '" data-scope="shunt_rule" data-rid="' + pwEscHtml(sl.id) + '" data-lbl="' + pwEscHtml(sl.remarks) + '" onclick="set_node_div.assignSlotBtn(this)">'
						+ '<div class="pw-spb-top"><span>🔀 ' + pwEscHtml(sl.remarks) + '</span>' + (isCur ? '<span class="pw-spb-tag">' + _kwlT("Current") + '</span>' : '') + '</div>'
						+ '<div class="pw-spb-sub">' + _kwlT("Current") + ': ' + pwEscHtml(sl.node_label || sl.node || "-") + '</div>'
						+ '</button>';
				});
				h += '</div>';
				return h;
			};

			if (st.is_shunt_active) {
				if (titleEl) titleEl.textContent = "" + _kwlT("Assign node to Simple Shunt slot:") + "";
				shuntBox.innerHTML = '<div style="font-size:12px;opacity:0.78;margin-bottom:8px;">' + _kwlT("Simple Shunt is active. Pick a shunt slot below for zero-interruption hot-switching without exiting shunt mode:") + '</div>' + buildGridHtml();
				shuntBox.style.display = "block";
				if (primaryGlobalFooter) primaryGlobalFooter.style.display = "none";
				if (secondaryGlobalWrap) secondaryGlobalWrap.style.display = "flex";
			} else {
				if (titleEl) titleEl.textContent = "" + _kwlT("Set as the main proxy node:") + "";
				if (primaryGlobalFooter) primaryGlobalFooter.style.display = "";
				if (secondaryGlobalWrap) secondaryGlobalWrap.style.display = "none";
				if (slots.length > 0) {
					shuntBox.innerHTML = '<details class="pw-slot-fold"><summary>' + _kwlT("Or pre-assign to a Simple Shunt slot...") + '</summary><div style="margin-top:8px;">' + buildGridHtml() + '</div></details>';
					shuntBox.style.display = "block";
				} else {
					shuntBox.style.display = "none";
				}
			}
		},
		open(cbi_id, protocol) {
			this.section = cbi_id;
			this.protocol = protocol || "";
			if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
			const wrap = document.getElementById("set_node_modal_mask");
			if (wrap) wrap.classList.add("is-open");
			const rmkEl = document.getElementById("cbid.kwall." + cbi_id + ".remarks");
			const node_name = rmkEl ? rmkEl.value : cbi_id;
			this.node_name = node_name;
			document.getElementById("set_node_name").textContent = node_name;

			const autoEnableWrap = document.getElementById("set_node_enable_wrap");
			if (autoEnableWrap) {
				autoEnableWrap.style.display = window._pwNodeListGlobalEnabled ? "none" : "";
			}
			this.renderSlots();
		},
		close() {
			const wrap = document.getElementById("set_node_modal_mask");
			if (wrap) wrap.classList.remove("is-open");
			document.getElementById("set_node_name").textContent = "";
		},
		assignSlotBtn(btnEl) {
			if (!btnEl) return;
			this.assignSlot(btnEl.getAttribute('data-scope') || 'shunt_rule', btnEl.getAttribute('data-rid') || '', btnEl.getAttribute('data-lbl') || '', btnEl);
		},
		assignSlot(scope, ruleId, slotLabel, btnEl) {
			const st = window._pwShuntModalState || {};
			const enableChk = document.getElementById("set_node_enable_global");
			const wantStartGlobal = (!window._pwNodeListGlobalEnabled && enableChk && enableChk.checked);
			window.pwRecordRecentNodeList(this.section);
			if (wantStartGlobal && st.is_shunt_active) {
				const cfgOpt = (scope === "shunt_default") ? "default_node" : "node";
				const secTarget = (scope === "shunt_default") ? (st.shunt_id || "simpleshunt") : ruleId;
				ajax.abortAll();
				window.location.href = '' + __KWL_C_node_list_node_list_1.V.url_set_node + '?type=' + encodeURIComponent(secTarget) + '&config=' + encodeURIComponent(cfgOpt) + '&section=' + encodeURIComponent(this.section) + '&enable_global=1';
				return;
			}
			if (btnEl) btnEl.disabled = true;
			const fd = new FormData();
			fd.append("scope", scope);
			fd.append("target", this.section);
			if (ruleId) fd.append("rule_id", ruleId);
			fetch('' + __KWL_C_node_list_node_list_1.V.url_live_switch_outbound + '', { method: "POST", body: fd })
				.then((r) => r.json())
				.then((res) => {
					if (btnEl) btnEl.disabled = false;
					if (!res || !res.ok) {
						pwShowNodeToast((res && res.message) || "" + _kwlT("Error") + "", true);
						return;
					}
					if (scope === "shunt_default") {
						st.default_node = this.section;
						st.default_label = this.node_name;
					} else if (Array.isArray(st.slots)) {
						st.slots.forEach((sl) => {
							if (sl.id === ruleId) {
								sl.node = this.section;
								sl.node_label = this.node_name;
							}
						});
					}
					if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
						try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
					}
					const pfx = (res.mode === "hot") ? "⚡ " : "↻ ";
					pwShowNodeToast(pfx + slotLabel + " → " + this.node_name, false);
					this.close();
					if (typeof get_now_use_node === "function") get_now_use_node();
				})
				.catch(() => {
					if (btnEl) btnEl.disabled = false;
					pwShowNodeToast("" + _kwlT("Network Error") + "", true);
				});
		},
		set(type, config) {
			window.pwRecordRecentNodeList(this.section);
			ajax.abortAll();
			const enableChk = document.getElementById("set_node_enable_global");
			const enableGlobal = (!window._pwNodeListGlobalEnabled && enableChk && enableChk.checked) ? "1" : "0";
			window.location.href = '' + __KWL_C_node_list_node_list_1.V.url_set_node + '?type=' + encodeURIComponent(type) + '&config=' + encodeURIComponent(config) + '&section=' + encodeURIComponent(this.section) + '&enable_global=' + enableGlobal;
		}
	};

	document.addEventListener("keydown", function(ev) {
		if (ev.key === "Escape") {
			if (document.getElementById("add_link_modal_mask")?.classList.contains("is-open")) add_link_div.close();
			if (document.getElementById("reassign_group_modal_mask")?.classList.contains("is-open")) reassign_group_div.close();
			if (document.getElementById("set_node_modal_mask")?.classList.contains("is-open")) set_node_div.close();
			if (document.getElementById("dup_nodes_modal_mask")?.classList.contains("is-open")) dup_nodes_div.close();
			if (document.getElementById("pw_node_share_modal_mask")?.classList.contains("is-open")) window.pwCloseNodeShareModal();
		}
	});

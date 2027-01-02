/* KWall Static View Bundle: node_list_node_list_2 (browser-cached, named context) */
var __KWL_C_node_list_node_list_2 = (window.kwlPopCtx ? window.kwlPopCtx('node_list_node_list_2') : ((window.__KWL_Q && window.__KWL_Q.node_list_node_list_2 && window.__KWL_Q.node_list_node_list_2.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
if (window.pwNodeSort)
		pwNodeSort.init();

	function pwStarSvgHtml(isFav) {
		return '<svg width="14" height="14" viewBox="0 0 24 24" fill="' + (isFav ? 'currentColor' : 'none') + '" stroke="currentColor" stroke-width="2" stroke-linejoin="round" aria-hidden="true"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"/></svg>';
	}

	window.pwRecordRecentNodeList = function(nid) {
		if (!nid || typeof nid !== "string" || nid.charAt(0) === "_") return;
		try {
			if (!window.localStorage) return;
			var raw = localStorage.getItem("kwl_np_recent_nodes");
			var list = raw ? JSON.parse(raw) : [];
			if (!Array.isArray(list)) list = [];
			list = list.filter(function(x) { return typeof x === "string" && x !== "" && x !== nid; });
			list.unshift(nid);
			if (list.length > 5) list = list.slice(0, 5);
			localStorage.setItem("kwl_np_recent_nodes", JSON.stringify(list));
		} catch (e) {}
	};

	function pwApplyFavDomState(nid, isFav) {
		if (window._pwNodeByIdMap && window._pwNodeByIdMap[nid]) {
			window._pwNodeByIdMap[nid].is_fav = isFav ? "1" : "0";
		}
		var tr = document.getElementById("cbi-kwall-" + nid);
		if (tr) {
			tr.setAttribute("data-pw-fav", isFav ? "1" : "0");
			var btn = tr.querySelector(".pw-nl-star-btn");
			if (btn) {
				btn.classList.toggle("is-fav", isFav);
				btn.innerHTML = pwStarSvgHtml(isFav);
			}
		}
	}

	window.pwToggleNodeFav = function(btnEl, ev) {
		if (ev) { ev.stopPropagation(); ev.preventDefault(); }
		if (!btnEl) return;
		var nid = btnEl.getAttribute("data-nid") || "";
		if (!nid) return;
		var nextFav = !btnEl.classList.contains("is-fav");
		pwApplyFavDomState(nid, nextFav);
		var tbl = btnEl.closest ? btnEl.closest("table.cbi-section-table") : null;
		if (tbl && window.pwNodeSort && typeof window.pwNodeSort.refreshTable === "function") {
			window.pwNodeSort.refreshTable(tbl);
		}
		var fd = new FormData();
		fd.append("id", nid);
		fd.append("fav", nextFav ? "1" : "0");
		fetch('' + __KWL_C_node_list_node_list_2.V.url_toggle_node_fav + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) {
					pwApplyFavDomState(nid, !nextFav);
					if (tbl && window.pwNodeSort && typeof window.pwNodeSort.refreshTable === "function") {
						window.pwNodeSort.refreshTable(tbl);
					}
					pwShowNodeToast((res && res.message) || "" + _kwlT("Error") + "", true);
					return;
				}
				if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
					try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
				}
			})
			.catch(function() {
				pwApplyFavDomState(nid, !nextFav);
			});
	};

	window.pwBatchStarSelectedNodes = function(favVal) {
		var ids = [];
		document.querySelectorAll("#node_list input.nodes_select:checked").forEach(function(cb) {
			var tr = cb.closest("tr");
			if (tr && !tr.classList.contains("pw-row-hidden")) {
				var id = cb.getAttribute("cbid");
				var obj = id && window._pwNodeByIdMap && window._pwNodeByIdMap[id];
				if (id && (!obj || String(obj.protocol || "").indexOf("_") !== 0)) {
					ids.push(id);
				}
			}
		});
		if (!ids.length) return;
		var isFav = (favVal === "1");
		ids.forEach(function(id) { pwApplyFavDomState(id, isFav); });
		if (window.pwNodeSort && typeof window.pwNodeSort.refreshAll === "function") {
			window.pwNodeSort.refreshAll();
		}
		var fd = new FormData();
		fd.append("ids", ids.join(","));
		fd.append("fav", isFav ? "1" : "0");
		fetch('' + __KWL_C_node_list_node_list_2.V.url_toggle_node_fav + '', { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				if (!res || !res.ok) {
					pwShowNodeToast((res && res.message) || "" + _kwlT("Error") + "", true);
					return;
				}
				if (typeof res.uci_changes_count === "number" && window.L && L.ui && L.ui.changes && typeof L.ui.changes.setIndicator === "function") {
					try { L.ui.changes.setIndicator(res.uci_changes_count); } catch (e) {}
				}
				pwShowNodeToast((isFav ? "★ " + _kwlT("Added to Favorites") + " (" : "☆ " + _kwlT("Removed from Favorites") + " (") + ids.length + ")", false);
			})
			.catch(function() {
				pwShowNodeToast("" + _kwlT("Network Error") + "", true);
			});
	};

	function get_remarks_name(o) {
		let str = "";
		let normRemarks = (typeof window.pwNormalizeNodeRemark === "function") ? window.pwNormalizeNodeRemark(o["remarks"] || "") : (o["remarks"] || "");
		let remarks = escape_html(normRemarks);
		let type = o["type"] || "";
		str += "<input type='hidden' id='cbid.kwall." + o[".name"] + ".type' value='" + escape_html(type) + "'/>";
		if (type == "sing-box") {
			let protocol = o["protocol"]
			let p = "";
			if (protocol == "_urltest") {
				p = (o["urltest_group_type"] === "fallback") ? "Fallback" : "URLTest";
			} else if (protocol == "_iface") {
				p = "" + _kwlT("Interface") + "";
			} else if (protocol == "vmess") {
				p = "VMess";
			} else if (protocol == "vless") {
				p = "VLESS";
			} else if (protocol == "shadowsocks") {
				p = "SS";
			} else if (protocol == "wireguard") {
				p = (o["wireguard_amnezia"] === "1") ? "AWG" : "WG";
			} else if (protocol == "warp") {
				p = "WARP";
			} else if (protocol == "masque") {
				p = "MASQUE";
			} else if (protocol == "hysteria2") {
				p = "HY2";
			} else if (protocol == "anytls") {
				p = "AnyTLS";
			} else if (protocol == "ssh") {
				p = "SSH";
			} else if (protocol == "custom_json") {
				p = "JSON";
			} else {
				if (protocol && protocol.length > 1) {
					p = protocol.charAt(0).toUpperCase() + protocol.slice(1);
				}
			}
			if (type == "sing-box") {
				type = "Sing-Box";
			}
			type += (p ? (" " + p) : "");
		}
		let tagLabel = escape_html(type);
		var transBadge = build_transport_badge(o);
		var transHtml = transBadge ? ('<span class="pw-proto-tag" style="opacity:0.82;font-weight:500;">' + escape_html(transBadge) + '</span>') : '';
		var chainHtml = "";
		var chainIconSvg = '<svg width="12" height="12" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:-1.5px;margin-right:3px;flex-shrink:0;" aria-hidden="true"><path d="M6.6 9.4a3.2 3.2 0 0 0 4.5 0l2-2a3.2 3.2 0 0 0-4.5-4.5L7.5 4"/><path d="M9.4 6.6a3.2 3.2 0 0 0-4.5 0l-2 2a3.2 3.2 0 0 0 4.5 4.5L8.5 12"/></svg>';
		if (o.chain_proxy === "1") {
			var preObj = window._pwNodeByIdMap && window._pwNodeByIdMap[o.preproxy_node];
			var preName = preObj ? (preObj.remarks || o.preproxy_node) : "";
			chainHtml = preObj
				? ('<span class="pw-chain-flow" title="' + _kwlT("Chain Flow") + ': ' + escape_html(preName) + ' ⇒ ' + remarks + '">' + chainIconSvg + '<span class="pw-chain-flow-name">' + escape_html(preName) + '</span><span>⇒</span></span>')
				: '<span class="pw-pill pw-pill-amber" style="font-size:10.5px;">⚠ ' + _kwlT("Preproxy Missing") + '</span>';
		} else if (o.chain_proxy === "2") {
			var toObj = window._pwNodeByIdMap && window._pwNodeByIdMap[o.to_node];
			var toName = toObj ? (toObj.remarks || o.to_node) : "";
			chainHtml = toObj
				? ('<span class="pw-chain-flow is-landing" title="' + _kwlT("Chain Flow") + ': ' + remarks + ' ⇒ ' + escape_html(toName) + '">' + chainIconSvg + '<span>⇒</span><span class="pw-chain-flow-name">' + escape_html(toName) + '</span></span>')
				: '<span class="pw-pill pw-pill-amber" style="font-size:10.5px;">⚠ ' + _kwlT("Landing Missing") + '</span>';
		} else if (o.chain_proxy === "warp") {
			chainHtml = '<span class="pw-chain-flow is-landing" title="' + _kwlT("Chain Flow") + ': ' + remarks + ' ⇒ Cloudflare WARP">☁ <span>⇒</span><span class="pw-chain-flow-name">WARP</span></span>';
		}
		var isNormalNode = String(o.protocol || "").indexOf("_") !== 0;
		var isFavNode = (o.is_fav === "1");
		var starBtnHtml = isNormalNode
			? ('<button type="button" class="pw-bare-btn pw-nl-star-btn' + (isFavNode ? ' is-fav' : '') + '" data-nid="' + escape_html(o[".name"]) + '" onclick="window.pwToggleNodeFav(this, event)" title="' + _kwlT("Star / Unstar favorite node") + '">' + pwStarSvgHtml(isFavNode) + '</button>')
			: '';
		str += '<div class="pw-remark-main">' + starBtnHtml + '<span class="pw-proto-tag">' + tagLabel + '<span class="pw-proto-sep">：</span></span>' + transHtml + chainHtml + '<span class="pw-node-name">' + remarks + '</span></div>';
		return str;
	}

	function build_transport_badge(o) {
		if (!o || (o.protocol || "").charAt(0) === "_") return "";
		var parts = [];
		var tr = String(o.transport || "").toLowerCase();
		if (tr === "ws") parts.push("WS");
		else if (tr === "grpc") parts.push("gRPC");
		else if (tr === "http" || tr === "h2") parts.push("H2");
		else if (tr === "httpupgrade") parts.push("HTTPUpgrade");
		else if (tr === "xhttp" || tr === "splithttp") parts.push("XHTTP");
		if (o.reality === "1" || o.stream_security === "reality") {
			parts.push("Reality");
		} else if (o.tls === "1" || o.stream_security === "tls" || o.stream_security === "xtls") {
			var p = String(o.protocol || "").toLowerCase();
			if (p !== "hysteria2" && p !== "tuic" && p !== "naive" && p !== "masque") {
				parts.push("TLS");
			}
		}
		return parts.join(" · ");
	}

	function loadNodeList() {
		XHR.get('' + __KWL_C_node_list_node_list_2.V.url_get_node + '', null, function(x, result) {
			var node_list = Array.isArray(result) ? result : [];
			window._pwNodeByIdMap = {};
			for (var ni = 0; ni < node_list.length; ni++) {
				if (node_list[ni] && node_list[ni][".name"]) {
					window._pwNodeByIdMap[node_list[ni][".name"]] = node_list[ni];
				}
			}

			var group_nodes = {}
			for (let i = 0; i < node_list.length; i++) {
				let _node = node_list[i]
				if (!_node.group || _node.group === "") {
					_node.group = "default"
				}
				if (!group_nodes[_node.group]) {
					group_nodes[_node.group] = []
				}
				group_nodes[_node.group].push(_node)
			}

			var tab_ul_li_html = ''
			var tab_content_html = ''
			var nodes_table_template = document.getElementById("nodes-table-template");
			var node_template = document.getElementById("node-tr-template");
			var default_group = null
			window._pwRenderedGroups = {};

			var PW_NODE_CHUNK_SIZE = 80;
			window._pwGroupMountCursor = {};

			function buildGroupRowsHtml(group, startIdx, endIdx) {
				var arr = group_nodes[group] || [];
				var sIdx = (typeof startIdx === "number" && startIdx >= 0) ? startIdx : 0;
				var eIdx = (typeof endIdx === "number" && endIdx <= arr.length) ? endIdx : arr.length;
				var node_tr_html = "";
				for (var i = sIdx; i < eIdx; i++) {
					let o = arr[i];
					let _port = o["port"] || o["hysteria2_hop"];
					var isVirtRow = (String(o.protocol || "").charAt(0) === "_");
					var innerHTML = node_template.innerHTML.replace(
						'class="tr cbi-section-table-row"',
						'class="tr cbi-section-table-row cbi-rowstyle-' + (i % 2 + 1) + '" data-pw-fav="' + (o.is_fav === "1" ? "1" : "0") + '"' + (isVirtRow ? ' data-pw-virtual="1"' : '') + ' data-pw-trans="' + escape_html(build_transport_badge(o)) + '"'
					);
					let _probe_port = o["port"] || (_port ? String(_port).split(/[:-]/)[0] : "");
					if (o["address"] && _probe_port) {
						if (auto_detection_time === "tcping") {
							innerHTML = innerHTML.split("{{tcping}}").join('<span class="tcping_value" cbiid="{{id}}"><a class="pw-lat-link" href="javascript:void(0)" onclick="javascript:ping_node(\'{{id}}\', this, \'tcping\')">---</a></span>');
						} else {
							const _cached = readCachedTcping(o["address"], _probe_port);
							if (_cached) {
								let _cState = "is-err";
								let _cText = "" + _kwlT("Timeout") + "";
								if (_cached.value >= 0) {
									_cText = _cached.value + " ms";
									_cState = _cached.value < 100 ? "is-fast" : (_cached.value < 200 ? "is-mid" : "is-err");
								}
								innerHTML = innerHTML.split("{{tcping}}").join('<span class="tcping_value" cbiid="{{id}}"><a class="pw-lat-link ' + _cState + '" href="javascript:void(0)" onclick="javascript:ping_node(\'{{id}}\', this, \'tcping\')">' + _cText + '</a></span>');
							} else {
								innerHTML = innerHTML.split("{{tcping}}").join('<span class="tcping_value" cbiid="{{id}}"><a class="pw-lat-link" href="javascript:void(0)" onclick="javascript:ping_node(\'{{id}}\', this, \'tcping\')">' + _kwlT("Test") + '</a></span>');
							}
						}
					} else {
						innerHTML = innerHTML.split("{{tcping}}").join('<span class="ping" cbiid="{{id}}">---</span>');
					}
					let _is_virtual_testable = (o["protocol"] === "_urltest" || o["protocol"] === "_iface" || o["protocol"] === "custom_json" || o["protocol"] === "warp" || o["protocol"] === "masque");
					if ((o["address"] && _port) || _is_virtual_testable) {
						innerHTML = innerHTML.split("{{url_test}}").join('<span class="ping"><a class="pw-lat-link" href="javascript:void(0)" onclick="javascript:urltest_node(\'{{id}}\', this)" title="' + _kwlT("HTTP request latency, for reference only") + '">' + _kwlT("Test") + '</a></span>');
					} else {
						innerHTML = innerHTML.split("{{url_test}}").join('<span class="ping" cbiid="{{id}}">---</span>');
					}
					innerHTML = innerHTML.split("{{id}}").join(o[".name"]);
					innerHTML = innerHTML.split("{{group}}").join(escape_html(o["group"] || ""));
					let node_remarks = get_remarks_name(o);
					if (_port && o["address"]) {
						let _disp_port = String(_port).replace(/:/g, '-');
						let _address = o["full_address"] || o["address"];
						node_remarks += '<div class="pw-node-addr">' + escape_html(_address) + ':' + escape_html(_disp_port) + '</div>';
					}
					innerHTML = innerHTML.split("{{remarks}}").join(node_remarks);
					let rawRmkVal = (typeof window.pwNormalizeNodeRemark === "function") ? window.pwNormalizeNodeRemark(o["remarks"] || "") : (o["remarks"] || "");
					innerHTML = innerHTML.split("{{remarks_val}}").join(escape_html(rawRmkVal));
					innerHTML = innerHTML.split("{{address_val}}").join(escape_html(o["address"] || ""));
					innerHTML = innerHTML.split("{{port_val}}").join(escape_html(_probe_port));
					innerHTML = innerHTML.split("{{protocol}}").join(escape_html(o["protocol"] || ""));
					node_tr_html += innerHTML;
				}
				return node_tr_html;
			}

				var _pwActiveSpecTierByGrp = {};
	var _pwSpecRefreshTimer = null;

	function pwClassifyLeafNodeTier(nodeObj) {
		if (!nodeObj) return null;
		var proto = String(nodeObj.protocol || "");
		if (proto.charAt(0) === "_") return null;
		if (!nodeObj.address && proto !== "warp" && proto !== "masque" && proto !== "custom_json") return null;
		var nid = nodeObj[".name"];
		var meta = window._pwNodeOverviewMeta || {};
		var drec = meta.delays && meta.delays[nid];
		var srec = meta.stalls && meta.stalls[nid];
		var det = meta.detects && meta.detects[nid];
		if (srec && srec.stalled) return "fail";

		var dTs = (drec && Number(drec.ts)) || 0;
		var detTs = (det && Number(det.ts)) || 0;
		if (drec && (dTs >= detTs || drec.code !== "ok")) {
			if (drec.code === "ok" && Number(drec.ms) > 0) {
				var ms = Number(drec.ms);
				return ms < 180 ? "fast" : (ms <= 420 ? "mid" : "slow");
			}
			if (drec.code || drec.label) return "fail";
		}

		var port = nodeObj.port ? String(nodeObj.port).split(/[:-]/)[0] : "";
		var cTcp = (typeof readCachedTcping === "function" && nodeObj.address && port) ? readCachedTcping(nodeObj.address, port) : null;
		if (cTcp && typeof cTcp.value === "number") {
			if (cTcp.value < 0) return "fail";
			return cTcp.value < 130 ? "fast" : (cTcp.value <= 280 ? "mid" : "slow");
		}
		if (det) {
			if (det.ping === -1) return "fail";
			if (Number(det.ping) > 0) {
				var pms = Number(det.ping);
				return pms < 130 ? "fast" : (pms <= 280 ? "mid" : "slow");
			}
		}
		return "untested";
	}

	window.pwRefreshGroupSpectrum = function(group) {
		var groups = window._pwNodeGroupsMap || {};
		var targetGroups = group ? [group] : Object.keys(groups);
		targetGroups.forEach(function(grp) {
			var box = document.getElementById("pw-nl-spectrum-" + grp);
			var arr = groups[grp];
			if (!box || !Array.isArray(arr)) return;
			var counts = { fast: 0, mid: 0, slow: 0, fail: 0, untested: 0, total: 0 };
			var tierById = {};
			for (var i = 0; i < arr.length; i++) {
				var t = pwClassifyLeafNodeTier(arr[i]);
				if (!t) continue;
				counts[t]++;
				counts.total++;
				tierById[arr[i][".name"]] = t;
			}
			if (counts.total === 0) {
				box.style.display = "none";
				return;
			}
			box.style.display = "block";
			var activeTier = _pwActiveSpecTierByGrp[grp] || "";
			var tiers = [
				{ k: "fast", lbl: _kwlT("Fast (<180ms)"), col: "#16a34a" },
				{ k: "mid",  lbl: _kwlT("Normal (180-420ms)"), col: "#0284c7" },
				{ k: "slow", lbl: _kwlT("Slow (>420ms)"), col: "#d97706" },
				{ k: "fail", lbl: _kwlT("Timeout / Failed"), col: "#dc2626" },
				{ k: "untested", lbl: _kwlT("Untested"), col: "#94a3b8" }
			];
			var segsHtml = "";
			var chipsHtml = "";
			tiers.forEach(function(tr) {
				var c = counts[tr.k] || 0;
				if (c > 0) {
					var pct = ((c / counts.total) * 100).toFixed(2);
					segsHtml += '<div class="pw-nl-spec-seg" style="width:' + pct + '%;background:' + tr.col + ';" title="' + escape_html(tr.lbl + ": " + c + " (" + Math.round((c / counts.total) * 100) + "%) · " + _kwlT("Click to filter")) + '" data-grp="' + escape_html(grp) + '" data-tier="' + tr.k + '" onclick="pwToggleSpectrumTierFilter(this.getAttribute(&quot;data-grp&quot;),this.getAttribute(&quot;data-tier&quot;))"></div>';
				}
				var isAct = (activeTier === tr.k);
				chipsHtml += '<button type="button" class="pw-bare-btn pw-nl-spec-chip' + (isAct ? ' is-active' : '') + '" data-grp="' + escape_html(grp) + '" data-tier="' + tr.k + '" onclick="pwToggleSpectrumTierFilter(this.getAttribute(&quot;data-grp&quot;),this.getAttribute(&quot;data-tier&quot;))">'
					+ '<span class="pw-nl-spec-dot" style="background:' + tr.col + ';"></span>'
					+ '<span>' + escape_html(tr.lbl) + ': <b>' + c + '</b></span></button>';
			});
			var resetHtml = activeTier
				? ('<button type="button" class="pw-bare-btn pw-pill pw-pill-amber" style="font-size:10.5px;cursor:pointer;" data-grp="' + escape_html(grp) + '" onclick="pwToggleSpectrumTierFilter(this.getAttribute(&quot;data-grp&quot;),&quot;&quot;)">✕ ' + _kwlT("Clear Tier Filter") + '</button>')
				: ('<span style="font-size:11px;opacity:0.68;">' + _kwlT("Leaf Nodes") + ': ' + counts.total + '</span>');
			box.innerHTML = '<div class="pw-nl-spec-track">' + segsHtml + '</div>'
				+ '<div class="pw-nl-spec-legend"><div style="display:flex;flex-wrap:wrap;gap:4px;">' + chipsHtml + '</div><div>' + resetHtml + '</div></div>';

			var tbl = document.getElementById("cbi-kwall-nodes-" + grp + "-table");
			if (tbl) {
				var rows = tbl.querySelectorAll("tbody > tr.cbi-section-table-row");
				rows.forEach(function(rEl) {
					var nid = rEl.id.replace("cbi-kwall-", "");
					var nt = tierById[nid];
					if (!activeTier) {
						rEl.classList.remove("pw-spec-row-hidden");
					} else {
						rEl.classList.toggle("pw-spec-row-hidden", nt !== activeTier);
					}
				});
			}
		});
		if (typeof update_select_state === "function") update_select_state();
	};

	window.pwToggleSpectrumTierFilter = function(grp, tier) {
		if (!grp) return;
		if (typeof window.pwMountMoreGroupRows === "function") {
			window.pwMountMoreGroupRows(grp, 999999);
		}
		var cur = _pwActiveSpecTierByGrp[grp] || "";
		_pwActiveSpecTierByGrp[grp] = (!tier || cur === tier) ? "" : tier;
		window.pwRefreshGroupSpectrum(grp);
	};

	window.pwScheduleSpectrumRefresh = function() {
		if (_pwSpecRefreshTimer) clearTimeout(_pwSpecRefreshTimer);
		_pwSpecRefreshTimer = setTimeout(function() {
			window.pwRefreshGroupSpectrum(null);
		}, 120);
	};

			window.pwHydrateNodeMetaBadges = function(scopeRoot) {
				var meta = window._pwNodeOverviewMeta;
				if (!meta) return;
				var root = scopeRoot || document.getElementById("cbi-kwall-nodes");
				if (!root) return;
				var nowSec = meta.now || Math.floor(Date.now() / 1000);
				var rows = root.querySelectorAll("tr.cbi-section-table-row");
				for (var i = 0; i < rows.length; i++) {
					var row = rows[i];
					var nid = (row.id || "").replace("cbi-kwall-", "");
					if (!nid) continue;
					var detRec = meta.detects && meta.detects[nid];
					if (detRec) {
						var tLink = row.querySelector("td.pw-tcping a.pw-lat-link");
						if (tLink && tLink.dataset.busy !== "1" && (tLink.textContent.trim() === "" + _kwlT("Test") + "" || tLink.textContent.trim() === "---")) {
							var detAge = Math.max(0, nowSec - (Number(detRec.ts) || 0));
							var detMode = detRec.mode || "TCP";
							if (detRec.udp_only || detRec.ping === -2) {
								pwSetLatencyPill(tLink, "UDP · " + _kwlT("URL Test") + "", "is-mid");
								tLink.dataset.udpDelegate = "1";
								tLink.title = "" + _kwlT("UDP/QUIC protocol (no TCP port); click to run real tunnel URL test") + "";
							} else if (Number(detRec.ping) > 0) {
								var dms = Number(detRec.ping);
								var fCeil = (detMode === "WS" || detMode === "TLS" || detMode === "QUIC" || detMode === "CORE") ? 220 : 100;
								var mCeil = (detMode === "WS" || detMode === "TLS" || detMode === "QUIC" || detMode === "CORE") ? 450 : 200;
								var dst = dms < fCeil ? "is-fast" : (dms < mCeil ? "is-mid" : "is-err");
								pwSetLatencyPill(tLink, dms + " ms", dst);
								tLink.title = detMode + " " + _kwlT("handshake latency") + " · " + _kwlT("Click to retest") + "";
								if (detAge > 21600) tLink.style.opacity = "0.58";
							} else if (detRec.ping === -1) {
								var detErrTxt = (detRec.err && !/^timeout$/i.test(detRec.err)) ? detRec.err : "" + _kwlT("Timeout") + "";
								pwSetLatencyPill(tLink, detErrTxt, "is-err");
								if (detAge > 21600) tLink.style.opacity = "0.58";
							}
						}

					}
					var drec = meta.delays && meta.delays[nid];
					if (drec) {
						var uLink = row.querySelector("td.pw-urltest a.pw-lat-link");
						if (uLink && uLink.dataset.busy !== "1" && uLink.textContent.trim() === "" + _kwlT("Test") + "") {
							var ageSec = Math.max(0, nowSec - (Number(drec.ts) || 0));
							var isStale = ageSec > 21600;
							var ageTxt = window.pwFmtRelAge ? window.pwFmtRelAge(drec.ts, nowSec) : "";
							if (drec.code === "ok" && drec.ms > 0) {
								var st = drec.ms < 1000 ? "is-fast" : (drec.ms < 2000 ? "is-mid" : "is-err");
								pwSetLatencyPill(uLink, drec.ms + " ms", st);
								uLink.title = "" + _kwlT("Cached test result") + "" + (ageTxt ? (" (" + ageTxt + ")") : "") + " · " + _kwlT("Click to retest") + "";
							} else if (drec.label || drec.code) {
								var dLbl = drec.label || "";
								if (drec.code === "timeout" || /^timeout$/i.test(dLbl)) dLbl = "" + _kwlT("Timeout") + "";
								else if (/^error$/i.test(dLbl)) dLbl = "" + _kwlT("Error") + "";
								if (dLbl) {
									pwSetLatencyPill(uLink, dLbl, "is-err");
									uLink.title = dLbl + (drec.raw ? (" — " + drec.raw) : "") + (ageTxt ? (" (" + ageTxt + ")") : "");
								}
							}
							if (isStale) uLink.style.opacity = "0.58";
						}
					}
					if (window.pwScheduleSpectrumRefresh) window.pwScheduleSpectrumRefresh();
					var mainRow = row.querySelector(".pw-remark-main");
					if (!mainRow) continue;
					var lockFields = meta.locked && meta.locked[nid];
					var oldLock = mainRow.querySelector(".pw-lock-pill");
					if (lockFields) {
						if (!oldLock) {
							var lp = document.createElement("span");
							lp.className = "pw-pill pw-pill-slate pw-lock-pill";
							lp.style.fontSize = "10.5px";
							lp.title = "" + _kwlT("Local edits locked across subscription updates") + ": " + lockFields;
							lp.textContent = "🔒 " + _kwlT("Locked") + "";
							mainRow.appendChild(lp);
						}
					} else if (oldLock) {
						oldLock.remove();
					}
					var locInfo = meta.loc && meta.loc[nid];
					var oldGeo = mainRow.querySelector(".pw-geo-mismatch-pill");
					if (locInfo && locInfo.mismatch && locInfo.cc) {
						if (!oldGeo) {
							var gp = document.createElement("span");
							gp.className = "pw-pill " + (locInfo.ai_restricted ? "pw-pill-amber" : "pw-pill-slate") + " pw-geo-mismatch-pill";
							gp.style.fontSize = "10.5px";
							gp.title = "" + _kwlT("Measured exit region differs from node remark") + "" + (locInfo.ip ? (" (" + locInfo.ip + ")") : "");
							gp.textContent = (locInfo.ai_restricted ? "⚠ " : "🌐 ") + "" + _kwlT("Exit") + ": " + locInfo.cc;
							mainRow.appendChild(gp);
						}
					} else if (oldGeo) {
						oldGeo.remove();
					}
					var udpRec = meta.udps && meta.udps[nid];
					if (typeof window.pwRenderRowUdpBadge === "function") window.pwRenderRowUdpBadge(row, udpRec);
					var isNoUdp = !!(meta.no_udps && meta.no_udps[nid]);
					var oldNoUdp = mainRow.querySelector(".pw-no-udp-pill");
					if (isNoUdp && !udpRec) {
						if (!oldNoUdp) {
							var nup = document.createElement("span");
							nup.className = "pw-pill pw-pill-amber pw-no-udp-pill";
							nup.style.fontSize = "10.5px";
							nup.textContent = "No-UDP";
							nup.title = "" + _kwlT("Protocol or subscription disables UDP relay (udp-relay=false / HTTP-only); configure fallback in Forwarding Settings") + "";
							mainRow.appendChild(nup);
						}
					} else if (oldNoUdp) {
						oldNoUdp.remove();
					}
					var stRec = meta.stalls && meta.stalls[nid];
					var oldStall = mainRow.querySelector(".pw-stall-pill");
					if (stRec && stRec.stalled) {
						if (!oldStall) {
							oldStall = document.createElement("span");
							oldStall.className = "pw-pill pw-pill-red pw-stall-pill";
							oldStall.style.fontSize = "10.5px";
							mainRow.appendChild(oldStall);
						}
						oldStall.textContent = "⚠ " + _kwlT("Stalled") + "";
						oldStall.title = "" + _kwlT("Handshake succeeded, but 32KB payload transfer stalled") + " (" + (Number(stRec.bytes) || 0) + " B)";
					} else if (oldStall) {
						oldStall.remove();
					}
					var spdRec = meta.speeds && meta.speeds[nid];
					if (spdRec && typeof window.pwRenderRowSpeedBadge === "function") window.pwRenderRowSpeedBadge(row, spdRec, true);
					var secRec = meta.security && meta.security[nid];
					var oldSec = mainRow.querySelector(".pw-sec-risk-pill");
					if (secRec && (secRec.conflict || secRec.risk)) {
						if (!oldSec) {
							oldSec = document.createElement("span");
							mainRow.appendChild(oldSec);
						}
						oldSec.style.fontSize = "10.5px";
						if (secRec.conflict === "vision_mux") {
							oldSec.className = "pw-pill pw-pill-amber pw-sec-risk-pill";
							oldSec.textContent = "⚠ Vision+Mux";
							oldSec.title = "" + _kwlT("VLESS XTLS-Vision conflicts with Multiplex; Mux is auto-bypassed at runtime") + "";
						} else if (secRec.risk === "plaintext") {
							oldSec.className = "pw-pill pw-pill-red pw-sec-risk-pill";
							oldSec.textContent = "⚠ " + _kwlT("Plaintext") + "";
							oldSec.title = "" + _kwlT("Unencrypted plaintext node on public address (traffic visible to ISP)") + "";
						} else if (secRec.risk === "insecure_tls") {
							oldSec.className = "pw-pill pw-pill-amber pw-sec-risk-pill";
							oldSec.textContent = "⚠ " + _kwlT("Insecure TLS") + "";
							oldSec.title = "" + _kwlT("TLS certificate verification skipped (allowInsecure=1 without pinSHA256)") + "";
						}
					} else if (oldSec) {
						oldSec.remove();
					}
					var ulRec = meta.unlocks && meta.unlocks[nid];
					window.pwRenderRowUnlockBadges(row, ulRec);
				}
			};

			window.pwRenderRowUnlockBadges = function(row, ulRec) {
				if (!row) return;
				var mainRow = row.querySelector(".pw-remark-main");
				if (!mainRow) return;
				var oldWrap = mainRow.querySelector(".pw-ul-badge-wrap");
				if (!ulRec || !Array.isArray(ulRec.badges)) {
					if (oldWrap) oldWrap.remove();
					return;
				}
				if (!oldWrap) {
					oldWrap = document.createElement("span");
					oldWrap.className = "pw-ul-badge-wrap";
					mainRow.appendChild(oldWrap);
				}
				if (ulRec.badges.length === 0) {
					oldWrap.innerHTML = '<span class="pw-pill pw-pill-red" style="font-size:10px;padding:0 5px;" title="' + escape_html(ulRec.summary || "") + '">🎬 ' + _kwlT("Restricted") + '</span>';
					return;
				}
				var tip = ulRec.summary || "";
				oldWrap.innerHTML = ulRec.badges.map(function(b) {
					var cls = (b.state === "partial") ? "pw-pill-amber" : "pw-pill-green";
					return '<span class="pw-pill ' + cls + '" style="font-size:10px;padding:0 5.5px;cursor:help;" title="' + escape_html(tip) + '">' + escape_html(b.text) + '</span>';
				}).join("");
			};

			window.pwProbeNodeUnlock = function(nodeId, btn) {
				if (!nodeId || (btn && btn.disabled)) return;
				var origVal = btn ? btn.value : "";
				if (btn) {
					btn.disabled = true;
					btn.value = "⏳ ...";
				}
				XHR.get('' + __KWL_C_node_list_node_list_2.V.url_unlock_probe + '', { node_id: nodeId, force: "1" }, function(x, res) {
					if (btn) {
						btn.disabled = false;
						btn.value = origVal;
					}
					if (!x || x.status !== 200 || !res || !res.ok) {
						if (window.pwToast) window.pwToast((res && res.message) || "" + _kwlT("Unlock check failed") + "", "warn");
						return;
					}
					if (!window._pwNodeOverviewMeta) window._pwNodeOverviewMeta = { unlocks: {} };
					if (!window._pwNodeOverviewMeta.unlocks) window._pwNodeOverviewMeta.unlocks = {};
					var rec = { ts: res.ts, badges: res.badges || [], summary: res.summary || "" };
					window._pwNodeOverviewMeta.unlocks[nodeId] = rec;
					var row = document.getElementById("cbi-kwall-" + nodeId);
					if (row) window.pwRenderRowUnlockBadges(row, rec);
					if (window.pwToast) {
						var unlockedCnt = (res.badges || []).length;
						window.pwToast("🎬 " + (res.node_remark || nodeId) + ": " + (unlockedCnt > 0 ? ((res.badges || []).map(function(b){ return b.text; }).join(" · ")) : "" + _kwlT("No platform unlocked / Timed out") + ""), unlockedCnt > 0 ? "ok" : "warn");
					}
				});
			};

			function syncChunkFooterBar(group) {
				var table = document.getElementById("cbi-kwall-nodes-" + group + "-table");
				if (!table || !table.parentElement) return;
				var total = (group_nodes[group] || []).length;
				var cur = window._pwGroupMountCursor[group] || 0;
				var barId = "pw-chunk-bar-" + group;
				var bar = document.getElementById(barId);
				if (cur >= total) {
					if (bar) bar.remove();
					return;
				}
				var rem = total - cur;
				var nextStep = Math.min(PW_NODE_CHUNK_SIZE, rem);
				if (!bar) {
					bar = document.createElement("div");
					bar.id = barId;
					bar.className = "pw-chunk-more-bar";
					bar.style.cssText = "display:flex;flex-wrap:wrap;align-items:center;justify-content:center;gap:10px;padding:10px 12px;margin:6px 0 8px;border-radius:8px;border:1px dashed rgba(127,127,127,0.3);background:rgba(127,127,127,0.04);font-size:12.5px;";
					table.insertAdjacentElement("afterend", bar);
					if (window.IntersectionObserver) {
						var io = new IntersectionObserver(function(entries) {
							entries.forEach(function(ent) {
								if (ent.isIntersecting) {
									window.pwMountMoreGroupRows(group, PW_NODE_CHUNK_SIZE);
								}
							});
						}, { rootMargin: "220px" });
						io.observe(bar);
					}
				}
				bar.innerHTML = '<span style="opacity:0.82;">' + _kwlT("Showing") + ' <b>' + cur + '</b> / <b>' + total + '</b> ' + _kwlT("nodes") + '</span>'
					+ '<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" data-grp="' + escape_html(group) + '" onclick="window.pwMountMoreGroupRows(this.getAttribute(\'data-grp\'), ' + nextStep + ')">+ ' + _kwlT("Load") + ' ' + nextStep + '</button>'
					+ '<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;" data-grp="' + escape_html(group) + '" onclick="window.pwMountMoreGroupRows(this.getAttribute(\'data-grp\'), 999999)">' + _kwlT("Show All") + ' (' + total + ')</button>';
			}

			window.pwMountMoreGroupRows = function(group, count) {
				if (!group || !group_nodes[group]) return;
				var arr = group_nodes[group];
				var cur = window._pwGroupMountCursor[group] || 0;
				if (cur >= arr.length) {
					syncChunkFooterBar(group);
					return;
				}
				var table = document.getElementById("cbi-kwall-nodes-" + group + "-table");
				if (!table) return;
				var tbody = table.querySelector("tbody") || table;
				var nextEnd = Math.min(arr.length, cur + (Number(count) || PW_NODE_CHUNK_SIZE));
				tbody.insertAdjacentHTML("beforeend", buildGroupRowsHtml(group, cur, nextEnd));
				window._pwGroupMountCursor[group] = nextEnd;
				syncChunkFooterBar(group);
				initSortableForTable(table);
				get_now_use_node();
				if (window.pwHydrateNodeMetaBadges) window.pwHydrateNodeMetaBadges(table);
			};

			window.pwEnsureActiveGroupFullyMounted = function() {
				var vc = document.querySelector('#cbi-kwall-nodes > .cbi-tabcontainer[style*="display:block"], #cbi-kwall-nodes > .cbi-tabcontainer[style*="display: block"]');
				if (!vc || !vc.id) return;
				var pfx = "container.kwall.nodes.";
				if (vc.id.indexOf(pfx) === 0) {
					var grp = vc.id.slice(pfx.length);
					window.pwMountMoreGroupRows(grp, 999999);
				}
			};

			window.pwHydrateNodeGroup = function(group) {
				if (!group || window._pwRenderedGroups[group] || !group_nodes[group]) return;
				var table = document.getElementById("cbi-kwall-nodes-" + group + "-table");
				if (!table) return;
				var tbody = table.querySelector("tbody") || table;
				var arr = group_nodes[group];
				var initEnd = (arr.length > PW_NODE_CHUNK_SIZE) ? PW_NODE_CHUNK_SIZE : arr.length;
				tbody.insertAdjacentHTML("beforeend", buildGroupRowsHtml(group, 0, initEnd));
				window._pwGroupMountCursor[group] = initEnd;
				window._pwRenderedGroups[group] = true;
				syncChunkFooterBar(group);
				initSortableForTable(table);
				if (window.pwNodeSort) pwNodeSort.enhanceAll();
				var fInp = table.parentElement && table.parentElement.querySelector(".pw-filter input");
				if (fInp && !fInp.dataset.chunkBound) {
					fInp.dataset.chunkBound = "1";
					fInp.addEventListener("focus", function() { window.pwMountMoreGroupRows(group, 999999); });
					fInp.addEventListener("input", function() { window.pwMountMoreGroupRows(group, 999999); });
				}
				get_now_use_node();
				if (window.pwHydrateNodeMetaBadges) window.pwHydrateNodeMetaBadges(table);
				if (window.pwRefreshGroupSpectrum) window.pwRefreshGroupSpectrum(group);
				pingAllNodes(group);
			};

			for (let group in group_nodes) {
				if (default_group == null)
					default_group = group

				var _html = nodes_table_template.innerHTML.split("{{group}}").join(escape_html(group));
				var table_html = _html.split("{{node-tr}}").join("");

				var group_name = (group === "default") ? "" + _kwlT("default") + "" : group;

				tab_ul_li_html +=
					'<li group_name="' + escape_html(group) + '" id="tab.kwall.nodes.' + escape_html(group) + '" class="cbi-tab">' +
						'<a onclick="this.blur(); return cbi_t_switch(\'kwall.nodes\', this.parentElement.getAttribute(\'group_name\'))" href="' + __KWL_C_node_list_node_list_2.V.REQUEST_URI + '?tab.kwall.nodes=' + encodeURIComponent(group) + '"><span>' + escape_html(group_name) + '</span><span class="pw-nm-badge">' + group_nodes[group].length + '</span></a>' +
					'</li>'
				tab_content_html +=
					'<div class="cbi-tabcontainer" id="container.kwall.nodes.' + escape_html(group) + '" style="display: none;">' +
					table_html +
					'</div>'
			}

			function addTabDOM(li, content) {
				let tab_ul_html = li ? ('<ul class="cbi-tabmenu">' + li + '</ul>') : '';
				let tab_body_html = '<div class="cbi-section-node cbi-section-node-tabbed" id="cbi-kwall-nodes">' + (content || '') + '</div>';
				return tab_ul_html + tab_body_html;
			}

			let normalCount = 0;
			for (let i = 0; i < node_list.length; i++) {
				const np = node_list[i].protocol || "";
				if (!np.startsWith("_") && (node_list[i].address || np === "warp" || np === "masque")) normalCount++;
			}
			let emptyGuideHtml = "";
			if (normalCount === 0) {
				emptyGuideHtml = '<div class="cbi-section-node pw-pad-node" style="padding-bottom:0;"><div class="alert-message notice pw-inline-alert">' +
					'<div class="pw-alert-body"><b>' + _kwlT("No proxy nodes imported yet") + '</b>：' + _kwlT("Click \"Add the node via the link\" above to paste a subscription URL, share links, or Clash YAML, or go to") + ' ' +
					'<a href="' + __KWL_C_node_list_node_list_2.V.url_node_list + '?tab=overview" onclick="if(window.pwSwitchNodeMgrTab){return window.pwSwitchNodeMgrTab(\'subscribe\');}" style="font-weight:600;text-decoration:underline;">' + _kwlT("Node Subscribe") + '</a>.</div>' +
					'</div></div>';
			}

			const nodeListRoot = document.getElementById("node_list");
			nodeListRoot.classList.toggle("pw-nl-grid-mode", nl_view_mode === "grid");
			nodeListRoot.innerHTML = emptyGuideHtml + addTabDOM(tab_ul_li_html, tab_content_html);

			for (let group in group_nodes) {
				cbi_t_add("kwall.nodes", group)
			}

			window._pwNodeGroupsMap = group_nodes;
			window._pwNodeListLoaded = true;
			window._pwNodeListLoading = false;

			let target_group = default_group;
			try {
				const sp = new URLSearchParams(window.location.search);
				const reqGroup = window._pwPendingGroup || sp.get("group") || sp.get("tab.kwall.nodes");
				window._pwPendingGroup = null;
				if (reqGroup) {
					for (let g in group_nodes) {
						if (g === reqGroup || g.toLowerCase() === reqGroup.toLowerCase()) {
							target_group = g;
							break;
						}
					}
				}
			} catch (e) {}

			if (target_group) {
				cbi_t_switch("kwall.nodes", target_group)
			}

			window.origin_group_node_order = {};
			for (let group in group_nodes) {
				window.origin_group_node_order[group] = get_node_order(group);
			}

			if (localStorage && localStorage.length > 0) {
				const now = Date.now();
				for (let i = localStorage.length - 1; i >= 0; i--) {
					let key = localStorage.key(i);
					if (key && (key.startsWith("icmp:") || key.startsWith("tcping:"))) {
						try {
							const value = JSON.parse(localStorage.getItem(key));
							if (!(value && value.savetime && (now - value.timestamp) < value.savetime)) {
								localStorage.removeItem(key);
							}
						} catch (e) {
							localStorage.removeItem(key);
						}
					}
				}
			}

			var retState = null;
			try {
				var rawRet = sessionStorage.getItem("kwl_nl_return_state");
				if (rawRet) {
					sessionStorage.removeItem("kwl_nl_return_state");
					var parsedRet = JSON.parse(rawRet);
					if (parsedRet && (Date.now() - (parsedRet.ts || 0) < 180000)) {
						retState = parsedRet;
						if (retState.group && group_nodes[retState.group]) {
							target_group = retState.group;
							cbi_t_switch("kwall.nodes", target_group);
						}
					}
				}
			} catch (e) {}

			if (target_group && !window._pwRenderedGroups[target_group]) {
				window.pwHydrateNodeGroup(target_group);
			} else {
				get_now_use_node();
				if (window.pwNodeSort) pwNodeSort.enhanceAll();
			}
			var nb = document.getElementById("pw_nm_node_badge");
			if (nb) nb.textContent = String(normalCount);

			if (retState) {
				setTimeout(function() {
					if (retState.filterKw && target_group) {
						var tbl = document.getElementById("cbi-kwall-nodes-" + target_group + "-table");
						var sInp = tbl && tbl.parentElement ? tbl.parentElement.querySelector(".pw-filter input[type='search'], .pw-filter input[type='text']") : null;
						if (sInp) {
							sInp.value = retState.filterKw;
							sInp.dispatchEvent(new Event("input", { bubbles: true }));
						}
					}
					if (typeof retState.scrollY === "number" && retState.scrollY > 0) {
						window.scrollTo({ top: retState.scrollY, behavior: "auto" });
					}
					if (retState.focusId) {
						var fRow = document.getElementById("cbi-kwall-" + retState.focusId);
						if (fRow) {
							fRow.scrollIntoView({ behavior: "smooth", block: "center" });
							fRow.classList.add("pw-focus-pulse");
						}
					}
				}, 80);
			}
		});
	}

	window.pwRefreshNodeListInPlace = function(preferredGroup) {
		var curTab = document.querySelector("#node_list .cbi-tabmenu > li.cbi-tab");
		var curGrp = preferredGroup || (curTab ? curTab.getAttribute("group_name") : "");
		if (curGrp) window._pwPendingGroup = curGrp;
		window._pwRenderedGroups = {};
		if (window.pwSyncBatchFloatBar) window.pwSyncBatchFloatBar(0);
		loadNodeList();
	};

	window.pwSwitchToNodeGroup = function(reqGroup) {
		if (!reqGroup || !window._pwNodeGroupsMap) return;
		for (let g in window._pwNodeGroupsMap) {
			if (g === reqGroup || g.toLowerCase() === reqGroup.toLowerCase()) {
				cbi_t_switch("kwall.nodes", g);
				break;
			}
		}
	};

	window.pwEnsureNodeListLoaded = function(preferredGroup) {
		if (window._pwNodeListLoaded) {
			if (preferredGroup) window.pwSwitchToNodeGroup(preferredGroup);
			return;
		}
		if (preferredGroup) window._pwPendingGroup = preferredGroup;
		if (!window._pwNodeListLoading) {
			window._pwNodeListLoading = true;
			loadNodeList();
		}
	};

	if (window.pwNodeMgrActiveTab === "list") {
		window.pwEnsureNodeListLoaded();
		if (typeof window.pwLoadNodeOverview === "function" && !window._pwNodeOverviewMeta) {
			setTimeout(function() { window.pwLoadNodeOverview(false); }, 120);
		}
	}

	document.addEventListener("DOMContentLoaded", function () {
		document.addEventListener('click', function (e) {
			if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
			const link = e.target && e.target.closest ? e.target.closest('a[href]') : null;
			if (!link || link.getAttribute('target') === '_blank' || link.hasAttribute('download')) return;
			const rawHref = (link.getAttribute('href') || '').trim();
			if (!rawHref || rawHref.charAt(0) === '#' || /^javascript:/i.test(rawHref)) return;
			ajax.abortAll();
		});
		window.addEventListener('beforeunload', function () {
			ajax.abortAll();
		});
	});

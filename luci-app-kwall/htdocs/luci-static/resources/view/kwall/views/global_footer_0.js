/* KWall Static View Bundle: global_footer_0 (browser-cached, named context) */
var __KWL_C_global_footer_0 = (window.kwlPopCtx ? window.kwlPopCtx('global_footer_0') : ((window.__KWL_Q && window.__KWL_Q.global_footer_0 && window.__KWL_Q.global_footer_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
let global_id = "" + __KWL_C_global_footer_0.V.sid + "";
	const PW_TOTAL_RAM_MB = (__KWL_C_global_footer_0.R.total_ram_mb);
	const PW_INIT_SOCKS_CNT = (__KWL_C_global_footer_0.R.active_socks_count);

	function escHtml(s) {
		return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
			return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
		});
	}

	window.pwCopyProxyAddr = function(el) {
		if (!el) return;
		const scheme = el.getAttribute("data-scheme") || "socks5";
		const port = el.getAttribute("data-port") || "";
		const isLocal = el.getAttribute("data-local") === "1";
		const auth = el.getAttribute("data-auth") || "";
		let host = isLocal ? "127.0.0.1" : (window.location.hostname || "127.0.0.1");
		if (host.indexOf(":") !== -1 && host.charAt(0) !== "[") host = "[" + host + "]";
		const url = scheme + "://" + (auth ? (auth + "@") : "") + host + ":" + port;
		const showCopied = function() {
			const orig = el.getAttribute("data-orig-txt") || el.textContent;
			el.setAttribute("data-orig-txt", orig);
			el.textContent = "" + _kwlT("Copied!") + "";
			setTimeout(function() { el.textContent = orig; }, 1400);
		};
		if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(url).then(showCopied).catch(function() {
				window.prompt("" + _kwlT("Copy proxy URL:") + "", url);
			});
		} else {
			const ta = document.createElement("textarea");
			ta.value = url;
			ta.style.position = "fixed";
			ta.style.opacity = "0";
			document.body.appendChild(ta);
			ta.select();
			try { document.execCommand("copy"); showCopied(); } catch (e) { window.prompt("" + _kwlT("Copy proxy URL:") + "", url); }
			ta.remove();
		}
	};

	function findTabContainer(tabName) {
		return document.getElementById("container.kwall." + global_id + "." + tabName)
			|| document.querySelector('[id^="container.kwall."][id$=".' + tabName + '"]')
			|| document.querySelector('.cbi-tabcontainer[data-tab="' + tabName + '"]');
	}

	function findTabLi(tabName) {
		return document.getElementById("tab.kwall." + global_id + "." + tabName)
			|| document.querySelector('li[data-tab="' + tabName + '"]');
	}

	function switchGlobalSubTab(targetTab) {
		const tabEl = findTabLi(targetTab);
		if (!tabEl) return false;
		if (typeof cbi_t_switch === "function") {
			try { cbi_t_switch("kwall." + global_id, targetTab); } catch (e) {}
		}
		const link = tabEl.querySelector("a") || tabEl;
		if (link && !tabEl.classList.contains("cbi-tab")) {
			link.click();
		}
		return true;
	}

	function toggleFieldRow(secSelector, optSuffix, visible) {
		const root = secSelector ? document.querySelector(secSelector) : document;
		if (!root) return;
		const inp = root.querySelector('[name$=".' + optSuffix + '"], [id$=".' + optSuffix + '"]');
		const row = (inp && inp.closest && inp.closest(".cbi-value"))
			|| root.querySelector('[id$="-' + optSuffix + '"].cbi-value');
		if (row) {
			row.style.display = visible ? "" : "none";
		}
	}

	function syncOtherPageDepends() {
		const coopChk = document.querySelector('input[type="checkbox"][name$=".dns_coop_enable"]');
		if (coopChk) {
			toggleFieldRow(null, "dns_redirect", !coopChk.checked);
			toggleFieldRow(null, "dns_coop_port", coopChk.checked);
		}
		const ipv6PolSel = document.querySelector('select[name$="._ipv6_policy"]');
		if (ipv6PolSel) {
			const mode = ipv6PolSel.value || "leak_guard";
			const elG = document.getElementById("pw_v6pol_desc_guard");
			const elT = document.getElementById("pw_v6pol_desc_tproxy");
			const elP = document.getElementById("pw_v6pol_desc_passthrough");
			if (elG) elG.style.display = (mode === "leak_guard") ? "inline" : "none";
			if (elT) elT.style.display = (mode === "tproxy") ? "inline" : "none";
			if (elP) elP.style.display = (mode === "passthrough") ? "inline" : "none";
		}
	}

	window.pwSwitchOtherTab = function(tabName) {
		switchGlobalSubTab(tabName || "Socks");
		return false;
	};

	window.pwJumpToFilterV6 = function() {
		switchGlobalSubTab("adv");
		const inp = document.querySelector('[name$=".filter_proxy_ipv6"], [id$=".filter_proxy_ipv6"]');
		const row = (inp && inp.closest && inp.closest(".cbi-value"))
			|| document.querySelector('[id$="-filter_proxy_ipv6"].cbi-value');
		if (row) {
			if (row.scrollIntoView) row.scrollIntoView({ behavior: "smooth", block: "center" });
			if (row.classList) {
				row.classList.remove("pw-focus-pulse");
				void row.offsetWidth;
				row.classList.add("pw-focus-pulse");
			}
		}
		return false;
	};

	function evaluateLiveGuardrails() {
		syncOtherPageDepends();
		const box = document.getElementById("pw_sys_guardrail_box");
		if (!box) return;

		const engineSel = document.querySelector('select[name$=".proxy_engine"]');
		const localChk = document.querySelector('input[type="checkbox"][name$=".localhost_proxy"]');
		const clientChk = document.querySelector('input[type="checkbox"][name$=".client_proxy"]');
		const socksChk = document.querySelector('input[type="checkbox"][name$=".socks_enabled"]');
		const coopChk = document.querySelector('input[type="checkbox"][name$=".dns_coop_enable"]');
		const coopPortInp = document.querySelector('input[name$=".dns_coop_port"]');
		const ipv6PolSel = document.querySelector('select[name$="._ipv6_policy"]');
		const filterV6Chk = document.querySelector('input[type="checkbox"][name$=".filter_proxy_ipv6"]');
		const tcpNoRedir = document.querySelector('input[name$=".tcp_no_redir_ports"], select[name$=".tcp_no_redir_ports"]');
		const udpNoRedir = document.querySelector('input[name$=".udp_no_redir_ports"], select[name$=".udp_no_redir_ports"]');

		const engine = engineSel ? engineSel.value : "standard";
		const socksOn = socksChk ? socksChk.checked : false;
		const coopOn = coopChk ? coopChk.checked : false;
		const ipv6Pol = ipv6PolSel ? ipv6PolSel.value : "leak_guard";
		const ipv6TpOn = (ipv6Pol === "tproxy");
		const filterV6On = filterV6Chk ? filterV6Chk.checked : true;
		const hasPortEx = (tcpNoRedir && tcpNoRedir.value && tcpNoRedir.value !== "disable")
			|| (udpNoRedir && udpNoRedir.value && udpNoRedir.value !== "disable");

		const alerts = [];

		if (localChk && clientChk) {
			if (!localChk.checked && !clientChk.checked) {
				if (!socksOn) {
					alerts.push({
						level: "warning",
						title: "" + _kwlT("All Proxy Ingresses Disabled") + "",
						text: "" + _kwlT("Localhost Proxy, Client Proxy, and Local Socks are all off; the proxy core will sit idle with zero traffic. Enable at least one ingress.") + ""
					});
				} else {
					alerts.push({
						level: "notice",
						title: "" + _kwlT("Explicit Local Socks/HTTP Gateway Mode") + "",
						text: "" + _kwlT("Transparent proxy (Localhost & Client) is off. All LAN devices and router traffic stay 100% native direct; only apps explicitly configured to use Local Socks ports enter the proxy.") + ""
					});
				}
			} else if (localChk.checked && !clientChk.checked) {
				alerts.push({
					level: "notice",
					title: "" + _kwlT("LAN Client Transparent Proxy Disabled") + "",
					text: "" + _kwlT("All LAN client devices stay 100% native direct without DNS hijacking; only router localhost traffic (and any enabled Local Socks ports) uses the proxy.") + ""
				});
			}
		}

		if (PW_TOTAL_RAM_MB > 0 && PW_TOTAL_RAM_MB <= 256) {
			const extraProcs = (socksOn ? Math.max(1, PW_INIT_SOCKS_CNT) : 0);
			if (engine === "tun_full" || extraProcs >= 2) {
				alerts.push({
					level: "warning",
					title: "" + _kwlT("Low-RAM Device Guardrail") + " (" + PW_TOTAL_RAM_MB + " MB)",
					text: "" + _kwlT("Full Virtual NIC (TUN) or multiple concurrent ACL/Socks instances increase memory pressure on <= 256 MB routers. KWall has capped NAT/DNS caches to 2048; prefer Standard Redirect/TProxy and Simple Shunt Device Policies to avoid OOM.") + ""
				});
			}
		}

		if (engine === "tun_full" || engine === "tun_hybrid") {
			const tunDetail = (engine === "tun_full")
				? "" + _kwlT("Full TUN routes TCP/UDP/ICMP through virtual NIC kwl-tun (table 106), bypassing kernel Flowtable TCP offload.") + ""
				: "" + _kwlT("Gaming Hybrid TUN keeps TCP on fast Redirect + Mainland IP Acceleration while routing UDP/ICMP via kwl-tun.") + "";
			const portNote = hasPortEx ? " " + _kwlT("Configured No-Redir port exemptions remain enforced before TUN routing.") + "" : "";
			alerts.push({
				level: "notice",
				title: "" + _kwlT("TUN Engine Side-Effect Notice") + "",
				text: tunDetail + portNote
			});
		}

		if (coopOn) {
			const p = (coopPortInp && coopPortInp.value) ? coopPortInp.value : "1253";
			alerts.push({
				level: "notice",
				title: "" + _kwlT("External DNS Co-op Mode Active") + "",
				text: "" + _kwlT("Port-53 firewall DNS redirect is paused. Point AdGuardHome / MosDNS sole upstream to 127.0.0.1:") + "" + p + "."
			});
		}

		if (ipv6TpOn && !filterV6On) {
			alerts.push({
				level: "warning",
				title: "" + _kwlT("IPv6 Dual-Stack Blackhole Risk") + "",
				text: "" + _kwlT("IPv6 TProxy is enabled while 'Filter Proxy Host IPv6' is off. If your active proxy node lacks IPv6 egress, AAAA connections may stall.") + ""
			});
		} else if (ipv6PolSel && ipv6Pol === "passthrough" && document.getElementById("pw_v6pol_desc_guard")) {
			alerts.push({
				level: "notice",
				title: "" + _kwlT("Overseas IPv6 Leak Guard Disabled") + "",
				text: "" + _kwlT("Dual-stack LAN devices can connect directly to overseas IPv6 hosts via physical WAN. Use only for pure IPv6 dedicated lines or overseas PT, otherwise your real ISP location may be exposed.") + ""
			});
		}

		if (!alerts.length) {
			box.innerHTML = "";
			box.style.display = "none";
			return;
		}
		box.style.display = "flex";
		box.innerHTML = alerts.map(function(a) {
			return '<div class="alert-message ' + a.level + ' pw-inline-alert" style="margin:0;">'
				+ '<div class="pw-alert-body"><b>' + escHtml(a.title) + '</b>：' + escHtml(a.text) + '</div>'
				+ '</div>';
		}).join("");
	}

	function mountSystemGuardrailBox() {
		if (document.getElementById("pw_sys_guardrail_box")) return;
		const globalNode = document.getElementById("cbi-kwall-" + global_id);
		const globalSec = (globalNode && globalNode.closest && globalNode.closest(".cbi-section")) || globalNode;
		const tabMenu = globalSec && globalSec.querySelector("ul.cbi-tabmenu");
		if (!tabMenu || !tabMenu.parentNode) return;

		const box = document.createElement("div");
		box.id = "pw_sys_guardrail_box";
		box.style.cssText = "display:none;flex-direction:column;gap:8px;margin-bottom:10px;";
		tabMenu.parentNode.insertBefore(box, tabMenu);
		evaluateLiveGuardrails();
	}

	function resolveSectionOuter(secName) {
		const inner = document.getElementById("cbi-kwall-" + secName);
		if (!inner) return null;
		const cand = (inner.closest && inner.closest(".cbi-section")) || inner;
		const outer = (cand !== inner && cand.querySelector && cand.querySelector(".cbi-tabcontainer")) ? inner : cand;
		return { inner: inner, outer: outer };
	}

	function mountCategorizedSections() {
		const fwdContainer = findTabContainer("forwarding");
		const fwdRef = resolveSectionOuter("@global_forwarding[0]");
		if (fwdRef) {
			if (fwdContainer && fwdRef.inner.getAttribute("data-pw-mounted") !== "1") {
				const origOuter = (fwdRef.outer !== fwdRef.inner && !fwdRef.outer.contains(fwdContainer)) ? fwdRef.outer : null;
				if (fwdRef.inner.parentElement !== fwdContainer) {
					fwdContainer.appendChild(fwdRef.inner);
				}
				if (origOuter && origOuter.parentElement && !origOuter.querySelector(".cbi-section-node, .cbi-tabcontainer, .cbi-value")) {
					origOuter.parentElement.removeChild(origOuter);
				}
				fwdRef.inner.setAttribute("data-pw-mounted", "1");
			}
			fwdRef.inner.classList.add("pw-adv-mounted");
			if (fwdRef.outer !== fwdRef.inner && !fwdRef.outer.querySelector(".cbi-tabcontainer")) {
				fwdRef.outer.classList.add("pw-adv-mounted");
			}
		}

		const coreContainer = findTabContainer("core");
		["@global_singbox[0]"].forEach(function(sName) {
			const ref = resolveSectionOuter(sName);
			if (!ref) return;
			if (coreContainer && ref.outer.parentElement !== coreContainer && !ref.outer.contains(coreContainer)) {
				coreContainer.appendChild(ref.outer);
			}
			ref.inner.classList.add("pw-adv-mounted");
			ref.outer.classList.add("pw-adv-mounted");
		});

		const maintainContainer = findTabContainer("maintain");
		const backupSec = document.getElementById("pw_maintain_backup_sec");
		["@global_other[0]"].forEach(function(sName) {
			const ref = resolveSectionOuter(sName);
			if (!ref) return;
			if (maintainContainer && ref.outer.parentElement !== maintainContainer && !ref.outer.contains(maintainContainer)) {
				if (backupSec && backupSec.parentElement === maintainContainer) {
					maintainContainer.insertBefore(ref.outer, backupSec);
				} else {
					maintainContainer.insertBefore(ref.outer, maintainContainer.firstChild);
				}
			}
			ref.inner.classList.add("pw-adv-mounted");
			ref.outer.classList.add("pw-adv-mounted");
		});
	}

	function mountSocksTab() {
		const ref = resolveSectionOuter("socks");
		if (!ref) return;
		const socks = ref.outer;
		const container = findTabContainer("Socks");
		if (container && socks.parentElement !== container && !socks.contains(container)) {
			container.appendChild(socks);
		}
		ref.inner.classList.add("pw-socks-mounted");
		socks.classList.add("pw-socks-mounted");
		socks.querySelectorAll(".cbi-button-edit").forEach(function(eb) {
			if (eb.getAttribute("data-pw-skd-bound") === "1") return;
			let sid = eb.getAttribute("data-socks-id") || "";
			if (!sid) {
				const oc = eb.getAttribute("onclick") || "";
				const om = oc.match(/\/socks_config\/([A-Za-z0-9_-]+)/);
				if (om) sid = om[1];
			}
			if (!sid) {
				const tr = eb.closest && eb.closest('tr[id^="cbi-kwall-"]');
				if (tr) sid = tr.id.replace(/^cbi-kwall-/, "");
			}
			if (sid) {
				eb.setAttribute("data-socks-id", sid);
				eb.setAttribute("data-pw-skd-bound", "1");
				eb.removeAttribute("onclick");
				eb.addEventListener("click", function(ev) {
					if (typeof window.pwOpenSocksDrawer === "function") {
						ev.preventDefault();
						ev.stopPropagation();
						window.pwOpenSocksDrawer(sid);
					}
				});
			}
		});
		if (!socks._pwTabEventsBound) {
			socks._pwTabEventsBound = true;
			socks.addEventListener("click", function(ev) {
				const t = ev.target;
				if (t && (t.classList.contains("cbi-button-add") || t.classList.contains("cbi-button-remove") || t.classList.contains("cbi-button-edit"))) {
					try { sessionStorage.setItem("kwl_global_active_tab", "Socks"); } catch (e) {}
				}
			});
		}
	}

	function activateSubTabIfNeeded() {
		let targetTab = "";
		try {
			const qp = new URLSearchParams(window.location.search || "");
			const qTab = qp.get("tab");
			if (qTab) targetTab = qTab;
		} catch (e) {}
		if (!targetTab && window.location.hash && window.location.hash.length > 1) {
			targetTab = window.location.hash.slice(1);
		}
		let fromStored = false;
		try {
			const stored = sessionStorage.getItem("kwl_global_active_tab");
			if (stored) {
				if (!targetTab) {
					targetTab = stored;
					fromStored = true;
				} else {
					sessionStorage.removeItem("kwl_global_active_tab");
				}
			}
		} catch (e) {}
		if (!targetTab) return;
		if (!switchGlobalSubTab(targetTab)) return;
		if (fromStored) {
			try { sessionStorage.removeItem("kwl_global_active_tab"); } catch (e) {}
		}
		if (window.location.hash === ("#" + targetTab) && window.history && window.history.replaceState) {
			window.history.replaceState(null, "", window.location.pathname + window.location.search);
		}
	}

	function mountMaintainSections() {
		const logSec = document.getElementById("pw_maintain_log_sec");
		const appSec = document.getElementById("app_version");
		const appNode = (appSec && appSec.querySelector(".cbi-section-node")) || appSec;
		const logNode = (logSec && logSec.querySelector(".cbi-section-node")) || logSec;
		const maintainBox = (logSec && logSec.parentElement) || (appSec && appSec.parentElement);
		if (!maintainBox) return;
		let afterApp = false;
		Array.from(maintainBox.children).forEach(function(el) {
			if (el === appSec) {
				afterApp = true;
				return;
			}
			if (!el.classList || !el.classList.contains("cbi-value")) return;
			if (!afterApp && logNode) {
				logNode.appendChild(el);
			} else if (afterApp && appNode) {
				appNode.appendChild(el);
			}
		});
	}

	mountCategorizedSections();
	mountSocksTab();
	mountMaintainSections();
	document.addEventListener("DOMContentLoaded", function() {
		mountCategorizedSections();
		mountSocksTab();
		mountMaintainSections();
		mountSystemGuardrailBox();
		syncOtherPageDepends();
		document.addEventListener("change", evaluateLiveGuardrails);
		document.addEventListener("click", function(ev) {
			if (ev.target && ev.target.closest && ev.target.closest("ul.cbi-tabmenu > li")) {
				setTimeout(function() {
					syncOtherPageDepends();
					try { window.dispatchEvent(new Event("resize")); } catch (e) {}
				}, 20);
			}
		});
		document.addEventListener("input", function(ev) {
			if (ev.target && ev.target.name && ev.target.name.indexOf("dns_coop_port") !== -1) {
				evaluateLiveGuardrails();
			}
		});
		setTimeout(activateSubTabIfNeeded, 50);
	});
	document.addEventListener("luci-loaded", function() {
		mountCategorizedSections();
		mountSocksTab();
		mountMaintainSections();
		mountSystemGuardrailBox();
		syncOtherPageDepends();
		activateSubTabIfNeeded();
	});

	function to_edit_node(btn, stype) {
		if (!btn) return;
		if (!stype) return;
		let hidden_select = null;
		const stype_dom = document.getElementById("cbi-kwall-" + stype);
		if (!stype_dom) return;
		const selects = stype_dom.querySelectorAll('select[id^="cbid."][id*="."][id$="node"]');
		const idReg = /^cbid\..*\..*node$/;
		for (const sel of selects) {
			if ( idReg.test(sel.id) && getComputedStyle(sel).display === "none" && (sel.compareDocumentPosition(btn) & Node.DOCUMENT_POSITION_FOLLOWING)) {
				hidden_select = sel;
			}
		}
		if (!hidden_select) return;
		let node_select_value = hidden_select?.options[0]?.value;
		if (!node_select_value || node_select_value.indexOf("_default") === 0 || node_select_value.indexOf("_direct") === 0 || node_select_value.indexOf("_blackhole") === 0) {
			return;
		}
		let to_url = '' + __KWL_C_global_footer_0.V.url_node_config + '/' + node_select_value;
		if (node_select_value === "default") {
			to_url = '' + __KWL_C_global_footer_0.V.url_settings + '';
		} else if (node_select_value === "simpleshunt") {
			to_url = '' + __KWL_C_global_footer_0.V.url_simple_shunt + '?tab=rules';
		} else if (node_select_value.indexOf("socks_") === 0) {
			to_url = '' + __KWL_C_global_footer_0.V.url_socks_config + '/' + node_select_value;
		}
		location.href = to_url;
	}

	const delay = (ms) => new Promise(resolve => setTimeout(resolve, ms));

	async function go() {
		const _status = document.getElementsByClassName('_socks_status');
		for (let i = 0; i < _status.length; i++) {
			const stEl = _status[i];
			const id = stEl.getAttribute("socks_id");
			const isActive = stEl.getAttribute("data-active") === "1";
			const socks = stEl.querySelector('._socks');
			const http = stEl.querySelector('._http');
			if (!isActive) {
				if (socks) { socks.textContent = "○"; socks.style.color = "#94a3b8"; }
				if (http) { http.textContent = "○"; http.style.color = "#94a3b8"; }
				continue;
			}
			XHR.get('' + __KWL_C_global_footer_0.V.url_socks_status + '', {
					index: i,
					id: id
				},
				function(x, result) {
					if (!result || !stEl) return;
					if (socks) {
						socks.textContent = result.socks_status ? "✓" : "✗";
						socks.className = "_socks " + (result.socks_status ? "pw-text-ok" : "pw-text-danger");
						socks.style.fontWeight = "bold";
					}
					if (http) {
						http.textContent = result.http_status ? "✓" : "✗";
						http.className = "_http " + (result.http_status ? "pw-text-ok" : "pw-text-danger");
						http.style.fontWeight = "bold";
					}
				}
			);
		}

		const global = document.getElementById("cbi-kwall-" + global_id);
		if (global) {
			const editLink = '<a href="#" onclick="return to_edit_node(this, global_id);">' + _kwlT("Edit") + '</a>';
			document.querySelectorAll('.td[data-widget="nodes_listvalue"][data-name="_node"] > div').forEach(container => {
				if (!container.querySelector('.shunt-node-placeholder')) {
					const placeholder = document.createElement('div');
					placeholder.className = 'node-actions shunt-node-placeholder';
					placeholder.style.visibility = 'hidden';
					placeholder.innerHTML = editLink;
					container.classList.add('node-action-row');
					container.appendChild(placeholder);
				}
			});

			await delay(100);

			const all_node = global.querySelectorAll("[id]");
			const reg1 = /^cbid\..*node\.main$/;

			for (let i = 0; i < all_node.length; i++) {
				const el = all_node[i];
				if (!reg1.test(el.id)) continue;

				const node_select = el;
				if (!node_select || node_select.querySelector(".node-actions")) continue;
				const cbid = el.id.replace(/\.main$/, "");
				const hidden_select = document.getElementById(cbid);
				const node_select_value = hidden_select?.options[0]?.value;
				if (!node_select_value || node_select_value.indexOf("tcp") === 0 || node_select_value.indexOf("_default") === 0 || node_select_value.indexOf("_direct") === 0 || node_select_value.indexOf("_blackhole") === 0) {
					continue;
				}

				const placeholder = node_select.parentElement.querySelector('.shunt-node-placeholder');
				if (placeholder) {
					placeholder.style.visibility = '';
					continue;
				}

				let html = editLink;

				const m = cbid.match(/\.node$/);
				if (m) {
					html += '<a href="' + __KWL_C_global_footer_0.V.url_log + '?type=node">' + _kwlT("Log") + '</a>';
				}

				node_select.classList.add('node-action-row');
				node_select.insertAdjacentHTML("beforeend", '<div class="node-actions">' + html + '</div>');
			}
		}

		mountCategorizedSections();
		mountSocksTab();
		mountSystemGuardrailBox();
		const socks = document.getElementById("cbi-kwall-socks");
		if (socks) {
			const rows = socks.getElementsByClassName("cbi-section-table-row");
			for (let i = 0; i < rows.length; i++) {
				try {
					const row = rows[i];
					const id = row.id;
					if (!id || row.querySelector(".node-actions")) continue;
					let dom_id = id + "-node";
					const cbid = dom_id.replace("cbi-", "cbid-").replace(new RegExp("-", 'g'), ".");
					dom_id = cbid + ".main";
					const node_select = document.getElementById(dom_id);
					if (!node_select) continue;

					let html = '<a href="#" onclick="try{sessionStorage.setItem(\'kwl_global_active_tab\',\'Socks\');}catch(e){} return to_edit_node(this, \'socks\');">' + _kwlT("Edit") + '</a>';
					const stDom = row.querySelector('._socks_status');
					if (stDom && stDom.getAttribute("data-has-log") === "1") {
						html += '<a href="#" onclick="window.open(\'' + '' + __KWL_C_global_footer_0.V.url_get_socks_log + '?name=' + id.replace("cbi-kwall-", "") + '\', \'_blank\')">' + _kwlT("Log") + '</a>';
					}

					node_select.parentElement.classList.add('node-action-row');
					node_select.insertAdjacentHTML("afterend", '<div class="node-actions">' + html + '</div>');
				} catch(err) {
				}
			}
		}
	}

	(function () {
		let lastCount = 0;
		let stableTimes = 0;
		let totalFrames = 0;
		const STABLE_THRESHOLD = 5;
		const MAX_EMPTY_FRAMES = 60;
		function waitStable() {
			totalFrames++;
			const list = document.querySelectorAll('[id^="cbid.kwall."][id$="node.main"]');
			const count = list.length;
			if (count === lastCount && count > 0) {
				stableTimes++;
			} else {
				stableTimes = 0;
				lastCount = count;
			}
			if (stableTimes >= STABLE_THRESHOLD || (count === 0 && totalFrames >= MAX_EMPTY_FRAMES)) {
				go();
				return;
			}
			requestAnimationFrame(waitStable);
		}
		waitStable();
	})();

local m, s, o

-- 保存并应用后由 procd 的配置触发器重载服务（见 /etc/init.d/minigate）
m = Map("minigate", "MiniGate", translate("Lightweight gateway management: dynamic DNS (IPv4/IPv6 dual-stack), SSL certificate issuance, reverse proxy and login protection."))

-- 总开关放在最上方，新安装时不必翻到页面底部寻找
s = m:section(NamedSection, "global", "global", translate("Global Settings"))
s.anonymous = true
o = s:option(Flag, "enabled", translate("Enable MiniGate"))
o.description = translate("Main switch. When disabled, DDNS scheduled tasks, certificate renewal and reverse proxy are stopped; login protection is controlled separately. Click Save & Apply to take effect.")
o.rmempty = false

s = m:section(NamedSection, "global", "global", translate("Service Status"))
s.anonymous = true

o = s:option(DummyValue, "_status")
o.rawhtml = true
o.cfgvalue = function()
    local su = luci.dispatcher.build_url("admin/services/minigate/status")
    local au = luci.dispatcher.build_url("admin/services/minigate/proxy_access")
    local gu = luci.dispatcher.build_url("admin/services/minigate/geo_lookup")
    local uu = luci.dispatcher.build_url("admin/services/minigate/update_status")
    local xu = luci.dispatcher.build_url("admin/services/minigate/update_auto")
    local cu = luci.dispatcher.build_url("admin/services/minigate/update_check")
    local iu = luci.dispatcher.build_url("admin/services/minigate/update_apply")
    local du = luci.dispatcher.build_url("admin/services/minigate/uninstall")
    local services_url = luci.dispatcher.build_url("admin/services")
    local html = [[
<style>
.mg-wrap{display:flex;flex-direction:column;gap:16px;--mg-success:#2f9e44;--mg-info:#1971c2;--mg-warning:#f08c00;--mg-danger:#e03131;--mg-danger-solid:#c92a2a;--mg-muted:#6b7280;--mg-link:#15803d;--mg-accent:#7c3aed;--mg-surface:#fff;--mg-surface-muted:#f6f8fb;--mg-surface-alt:#f8fafc;--mg-surface-hover:#eef4ff;--mg-control:#fff;--mg-text:#1f2937;--mg-text-soft:#2f3a47;--mg-text-muted:#5f6b7a;--mg-border:#d7dce3;--mg-border-soft:#e6eaf0;--mg-code-bg:#e8edf6;--mg-shadow:0 10px 24px rgba(15,23,42,.08)}
.mg-wrap{--mg-danger-hover:#fff5f5;--mg-danger-border:#f1b8b8}
.mg-notice{padding:12px 16px;border-radius:8px;border:1px solid var(--mg-border);border-left:4px solid var(--mg-warning);background:var(--mg-surface);color:var(--mg-text);font-size:13px;line-height:1.6}
.mg-notice[hidden]{display:none}
.mg-row{display:flex;align-items:baseline;gap:8px;flex-wrap:wrap}
.mg-dot{display:inline-block;flex:0 0 auto;width:8px;height:8px;border-radius:50%;transform:translateY(-1px)}
.mg-sub{color:var(--mg-text-muted)}
.mg-warn-text{color:var(--mg-warning)}
.mg-danger-text{color:var(--mg-danger)}
.mg-uninstall-trigger{min-width:112px;min-height:38px;border:1px solid var(--mg-danger-border)!important;border-radius:6px!important;background:transparent!important;color:var(--mg-danger)!important;font-weight:600}
.mg-uninstall-trigger:hover,.mg-uninstall-trigger:focus{background:var(--mg-danger-hover)!important}
.mg-status-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px}
.mg-card{position:relative;min-height:154px;border-radius:8px;padding:18px 18px 16px;background:var(--mg-surface);border:1px solid var(--mg-border);box-shadow:var(--mg-shadow);overflow:hidden}
.mg-card:before{content:"";position:absolute;left:0;top:0;bottom:0;width:4px;background:var(--accent,#777)}
.mg-card-title{font-size:12px;color:var(--mg-text-muted);margin-bottom:12px}
.mg-card-state{font-size:18px;font-weight:700;margin-bottom:14px;line-height:1.25}
.mg-card-body{font-size:12px;color:var(--mg-text-soft);line-height:1.9;word-break:break-word}
.mg-card-body a,.mg-link{color:var(--mg-link);text-decoration:none}
.mg-card-body a:hover,.mg-link:hover{text-decoration:underline}
.mg-panel{border-radius:8px;background:var(--mg-surface);border:1px solid var(--mg-border);box-shadow:var(--mg-shadow);overflow:hidden}
.mg-panel-head{display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap;padding:14px 16px;border-bottom:1px solid var(--mg-border)}
.mg-panel-title{font-size:13px;font-weight:700;color:var(--mg-text)}
.mg-count{color:var(--mg-accent);font-weight:600}
.mg-limit-label{display:flex;align-items:center;gap:6px;font-size:12px;color:var(--mg-text-muted);white-space:nowrap}
.mg-select{height:28px;border-radius:6px;border:1px solid var(--mg-border);background:var(--mg-control);color:var(--mg-text);padding:0 8px;font-size:12px}
.mg-table-wrap{overflow-x:auto}
.mg-table{width:100%;border-collapse:collapse;min-width:760px}
.mg-table th{padding:10px 12px;color:var(--mg-text-muted);font-size:11px;font-weight:600;text-align:left;border-bottom:1px solid var(--mg-border);background:var(--mg-surface-muted)}
.mg-table td{padding:11px 12px;color:var(--mg-text);font-size:12px;border-bottom:1px solid var(--mg-border-soft);vertical-align:middle}
.mg-table tr:nth-child(even) td{background:var(--mg-surface-alt)}
.mg-table tr:hover td{background:var(--mg-surface-hover)}
.mg-status{display:inline-flex;align-items:center;gap:6px;white-space:nowrap}
.mg-request-result{display:flex;flex-direction:column;gap:4px}
.mg-request-detail{font-size:11px;color:var(--mg-text-muted);line-height:1.5;white-space:normal}
.mg-ip{display:inline-block;border-radius:6px;background:var(--mg-code-bg);color:var(--mg-text);padding:2px 7px;font-family:ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace;font-size:12px}
.mg-empty{padding:18px 16px;color:var(--mg-text-muted);font-size:12px}
.mg-update-body{display:flex;align-items:center;justify-content:space-between;gap:18px;padding:15px 16px;flex-wrap:wrap}
.mg-update-copy{display:flex;flex-direction:column;gap:5px;min-width:220px;flex:1}
.mg-update-version{font-size:13px;font-weight:700;color:var(--mg-text)}
.mg-update-message{font-size:12px;color:var(--mg-text-muted);line-height:1.6}
.mg-update-actions{display:flex;align-items:center;gap:8px;flex-wrap:wrap}
.mg-update-progress{height:3px;background:var(--mg-border-soft);overflow:hidden}
.mg-update-progress span{display:block;width:0;height:100%;background:var(--mg-info);transition:width .25s ease}
.mg-modal{position:fixed;inset:0;z-index:10000;display:none;align-items:center;justify-content:center;padding:20px;background:rgba(15,23,42,.58)}
.mg-modal.is-open{display:flex}
.mg-modal-dialog{display:flex;flex-direction:column;width:min(620px,100%);max-height:min(80vh,720px);border:1px solid var(--mg-border);border-radius:8px;background:var(--mg-surface);box-shadow:0 20px 48px rgba(15,23,42,.28);overflow:hidden}
.mg-modal-head{display:flex;flex-shrink:0;align-items:center;justify-content:space-between;gap:16px;padding:15px 16px;border-bottom:1px solid var(--mg-border)}
.mg-modal-title{margin:0;min-width:0;overflow-wrap:anywhere;color:var(--mg-text);font-size:15px;font-weight:700;line-height:1.4}
.mg-modal-close{display:inline-flex;align-items:center;justify-content:center;flex:0 0 44px;width:44px;height:44px;padding:0;border:0;background:transparent;color:var(--mg-text-muted);font-size:28px;line-height:1;cursor:pointer}
.mg-modal-close:hover{color:var(--mg-text);background:var(--mg-surface-hover)}
.mg-modal-notes{min-height:0;padding:16px;overflow:auto;white-space:pre-wrap;overflow-wrap:anywhere;color:var(--mg-text-soft);font-size:13px;line-height:1.7;background:var(--mg-surface-muted)}
.mg-modal-actions{display:flex;flex-shrink:0;flex-wrap:wrap;justify-content:flex-end;gap:8px;padding:14px 16px;border-top:1px solid var(--mg-border);background:var(--mg-surface)}
.mg-modal-actions button{min-height:44px}
.mg-modal button:focus{outline:2px solid var(--mg-info);outline-offset:2px}
.mg-uninstall-body{padding:16px;color:var(--mg-text-soft);font-size:13px;line-height:1.7;background:var(--mg-surface-muted)}
.mg-uninstall-body p{margin:0 0 12px}
.mg-uninstall-warning{margin-bottom:14px;padding:11px 12px;border-left:4px solid var(--mg-danger);background:var(--mg-surface);color:var(--mg-text)}
.mg-uninstall-choice{display:flex;align-items:flex-start;gap:10px;padding:12px;border:1px solid var(--mg-border);border-radius:6px;background:var(--mg-surface);color:var(--mg-text);cursor:pointer}
.mg-uninstall-choice input{flex:0 0 auto;width:18px;height:18px;margin:2px 0 0}
.mg-uninstall-detail{margin:8px 0 0;color:var(--mg-text-muted);font-size:12px}
.mg-uninstall-status{min-height:21px;margin-top:10px;color:var(--mg-danger);font-size:12px}
.mg-danger-button{border-color:var(--mg-danger-solid)!important;background:var(--mg-danger-solid)!important;color:#fff!important}
.mg-danger-button:hover{filter:brightness(.94)}
.mg-danger-button:focus{outline-color:var(--mg-danger)!important}
:root[data-darkmode="true"] .mg-wrap{--mg-success:#78c98d;--mg-info:#7db7df;--mg-warning:#d7a64a;--mg-danger:#e58a84;--mg-danger-solid:#a9504d;--mg-muted:#9aa7b3;--mg-link:#7bcf91;--mg-accent:#b69af4;--mg-surface:var(--background-color-medium,#171e26);--mg-surface-muted:var(--background-color-high,#131a22);--mg-surface-alt:var(--background-color-low,#19212a);--mg-surface-hover:#202a34;--mg-control:var(--background-color-high,#111820);--mg-text:var(--text-color-high,#d5dbe3);--mg-text-soft:var(--text-color-high,#c8d0d9);--mg-text-muted:var(--text-color-medium,#9aa7b3);--mg-border:var(--border-color-medium,rgba(148,163,184,.18));--mg-border-soft:var(--border-color-low,rgba(148,163,184,.12));--mg-code-bg:var(--background-color-low,#253142);--mg-shadow:none}
:root[data-darkmode="true"] .mg-wrap{--mg-danger-hover:rgba(229,138,132,.1);--mg-danger-border:rgba(229,138,132,.45)}
@media(prefers-color-scheme:dark){
:root:not([data-darkmode]) .mg-wrap{--mg-success:#78c98d;--mg-info:#7db7df;--mg-warning:#d7a64a;--mg-danger:#e58a84;--mg-danger-solid:#a9504d;--mg-muted:#9aa7b3;--mg-link:#7bcf91;--mg-accent:#b69af4;--mg-surface:#171e26;--mg-surface-muted:#131a22;--mg-surface-alt:#19212a;--mg-surface-hover:#202a34;--mg-control:#111820;--mg-text:#d5dbe3;--mg-text-soft:#c8d0d9;--mg-text-muted:#9aa7b3;--mg-border:rgba(148,163,184,.18);--mg-border-soft:rgba(148,163,184,.12);--mg-code-bg:#253142;--mg-shadow:none}
:root:not([data-darkmode]) .mg-wrap{--mg-danger-hover:rgba(229,138,132,.1);--mg-danger-border:rgba(229,138,132,.45)}
}
@media(max-width:900px){.mg-status-grid{grid-template-columns:1fr}.mg-card{min-height:auto}}
@media(max-width:640px){.mg-uninstall-trigger{width:100%}.mg-update-actions{width:100%}.mg-modal{padding:12px}.mg-modal-dialog{max-height:88vh}.mg-modal-actions{display:grid;grid-template-columns:1fr 1fr}.mg-modal-actions button{width:100%;min-width:0}
.mg-table{min-width:0}.mg-table thead{display:none}
.mg-table tbody tr{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:4px 12px;padding:12px 14px;border-bottom:1px solid var(--mg-border-soft)}
.mg-table tbody tr:nth-child(even){background:var(--mg-surface-alt)}
.mg-table td{display:flex;align-items:center;justify-content:space-between;gap:12px;min-width:0;padding:2px 0;border:0!important;background:transparent!important;overflow-wrap:anywhere}
.mg-table td:nth-child(2){order:1;justify-content:flex-start}
.mg-table td:nth-child(1){order:2;justify-content:flex-end}
.mg-table td:nth-child(n+3){order:3;grid-column:1/-1}
.mg-table td:nth-child(3):before{content:"@@T:Location@@"}
.mg-table td:nth-child(4):before{content:"@@T:Last request@@"}
.mg-table td:nth-child(5):before{content:"@@T:Domain@@"}
.mg-table td:nth-child(6):before{content:"@@T:Requests@@"}
.mg-table td:before{flex:0 0 auto;color:var(--mg-text-muted)}
}
</style>

<div class="mg-wrap">
<div id="mg-disabled" class="mg-notice" role="status" hidden>@@T:MiniGate is not enabled yet: enable MiniGate above, then click Save & Apply at the bottom of the page.@@</div>
<div id="mg" class="mg-status-grid">
<div id="mg-ddns-card" class="mg-card" style="--accent:var(--mg-success)">
<div class="mg-card-title">@@T:Dynamic DNS@@</div>
<div id="mg-d1" class="mg-card-state">--</div>
<div id="mg-d2" class="mg-card-body"></div>
</div>
<div id="mg-cert-card" class="mg-card" style="--accent:var(--mg-info)">
<div class="mg-card-title">@@T:SSL/TLS Certificate@@</div>
<div id="mg-a1" class="mg-card-state">--</div>
<div id="mg-a2" class="mg-card-body"></div>
</div>
<div id="mg-proxy-card" class="mg-card" style="--accent:var(--mg-warning)">
<div class="mg-card-title">@@T:Reverse Proxy@@</div>
<div id="mg-p1" class="mg-card-state">--</div>
<div id="mg-p2" class="mg-card-body"></div>
</div>
</div>

<div id="mg-update" class="mg-panel">
<div class="mg-panel-head"><div class="mg-panel-title">@@T:Software Update@@</div></div>
<div class="mg-update-body">
<div class="mg-update-copy">
<div id="mg-u-version" class="mg-update-version">@@T:Current version --@@</div>
<div id="mg-u-message" class="mg-update-message">@@T:Reading update status...@@</div>
</div>
<div class="mg-update-actions">
<button type="button" id="mg-u-check" class="cbi-button cbi-button-reload" onclick="mgCheckUpdate()">@@T:Check for updates@@</button>
<button type="button" id="mg-u-apply" class="cbi-button cbi-button-apply" onclick="mgApplyUpdate()" style="display:none">@@T:Update now@@</button>
</div>
</div>
<div class="mg-update-progress"><span id="mg-u-progress"></span></div>
</div>

<div id="mg-update-modal" class="mg-modal" role="dialog" aria-modal="true" aria-hidden="true" aria-labelledby="mg-update-modal-title">
<div class="mg-modal-dialog">
<div class="mg-modal-head">
<h3 id="mg-update-modal-title" class="mg-modal-title">@@T:Update contents@@</h3>
<button type="button" class="mg-modal-close" aria-label="@@T:Close update notes@@" title="@@T:Close update notes@@" onclick="mgCloseUpdateDialog()">&times;</button>
</div>
<div id="mg-update-modal-notes" class="mg-modal-notes" tabindex="0" aria-label="@@T:Update contents@@"></div>
<div class="mg-modal-actions">
<button type="button" class="cbi-button" onclick="mgCloseUpdateDialog()">@@T:Cancel@@</button>
<button type="button" id="mg-update-confirm" class="cbi-button cbi-button-apply" onclick="mgStartUpdate()">@@T:Confirm update@@</button>
</div>
</div>
</div>

<div id="mg-visitors" class="mg-panel">
<div class="mg-panel-head">
<div class="mg-panel-title">@@T:Access Records@@ <span id="mg-v-count" class="mg-count"></span></div>
<label class="mg-limit-label">@@T:Entries shown@@
<select id="mg-v-limit" class="mg-select">
<option value="5" selected>5</option>
<option value="20">20</option>
<option value="50">50</option>
</select></label>
</div>
<div class="mg-request-detail" style="padding:10px 16px">@@T:Blocked requests are included. The result reflects the most recent request, and counts are grouped by IP in recent logs. Forwarded does not mean logged in.@@</div>
<div id="mg-v-list" class="mg-table-wrap"><div class="mg-empty">@@T:Loading...@@</div></div>
</div>

<div id="mg-danger" class="mg-panel">
<div class="mg-panel-head"><div class="mg-panel-title">@@T:Danger Zone@@</div></div>
<div class="mg-update-body">
<div class="mg-update-copy">
<div class="mg-update-version">@@T:Uninstall MiniGate@@</div>
<div class="mg-update-message">@@T:Stop all services and remove the program. You can choose whether to keep configuration, certificates and ban records during uninstallation.@@</div>
</div>
<div class="mg-update-actions">
<button type="button" id="mg-uninstall-open" class="cbi-button mg-uninstall-trigger" onclick="mgOpenUninstallDialog()">@@T:Uninstall@@</button>
</div>
</div>
</div>

<div id="mg-uninstall-modal" class="mg-modal" role="dialog" aria-modal="true" aria-hidden="true" aria-labelledby="mg-uninstall-modal-title">
<div class="mg-modal-dialog">
<div class="mg-modal-head">
<h3 id="mg-uninstall-modal-title" class="mg-modal-title">@@T:Uninstall MiniGate@@</h3>
<button type="button" id="mg-uninstall-close" class="mg-modal-close" aria-label="@@T:Close uninstall confirmation@@" title="@@T:Close uninstall confirmation@@" onclick="mgCloseUninstallDialog()">&times;</button>
</div>
<div class="mg-uninstall-body">
<p>@@T:Uninstallation stops dynamic DNS, certificate renewal, reverse proxy and login protection, and removes the MiniGate program and LuCI pages.@@</p>
<div class="mg-uninstall-warning">@@T:Public access provided by MiniGate will be interrupted immediately.@@</div>
<label class="mg-uninstall-choice" for="mg-uninstall-purge">
<input type="checkbox" id="mg-uninstall-purge" onchange="mgUpdateUninstallChoice()">
<span>@@T:Also delete configuration, certificates, ban records and logs@@</span>
</label>
<p id="mg-uninstall-detail" class="mg-uninstall-detail">@@T:This data is kept by default to make reinstallation easier later.@@</p>
<div id="mg-uninstall-status" class="mg-uninstall-status" role="status" aria-live="polite"></div>
</div>
<div class="mg-modal-actions">
<button type="button" id="mg-uninstall-cancel" class="cbi-button" onclick="mgCloseUninstallDialog()">@@T:Cancel@@</button>
<button type="button" id="mg-uninstall-confirm" class="cbi-button mg-danger-button" onclick="mgStartUninstall()">@@T:Confirm uninstall@@</button>
</div>
</div>
</div>
</div>

<script type="text/javascript">
var _geoCache={};
var _geoPending={};
var _visitorLimit='5';
var _visitorGen=0;
var _visitorReq=0;
var _visitorsLoading=false;
var _statusLoading=false;
var _statusLoaded=false;
try{_visitorLimit=localStorage.getItem('mgVisitorLimit')||'5';}catch(e){}
if(_visitorLimit!='5'&&_visitorLimit!='20'&&_visitorLimit!='50')_visitorLimit='5';

// LuCI 的 XHR.get 在网络错误时不会调用回调；统一回调一次，避免按钮和轮询卡住。
function mgGet(url,args,cb){
    var done=false;
    function finish(x,d){if(done)return;done=true;cb(x,d);}
    var p=XHR.get(url,args,finish);
    if(p&&typeof p.catch==='function')p.catch(function(){finish(null,null);});
}

// LuCI 把空 Lua 表编码成 {}，按空列表处理；其他非数组值视为读取失败。
function mgList(value){
    if(Array.isArray(value))return value;
    return value&&typeof value==='object'&&Object.keys(value).length===0?[]:null;
}

function mgFmt(s){var a=[].slice.call(arguments,1);return s.replace(/%[sd]/g,function(){return a.shift()})}

function escHtml(s){
    return String(s||'').replace(/[&<>"']/g,function(c){
        return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];
    });
}

function mgColor(name){
    var root=document.querySelector('.mg-wrap');
    if(!root)return'#999';
    return getComputedStyle(root).getPropertyValue('--mg-'+name).trim()||'#999';
}

function fmtT(iso){
    if(!iso)return'--';
    var m=iso.match(/(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})/);
    return m?(m[2]+'-'+m[3]+' '+m[4]+':'+m[5]+':'+m[6]):iso;
}

function queryGeo(ip,cb){
    if(_geoCache[ip]){cb(_geoCache[ip]);return;}
    if(_geoPending[ip]){
        _geoPending[ip].push(cb);
        return;
    }
    _geoPending[ip]=[cb];
    mgGet(']] .. gu .. [[',{ip:ip},function(x,d){
        var loc=(d&&d.geo)?d.geo:'@@T:Unknown@@';
        var list=_geoPending[ip]||[];
        delete _geoPending[ip];
        if(d&&d.geo)_geoCache[ip]=loc;
        for(var i=0;i<list.length;i++)list[i](loc);
    });
}

function mgGeoHtml(loc){
    return loc?'<span style="font-size:11px">'+escHtml(loc)+'</span>':'<span style="color:'+mgColor('muted')+'">@@T:Querying...@@</span>';
}

function loadVisitors(force){
    if(_visitorsLoading&&!force)return;
    _visitorsLoading=true;
    var req=++_visitorReq;
    mgGet(']] .. au .. [[',{limit:_visitorLimit},function(x,d){
        if(req!==_visitorReq)return;
        _visitorsLoading=false;
        var el=document.getElementById('mg-v-list');
        var ct=document.getElementById('mg-v-count');
        var visitors=mgList(d&&d.visitors);
        if(!visitors){
            if(!el.querySelector('table'))el.innerHTML='<div class="mg-empty">@@T:Failed to read access records, retrying automatically@@</div>';
            return;
        }
        var gen=++_visitorGen;
        if(visitors.length===0){
            el.innerHTML='<div class="mg-empty">@@T:No access records yet@@</div>';
            ct.textContent='';
            return;
        }
        ct.textContent=mgFmt('@@T:(%s IPs)@@',visitors.length);
        var h='<table class="mg-table">';
        h+='<thead><tr><th>@@T:Latest result@@</th><th>@@T:IP Address@@</th><th>@@T:Location@@</th><th>@@T:Last request@@</th><th>@@T:Domain@@</th><th>@@T:Requests@@</th></tr></thead><tbody>';
        for(var i=0;i<visitors.length;i++){
            var v=visitors[i];
            var outcomes={blocked:['@@T:Blocked@@','danger'],forwarded:['@@T:Forwarded@@','success'],responded:['@@T:Responded@@','info'],error:['@@T:Request failed@@','warning']};
            var outcome=outcomes[v.outcome]||['@@T:Unknown result@@','muted'];
            var status=typeof v.status==='number'?('HTTP '+v.status):'@@T:No status code@@';
            var activity=typeof v.recent==='boolean'?(v.recent?'@@T:Requests in the last 5 minutes@@':'@@T:No new requests in the last 5 minutes@@'):'@@T:Request time unknown@@';
            h+='<tr>';
            h+='<td><div class="mg-request-result"><span class="mg-status" style="color:'+mgColor(outcome[1])+'">'+outcome[0]+'</span><span class="mg-request-detail">'+escHtml(status)+'</span></div></td>';
            h+='<td><code class="mg-ip">'+escHtml(v.ip)+'</code></td>';
            h+='<td id="geo-'+i+'">'+mgGeoHtml(_geoCache[v.ip])+'</td>';
            h+='<td style="white-space:nowrap"><div class="mg-request-result"><span>'+escHtml(fmtT(v.last_time))+'</span><span class="mg-request-detail">'+activity+'</span></div></td>';
            h+='<td>'+escHtml(v.domain)+'</td>';
            h+='<td><div class="mg-request-result"><span>'+escHtml(mgFmt('@@T:Total %s@@',v.count))+'</span>';
            if(typeof v.blocked_count==='number'&&typeof v.forwarded_count==='number'&&typeof v.other_count==='number'){
                h+='<span class="mg-request-detail">'+escHtml(mgFmt('@@T:Blocked %s; forwarded %s; other %s@@',v.blocked_count,v.forwarded_count,v.other_count))+'</span>';
            }
            h+='</div></td>';
            h+='</tr>';
        }
        h+='</tbody></table>';
        el.innerHTML=h;
        // 逐个查询未缓存的归属地（避免并发太多）；表格重绘后旧队列停止写入
        var qi=0;
        function nextGeo(){
            if(gen!==_visitorGen)return;
            while(qi<visitors.length&&_geoCache[visitors[qi].ip])qi++;
            if(qi>=visitors.length)return;
            var idx=qi;qi++;
            queryGeo(visitors[idx].ip,function(loc){
                if(gen!==_visitorGen)return;
                var ge=document.getElementById('geo-'+idx);
                if(ge)ge.innerHTML=mgGeoHtml(loc);
                setTimeout(nextGeo,150);
            });
        }
        nextGeo();
    });
}

var _updatePolling=false;
var _latestUpdate=null;
var _updateDialogOpener=null;
var _confirmedUpdate=null;
var _bodyOverflow='';
var _updateStarting=false;
var _updateStarted=false;
var _updateReloading=false;
var _uninstallDialogOpener=null;
var _uninstallStarting=false;

function mgOpenUninstallDialog(){
    if(_uninstallStarting)return;
    var modal=document.getElementById('mg-uninstall-modal');
    var purge=document.getElementById('mg-uninstall-purge');
    _uninstallDialogOpener=document.getElementById('mg-uninstall-open');
    purge.checked=false;
    document.getElementById('mg-uninstall-status').textContent='';
    mgUpdateUninstallChoice();
    modal.className='mg-modal is-open';
    modal.setAttribute('aria-hidden','false');
    _bodyOverflow=document.body.style.overflow;
    document.body.style.overflow='hidden';
    document.getElementById('mg-uninstall-confirm').focus();
}

function mgCloseUninstallDialog(){
    if(_uninstallStarting)return;
    var modal=document.getElementById('mg-uninstall-modal');
    modal.className='mg-modal';
    modal.setAttribute('aria-hidden','true');
    document.body.style.overflow=_bodyOverflow;
    if(_uninstallDialogOpener)_uninstallDialogOpener.focus();
}

function mgUpdateUninstallChoice(){
    var purge=document.getElementById('mg-uninstall-purge').checked;
    document.getElementById('mg-uninstall-detail').textContent=purge
        ?'@@T:Configuration, certificates, ban records and logs will be deleted together and cannot be recovered.@@'
        :'@@T:This data is kept by default to make reinstallation easier later.@@';
    document.getElementById('mg-uninstall-confirm').textContent=purge?'@@T:Uninstall completely@@':'@@T:Confirm uninstall@@';
}

function mgStartUninstall(){
    if(_uninstallStarting)return;
    var purge=document.getElementById('mg-uninstall-purge').checked?'1':'0';
    var confirm=document.getElementById('mg-uninstall-confirm');
    var status=document.getElementById('mg-uninstall-status');
    _uninstallStarting=true;
    confirm.disabled=true;
    document.getElementById('mg-uninstall-purge').disabled=true;
    document.getElementById('mg-uninstall-cancel').disabled=true;
    document.getElementById('mg-uninstall-close').disabled=true;
    status.textContent='@@T:Starting uninstall task...@@';
    XHR.post(']] .. du .. [[',{confirm:'uninstall-minigate',purge:purge},function(x,d){
        if(!d||!d.success){
            _uninstallStarting=false;
            confirm.disabled=false;
            document.getElementById('mg-uninstall-purge').disabled=false;
            document.getElementById('mg-uninstall-cancel').disabled=false;
            document.getElementById('mg-uninstall-close').disabled=false;
            status.textContent=(d&&d.message)||'@@T:Unable to start uninstall task@@';
            return;
        }
        confirm.textContent='@@T:Uninstalling...@@';
        status.textContent='@@T:Removing MiniGate. You will return to the services page when finished.@@';
        setTimeout(function(){location.href=']] .. services_url .. [[';},3000);
    });
}

function mgRenderUpdate(d){
    if(!d)return;
    _latestUpdate=d;
    var version=document.getElementById('mg-u-version');
    var message=document.getElementById('mg-u-message');
    var check=document.getElementById('mg-u-check');
    var apply=document.getElementById('mg-u-apply');
    var progress=document.getElementById('mg-u-progress');
    var current=d.current||'--';
    version.textContent=d.latest?mgFmt('@@T:Current version %s · Latest version %s@@',current,d.latest):mgFmt('@@T:Current version %s@@',current);
    message.textContent=d.message||'--';
    message.style.color=d.success===false?mgColor('danger'):(d.status=='success'?mgColor('success'):mgColor('muted'));
    progress.style.width=Math.max(0,Math.min(100,Number(d.progress)||0))+'%';
    progress.style.background=d.success===false?mgColor('danger'):(d.status=='success'?mgColor('success'):mgColor('info'));
    check.disabled=!!d.running;
    apply.disabled=!!d.running;
    document.getElementById('mg-uninstall-open').disabled=!!d.running;
    apply.style.display=d.available?'inline-block':'none';
    if(d.running&&!_updatePolling){
        _updatePolling=true;
        setTimeout(mgLoadUpdate,1200);
    }else if(!d.running){
        _updatePolling=false;
    }
    if(d.status=='success'&&_updateStarted&&!_updateReloading){
        _updateReloading=true;
        setTimeout(function(){location.reload()},3500);
    }
}

function mgLoadUpdate(){
    var keepPolling=_updatePolling;
    mgGet(']] .. uu .. [[',null,function(x,d){
        _updatePolling=false;
        if(d){
            mgRenderUpdate(d);
        }else if(keepPolling){
            _updatePolling=true;
            setTimeout(mgLoadUpdate,2000);
        }
    });
}

function mgCheckUpdate(){
    var check=document.getElementById('mg-u-check');
    check.disabled=true;
    document.getElementById('mg-u-message').textContent='@@T:Connecting to GitHub...@@';
    mgGet(']] .. cu .. [[',null,function(x,d){
        check.disabled=false;
        mgRenderUpdate(d||{success:false,message:'@@T:Check failed; try again later@@'});
    });
}

function mgAutoCheckUpdate(){
    var check=document.getElementById('mg-u-check');
    check.disabled=true;
    document.getElementById('mg-u-message').textContent='@@T:Automatically checking for updates...@@';
    mgGet(']] .. xu .. [[',null,function(x,d){
        check.disabled=false;
        mgRenderUpdate(d||{success:false,message:'@@T:Automatic check failed; try manually later@@'});
    });
}

function mgApplyUpdate(){
    if(!_latestUpdate||!_latestUpdate.available||!_latestUpdate.latest||_latestUpdate.running||_updateStarting||_confirmedUpdate)return;
    var modal=document.getElementById('mg-update-modal');
    var title=document.getElementById('mg-update-modal-title');
    var notes=document.getElementById('mg-update-modal-notes');
    _updateDialogOpener=document.getElementById('mg-u-apply');
    _confirmedUpdate=_latestUpdate;
    title.textContent=_latestUpdate.release_title||mgFmt('@@T:Update to v%s@@',(_latestUpdate.latest||''));
    notes.textContent=_latestUpdate.release_notes||'@@T:GitHub Release did not provide notes for this update.@@';
    modal.className='mg-modal is-open';
    modal.setAttribute('aria-hidden','false');
    _bodyOverflow=document.body.style.overflow;
    document.body.style.overflow='hidden';
    notes.focus();
}

function mgCloseUpdateDialog(){
    var modal=document.getElementById('mg-update-modal');
    modal.className='mg-modal';
    modal.setAttribute('aria-hidden','true');
    document.body.style.overflow=_bodyOverflow;
    _confirmedUpdate=null;
    if(_updateDialogOpener)_updateDialogOpener.focus();
}

function mgStartUpdate(){
    if(!_confirmedUpdate||_updateStarting)return;
    var confirmed=_confirmedUpdate;
    _updateStarting=true;
    mgCloseUpdateDialog();
    var apply=document.getElementById('mg-u-apply');
    apply.disabled=true;
    document.getElementById('mg-u-check').disabled=true;
    document.getElementById('mg-u-message').textContent='@@T:Starting update task...@@';
    XHR.post(']] .. iu .. [[',{version:confirmed.latest},function(x,d){
        _updateStarting=false;
        if(!d||!d.success){
            confirmed.success=false;
            confirmed.message=(d&&d.message)||'@@T:Unable to start update task@@';
            mgRenderUpdate(confirmed);
            return;
        }
        _updateStarted=true;
        _updatePolling=true;
        setTimeout(mgLoadUpdate,700);
    });
}

var updateModal=document.getElementById('mg-update-modal');
var uninstallModal=document.getElementById('mg-uninstall-modal');
if(updateModal){
    updateModal.onclick=function(e){if(e.target===updateModal)mgCloseUpdateDialog();};
}
if(uninstallModal){
    uninstallModal.onclick=function(e){if(e.target===uninstallModal)mgCloseUninstallDialog();};
}
document.addEventListener('keydown',function(e){
    var modal=null;
    if(updateModal&&updateModal.className.indexOf('is-open')>=0)modal=updateModal;
    else if(uninstallModal&&uninstallModal.className.indexOf('is-open')>=0)modal=uninstallModal;
    if(!modal)return;
    if(e.key==='Escape'){
        e.preventDefault();
        if(modal===updateModal)mgCloseUpdateDialog();else mgCloseUninstallDialog();
    }
    if(e.key==='Tab'){
        var items=modal.querySelectorAll('button:not([disabled]),input:not([disabled]),[tabindex="0"]');
        var first=items[0],last=items[items.length-1];
        if(!first)return;
        if(e.shiftKey&&(document.activeElement===first||!modal.contains(document.activeElement))){
            e.preventDefault();last.focus();
        }else if(!e.shiftKey&&(document.activeElement===last||!modal.contains(document.activeElement))){
            e.preventDefault();first.focus();
        }
    }
});

var limitSel=document.getElementById('mg-v-limit');
if(limitSel){
    limitSel.value=_visitorLimit;
    limitSel.onchange=function(){
        _visitorLimit=this.value;
        try{localStorage.setItem('mgVisitorLimit',_visitorLimit);}catch(e){}
        loadVisitors(true);
    };
}

function mgLoadStatus(){
    if(_statusLoading||document.hidden)return;
    _statusLoading=true;
    mgGet(']] .. su .. [[',null,function(x,d){
        _statusLoading=false;
        if(!d){
            if(!_statusLoaded){
                var failed='<span style="color:'+mgColor('danger')+'">@@T:Read failed@@</span>';
                document.getElementById('mg-d1').innerHTML=failed;
                document.getElementById('mg-a1').innerHTML=failed;
                document.getElementById('mg-p1').innerHTML=failed;
            }
            return;
        }
        _statusLoaded=true;
        mgRenderStatus(d);
    });
}

var MG_DDNS_STATE={ok:['@@T:Normal@@','success'],partial:['@@T:Partially successful@@','warning'],error:['@@T:Error@@','danger'],stopped:['@@T:Stopped@@','muted'],unknown:['@@T:Not synchronized@@','muted'],disabled:['@@T:Disabled@@','muted']};

function mgStateHtml(label,color){
    return '<span style="color:'+mgColor(color)+'">'+escHtml(label)+'</span>';
}

function mgDot(color){
    return '<span class="mg-dot" style="background:'+mgColor(color)+'"></span>';
}

function mgRenderDdns(d){
    var d1=document.getElementById('mg-d1'),d2=document.getElementById('mg-d2');
    var card=document.getElementById('mg-ddns-card');
    var list=mgList(d.ddns_list)||[];
    if(!list.length){
        d1.innerHTML=mgStateHtml('@@T:Not configured@@','muted');d2.textContent='';
        card.style.setProperty('--accent',mgColor('muted'));
        return;
    }
    // 卡片颜色取所有已启用记录中最差的状态，任一记录异常都能看到
    var overall=MG_DDNS_STATE[d.ddns_status||'disabled']||MG_DDNS_STATE.unknown;
    card.style.setProperty('--accent',mgColor(overall[1]));
    d1.innerHTML=mgStateHtml(overall[0],overall[1]);
    var h='';
    for(var i=0;i<list.length;i++){
        var e=list[i],st=MG_DDNS_STATE[e.status]||MG_DDNS_STATE.unknown;
        var ips=[e.last_ip?'A '+e.last_ip:'',e.last_ip6?'AAAA '+e.last_ip6:''].filter(Boolean).join(' · ');
        h+='<div class="mg-row">'+mgDot(st[1])+'<strong>'+escHtml(e.domain||'--')+'</strong>'+(ips?'<span class="mg-sub">'+escHtml(ips)+'</span>':'')+'</div>';
        if(e.status_msg&&(e.status=='error'||e.status=='partial'))h+='<div class="mg-'+(e.status=='error'?'danger':'warn')+'-text">'+escHtml(e.status_msg)+'</div>';
        if(e.last_update||e.next_sync){var parts=[];if(e.last_update)parts.push(mgFmt('@@T:Updated %s@@',e.last_update));if(e.next_sync)parts.push(mgFmt('@@T:Next %s@@',e.next_sync));h+='<div class="mg-sub">'+escHtml(parts.join(' · '))+'</div>';}
    }
    d2.innerHTML=h;
}

function mgCertLine(c){
    var left=typeof c.days_left==='number'?c.days_left:null;
    var color=left===null?'muted':(left<0?'danger':(left<14||c.staging?'warning':'success'));
    var when;if(c.expires_date){if(left===null)when=mgFmt('@@T:Expires %s@@',c.expires_date);else if(left<0)when=mgFmt('@@T:Expires %s (expired)@@',c.expires_date);else when=mgFmt('@@T:Expires %s (%s days left)@@',c.expires_date,left);}else when='@@T:Expiration time unknown@@';
    return '<div class="mg-row">'+mgDot(color)+'<strong>'+escHtml(c.domain)+'</strong><span class="mg-sub">'+escHtml(when)+'</span>'+(c.staging?'<span class="mg-warn-text">@@T:Staging certificate; not trusted by browsers@@</span>':'')+'</div>';
}

function mgRenderCerts(d){
    var a1=document.getElementById('mg-a1'),a2=document.getElementById('mg-a2');
    var card=document.getElementById('mg-cert-card');
    var certs=mgList(d.certs)||[];
    var acme=d.acme||{};
    var label,color;
    if(certs.length){
        var expired=false,soon=false,staging=false;
        for(var i=0;i<certs.length;i++){
            var left=certs[i].days_left;
            if(typeof left==='number'&&left<0)expired=true;
            else if(typeof left==='number'&&left<14)soon=true;
            if(certs[i].staging)staging=true;
        }
        if(expired){label='@@T:A certificate has expired@@';color='danger';}
        else if(soon){label='@@T:Expiring soon@@';color='warning';}
        else if(staging){label='@@T:Staging certificate@@';color='warning';}
        else{label='@@T:Valid@@';color='success';}
    }else if(acme.enabled=='1'){label='@@T:No certificates yet@@';color='muted';}
    else{label='@@T:Disabled@@';color='muted';}
    card.style.setProperty('--accent',mgColor(color));
    a1.innerHTML=mgStateHtml(label,color);
    var h='';
    for(var j=0;j<certs.length;j++)h+=mgCertLine(certs[j]);
    if(acme.result=='error'||acme.result=='partial')h+='<div class="mg-'+(acme.result=='error'?'danger':'warn')+'-text">'+escHtml('@@T:Latest issuance:@@')+' '+escHtml(acme.message)+'</div>';
    a2.innerHTML=h;
}

function mgRenderProxy(d){
    var p1=document.getElementById('mg-p1'),p2=document.getElementById('mg-p2');
    var card=document.getElementById('mg-proxy-card');
    var warnings=mgList(d.proxy_warnings)||[];
    var label,color;
    if(!d.proxy_running){label='@@T:Stopped@@';color='muted';}
    else if(d.proxy_check=='error'){label='@@T:Running; latest configuration did not take effect@@';color='danger';}
    else if(warnings.length){label='@@T:Running; some rules did not take effect@@';color='warning';}
    else{label='@@T:Running@@';color='success';}
    card.style.setProperty('--accent',mgColor(color));
    p1.innerHTML=mgStateHtml(label,color);
    var h='';
    var rules=mgList(d.proxy_rules)||[];
    for(var i=0;i<rules.length;i++){
        var r=rules[i];
        var url=r.scheme+'://'+r.domain+(r.listen_port!='443'&&r.listen_port!='80'?':'+r.listen_port:'');
        var v6tag=r.ipv6_listen=='1'?' <span class="mg-sub" style="font-size:10px">[IPv6]</span>':'';
        h+='<div><a class="mg-link" href="'+escHtml(url)+'" target="_blank" rel="noopener noreferrer">'+escHtml(url)+'</a>'+v6tag+' \u2192 '+escHtml(r.target)+'</div>';
    }
    if(!rules.length&&d.proxy_running)h='@@T:Nginx is running; no proxy rules yet@@';
    if(d.proxy_check=='error'&&d.proxy_message)h+='<div class="mg-danger-text">'+escHtml(d.proxy_message)+'</div>';
    for(var k=0;k<warnings.length;k++)h+='<div class="mg-warn-text">'+escHtml(warnings[k])+'</div>';
    p2.innerHTML=h;
}

function mgRenderStatus(d){
    var notice=document.getElementById('mg-disabled');
    if(notice)notice.hidden=(d.enabled=='1');
    mgRenderDdns(d);
    mgRenderCerts(d);
    mgRenderProxy(d);
}

// 页面在后台时暂停轮询，切回前台立即刷新
mgLoadStatus();
setInterval(mgLoadStatus,6000);
loadVisitors();
setInterval(function(){if(!document.hidden)loadVisitors();},15000);
document.addEventListener('visibilitychange',function(){
    if(document.hidden)return;
    mgLoadStatus();
    loadVisitors();
});
mgAutoCheckUpdate();
</script>
]]
local translations = {
    ["@@T:Location@@"] = translate("Location"),
    ["@@T:Last request@@"] = translate("Last request"),
    ["@@T:Domain@@"] = translate("Domain"),
    ["@@T:Requests@@"] = translate("Requests"),
    ["@@T:MiniGate is not enabled yet: enable MiniGate above, then click Save & Apply at the bottom of the page.@@"] = translate("MiniGate is not enabled yet: enable MiniGate above, then click Save & Apply at the bottom of the page."),
    ["@@T:Dynamic DNS@@"] = translate("Dynamic DNS"),
    ["@@T:SSL/TLS Certificate@@"] = translate("SSL/TLS Certificate"),
    ["@@T:Reverse Proxy@@"] = translate("Reverse Proxy"),
    ["@@T:Software Update@@"] = translate("Software Update"),
    ["@@T:Current version --@@"] = translate("Current version --"),
    ["@@T:Reading update status...@@"] = translate("Reading update status..."),
    ["@@T:Check for updates@@"] = translate("Check for updates"),
    ["@@T:Update now@@"] = translate("Update now"),
    ["@@T:Update contents@@"] = translate("Update contents"),
    ["@@T:Close update notes@@"] = translate("Close update notes"),
    ["@@T:Cancel@@"] = translate("Cancel"),
    ["@@T:Confirm update@@"] = translate("Confirm update"),
    ["@@T:Access Records@@"] = translate("Access Records"),
    ["@@T:Entries shown@@"] = translate("Entries shown"),
    ["@@T:Blocked requests are included. The result reflects the most recent request, and counts are grouped by IP in recent logs. Forwarded does not mean logged in.@@"] = translate("Blocked requests are included. The result reflects the most recent request, and counts are grouped by IP in recent logs. Forwarded does not mean logged in."),
    ["@@T:Loading...@@"] = translate("Loading..."),
    ["@@T:Danger Zone@@"] = translate("Danger Zone"),
    ["@@T:Uninstall MiniGate@@"] = translate("Uninstall MiniGate"),
    ["@@T:Stop all services and remove the program. You can choose whether to keep configuration, certificates and ban records during uninstallation.@@"] = translate("Stop all services and remove the program. You can choose whether to keep configuration, certificates and ban records during uninstallation."),
    ["@@T:Uninstall@@"] = translate("Uninstall"),
    ["@@T:Close uninstall confirmation@@"] = translate("Close uninstall confirmation"),
    ["@@T:Uninstallation stops dynamic DNS, certificate renewal, reverse proxy and login protection, and removes the MiniGate program and LuCI pages.@@"] = translate("Uninstallation stops dynamic DNS, certificate renewal, reverse proxy and login protection, and removes the MiniGate program and LuCI pages."),
    ["@@T:Public access provided by MiniGate will be interrupted immediately.@@"] = translate("Public access provided by MiniGate will be interrupted immediately."),
    ["@@T:Also delete configuration, certificates, ban records and logs@@"] = translate("Also delete configuration, certificates, ban records and logs"),
    ["@@T:This data is kept by default to make reinstallation easier later.@@"] = translate("This data is kept by default to make reinstallation easier later."),
    ["@@T:Confirm uninstall@@"] = translate("Confirm uninstall"),
    ["@@T:Unknown@@"] = translate("Unknown"),
    ["@@T:Querying...@@"] = translate("Querying..."),
    ["@@T:Failed to read access records, retrying automatically@@"] = translate("Failed to read access records, retrying automatically"),
    ["@@T:No access records yet@@"] = translate("No access records yet"),
    ["@@T:(%s IPs)@@"] = translate("(%s IPs)"),
    ["@@T:Latest result@@"] = translate("Latest result"),
    ["@@T:IP Address@@"] = translate("IP Address"),
    ["@@T:Blocked@@"] = translate("Blocked"),
    ["@@T:Forwarded@@"] = translate("Forwarded"),
    ["@@T:Responded@@"] = translate("Responded"),
    ["@@T:Request failed@@"] = translate("Request failed"),
    ["@@T:Unknown result@@"] = translate("Unknown result"),
    ["@@T:No status code@@"] = translate("No status code"),
    ["@@T:Requests in the last 5 minutes@@"] = translate("Requests in the last 5 minutes"),
    ["@@T:No new requests in the last 5 minutes@@"] = translate("No new requests in the last 5 minutes"),
    ["@@T:Request time unknown@@"] = translate("Request time unknown"),
    ["@@T:Total %s@@"] = translate("Total %s"),
    ["@@T:Blocked %s; forwarded %s; other %s@@"] = translate("Blocked %s; forwarded %s; other %s"),
    ["@@T:Configuration, certificates, ban records and logs will be deleted together and cannot be recovered.@@"] = translate("Configuration, certificates, ban records and logs will be deleted together and cannot be recovered."),
    ["@@T:Uninstall completely@@"] = translate("Uninstall completely"),
    ["@@T:Starting uninstall task...@@"] = translate("Starting uninstall task..."),
    ["@@T:Unable to start uninstall task@@"] = translate("Unable to start uninstall task"),
    ["@@T:Uninstalling...@@"] = translate("Uninstalling..."),
    ["@@T:Removing MiniGate. You will return to the services page when finished.@@"] = translate("Removing MiniGate. You will return to the services page when finished."),
    ["@@T:Current version %s · Latest version %s@@"] = translate("Current version %s · Latest version %s"),
    ["@@T:Current version %s@@"] = translate("Current version %s"),
    ["@@T:Connecting to GitHub...@@"] = translate("Connecting to GitHub..."),
    ["@@T:Check failed; try again later@@"] = translate("Check failed; try again later"),
    ["@@T:Automatically checking for updates...@@"] = translate("Automatically checking for updates..."),
    ["@@T:Automatic check failed; try manually later@@"] = translate("Automatic check failed; try manually later"),
    ["@@T:Update to v%s@@"] = translate("Update to v%s"),
    ["@@T:GitHub Release did not provide notes for this update.@@"] = translate("GitHub Release did not provide notes for this update."),
    ["@@T:Starting update task...@@"] = translate("Starting update task..."),
    ["@@T:Unable to start update task@@"] = translate("Unable to start update task"),
    ["@@T:Read failed@@"] = translate("Read failed"),
    ["@@T:Normal@@"] = translate("Normal"),
    ["@@T:Partially successful@@"] = translate("Partially successful"),
    ["@@T:Error@@"] = translate("Error"),
    ["@@T:Stopped@@"] = translate("Stopped"),
    ["@@T:Not synchronized@@"] = translate("Not synchronized"),
    ["@@T:Disabled@@"] = translate("Disabled"),
    ["@@T:Not configured@@"] = translate("Not configured"),
    ["@@T:Updated %s@@"] = translate("Updated %s"),
    ["@@T:Next %s@@"] = translate("Next %s"),
    ["@@T:Expires %s@@"] = translate("Expires %s"),
    ["@@T:Expires %s (expired)@@"] = translate("Expires %s (expired)"),
    ["@@T:Expires %s (%s days left)@@"] = translate("Expires %s (%s days left)"),
    ["@@T:Expiration time unknown@@"] = translate("Expiration time unknown"),
    ["@@T:Staging certificate; not trusted by browsers@@"] = translate("Staging certificate; not trusted by browsers"),
    ["@@T:A certificate has expired@@"] = translate("A certificate has expired"),
    ["@@T:Expiring soon@@"] = translate("Expiring soon"),
    ["@@T:Staging certificate@@"] = translate("Staging certificate"),
    ["@@T:Valid@@"] = translate("Valid"),
    ["@@T:No certificates yet@@"] = translate("No certificates yet"),
    ["@@T:Latest issuance:@@"] = translate("Latest issuance:"),
    ["@@T:Running; latest configuration did not take effect@@"] = translate("Running; latest configuration did not take effect"),
    ["@@T:Running; some rules did not take effect@@"] = translate("Running; some rules did not take effect"),
    ["@@T:Running@@"] = translate("Running"),
    ["@@T:Nginx is running; no proxy rules yet@@"] = translate("Nginx is running; no proxy rules yet"),

}
return (html:gsub("@@T:.-@@", function(token)
    return translations[token] or token
end))
end

return m

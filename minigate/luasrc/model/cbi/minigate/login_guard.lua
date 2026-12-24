local m, s, o
local sys = require "luci.sys"
local fs = require "nixio.fs"

-- 保存并应用后由 procd 按新配置重启登录防护
m = Map("minigate", translate("MiniGate - Login Guard"),
    translate("Monitors SSH (dropbear) and LuCI login failures and automatically bans source IPs after the threshold is reached. Supports IPv4 and IPv6.") .. " " ..
    translate("Intended for SSH ports exposed to the internet and brute-force protection. LAN private addresses are automatically exempt."))

-- ============== 实时状态 ==============
s = m:section(NamedSection, "login_guard", "login_guard", translate("Live Status"))
s.anonymous = true

local lu = luci.dispatcher.build_url("admin/services/minigate/lg_status")
local uu = luci.dispatcher.build_url("admin/services/minigate/lg_unban")
local bu = luci.dispatcher.build_url("admin/services/minigate/lg_ban")
local fu = luci.dispatcher.build_url("admin/services/minigate/lg_flush")
local gu = luci.dispatcher.build_url("admin/services/minigate/geo_lookup")

o = s:option(DummyValue, "_dash")
o.rawhtml = true
o.cfgvalue = function()
    local function esc(v)
        v = tostring(v or "")
        v = v:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
        v = v:gsub('"', "&quot;"):gsub("'", "&#39;")
        return v
    end

    -- 把译文安全编码为 JavaScript 字符串字面量，译文含引号或 < 也不会破坏脚本
    local function jsq(v)
        v = tostring(v or "")
        v = v:gsub("\\", "\\\\"):gsub("'", "\\'"):gsub("\n", "\\n"):gsub("\r", "\\r")
        v = v:gsub("<", "\\x3c"):gsub(">", "\\x3e")
        return "'" .. v .. "'"
    end

    local function kind_html(kind)
        local labels = {ssh = {"SSH", "ssh"}, luci = {"LuCI", "luci"}, manual = {translate("Manual"), "manual"}}
        local k = labels[kind or ""] or {translate("Not recorded"), "none"}
        return '<span class="lg-kind lg-kind-' .. k[2] .. '">' .. k[1] .. '</span>'
    end

    local function fmt_duration(s)
        s = tonumber(s) or 0
        if s >= 3600 then
            return string.format("%dh%dm", math.floor(s / 3600), math.floor((s % 3600) / 60))
        elseif s >= 60 then
            return string.format("%dm%ds", math.floor(s / 60), s % 60)
        end
        return tostring(s) .. "s"
    end

    local threshold = tonumber(m.uci:get("minigate", "login_guard", "threshold")) or 3
    local now = os.time()
    local watching_rows = {}
    local watching_items = {}
    local counter_dir = "/var/run/minigate/login-guard/counters"
    local list_out = sys.exec("ls " .. counter_dir .. " 2>/dev/null") or ""
    for ip in list_out:gmatch("[^\n]+") do
        local path = counter_dir .. "/" .. ip
        local fh = io.open(path, "r")
        if fh then
            local line = fh:read("*l") or ""
            fh:close()
            local first, count, kind = line:match("^(%d+)%s+(%d+)%s*(%a*)")
            if first and count then
                local stat = fs.stat(path)
                local last_time = (stat and stat.mtime) or tonumber(first)
                watching_items[#watching_items + 1] = {
                    ip = ip,
                    kind = kind,
                    count = tonumber(count) or 0,
                    age = now - tonumber(first),
                    last_time = last_time,
                    last_seen = os.date("%Y-%m-%d %H:%M:%S", last_time)
                }
            end
        end
    end
    table.sort(watching_items, function(a,b)
        return (a.last_time or 0) > (b.last_time or 0)
    end)
    for i = 1, math.min(#watching_items, 30) do
        local item = watching_items[i]
        local style = (i > 5) and ' style="display:none"' or ''
        watching_rows[#watching_rows + 1] =
            '<tr class="lg-watch-row" data-ip="' .. esc(item.ip) .. '" data-index="' .. tostring(i) .. '"' .. style .. '><td><code class="lg-ip">' .. esc(item.ip) .. '</code></td>' ..
            '<td>' .. kind_html(item.kind) .. '</td>' ..
            '<td id="lg-watch-geo-initial-' .. tostring(i) .. '"><span style="color:var(--lg-muted)">' .. translate("Querying...") .. '</span></td>' ..
            '<td><span style="font-weight:bold">' .. esc(item.count) .. ' / ' .. esc(threshold) .. '</span></td>' ..
            '<td>' .. esc(item.last_seen) .. '</td>' ..
            '<td>' .. esc(fmt_duration(item.age)) .. '</td></tr>'
    end

    local initial_watching = '<div class="lg-empty">' .. translate("None") .. '</div>'
    if #watching_rows > 0 then
        initial_watching =
            '<table class="lg-table lg-table-watch"><thead><tr><th>' .. translate("IP Address") .. '</th><th>' .. translate("Access Type") .. '</th><th>' .. translate("Location") .. '</th><th>' .. translate("Failures") .. '</th><th>' .. translate("Last access time") .. '</th><th>' .. translate("Since first failure") .. '</th></tr></thead><tbody>' ..
            table.concat(watching_rows, "") ..
            '</tbody></table>'
    end

    return [[
<style>
.lg-wrap{display:flex;flex-direction:column;gap:16px;--lg-success:#2f9e44;--lg-warning:#f08c00;--lg-danger:#e03131;--lg-muted:#6b7280;--lg-primary:#5b55c8;--lg-surface:#fff;--lg-surface-muted:#f6f8fb;--lg-surface-alt:#f8fafc;--lg-surface-hover:#eef4ff;--lg-control:#fff;--lg-text:#1f2937;--lg-text-muted:#5f6b7a;--lg-border:#d7dce3;--lg-border-soft:#e6eaf0;--lg-code-bg:#e8edf6;--lg-danger-bg:#fee2e2;--lg-danger-text:#991b1b;--lg-shadow:0 10px 24px rgba(15,23,42,.08)}
.lg-summary{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px}
.lg-card{position:relative;min-height:118px;border-radius:8px;padding:18px;background:var(--lg-surface);border:1px solid var(--lg-border);box-shadow:var(--lg-shadow);overflow:hidden}
.lg-card:before{content:"";position:absolute;left:0;top:0;bottom:0;width:4px;background:var(--accent,#777)}
.lg-card-title{font-size:12px;color:var(--lg-text-muted);margin-bottom:14px}
.lg-card-value{font-size:22px;font-weight:700;line-height:1.25}
.lg-panel{border-radius:8px;background:var(--lg-surface);border:1px solid var(--lg-border);box-shadow:var(--lg-shadow);overflow:hidden}
.lg-panel-head{display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap;padding:14px 16px;border-bottom:1px solid var(--lg-border)}
.lg-panel-title{font-size:13px;font-weight:700;color:var(--lg-text)}
.lg-tools{display:flex;align-items:center;gap:8px;flex-wrap:wrap}
.lg-input{height:30px;min-width:180px;border-radius:6px;border:1px solid var(--lg-border);background:var(--lg-control);color:var(--lg-text);padding:0 10px;font-size:12px;box-sizing:border-box}
.lg-select{height:30px;border-radius:6px;border:1px solid var(--lg-border);background:var(--lg-control);color:var(--lg-text);padding:0 8px;font-size:12px;box-sizing:border-box}
.lg-limit-label{display:flex;align-items:center;gap:6px;color:var(--lg-text-muted);font-size:12px;white-space:nowrap}
.lg-btn{height:30px;border:0;border-radius:6px;padding:0 12px;font-size:12px;color:#fff;cursor:pointer}
.lg-btn-primary{background:var(--lg-primary)}
.lg-btn-danger{background:var(--lg-danger)}
.lg-panel-foot{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap;padding:12px 16px;border-top:1px solid var(--lg-border-soft)}
.lg-foot-note{color:var(--lg-text-muted);font-size:12px}
.lg-btn-outline-danger{height:30px;border:1px solid var(--lg-danger);border-radius:6px;padding:0 12px;background:transparent;color:var(--lg-danger);font-size:12px;cursor:pointer}
.lg-table-wrap{overflow-x:auto}
.lg-table{width:100%;border-collapse:collapse;min-width:720px}
.lg-table th{padding:10px 12px;color:var(--lg-text-muted);font-size:11px;font-weight:600;text-align:left;border-bottom:1px solid var(--lg-border);background:var(--lg-surface-muted)}
.lg-table td{padding:11px 12px;color:var(--lg-text);font-size:12px;border-bottom:1px solid var(--lg-border-soft);vertical-align:middle}
.lg-table tr:nth-child(even) td{background:var(--lg-surface-alt)}
.lg-table tr:hover td{background:var(--lg-surface-hover)}
.lg-ip{display:inline-block;border-radius:6px;background:var(--lg-code-bg);color:var(--lg-text);padding:2px 7px;font-family:ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace;font-size:12px}
.lg-ip-danger{background:var(--lg-danger-bg);color:var(--lg-danger-text)}
.lg-empty{padding:18px 16px;color:var(--lg-text-muted);font-size:12px}
.lg-kind{display:inline-block;min-width:44px;padding:2px 8px;border-radius:999px;font-size:11px;font-weight:600;text-align:center;white-space:nowrap;background:var(--lg-code-bg);color:var(--lg-text-muted)}
.lg-kind-ssh{background:rgba(240,140,0,.16);color:var(--lg-warning)}
.lg-kind-luci{background:rgba(91,85,200,.16);color:var(--lg-primary)}
.lg-unban{height:26px;border:1px solid var(--lg-border);border-radius:6px;background:var(--lg-control);color:var(--lg-text);padding:0 10px;font-size:11px;cursor:pointer}
:root[data-darkmode="true"] .lg-wrap{--lg-success:#78c98d;--lg-warning:#d7a64a;--lg-danger:#e58a84;--lg-muted:#9aa7b3;--lg-primary:#8e8add;--lg-surface:var(--background-color-medium,#171e26);--lg-surface-muted:var(--background-color-high,#131a22);--lg-surface-alt:var(--background-color-low,#19212a);--lg-surface-hover:#202a34;--lg-control:var(--background-color-high,#111820);--lg-text:var(--text-color-high,#d5dbe3);--lg-text-muted:var(--text-color-medium,#9aa7b3);--lg-border:var(--border-color-medium,rgba(148,163,184,.18));--lg-border-soft:var(--border-color-low,rgba(148,163,184,.12));--lg-code-bg:var(--background-color-low,#253142);--lg-danger-bg:#42303a;--lg-danger-text:#efb2b0;--lg-shadow:none}
@media(prefers-color-scheme:dark){
:root:not([data-darkmode]) .lg-wrap{--lg-success:#78c98d;--lg-warning:#d7a64a;--lg-danger:#e58a84;--lg-muted:#9aa7b3;--lg-primary:#8e8add;--lg-surface:#171e26;--lg-surface-muted:#131a22;--lg-surface-alt:#19212a;--lg-surface-hover:#202a34;--lg-control:#111820;--lg-text:#d5dbe3;--lg-text-muted:#9aa7b3;--lg-border:rgba(148,163,184,.18);--lg-border-soft:rgba(148,163,184,.12);--lg-code-bg:#253142;--lg-danger-bg:#42303a;--lg-danger-text:#efb2b0;--lg-shadow:none}
}
@media(max-width:900px){.lg-summary{grid-template-columns:1fr}.lg-card{min-height:auto}.lg-input{width:100%;min-width:0}.lg-tools{width:100%}}
@media(max-width:640px){
.lg-table{min-width:0}.lg-table thead{display:none}
.lg-table tbody tr{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:4px 12px;padding:12px 14px;border-bottom:1px solid var(--lg-border-soft)}
.lg-table tbody tr:nth-child(even){background:var(--lg-surface-alt)}
.lg-table td{display:flex;align-items:center;justify-content:space-between;gap:12px;min-width:0;padding:2px 0;border:0!important;background:transparent!important;overflow-wrap:anywhere}
.lg-table td:nth-child(1){justify-content:flex-start}
.lg-table td:nth-child(n+3){grid-column:1/-1}
.lg-table td:before{flex:0 0 auto;color:var(--lg-text-muted)}
.lg-table-ban td:nth-child(2),.lg-table-watch td:nth-child(2){justify-content:flex-end}
.lg-table-ban td:nth-child(3):before,.lg-table-watch td:nth-child(3):before{content:"]] .. translate("Location") .. [["}
.lg-table-ban td:nth-child(4):before{content:"]] .. translate("Remaining") .. [["}
.lg-table-ban td:nth-child(5){justify-content:flex-end}
.lg-table-watch td:nth-child(4):before{content:"]] .. translate("Failures") .. [["}
.lg-table-watch td:nth-child(5):before{content:"]] .. translate("Last access") .. [["}
.lg-table-watch td:nth-child(6):before{content:"]] .. translate("Since first failure") .. [["}
.lg-tools .lg-btn{flex:1}
}
</style>

<div class="lg-wrap">
<div id="lg-summary" class="lg-summary">
  <div class="lg-card" style="--accent:var(--lg-success)">
    <div class="lg-card-title">]] .. translate("Service Status") .. [[</div>
    <div id="lg-running" class="lg-card-value">--</div>
  </div>
  <div class="lg-card" style="--accent:var(--lg-danger)">
    <div class="lg-card-title">]] .. translate("Currently Banned") .. [[</div>
    <div id="lg-banned-count" class="lg-card-value" style="color:var(--lg-danger)">--</div>
  </div>
  <div class="lg-card" style="--accent:var(--lg-warning)">
    <div class="lg-card-title">]] .. translate("Failure Counting") .. [[</div>
    <div id="lg-watching-count" class="lg-card-value" style="color:var(--lg-warning)">--</div>
  </div>
</div>

<div class="lg-panel">
  <div class="lg-panel-head">
    <div class="lg-panel-title">]] .. translate("Banned IP List") .. [[</div>
    <div class="lg-tools">
      <label class="lg-limit-label">]] .. translate("Entries shown") .. [[
        <select id="lg-ban-limit" class="lg-select">
          <option value="5">5</option>
          <option value="20">20</option>
          <option value="30">30</option>
        </select>
      </label>
      <input id="lg-ban-input" class="lg-input" type="text" placeholder="]] .. translate("Enter an IPv4 or IPv6 address to ban manually") .. [[" />
      <button type="button" class="lg-btn lg-btn-primary" onclick="lgManualBan()">]] .. translate("Ban") .. [[</button>
    </div>
  </div>
  <div id="lg-banned-list" class="lg-table-wrap"><div class="lg-empty">]] .. translate("Loading...") .. [[</div></div>
  <div class="lg-panel-foot">
    <span class="lg-foot-note">]] .. translate("After clearing, all banned IPs immediately regain access. This cannot be undone.") .. [[</span>
    <button type="button" class="lg-btn-outline-danger" onclick="lgFlushAll()">]] .. translate("Clear all bans") .. [[</button>
  </div>
</div>

<div class="lg-panel">
  <div class="lg-panel-head">
    <div class="lg-panel-title">]] .. translate("Failure Counting (below threshold)") .. [[</div>
    <div class="lg-tools">
      <label class="lg-limit-label">]] .. translate("Entries shown") .. [[
        <select id="lg-watch-limit" class="lg-select">
          <option value="5">5</option>
          <option value="20">20</option>
          <option value="30">30</option>
        </select>
      </label>
    </div>
  </div>
  <div id="lg-watching-list" class="lg-table-wrap">]] .. initial_watching .. [[</div>
</div>

</div>

<script type="text/javascript">
var _lgGeoCache={};
var _lgGeoPending={};
var _lgBanLimit=5;
var _lgWatchLimit=5;
var _lgBanGen=0;
var _lgWatchGen=0;
var _lgReq=0;
var _lgLoading=false;

// LuCI 的 XHR 在网络错误时不会调用回调；统一回调一次，避免按钮和刷新卡住。
function lgRequest(method,url,args,cb){
    var done=false;
    function finish(x,d){if(done)return;done=true;cb(x,d);}
    var p=XHR[method](url,args,finish);
    if(p&&typeof p.catch==='function')p.catch(function(){finish(null,null);});
}

// LuCI 把空 Lua 表编码成 {}，按空列表处理
function lgList(value){
    if(Array.isArray(value))return value;
    return value&&typeof value==='object'&&Object.keys(value).length===0?[]:null;
}

function lgGeoHtml(loc){
    return loc?'<span style="font-size:11px">'+lgEscHtml(loc)+'</span>':'<span style="color:'+lgColor('muted')+'">]] .. translate("Querying...") .. [[</span>';
}

// 访问类型：ssh / luci / manual；旧版封禁记录没有类型
function lgKindHtml(kind){
    var map={ssh:['SSH','ssh'],luci:['LuCI','luci'],manual:[']] .. translate("Manual") .. [[','manual']};
    var k=map[kind]||[']] .. translate("Not recorded") .. [[','none'];
    return '<span class="lg-kind lg-kind-'+k[1]+'">'+k[0]+'</span>';
}

function lgFmt(s){var a=[].slice.call(arguments,1);return s.replace(/%[sd]/g,function(){return a.shift()})}

function lgEscHtml(s){
    return String(s||'').replace(/[&<>"']/g,function(c){
        return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];
    });
}

function lgColor(name){
    var root=document.querySelector('.lg-wrap');
    if(!root)return'#999';
    return getComputedStyle(root).getPropertyValue('--lg-'+name).trim()||'#999';
}

function lgQueryGeo(ip,cb){
    if(_lgGeoCache[ip]){cb(_lgGeoCache[ip]);return;}
    if(_lgGeoPending[ip]){
        _lgGeoPending[ip].push(cb);
        return;
    }
    _lgGeoPending[ip]=[cb];
    lgRequest('get',']] .. gu .. [[',{ip:ip},function(x,d){
        var loc=(d&&d.geo)?d.geo:]] .. jsq(translate("Unknown")) .. [[;
        var list=_lgGeoPending[ip]||[];
        delete _lgGeoPending[ip];
        if(d&&d.geo)_lgGeoCache[ip]=loc;
        for(var i=0;i<list.length;i++)list[i](loc);
    });
}

function lgApplyInitialWatchingLimit(){
    var rows=document.querySelectorAll('#lg-watching-list .lg-watch-row');
    for(var i=0;i<rows.length;i++){
        rows[i].style.display=(i<_lgWatchLimit)?'':'none';
    }
}

function lgQueryInitialWatchingGeo(){
    var rows=document.querySelectorAll('#lg-watching-list .lg-watch-row');
    var qi=0;
    function next(){
        while(qi<rows.length && rows[qi].style.display=='none')qi++;
        if(qi>=rows.length)return;
        var row=rows[qi++];
        var ip=row.getAttribute('data-ip')||'';
        var idx=row.getAttribute('data-index')||'';
        if(!ip){setTimeout(next,0);return;}
        var cached=!!_lgGeoCache[ip];
        lgQueryGeo(ip,function(loc){
            var ge=document.getElementById('lg-watch-geo-initial-'+idx);
            if(ge)ge.innerHTML=lgGeoHtml(loc);
            setTimeout(next,cached?0:150);
        });
    }
    next();
}

function fmtDuration(s){
    if(s>=3600) return Math.floor(s/3600)+'h'+Math.floor((s%3600)/60)+'m';
    if(s>=60)   return Math.floor(s/60)+'m'+(s%60)+'s';
    return s+'s';
}

function lgUnban(ip,btn){
    if(!confirm(lgFmt(']] .. translate("Confirm unbanning %s?") .. [[',ip)))return;
    btn.disabled=true; btn.textContent='...';
    lgRequest('post',']] .. uu .. [[',{ip:ip},function(x,d){
        if(d&&d.success){lgRefresh();}
        else{btn.disabled=false;btn.textContent=']] .. translate("Unban") .. [[';alert((d&&d.error)||']] .. translate("Unban failed; refresh the page and try again") .. [[');}
    });
}

function lgManualBan(){
    var ip=document.getElementById('lg-ban-input').value.trim();
    if(!ip){alert(']] .. translate("Please enter an IP address") .. [[');return;}
    if(!ip.match(/^\d+\.\d+\.\d+\.\d+$/)&&!(ip.match(/^[0-9a-fA-F:]+$/)&&ip.split(':').length>2)){alert(']] .. translate("Invalid IP format") .. [[');return;}
    lgRequest('post',']] .. bu .. [[',{ip:ip},function(x,d){
        if(d&&d.success){
            document.getElementById('lg-ban-input').value='';
            lgRefresh();
        }else alert((d&&d.error)||']] .. translate("Ban failed; refresh the page and try again") .. [[');
    });
}

function lgFlushAll(){
    if(!confirm(']] .. translate("Clear all bans? This cannot be undone.") .. [['))return;
    lgRequest('post',']] .. fu .. [[',null,function(x,d){
        if(d&&d.success)lgRefresh();
        else alert(']] .. translate("Clear failed; refresh the page and try again") .. [[');
    });
}

function lgRenderWatching(watching,threshold){
    var wEl=document.getElementById('lg-watching-list');
    if(!wEl)return;
    var gen=++_lgWatchGen;
    watching=lgList(watching)||[];
    threshold=Number(threshold)||3;
    if(watching.length==0){
        wEl.innerHTML='<div class="lg-empty">]] .. translate("None") .. [[</div>';
        return;
    }
    var h2='<table class="lg-table lg-table-watch">';
    h2+='<thead><tr><th>]] .. translate("IP Address") .. [[</th><th>]] .. translate("Access Type") .. [[</th><th>]] .. translate("Location") .. [[</th><th>]] .. translate("Failures") .. [[</th><th>]] .. translate("Last access time") .. [[</th><th>]] .. translate("Since first failure") .. [[</th></tr></thead><tbody>';
    for(var j=0;j<watching.length;j++){
        var w=watching[j]||{};
        var ip=w.ip||'--';
        var count=Number(w.count)||0;
        var age=Number(w.age)||0;
        var lastSeen=w.last_seen||'--';
        var pct=Math.min(100,Math.round(count*100/threshold));
        var color=pct>=66?lgColor('danger'):(pct>=33?lgColor('warning'):lgColor('muted'));
        h2+='<tr>';
        h2+='<td><code class="lg-ip">'+lgEscHtml(ip)+'</code></td>';
        h2+='<td>'+lgKindHtml(w.kind)+'</td>';
        h2+='<td id="lg-watch-geo-'+j+'">'+lgGeoHtml(_lgGeoCache[ip])+'</td>';
        h2+='<td><span style="color:'+color+';font-weight:bold">'+count+' / '+threshold+'</span></td>';
        h2+='<td>'+lgEscHtml(lastSeen)+'</td>';
        h2+='<td>'+fmtDuration(age)+'</td>';
        h2+='</tr>';
    }
    h2+='</tbody></table>';
    wEl.innerHTML=h2;
    // 与总览“访问记录”保持一致：逐个查询归属地，避免并发太多。
    var qi=0;
    function nextWatchingGeo(){
        if(gen!==_lgWatchGen)return;
        while(qi<watching.length&&(!(watching[qi]||{}).ip||_lgGeoCache[watching[qi].ip]))qi++;
        if(qi>=watching.length)return;
        var idx=qi;qi++;
        lgQueryGeo(watching[idx].ip,function(loc){
            if(gen!==_lgWatchGen)return;
            var ge=document.getElementById('lg-watch-geo-'+idx);
            if(ge) ge.innerHTML=lgGeoHtml(loc);
            setTimeout(nextWatchingGeo,150);
        });
    }
    nextWatchingGeo();
}

function lgApplyStatus(d){
        if(!d){
            var wEl=document.getElementById('lg-watching-list');
            if(wEl)wEl.innerHTML='<div class="lg-empty">]] .. translate("Refresh failed; try again later") .. [[</div>';
            return;
        }
        // 服务状态
        var rEl=document.getElementById('lg-running');
        if(d.enabled=='1'){
            if(d.running) rEl.innerHTML='<span style="color:'+lgColor('success')+'">]] .. translate("Running") .. [[</span>';
            else rEl.innerHTML='<span style="color:'+lgColor('danger')+'">]] .. translate("Not running") .. [[</span>';
        }else{
            rEl.innerHTML='<span style="color:'+lgColor('muted')+'">]] .. translate("Disabled") .. [[</span>';
        }
        document.getElementById('lg-banned-count').textContent=(d.banned_total!=null)?d.banned_total:(d.banned||[]).length;
        document.getElementById('lg-watching-count').textContent=(d.watching_total!=null)?d.watching_total:(d.watching||[]).length;

        // 已封禁列表
        var listEl=document.getElementById('lg-banned-list');
        var banned=lgList(d.banned)||[];
        var banGen=++_lgBanGen;
        if(banned.length==0){
            listEl.innerHTML='<div class="lg-empty">]] .. translate("No bans yet") .. [[</div>';
        }else{
            var h='<table class="lg-table lg-table-ban">';
            h+='<thead><tr><th>]] .. translate("IP Address") .. [[</th><th>]] .. translate("Access Type") .. [[</th><th>]] .. translate("Location") .. [[</th><th>]] .. translate("Remaining") .. [[</th><th>]] .. translate("Actions") .. [[</th></tr></thead><tbody>';
            for(var i=0;i<banned.length;i++){
                var b=banned[i];
                h+='<tr>';
                h+='<td><code class="lg-ip lg-ip-danger">'+lgEscHtml(b.ip)+'</code></td>';
                h+='<td>'+lgKindHtml(b.kind)+'</td>';
                h+='<td id="lg-geo-'+i+'">'+lgGeoHtml(_lgGeoCache[b.ip])+'</td>';
                h+='<td>'+fmtDuration(b.remaining)+'</td>';
                h+='<td><button class="lg-unban" onclick="lgUnban(\''+lgEscHtml(b.ip)+'\',this)">]] .. translate("Unban") .. [[</button></td>';
                h+='</tr>';
            }
            h+='</tbody></table>';
            listEl.innerHTML=h;
            // 异步查询未缓存的归属地；列表重绘后旧队列停止写入
            var qi=0;
            (function next(){
                if(banGen!==_lgBanGen)return;
                while(qi<banned.length&&_lgGeoCache[banned[qi].ip])qi++;
                if(qi>=banned.length)return;
                var idx=qi; qi++;
                lgQueryGeo(banned[idx].ip,function(loc){
                    if(banGen!==_lgBanGen)return;
                    var ge=document.getElementById('lg-geo-'+idx);
                    if(ge) ge.innerHTML=lgGeoHtml(loc);
                    setTimeout(next,150);
                });
            })();
        }

        // 失败计数列表
        try{lgRenderWatching(d.watching,d.threshold);}
        catch(e){
            var wEl=document.getElementById('lg-watching-list');
            if(wEl)wEl.innerHTML='<div class="lg-empty">'+lgEscHtml(lgFmt(']] .. translate("Render failed: %s") .. [[',e.message))+'</div>';
        }

}

function lgRefresh(){
    var req=++_lgReq;
    _lgLoading=true;
    lgRequest('get',']] .. lu .. [[',{ban_limit:_lgBanLimit,watch_limit:_lgWatchLimit},function(x,d){
        if(req!==_lgReq)return;
        _lgLoading=false;
        lgApplyStatus(d);
    });
}

var lgBanLimitSel=document.getElementById('lg-ban-limit');
if(lgBanLimitSel){
    lgBanLimitSel.value=String(_lgBanLimit);
    lgBanLimitSel.onchange=function(){
        var v=parseInt(this.value,10);
        _lgBanLimit=(v==20||v==30)?v:5;
        lgRefresh();
    };
}

var lgWatchLimitSel=document.getElementById('lg-watch-limit');
if(lgWatchLimitSel){
    lgWatchLimitSel.value=String(_lgWatchLimit);
    lgWatchLimitSel.onchange=function(){
        var v=parseInt(this.value,10);
        _lgWatchLimit=(v==20||v==30)?v:5;
        lgApplyInitialWatchingLimit();
        lgQueryInitialWatchingGeo();
        lgRefresh();
    };
}

lgApplyInitialWatchingLimit();
lgQueryInitialWatchingGeo();
lgRefresh();
// 页面在后台时暂停刷新，切回前台立即刷新
setInterval(function(){if(!document.hidden&&!_lgLoading)lgRefresh();},8000);
document.addEventListener('visibilitychange',function(){if(!document.hidden)lgRefresh();});
</script>
]]
end

-- ============== 设置 ==============
s = m:section(NamedSection, "login_guard", "login_guard", translate("Settings"))
s.anonymous = true

o = s:option(Flag, "enabled", translate("Enable Login Guard"))
o.description = translate("When enabled, SSH/LuCI login failures are monitored. LAN IPs are never banned.")
o.rmempty = false

o = s:option(Value, "threshold", translate("Failure threshold"))
o.description = translate("The source is banned after this many failures within the failure window. Range: 1-100.")
o.datatype = "range(1,100)"
o.default = "3"
o.placeholder = "3"

o = s:option(ListValue, "window", translate("Failure window"))
o.description = translate("Time window for counting failures. Counter resets if no failures occur within this period.")
o:value("300", translate("5 minutes"))
o:value("600", translate("10 minutes"))
o:value("1800", translate("30 minutes"))
o:value("3600", translate("1 hour"))
o:value("86400", translate("24 hours"))
o.default = "600"

o = s:option(ListValue, "bantime", translate("Ban duration"))
o:value("3600", translate("1 hour"))
o:value("21600", translate("6 hours"))
o:value("43200", translate("12 hours"))
o:value("86400", translate("24 hours"))
o:value("604800", translate("1 week"))
o:value("2592000", translate("30 days"))
o.default = "43200"

o = s:option(DynamicList, "whitelist", translate("Whitelist (extra)"))
o.description = translate("LAN private addresses (192.168.x, 10.x, 172.16-31.x, IPv6 fd/fe80) and LAN-assigned IPv6 subnets are exempt by default.") .. " " ..
                translate("Add other IPs or subnets here. IPv4/IPv6 and arbitrary prefix lengths are supported.")
o.placeholder = translate("For example 8.8.8.8, 203.0.113.0/24 or 2001:db8::/48")
-- 只接受地址或「地址/前缀长度」，与 login_guard.sh 的匹配方式一致
o.validate = function(self, value)
    local dt = require "luci.cbi.datatypes"
    local values = type(value) == "table" and value or {value}
    for _, item in ipairs(values) do
        item = tostring(item or "")
        local addr, bits = item:match("^([^/]+)/(%d+)$")
        addr = addr or item
        bits = tonumber(bits)
        local ok = (dt.ip4addr(addr) and (not bits or bits <= 32)) or (dt.ip6addr(addr) and (not bits or bits <= 128))
        if not ok then return nil, translatef("Invalid whitelist format: %s", item) end
    end
    return value
end

return m

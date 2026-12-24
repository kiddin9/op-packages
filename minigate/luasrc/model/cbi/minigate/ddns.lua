local m,s,o
local ctl=require"luci.controller.minigate"

local function esc(v)
    v=tostring(v or "")
    v=v:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;")
    v=v:gsub('"',"&quot;"):gsub("'","&#39;")
    return v
end

-- 域名：可带 *. 前缀，每段 1-63 位字母数字或连字符，不以连字符开头或结尾
local function valid_domain(value)
    local name=tostring(value or ""):gsub("^%*%.","")
    if #name==0 or #name>253 then return false end
    local count=0
    for label in (name.."."):gmatch("([^.]*)%.") do
        if #label<1 or #label>63 or not label:match("^[%w%-]+$") or label:match("^%-") or label:match("%-$") then return false end
        count=count+1
    end
    return count>=2
end

-- 保存并应用后由 procd 的配置触发器只重新同步 DDNS，不重启反向代理和登录防护
m=Map("minigate",translate("MiniGate - Dynamic DNS"),translate("Supports multiple domains and IPv4/IPv6 dual-stack. Syncs immediately after saving and applying. Enable MiniGate on the Overview page first."))

s=m:section(SimpleSection); s.template="minigate/style"

s=m:section(TypedSection,"ddns",translate("DDNS Records"))
s.anonymous=true; s.addremove=true; s.sortable=true

o=s:option(Flag,"enabled",translate("Enable")); o.rmempty=false

o=s:option(Value,"domain",translate("Domain")); o.rmempty=false; o.placeholder="*.example.com or home.example.com"
o.validate=function(self,value)
    if valid_domain(value) then return value end
    return nil,translate("Invalid domain format, for example home.example.com or *.example.com")
end

o=s:option(Value,"cf_zone_id","Zone ID"); o.rmempty=false; o.placeholder="Cloudflare Zone ID"
o.description=translate("Find it in the API section at the bottom right of the Cloudflare domain overview page.")
o.validate=function(self,value)
    if tostring(value or ""):match("^%x+$") and #value==32 then return value end
    return nil,translate("Zone ID must be 32 hexadecimal characters")
end

o=s:option(Value,"cf_api_token",translate("API Token")); o.rmempty=false; o.password=true
o.description=translate("Create it under Cloudflare My Profile → API Tokens. Use Zone → DNS → Edit permission and select this domain as the zone resource.")
o.validate=function(self,value)
    if tostring(value or ""):match("^[%w%-_]+$") then return value end
    return nil,translate("API token may only contain letters, digits, hyphens and underscores; check for copied whitespace")
end

-- ====== 协议版本 ======
o=s:option(ListValue,"ip_version",translate("IP Version"))
o:value("ipv4",translate("IPv4 only (A record)"))
o:value("ipv6",translate("IPv6 only (AAAA record)"))
o:value("dual",translate("Dual-stack (A + AAAA)"))
o.default="ipv4"
o.description=translate("Select which DNS record type to update. Dual-stack updates both A and AAAA records.")

o=s:option(ListValue,"ip_source",translate("IP Source"))
o:value("interface",translate("From network interface")); o:value("url",translate("From external URL")); o.default="interface"
o.description=translate("If this router is behind an upstream router and its interface has a private address such as 192.168.x.x, select From external URL. Private addresses are never pushed to Cloudflare.")

-- IPv4 网卡
o=s:option(ListValue,"interface",translate("IPv4 network interface")); o.default="wan"
local uci=require"luci.model.uci".cursor()
uci:foreach("network","interface",function(sec) if sec[".name"]~="loopback"then o:value(sec[".name"],sec[".name"])end end)
o:depends("ip_source","interface")

-- IPv4 URL
o=s:option(ListValue,"ip_url",translate("IPv4 detection URL"))
o:value("https://ddns.oray.com/checkip",translate("ddns.oray.com (HTTPS, recommended)"))
o:value("http://ip.3322.net",translate("ip.3322.net (HTTP)"))
o:value("http://members.3322.org/dyndns/getip",translate("members.3322.org (HTTP)"))
o:value("http://ns1.dnspod.net:6666",translate("ns1.dnspod.net (HTTP)"))
o.default="https://ddns.oray.com/checkip"
o.description=translate("If the selected endpoint fails, the others are tried automatically. Side-router or proxy environments bypass the proxy and connect directly to detect the real public IP.")
o:depends("ip_source","url")

-- IPv6 网卡
o=s:option(ListValue,"interface6",translate("IPv6 network interface")); o.default="wan6"
o.description=translate("Interface used to obtain the IPv6 address (usually wan6); only global unicast addresses are used.")
uci:foreach("network","interface",function(sec) if sec[".name"]~="loopback"then o:value(sec[".name"],sec[".name"])end end)
o:depends({ip_source="interface",ip_version="ipv6"})
o:depends({ip_source="interface",ip_version="dual"})

-- IPv6 URL
o=s:option(ListValue,"ip_url6",translate("IPv6 detection URL"))
o:value("https://api6.ipify.org","api6.ipify.org")
o:value("https://6.ipw.cn","6.ipw.cn")
o:value("https://v6.ident.me","v6.ident.me")
o:value("https://ifconfig.co","ifconfig.co (v6)")
o:value("http://v6.66666.host:66/ip",translate("v6.66666.host (HTTP)"))
o.default="https://api6.ipify.org"
o.description=translate("Fetches the address through an IPv6-only connection")
o:depends({ip_source="url",ip_version="ipv6"})
o:depends({ip_source="url",ip_version="dual"})

o=s:option(Value,"check_interval",translate("Check interval (seconds)")); o.datatype="uinteger"; o.default="300"
o:value("300",translate("5 minutes")); o:value("600",translate("10 minutes")); o:value("1800",translate("30 minutes")); o:value("3600",translate("1 hour"))
o.description=translate("Minimum 300 seconds. The cron job checks every 5 minutes; the actual interval is rounded up to a multiple of 5 minutes.")
o.validate=function(self,value)
    local n=tonumber(value)
    if n and n>=300 then return value end
    return nil,translate("Check interval cannot be less than 300 seconds")
end

-- 状态+手动同步（状态来自 /var/run，不写入配置文件）
local STATE={ok={"&#10003; "..translate("Normal"),"mgx-ok"},partial={"&#9888; "..translate("Partially successful"),"mgx-warn"},error={"&#10007; "..translate("Error"),"mgx-err"},stopped={translate("Stopped"),"mgx-muted"}}
o=s:option(DummyValue,"_info",translate("Status")); o.rawhtml=true
o.cfgvalue=function(self,section)
    local domain=m.uci:get("minigate",section,"domain")or""
    local st=ctl.ddns_state(domain)
    local label=STATE[st.status or ""] or {translate("Not synced"),"mgx-muted"}
    local h='<span id="ss-'..section..'"><span class="'..label[2]..'">'..label[1]..'</span>'
    if st.status=="error" and (st.message or "")~="" then h=h..' <span class="mgx-err">'..esc(st.message)..'</span>' end
    if (st.ip or "")~="" then h=h..'<span class="mgx-small mgx-muted">A: '..esc(st.ip)..'</span>' end
    if (st.ip6 or "")~="" then h=h..'<span class="mgx-small mgx-info">AAAA: '..esc(st.ip6)..'</span>' end
    if (st.message or "")~="" and st.status~="error" then h=h..'<span class="mgx-small mgx-muted">'..esc(st.message)..'</span>' end
    if (st.updated or "")~="" then h=h..'<span class="mgx-small mgx-muted">'..translate("Updated:")..' '..esc(st.updated)..'</span>' end
    if (st.next or "")~="" then h=h..'<span class="mgx-small mgx-muted">'..translate("Next:")..' '..esc(st.next)..'</span>' end
    h=h..'</span><br><button type="button" class="cbi-button cbi-button-action mgx-sync" onclick="doSync(\''..section..'\',this)">'..translate("Sync now")..'</button>'
    h=h..'<span id="sr-'..section..'" class="mgx-sync-result" role="status"></span>'
    return h
end

-- 最近一天 IP 变化明细
s=m:section(SimpleSection)
s.template="minigate/ddns_history"

-- 注入 JS
s=m:section(NamedSection,"global","global"); s.anonymous=true
o=s:option(DummyValue,"_js"," "); o.rawhtml=true
o.cfgvalue=function()
    local url=luci.dispatcher.build_url("admin/services/minigate/ddns_sync")
    local job=luci.dispatcher.build_url("admin/services/minigate/ddns_job")
    return[[<script type="text/javascript">
var mgFormDirty=false;
document.addEventListener('change',function(e){if(e.target&&e.target.form&&e.target.className.indexOf('mgx-')<0)mgFormDirty=true;},true);
function mgFmt(s){var a=[].slice.call(arguments,1);return s.replace(/%[sd]/g,function(){return a.shift()})}
function mgEsc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(c){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function mgShowState(s,d){
    var box=document.getElementById("ss-"+s);if(!box||!d)return;
    var labels={ok:[']] .. translate("Normal") .. [[','mgx-ok'],partial:[']] .. translate("Partially successful") .. [[','mgx-warn'],error:[']] .. translate("Error") .. [[','mgx-err'],stopped:[']] .. translate("Stopped") .. [[','mgx-muted']};
    var l=labels[d.status]||[']] .. translate("Not synced") .. [[','mgx-muted'];
    var h='<span class="'+l[1]+'">'+l[0]+'</span>';
    if(d.status=='error'&&d.message)h+=' <span class="mgx-err">'+mgEsc(d.message)+'</span>';
    if(d.ip)h+='<span class="mgx-small mgx-muted">A: '+mgEsc(d.ip)+'</span>';
    if(d.ip6)h+='<span class="mgx-small mgx-info">AAAA: '+mgEsc(d.ip6)+'</span>';
    if(d.message&&d.status!='error')h+='<span class="mgx-small mgx-muted">'+mgEsc(d.message)+'</span>';
    if(d.updated)h+='<span class="mgx-small mgx-muted">'+']] .. translate("Updated:") .. [['+' '+mgEsc(d.updated)+'</span>';
    if(d.next)h+='<span class="mgx-small mgx-muted">'+']] .. translate("Next:") .. [['+' '+mgEsc(d.next)+'</span>';
    box.innerHTML=h;
}
function mgRequest(method,url,args,cb){
    var done=false;
    function finish(x,d){if(done)return;done=true;cb(d);}
    var p=XHR[method](url,args,finish);
    if(p&&typeof p.catch==="function")p.catch(function(){finish(null,null)});
}
// 同步在后台进行，完成后原地更新状态，不刷新页面，表单里未保存的修改不会丢
function doSync(s,b){
    var e=document.getElementById("sr-"+s),tries=0;
    function show(cls,text){e.innerHTML='<span class="'+cls+'">'+mgEsc(text)+'</span>';}
    function done(){b.disabled=false;b.textContent="]] .. translate("Sync now") .. [[";}
    if(mgFormDirty&&!confirm("]] .. translate("The form has unsaved changes. Manual sync uses the saved configuration. Continue?") .. [["))return;
    b.disabled=true;b.textContent="]] .. translate("Syncing...") .. [[";e.textContent="";
    function poll(){
        mgRequest('get',"]]..job..[[",{section:s},function(d){
            if(d&&d.running&&tries++<90){setTimeout(poll,2000);return;}
            done();
            if(!d){show('mgx-err',']] .. translate("Unable to read the sync result; refresh the page later") .. [[');return;}
            if(d.running){show('mgx-warn',']] .. translate("Sync is still running; refresh the page later") .. [[');return;}
            mgShowState(s,d);
            if(d.success)show('mgx-ok',mgFmt("]] .. translate("Sync completed: %s") .. [[",[d.ip,d.ip6].filter(Boolean).join(" / ")));
            else show('mgx-err',"✗ "+(d.message||']] .. translate("Sync failed; check the log") .. [['));
        });
    }
    mgRequest('post',"]]..url..[[",{section:s},function(d){
        if(!d||!d.success){done();show('mgx-err',"✗ "+((d&&d.message)||']] .. translate("Request failed; check the network and try again") .. [['));return;}
        setTimeout(poll,1500);
    });
}
</script>]]
end

return m

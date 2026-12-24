local m,s,o
local fs=require"nixio.fs"
local uc=require"luci.model.uci".cursor()
local ctl=require"luci.controller.minigate"

local function esc(v)
    v=tostring(v or "")
    v=v:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;")
    v=v:gsub('"',"&quot;"):gsub("'","&#39;")
    return v
end

local function acme_installed()
    return fs.access("/etc/minigate/acme/data/acme.sh") and fs.access("/etc/minigate/acme/data/dnsapi/dns_cf.sh")
end

local dd={}
uc:foreach("minigate","ddns",function(sec) if sec.domain and sec.domain~=""then dd[#dd+1]=sec.domain end end)

m=Map("minigate",translate("MiniGate - SSL Certificate"),translate("ACME (Let's Encrypt) certificates are issued automatically and renewed daily. Domains and tokens are inherited from Dynamic DNS."))

s=m:section(SimpleSection); s.template="minigate/style"

s=m:section(NamedSection,"acme","acme",translate("ACME Settings")); s.anonymous=true

o=s:option(Flag,"enabled",translate("Enable ACME")); o.rmempty=false

o=s:option(Value,"email",translate("Account email")); o.placeholder="admin@example.com"; o.rmempty=true
o.datatype="string"
o.description=translate("Optional. Used to receive Let's Encrypt expiry notices.")

o=s:option(ListValue,"key_type",translate("Key type"))
o:value("ec-256",translate("ECC P-256 (recommended)")); o:value("ec-384","ECC P-384"); o:value("rsa-2048","RSA 2048"); o:value("rsa-4096","RSA 4096")
o.default="ec-256"

o=s:option(Flag,"staging",translate("Staging mode")); o.rmempty=false; o.default="1"
o.description=translate("Certificates issued in staging mode are not trusted by browsers and are only for validating configuration. Disable staging mode after successful validation to issue production certificates.")

-- 证书列表：到期日期、剩余天数和证书类型直接从证书文件读取
o=s:option(DummyValue,"_certs",translate("Issued certificates")); o.rawhtml=true
o.cfgvalue=function()
    local certs=ctl.cert_list()
    local h=''
    if uc:get("minigate","acme","staging")=="1" then
        h=h..'<div class="mgx-note">'..translate("Staging mode is enabled: issued certificates are not trusted by browsers. For production use, disable staging mode, save, then click Issue now below.")..'</div>'
    end
    h=h..'<table class="table"><tr class="tr table-titles"><th class="th">'..translate("Domain")..'</th><th class="th">'..translate("Expires")..'</th><th class="th">'..translate("Type")..'</th></tr>'
    for _,c in ipairs(certs) do
        local left=c.days_left
        local cls=(left==nil and "mgx-muted") or (left<0 and "mgx-err") or ((left<14 or c.staging) and "mgx-warn") or "mgx-ok"
        local when=c.expires_date and (left<0 and translatef("%s (expired)", c.expires_date) or translatef("%s (%s days left)", c.expires_date, left)) or translate("Unknown")
        h=h..'<tr class="tr"><td class="td"><strong>'..esc(c.domain)..'</strong></td><td class="td"><span class="'..cls..'">'..esc(when)..'</span></td>'
        h=h..'<td class="td">'..(c.staging and '<span class="mgx-warn">'..translate("Staging certificate (not trusted)")..'</span>' or '<span class="mgx-ok">'..translate("Production certificate")..'</span>')..'</td></tr>'
    end
    if #certs==0 then h=h..'<tr class="tr"><td class="td mgx-muted" colspan="3" style="text-align:center;padding:15px">'..translate("No certificates yet")..'</td></tr>' end
    return h..'</table>'
end

o=s:option(DummyValue,"_ast",translate("acme.sh status")); o.rawhtml=true
o.cfgvalue=function()
    if acme_installed() then return'<span class="mgx-ok">&#10003; '..translate("Installed")..'</span>'
    elseif fs.access("/etc/minigate/acme/data/acme.sh")then return'<span class="mgx-warn">&#9888; '..translate("DNS plugin missing; reinstall required")..'</span>'
    else return'<span class="mgx-err">&#10007; '..translate("Not installed (automatically installed on first issuance)")..'</span>'end
end

-- 操作：签发在后台进行，页面轮询结果，不受网页请求超时影响
s=m:section(NamedSection,"acme","acme",translate("Actions")); s.anonymous=true
o=s:option(DummyValue,"_act"," "); o.rawhtml=true
o.cfgvalue=function()
    local iu=luci.dispatcher.build_url("admin/services/minigate/acme_install")
    local su=luci.dispatcher.build_url("admin/services/minigate/acme_issue")
    local ju=luci.dispatcher.build_url("admin/services/minigate/acme_job")
    local opts=""
    for _,d in ipairs(dd)do opts=opts..'<option value="'..esc(d)..'">'..esc(d)..'</option>' end
    local install_button=acme_installed() and "" or
        '<div class="mgx-actions"><button type="button" class="cbi-button cbi-button-reload" id="bi" onclick="doI()" style="min-width:220px">'..translate("Download and install acme.sh")..'</button></div>'
    return install_button..[[
<div class="mgx-actions">
<label for="sd">]] .. translate("Issue domain:") .. [[</label>
<select id="sd" class="mgx-select">]]..
(opts~=""and opts or'<option value="">'..translate("Configure Dynamic DNS first")..'</option>')..[[</select>
<button type="button" class="cbi-button cbi-button-apply" id="bs" onclick="doS()">]] .. translate("Issue now") .. [[</button></div>
<div class="mgx-small mgx-muted">]] .. translate("Certificates with more than 30 days remaining are not reissued, avoiding Let's Encrypt rate limits. They are renewed automatically within 30 days of expiry.") .. [[</div>
<div id="ap" class="mgx-note is-info" style="display:none"><span class="mgx-spin">&#9203;</span><span id="am">]] .. translate("Processing...") .. [[</span></div>
<div id="ar" style="display:none"><div id="ai" class="mgx-note" role="status"></div></div>
<script type="text/javascript">
function acmeFmt(s){var a=[].slice.call(arguments,1);return s.replace(/%[sd]/g,function(){return a.shift()})}
function sP(m){document.getElementById('ap').style.display='block';document.getElementById('ar').style.display='none';document.getElementById('am').textContent=m}
function sR(ok,m){document.getElementById('ap').style.display='none';document.getElementById('ar').style.display='block';var e=document.getElementById('ai');e.className='mgx-note '+(ok?'is-ok':'is-err');e.textContent=m}
function acmePost(url,args,cb){var done=false;function finish(x,d){if(done)return;done=true;cb(d)}var p=XHR.post(url,args,finish);if(p&&typeof p.catch==='function')p.catch(function(){finish(null,null)})}
function acmeGet(url,cb){var done=false;function finish(x,d){if(done)return;done=true;cb(d)}var p=XHR.get(url,null,finish);if(p&&typeof p.catch==='function')p.catch(function(){finish(null,null)})}
function acmeWait(button,kind,tries){
    acmeGet(']]..ju..[[',function(d){
        if(d&&d.running&&tries<150){setTimeout(function(){acmeWait(button,kind,tries+1)},2000);return}
        if(button)button.disabled=false;
        if(!d){sR(false,']] .. translate("Unable to read the task result; refresh the page later") .. [[');return}
        if(d.running){sR(false,']] .. translate("The task is still running; refresh the page later") .. [[');return}
        var ok,msg;
        if(kind==='install'){ok=d.code===0&&d.installed;msg=ok?']] .. translate("Installation successful") .. [[':']] .. translate("Installation failed; check the ACME log") .. [[';}
        else{ok=d.code===0&&d.result==='ok';msg=d.message||(ok?']] .. translate("Certificate issued successfully") .. [[':']] .. translate("Certificate issuance failed; check the ACME log") .. [[');}
        sR(ok,msg);
        if(ok)setTimeout(function(){location.reload()},2500);
    });
}
function doI(){var b=document.getElementById('bi');b.disabled=true;sP(']] .. translate("Downloading and verifying acme.sh (about 30 seconds)...") .. [[');acmePost(']]..iu..[[',null,function(d){if(!d||!d.success){b.disabled=false;sR(false,(d&&d.message)||']] .. translate("Unable to start installation task") .. [[');return}setTimeout(function(){acmeWait(b,'install',0)},2000)})}
function doS(){var d=document.getElementById('sd').value;if(!d){sR(false,']] .. translate("Please select a domain") .. [[');return}var b=document.getElementById('bs');b.disabled=true;sP(acmeFmt(']] .. translate("Issuing %s (about 1-2 minutes; you may leave this page)...") .. [[',d));acmePost(']]..su..[[',{domain:d},function(r){if(!r||!r.success){b.disabled=false;sR(false,(r&&r.message)||']] .. translate("Unable to start issuance task") .. [[');return}setTimeout(function(){acmeWait(b,'issue',0)},3000)})}
</script>]]
end

return m

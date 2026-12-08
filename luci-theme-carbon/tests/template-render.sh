#!/bin/sh
# Render the theme templates with OpenWrt's ucode (run inside an OpenWrt rootfs
# container with the repository mounted at /source).
set -eu
T=/source/ucode/template/themes/carbon
render() { ucode /source/tests/render-template.uc "$@"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p /www /usr/share/carbon
cp -R /source/htdocs/. /www/
cp /source/root/usr/share/carbon/version /usr/share/carbon/version
v=$(cat /usr/share/carbon/version)

out=$(render "$T/header.ut" zh-cn)
printf '%s' "$out" | grep -q "carbon.css?v=$v\"" || fail "css version"
printf '%s' "$out" | grep -q "carbon.js?v=$v\"" || fail "js version"
printf '%s' "$out" | grep -q "topology.js?v=$v\"" || fail "topology js version"
printf '%s' "$out" | grep -q "/luci-static/carbon/i18n/zh-cn.js?v=$v\"" || fail "zh-cn catalogue"
printf '%s' "$out" | grep -q 'id="topmenu"' || fail "app shell"
printf '%s' "$out" | grep -q '<b>' && fail "hostname not stripped"
render "$T/header.ut" zh_Hant | grep -q '/i18n/zh-tw.js' || fail "zh_Hant alias"
render "$T/header.ut" zh-hans | grep -q '/i18n/zh-cn.js' || fail "zh-hans alias"
render "$T/header.ut" en | grep -q '/i18n/' && fail "english loads no catalogue"
render "$T/header.ut" '../x' | grep -q '/i18n/' && fail "unsafe language code"
render "$T/header.ut" en | grep -q 'data-default-home="0"' || fail "homepage defaults off"
render "$T/header.ut" en app '' '' 1 | grep -q 'data-default-home="1"' || fail "homepage override enabled"
render "$T/header.ut" en app '' '' invalid | grep -q 'data-default-home="0"' || fail "invalid homepage preference falls back off"
render "$T/header.ut" en | grep -q 'data-content-width=' && fail "content width defaults to standard (omitted)"
render "$T/header.ut" en app '' '' '' full | grep -q '<html lang="en" data-content-width="full">' || fail "full content width emitted on html"
render "$T/header.ut" en app '' '' '' invalid | grep -q 'data-content-width=' && fail "invalid content width omitted"
render "$T/header.ut" en login '' '' '' full | grep -q 'data-content-width=' && fail "login page omits content width"
render "$T/header.ut" en | grep -q 'class="cb-brand" href="/cgi-bin/luci/admin/status/overview"' || fail "logo always links to Carbon overview"
render "$T/header.ut" en | grep -q 'data-traffic-source=' && fail "obsolete traffic preference emitted"
render "$T/header.ut" en | grep -q 'data-dashboard=' && fail "default omits data-dashboard"
render "$T/header.ut" en app 'traffic:auto traffic:br-lan resources' | grep -q 'data-dashboard="hero=1;topology=1;sections=topology tiles monitor details;monitor=traffic:auto traffic:br-lan resources;tiles=wifi temp;details=clients"' || fail "configured dashboard attribute"
render "$T/header.ut" en app 'traffic:bad<script>' | grep -q 'monitor=' && fail "unsafe dashboard value rejected"
render "$T/header.ut" en | grep -q 'data-simple-menu=' && fail "default omits data-simple-menu"
render "$T/header.ut" en app '' 'status/overview services/openclash' | grep -q 'data-simple-menu="common=status/overview services/openclash;system=system/package-manager system/reboot"' || fail "configured simple menu attribute"
render "$T/header.ut" en app '' 'status/overview<script>' | grep -q 'common=' && fail "unsafe simple menu value rejected"
render "$T/header.ut" en login | grep -q 'cb-login-card' || fail "login layout"
render "$T/header.ut" en login | grep -q 'topology.js' && fail "login page loads topology.js"
render "$T/header.ut" en login | grep -q 'Test Router' && fail "login page shows the device model"
render "$T/header.ut" en | grep -q '<small>Test Router</small>' || fail "sidebar shows the device model"
render "$T/footer.ut" en | grep -q "L.require('menu-carbon')" || fail "footer"
render "$T/header.ut" en | grep -q 'src="/luci-static/carbon/logo.svg" alt="">' || fail "default logo"
mkdir -p /www/luci-static/carbon/custom
printf '\211PNG\r\n\032\n' > /www/luci-static/carbon/custom/logo.png
out=$(render "$T/header.ut" en)
printf '%s' "$out" | grep -q 'class="cb-brand-logo" src="/luci-static/carbon/custom/logo.png?v=[0-9]*" alt="" data-custom>' || fail "custom sidebar logo"
printf '%s' "$out" | grep -q 'rel="icon" href="/luci-static/carbon/custom/logo.png?v=' || fail "custom favicon"
render "$T/header.ut" en login | grep -q 'class="cb-login-logo" src="/luci-static/carbon/custom/logo.png?v=' || fail "custom login logo"
rm -r /www/luci-static/carbon/custom
rm /usr/share/carbon/version
out=$(render "$T/header.ut" en)
printf '%s' "$out" | grep -q 'carbon.js?v=dev"' || fail "missing version file falls back to dev"
printf '%s' "$out" | grep -q 'topology.js?v=dev"' || fail "missing version file topology.js falls back to dev"
echo "templates render OK ($v)"

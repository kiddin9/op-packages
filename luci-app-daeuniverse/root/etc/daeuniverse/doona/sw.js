const PREFIX = `doona-shell:${self.registration.scope}:`;
// The page reads the same build from index.html, to tell whether this worker taking it over is a new build.
const BUILD = '17b6c995a48f49f9';
const CACHE = PREFIX + BUILD;
const PRECACHE = ["assets/AddCircle-DsVVlFHU.js","assets/AddressMenu-C2sq4f-s.js","assets/AppearanceControls-CiCw7mHk.js","assets/AreaChart-a_KuFUsl.js","assets/AreaCurve-DzGCv05e.js","assets/BackendConnect-DbhlnSGP.js","assets/CardView-CoAyIQbr.js","assets/ChainFields-DGt3MLTZ.js","assets/Checkbox-DJmHyUfO.js","assets/CheckboxSet-DdqAZOrR.js","assets/CodeEditor-B43BXHQU.js","assets/ConditionRow-6vAFBaWM.js","assets/Config-DBy6XMGL.js","assets/Connections-CKMkqnmL.js","assets/CopyLine-BvdpQepV.js","assets/Coverage-DIv4wGhg.js","assets/DaeCode-CeEV2GWy.js","assets/Delete-BLCb1dlv.js","assets/DeviceScopeDialog-BkQy5EQP.js","assets/Diff-B5s3KmnK.js","assets/Dns-C_WcMrDV.js","assets/Dns-CsAXSf3H.css","assets/Donut-DlOBtgW1.js","assets/Edit-To958wj1.js","assets/Editors-B4ciM2fN.css","assets/Editors-B5ARoMt6.js","assets/Events-UohDp87M.js","assets/FlagPicker-yQSBNG6R.js","assets/Flows-CFNotQUH.css","assets/Flows-I2dcgV74.js","assets/GridList-CJjHw50-.js","assets/ItemText-BCZr2zny.js","assets/Login-CiDtqMmT.js","assets/Logs-CVdi2pU2.js","assets/ManualFields-BkAyfIPs.js","assets/MissingData-DN616g38.js","assets/ModeReadOnlyHint-DHHFc7SB.js","assets/NodePath-C8DsVdpv.js","assets/Nodes-CCI8-Sw4.js","assets/Nodes-Dz09mbUJ.css","assets/NumberField-BsYj3E27.js","assets/Overview-3q3RcCUp.js","assets/PageMissing-Bzqe9q7m.js","assets/Policies-D4L9ozxZ.js","assets/Rules-EI6-ybVB.js","assets/SaveConfigDialog-D0aKM1A9.js","assets/ScoreTable-DBnIDm_g.js","assets/SearchDialog-B6GDT0mk.js","assets/SearchList-DuqbWXNw.js","assets/SearchSelect-Br1q_MVs.js","assets/Segmented-B0pQbX6A.js","assets/Select-Czhuvnp2.js","assets/ServiceRulesDialog-DVgHckE-.js","assets/Settings-BQ3sOZHf.js","assets/Settings-BVpmQMTB.css","assets/Snippet-BBM1H9F1.js","assets/Sparkline-BDOaWNHW.js","assets/SubscriptionFields-CL5ZT7EB.js","assets/Table-D6T4gA5b.js","assets/Tabs-Cmf2Fq-x.js","assets/Tag-D6EqC7Na.js","assets/Trace-D-b6p_-3.js","assets/TwemojiCountryFlags-Bymva2JV.woff2","assets/Virtualizer-DMr4svIf.js","assets/WallpaperSettings-AMzQqExj.js","assets/XhttpOptions-phHH8MZH.js","assets/_commonjsHelpers-CXUWDbkB.js","assets/activity-MFHjuZt0.css","assets/activity-zlfPmzlk.js","assets/antd-BTVob2XE.css","assets/arco-DnDQV30N.css","assets/array-C0VuvQyb.js","assets/auth-DJAz4zu9.js","assets/catppuccin-CFfx8ddQ.css","assets/deviceAliases-B70VzMmz.js","assets/diff-C25UP37Y.js","assets/duck-night-CbKHyiul.webp","assets/files-DYu_hH9N.js","assets/flows-CEJJHYBo.js","assets/fonts-C5_wsAqZ.css","assets/geodata-CvcFemyc.js","assets/geodataUpdate-BGqcY5y9.js","assets/glass-CqM8ZcXO.css","assets/glass-CtBuKJYE.js","assets/gorges-dark-FlgXSNn1.webp","assets/gorges-light-DCWkLX37.webp","assets/groupFilters-BEEiLO-X.js","assets/halloween-Dfny7j3b.js","assets/halloween-e3DfiasY.css","assets/impact-B8feJDtJ.css","assets/index-CCrECUfO.js","assets/index-CF5om5bW.css","assets/index-DUM-iwa2.js","assets/index-S4PPcC06.js","assets/kary-pGa0AxYi.css","assets/labels-BJTrcVHY.js","assets/lake-dark-B_VaUlAe.webp","assets/lake-light-oWll36-V.webp","assets/landing-g3alXiMB.js","assets/lens-BMneTJKP.js","assets/limitHint-Df849gKr.js","assets/logo-CKC46m8V.svg","assets/logo-obi05X1B.svg","assets/match.worker-B2aIccpg.js","assets/nav-VfhFIYXv.js","assets/nav-sXhzWFdy.js","assets/nodes-DhAdtzXJ.js","assets/nord-BE7QITf9.css","assets/outbounds-QaDAmqdm.js","assets/paletteSheet-Vc0PGoNW.js","assets/paletteSheets-CCslFGCO.js","assets/probe-D3VtQOkH.js","assets/qiangguo-DzPztAUY.css","assets/recorder-BHyqDNp5.js","assets/rule-ZAnXRv_E.js","assets/semi-DGpddBEP.css","assets/square-dark-CG0rwsS1.webp","assets/square-light-OU6dsCf9.webp","assets/subscriptionEntries-DlfbmjIr.js","assets/taishan-dark-BI3cd4fj.webp","assets/taishan-light-Dip0HmJZ.webp","assets/useBackendForm-DaeBXYsP.js","assets/useCopyRecord-DCNFoaZe.js","assets/useDismissed-BSoiaG5n.js","assets/useGridSelectionCheckbox-DnnizYsU.js","assets/useQuickRule-INnaX3wV.js","assets/vendor-editor-50h2cCk6.js","assets/vendor-react-64fcanlc.js","assets/wall-dark-DCO0xUUO.webp","assets/wall-light-BYfte2Bi.webp","assets/wallpaper-CEC7gitM.js","index.html"];
// Each language's catalogue and stylesheets in this build, cached only for a language a reader uses. A partial
// language's list holds the reference language's files too, since it loads them.
const LANGUAGES = {"zh-TW":["assets/fonts-tc-D9rvq3k7.css","assets/locale-zh-TW-activity-C02tYxjU.js","assets/locale-zh-TW-core-C6nnuKTr.js","assets/locale-zh-TW-rest-HBXOUdwp.js"],"zh-CN":["assets/fonts-sc-Dyn9aW84.css","assets/locale-zh-CN-activity-BvJgspAI.js","assets/locale-zh-CN-core-BG35Zkp7.js","assets/locale-zh-CN-rest-BZ-h3Qio.js"],"en":["assets/locale-en-activity-BWgFHsAl.js","assets/locale-en-core-BkK7Hp5q.js","assets/locale-en-rest-CtfGua_X.js"]};
// The mock backend's chunk, cached only for a page that runs on it.
const MOCK = ["assets/index-C64f_RWH.js"];
const ROOT = new URL(self.registration.scope);

// A new build takes over on the next online load, including open dashboard tabs.
// Each build records when it was installed, so activation can tell the build it replaces from older ones.
const STAMP = new URL('__installed__', ROOT);
// index.html keeps its name across builds, so it is fetched past the HTTP cache: a caching proxy cannot hand the new
// build an old shell. A file under assets/ is named after its content hash, so the copy the page already loaded through
// the HTTP cache is the same file and is not downloaded again.
const precacheRequest = url => (url.startsWith('assets/') ? url : new Request(url, {cache: 'reload'}));
self.addEventListener('install', event => {
  event.waitUntil(
    caches
      .open(CACHE)
      .then(cache => Promise.all([cache.addAll(PRECACHE.map(precacheRequest)), cache.put(STAMP, new Response(String(Date.now())))]))
      .then(() => self.skipWaiting())
  );
});
// A page loads its catalogue and backend before this worker controls it, so it reports the language it shows and
// whether it runs on the mock, to have them cached.
self.addEventListener('message', event => {
  if (event.data?.build === true) {
    event.ports[0]?.postMessage(BUILD);
    return;
  }
  const lang = event.data?.language;
  const files = [...(typeof lang === 'string' && Object.hasOwn(LANGUAGES, lang) ? LANGUAGES[lang] : []), ...(event.data?.mock === true ? MOCK : [])];
  if (!files.length) return;
  event.waitUntil(caches.open(CACHE).then(cache => Promise.all(files.map(async url => (await cache.match(url, {ignoreVary: true})) ?? cache.add(url)))));
});
// The build just replaced stays: tabs still showing it load their remaining chunks from it until reloaded.
self.addEventListener('activate', event => {
  event.waitUntil(
    (async () => {
      const older = [];
      for (const key of await caches.keys()) {
        if (!key.startsWith(PREFIX) || key === CACHE) continue;
        const stamp = await (await caches.open(key)).match(STAMP);
        older.push({key, installed: stamp ? Number(await stamp.text()) : 0});
      }
      older.sort((a, b) => b.installed - a.installed);
      await Promise.all(older.slice(1).map(({key}) => caches.delete(key)));
      await self.clients.claim();
    })()
  );
});

function hit(response) {
  if (!response) return Response.error();
  const headers = new Headers(response.headers);
  headers.set('x-doona-sw', 'hit');
  return new Response(response.body, {status: response.status, statusText: response.statusText, headers});
}

self.addEventListener('fetch', event => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== 'GET' || url.origin !== ROOT.origin || /\/api(?:\/|$)/.test(url.pathname) || !url.pathname.startsWith(ROOT.pathname)) return;
  if (url.pathname.startsWith(new URL('lite/', ROOT).pathname)) return;
  const navigation = request.mode === 'navigate';
  if (!navigation && !/^(assets|fonts|icons)\//.test(url.pathname.slice(ROOT.pathname.length))) return;
  event.respondWith(
    (async () => {
      const cache = await caches.open(CACHE);
      if (navigation) {
        try {
          return await fetch(request);
        } catch {
          return hit(await cache.match(new URL('index.html', ROOT)));
        }
      }
      // A build file is the same for every requester, so a server's Vary: Origin must not turn a cached copy into a miss.
      const response = (await cache.match(request, {ignoreVary: true})) ?? (await caches.match(request, {ignoreVary: true}));
      if (response) return hit(response);
      const fresh = await fetch(request);
      // A host may answer a missing file with the page; caching that would keep the file missing once it is installed.
      if (fresh.ok && fresh.type === 'basic' && !fresh.redirected && !fresh.headers.get('content-type')?.includes('html'))
        await cache.put(request, fresh.clone()).catch(() => {});
      return fresh;
    })()
  );
});

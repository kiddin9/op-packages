const PREFIX = `doona-shell:${self.registration.scope}:`;
// The page reads the same build from index.html, to tell whether this worker taking it over is a new build.
const BUILD = '4f88c7acb39cb050';
const CACHE = PREFIX + BUILD;
const PRECACHE = ["assets/AddCircle-BzA3huuj.js","assets/AddressMenu-Czu-2GbB.js","assets/AppearanceControls-Ch2NIP8W.js","assets/AreaChart-BqT4bUi5.js","assets/AreaCurve-DzGCv05e.js","assets/BackendConnect-YjKqNzVb.js","assets/CardView-C0ouiOcs.js","assets/ChainFields-qJw5_wmS.js","assets/Checkbox-sCjg1UiQ.js","assets/CheckboxSet-CRolxAV-.js","assets/CodeEditor-CXycKx76.js","assets/ConditionRow-COB1HexE.js","assets/Config-BxbkW2TO.js","assets/Connections-B919OiZS.js","assets/CopyLine-BTlHgkvW.js","assets/Coverage-DidEIKm5.js","assets/DaeCode-CeEV2GWy.js","assets/Delete-ClhGJyU5.js","assets/DeviceScopeDialog-CpnsGxfB.js","assets/Diff-C4XIF4Wo.js","assets/Dns-BL6ORlqH.js","assets/Dns-CsAXSf3H.css","assets/Donut-BLtHyI4j.js","assets/Edit-CFKlGQ-k.js","assets/Editors-B4ciM2fN.css","assets/Editors-bwDtmggo.js","assets/Events-DkM1aJ0w.js","assets/FlagPicker-BSNM_5Yc.js","assets/Flows-CFNotQUH.css","assets/Flows-CvQUAHZC.js","assets/GridList-CfWiIr8t.js","assets/ItemText-Di18_1ab.js","assets/Login-DWacWRRy.js","assets/Logs-DNOLD-Jn.js","assets/ManualFields-Cu0vWVKa.js","assets/MissingData-DVtSWe_h.js","assets/ModeReadOnlyHint-BED_wmvA.js","assets/NodePath-DSFWxmyD.js","assets/Nodes-Dz09mbUJ.css","assets/Nodes-k88JS5ea.js","assets/NumberField-DG502VGP.js","assets/Overview-BlvVlD4Y.js","assets/PageMissing-C5aQ_sjY.js","assets/Policies-X9tMFwzt.js","assets/Rules-BxE_rcoA.js","assets/SaveConfigDialog-kA2pnb0c.js","assets/ScoreTable-BY3oi84v.js","assets/SearchDialog-CXVc749c.js","assets/SearchList-CQ3u85i1.js","assets/SearchSelect-BcNxsqtu.js","assets/Segmented-DPKD_ggT.js","assets/Select-DucRrq-7.js","assets/ServiceRulesDialog-g0RLcKrl.js","assets/Settings-CUoEreoG.css","assets/Settings-DbDogcl0.js","assets/Snippet-BBM1H9F1.js","assets/Sparkline-CMdQV6sS.js","assets/SubscriptionFields-BbKW1VBy.js","assets/Table-C5xFhcRS.js","assets/Tabs-Niru4cNM.js","assets/Tag-ifZlVauH.js","assets/Trace-Xf5hScx2.js","assets/TwemojiCountryFlags-Bymva2JV.woff2","assets/Virtualizer-CPdopY63.js","assets/WallpaperSettings-ebIdeVsS.js","assets/XhttpOptions-Bv_n-nr4.js","assets/_commonjsHelpers-CXUWDbkB.js","assets/activity-Doj_Qb98.js","assets/activity-MFHjuZt0.css","assets/antd-BTVob2XE.css","assets/arco-DnDQV30N.css","assets/array-C0VuvQyb.js","assets/auth-CfxCuz_l.js","assets/catppuccin-CFfx8ddQ.css","assets/deviceAliases-DtGtSlnn.js","assets/diff-C25UP37Y.js","assets/duck-night-CbKHyiul.webp","assets/files-DYu_hH9N.js","assets/flows-BWBpCIkN.js","assets/fonts-C5_wsAqZ.css","assets/geodata-CvcFemyc.js","assets/geodataUpdate-DcAJV1vP.js","assets/glass-BY1czRJg.js","assets/glass-C2pszBnt.css","assets/gorges-dark-FlgXSNn1.webp","assets/gorges-light-DCWkLX37.webp","assets/groupFilters-BfRRndMc.js","assets/impact-B8feJDtJ.css","assets/index-DFnQJ-zW.js","assets/index-DUM-iwa2.js","assets/index-DtT_mrBf.js","assets/index-RbmgpY3O.css","assets/kary-pGa0AxYi.css","assets/labels-BJTrcVHY.js","assets/lake-dark-B_VaUlAe.webp","assets/lake-light-oWll36-V.webp","assets/landing-B35F_slm.js","assets/limitHint-DBfOTUOS.js","assets/logo-obi05X1B.svg","assets/match.worker-B2aIccpg.js","assets/minguo-lTfF5f8Q.css","assets/nav-py8NbyKL.js","assets/nav-qeTwjolM.js","assets/nodes-BFLRAJz5.js","assets/nord-BE7QITf9.css","assets/outbounds-BEHSYvKW.js","assets/paletteSheet-Vc0PGoNW.js","assets/paletteSheets-CWg888Zq.js","assets/pastedUrl-DVyN4JyT.js","assets/policyText-CAI0g4a_.js","assets/probe-eUaeU__0.js","assets/qiangguo-DzPztAUY.css","assets/recorder-BHyqDNp5.js","assets/rule-CDgVw4L1.js","assets/ruleText-DDlZwRkm.js","assets/semi-DGpddBEP.css","assets/square-dark-CG0rwsS1.webp","assets/square-light-OU6dsCf9.webp","assets/subscriptionEntries-CiUO6NSg.js","assets/subscriptions-C0VJTcux.js","assets/taishan-dark-BI3cd4fj.webp","assets/taishan-light-Dip0HmJZ.webp","assets/useBackendForm-gjUmahHu.js","assets/useCopyRecord-DQZRIxcb.js","assets/useDismissed-CfkYsxm4.js","assets/useGridSelectionCheckbox-LF0w79gw.js","assets/useQuickRule-BDh8tAtC.js","assets/vendor-editor-50h2cCk6.js","assets/vendor-react-64fcanlc.js","assets/wall-dark-DCO0xUUO.webp","assets/wall-light-BYfte2Bi.webp","assets/wallpaper-CEC7gitM.js","index.html"];
// Each language's catalogue and stylesheets in this build, cached only for a language a reader uses. A partial
// language's list holds the reference language's files too, since it loads them.
const LANGUAGES = {"zh-TW":["assets/fonts-tc-D9rvq3k7.css","assets/locale-zh-TW-activity-CMXgIVn-.js","assets/locale-zh-TW-core-DbqIKidW.js","assets/locale-zh-TW-rest-D3FJnxrh.js"],"zh-CN":["assets/fonts-sc-Dyn9aW84.css","assets/locale-zh-CN-activity-Fb3Jvjv7.js","assets/locale-zh-CN-core-B2LkGW_G.js","assets/locale-zh-CN-rest-CCeCrJRQ.js"],"en":["assets/locale-en-activity-CHrKn-8p.js","assets/locale-en-core-CY3hk7lq.js","assets/locale-en-rest-K1tHQIPk.js"]};
// The mock backend's chunk, cached only for a page that runs on it.
const MOCK = ["assets/index-6YTdbOOP.js"];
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

const PREFIX = `doona-shell:${self.registration.scope}:`;
// The page reads the same build from index.html, to tell whether this worker taking it over is a new build.
const BUILD = 'e8ce5b71fde746a3';
const CACHE = PREFIX + BUILD;
const PRECACHE = ["assets/AddCircle-KoTN_Lpp.js","assets/AddressMenu-uYnONdTC.js","assets/AppearanceControls-CAr78IRB.js","assets/AreaChart-Cev4N6lL.js","assets/AreaCurve-DzGCv05e.js","assets/BackendConnect-BxXhHgoC.js","assets/CardView-DDJlhehx.js","assets/ChainFields-BrstWLik.js","assets/Checkbox-CZ1bC-bb.js","assets/CheckboxSet-CcVV0XGX.js","assets/CodeEditor-IbOtQ1DY.js","assets/Config-8sThNTAK.js","assets/Connections-BgomNibn.js","assets/CopyLine-Cw5tG0oZ.js","assets/Coverage-kKEVGkEj.js","assets/DaeCode-CeEV2GWy.js","assets/Delete-CBhNgDui.js","assets/Diff-vZXYsskz.js","assets/Dns-CfowUNsi.js","assets/Dns-CsAXSf3H.css","assets/Donut-Dbvzl5Tp.js","assets/Edit-dzx_H7Au.js","assets/Editors-B4ciM2fN.css","assets/Editors-D7c2zHk9.js","assets/Events-4poNmhSu.js","assets/FlagPicker-B2K9CCcE.js","assets/Flows-CFNotQUH.css","assets/Flows-D374cex8.js","assets/GridList-CfREZs7H.js","assets/ItemText-CDhpibwG.js","assets/Login-pA9ZqXxG.js","assets/Logs-CmqIWkg6.js","assets/ManualFields-Bq-9QAeJ.js","assets/MissingData-CnlHcJo2.js","assets/ModeReadOnlyHint-nBdB4wW1.js","assets/NodePath-Df5c2ehw.js","assets/Nodes-02lyPeg0.js","assets/Nodes-Dz09mbUJ.css","assets/NumberField-DfuK-q7L.js","assets/Overview-Cbt1XFnd.js","assets/PageMissing-A0MkFPi_.js","assets/Policies-DJ1PRJA5.js","assets/Rules-BxpqiVSS.js","assets/SaveConfigDialog-CQA1lznT.js","assets/ScoreTable-DcrbcAqb.js","assets/SearchDialog-BEIxWFvj.js","assets/SearchList-BOTNLKIe.js","assets/SearchSelect-Cd9Uj12z.js","assets/Segmented-CzE6vYWZ.js","assets/Select-BmgAdLEp.js","assets/Settings-BVpmQMTB.css","assets/Settings-DDPLGZ9y.js","assets/Snippet-BBM1H9F1.js","assets/Sparkline-DfYra3iN.js","assets/SubscriptionFields--cF4a_32.js","assets/Table-Ce0DRQnU.js","assets/Tabs-CE1Iy6pi.js","assets/Tag-EjJLIrqX.js","assets/Trace-B5xGuB-H.js","assets/TwemojiCountryFlags-Bymva2JV.woff2","assets/Virtualizer-GRc2KrdF.js","assets/WallpaperSettings-C6sfdOxg.js","assets/XhttpOptions-S5a2ZWBa.js","assets/_commonjsHelpers-CXUWDbkB.js","assets/activity-MFHjuZt0.css","assets/activity-SQKMjevn.js","assets/antd-BTVob2XE.css","assets/arco-DnDQV30N.css","assets/array-C0VuvQyb.js","assets/auth-DgkajQNr.js","assets/catppuccin-CFfx8ddQ.css","assets/deviceAliases-BBUMwiIS.js","assets/diff-C25UP37Y.js","assets/duck-night-CbKHyiul.webp","assets/files-DYu_hH9N.js","assets/flows-5lDaJYWI.js","assets/fonts-C5_wsAqZ.css","assets/geodata-CvcFemyc.js","assets/geodataUpdate-Dq_FIDC5.js","assets/glass-CqM8ZcXO.css","assets/glass-CtBuKJYE.js","assets/gorges-dark-FlgXSNn1.webp","assets/gorges-light-DCWkLX37.webp","assets/groupFilters-CqMhJ7VZ.js","assets/halloween-Dfny7j3b.js","assets/halloween-e3DfiasY.css","assets/impact-B8feJDtJ.css","assets/index-BzzW1No6.js","assets/index-CF5om5bW.css","assets/index-DUM-iwa2.js","assets/index-GHUQ4s4z.js","assets/kary-pGa0AxYi.css","assets/labels-BJTrcVHY.js","assets/lake-dark-B_VaUlAe.webp","assets/lake-light-oWll36-V.webp","assets/landing-CsST6tqv.js","assets/lens-BMneTJKP.js","assets/limitHint-DJgFibJj.js","assets/logo-CKC46m8V.svg","assets/logo-obi05X1B.svg","assets/match.worker-B2aIccpg.js","assets/nav-DSVRwTME.js","assets/nav-keon3N-l.js","assets/nodes-D2JCewZn.js","assets/nord-BE7QITf9.css","assets/outbounds-pN4WgmJy.js","assets/paletteSheet-Vc0PGoNW.js","assets/paletteSheets-CCslFGCO.js","assets/probe-CuVW4Lfe.js","assets/qiangguo-DzPztAUY.css","assets/recorder-BHyqDNp5.js","assets/rule-CyuLTCj5.js","assets/semi-DGpddBEP.css","assets/square-dark-CG0rwsS1.webp","assets/square-light-OU6dsCf9.webp","assets/subscriptionEntries-BZMUdRUk.js","assets/taishan-dark-BI3cd4fj.webp","assets/taishan-light-Dip0HmJZ.webp","assets/useBackendForm-D25u1dbG.js","assets/useCopyRecord-CFAucLBP.js","assets/useDismissed-u_O4vaDX.js","assets/useGridSelectionCheckbox-DM6aqzbg.js","assets/useQuickRule-Bc7M0LFi.js","assets/vendor-editor-50h2cCk6.js","assets/vendor-react-64fcanlc.js","assets/wall-dark-DCO0xUUO.webp","assets/wall-light-BYfte2Bi.webp","assets/wallpaper-CEC7gitM.js","index.html"];
// Each language's catalogue and stylesheets in this build, cached only for a language a reader uses. A partial
// language's list holds the reference language's files too, since it loads them.
const LANGUAGES = {"zh-TW":["assets/fonts-tc-D9rvq3k7.css","assets/locale-zh-TW-activity-C02tYxjU.js","assets/locale-zh-TW-core-C6nnuKTr.js","assets/locale-zh-TW-rest-CWum1GoR.js"],"zh-CN":["assets/fonts-sc-Dyn9aW84.css","assets/locale-zh-CN-activity-BvJgspAI.js","assets/locale-zh-CN-core-BG35Zkp7.js","assets/locale-zh-CN-rest-D7uj4CKR.js"],"en":["assets/locale-en-activity-BWgFHsAl.js","assets/locale-en-core-BkK7Hp5q.js","assets/locale-en-rest-Dto9PbAY.js"]};
// The mock backend's chunk, cached only for a page that runs on it.
const MOCK = ["assets/index-CE1FcDG_.js"];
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

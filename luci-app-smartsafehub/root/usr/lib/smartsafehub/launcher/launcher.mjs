// SPDX-License-Identifier: GPL-3.0-or-later
// Local-only progressive enhancement. No network APIs, remote scripts or HTML interpolation.
const translations = {
  ko: {installationStatus:'설치 상태',allApps:'전체 앱',installedApps:'설치된 앱',uninstalledApps:'미설치 앱',installed:'설치됨',uninstalled:'미설치',unavailable:'확인 필요',installGuide:'설치 안내',repairGuide:'앱 관리',openAdmin:'관리 화면 열기',adminRequired:'관리자 전용',installHint:'새 앱 설치는 공유기 관리자 화면에서 할 수 있어요.',language:'언어',theme:'테마 전환',share:'공유',eyebrow:'YOUR PERSONAL APP SPACE',hero:'일상을 더 즐겁게.',heroDesc:'게임부터 유용한 도구까지, 우리 집에서 만나는 작은 즐거움.',connected:'SmartSafeHub 연결됨',myApps:'앱 둘러보기',libraryDesc:'설치된 앱을 실행하거나 새로운 앱을 찾아보세요.',search:'앱 검색',sort:'정렬',defaultSort:'기본 순서',nameSort:'이름순',recentSort:'최근 실행순',favoriteSort:'즐겨찾기 우선',all:'전체',favorites:'즐겨찾기',recents:'최근 실행',entertainment:'게임',utilities:'유용한 도구',network:'네트워크',security:'보안',smart_home:'스마트홈',other:'기타',launch:'실행하기',noApps:'열 수 있는 앱이 없습니다.',noAppsHelp:'공유기 관리 화면의 Apps에서 앱을 설치하거나 앱 목록을 새로고침해 주세요.',noResults:'표시할 앱이 없습니다.',noResultsHelp:'다른 검색어나 필터를 선택해 주세요.',showAll:'모든 앱 보기',bookmark:'언제든 다시 찾아오세요.',bookmarkHelp:'이 페이지를 즐겨찾기에 추가하면 더 쉽게 이용할 수 있어요.',shareTitle:'우리 집 앱 공유하기',shareHelp:'SmartSafeHub 네트워크에 연결한 뒤 카메라로 QR 코드를 스캔하세요.',address:'접속 주소',copy:'주소 복사',copied:'주소를 복사했어요.',copyManual:'선택된 주소를 직접 복사해 주세요.',close:'닫기',addFavorite:'즐겨찾기에 추가',removeFavorite:'즐겨찾기에서 제거',count:(n,total)=>`${n} / ${total}개의 앱`},
  en: {installationStatus:'Installation status',allApps:'All apps',installedApps:'Installed',uninstalledApps:'Not installed',installed:'Installed',uninstalled:'Not installed',unavailable:'Needs attention',installGuide:'How to install',repairGuide:'Manage app',openAdmin:'Open admin page',adminRequired:'Admin only',installHint:'Install new apps in the router’s administrator interface.',language:'Language',theme:'Switch theme',share:'Share',eyebrow:'YOUR PERSONAL APP SPACE',hero:'Make everyday more fun.',heroDesc:'From games to useful tools, discover a little joy at home.',connected:'Connected to SmartSafeHub',myApps:'Explore apps',libraryDesc:'Open installed apps or discover new ones.',search:'Search apps',sort:'Sort',defaultSort:'Default order',nameSort:'Name',recentSort:'Recent first',favoriteSort:'Favorites first',all:'All',favorites:'Favorites',recents:'Recent',entertainment:'Games',utilities:'Utilities',network:'Network',security:'Security',smart_home:'Smart home',other:'Other',launch:'Open app',noApps:'No apps available.',noAppsHelp:'Install apps or refresh the app list in the router’s Apps menu.',noResults:'No matching apps.',noResultsHelp:'Try a different search or filter.',showAll:'Show all apps',bookmark:'Come back anytime.',bookmarkHelp:'Bookmark this page to find your apps again easily.',shareTitle:'Share your apps',shareHelp:'Connect to the SmartSafeHub network and scan this QR code with your camera.',address:'App address',copy:'Copy address',copied:'Address copied.',copyManual:'Copy the selected address manually.',close:'Close',addFavorite:'Add to favorites',removeFavorite:'Remove from favorites',count:(n,total)=>`${n} of ${total} apps`},
  ja: {installationStatus:'インストール状態',allApps:'すべて',installedApps:'インストール済み',uninstalledApps:'未インストール',installed:'インストール済み',uninstalled:'未インストール',unavailable:'要確認',installGuide:'インストール案内',repairGuide:'アプリ管理',openAdmin:'管理画面を開く',adminRequired:'管理者専用',installHint:'新しいアプリはルーターの管理画面からインストールできます。',language:'言語',theme:'テーマ切替',share:'共有',eyebrow:'YOUR PERSONAL APP SPACE',hero:'毎日をもっと楽しく。',heroDesc:'ゲームから便利なツールまで、おうちで楽しめるアプリ。',connected:'SmartSafeHub に接続済み',myApps:'アプリを探す',libraryDesc:'インストール済みのアプリや新しいアプリを探せます。',search:'アプリを検索',sort:'並べ替え',defaultSort:'標準',nameSort:'名前順',recentSort:'最近使った順',favoriteSort:'お気に入り優先',all:'すべて',favorites:'お気に入り',recents:'最近使ったアプリ',entertainment:'ゲーム',utilities:'便利なツール',network:'ネットワーク',security:'セキュリティ',smart_home:'スマートホーム',other:'その他',launch:'アプリを開く',noApps:'利用できるアプリがありません。',noAppsHelp:'ルーターの Apps メニューでアプリをインストールするか、一覧を更新してください。',noResults:'該当するアプリがありません。',noResultsHelp:'検索条件やフィルターを変更してください。',showAll:'すべてのアプリを表示',bookmark:'いつでもまた開けます。',bookmarkHelp:'このページをブックマークすると便利です。',shareTitle:'アプリを共有',shareHelp:'SmartSafeHub のネットワークに接続し、カメラで QR コードを読み取ってください。',address:'接続先',copy:'アドレスをコピー',copied:'コピーしました。',copyManual:'選択されたアドレスを手動でコピーしてください。',close:'閉じる',addFavorite:'お気に入りに追加',removeFavorite:'お気に入りから削除',count:(n,total)=>`${total} 件中 ${n} 件`},
};
const languageFlags = {ko:'🇰🇷', en:'🇺🇸', ja:'🇯🇵'};
const validId = id => typeof id === 'string' && /^[a-z0-9](?:[a-z0-9-]{0,78}[a-z0-9])?$/.test(id);
export function normalizeState(value, ids, fallbackLanguage='ko') {
  const allowed = new Set(ids);
  const list = data => [...new Set(Array.isArray(data) ? data.slice(0,100).filter(id=>validId(id)&&allowed.has(id)) : [])];
  const v = value && typeof value==='object' ? value : {};
  return {language:Object.hasOwn(translations,v.language)?v.language:(Object.hasOwn(translations,fallbackLanguage)?fallbackLanguage:'ko'),theme:['light','dark'].includes(v.theme)?v.theme:null,sort:['default','name','recent','favorite'].includes(v.sort)?v.sort:'default',favorites:list(v.favorites),recent:list(v.recent).slice(0,20)};
}
const appStatus = app => app.status || 'installed';
export function selectApps(apps,state,filter,query,statusFilter='all') {
  const needle = query.trim().toLocaleLowerCase(state.language);
  const match = apps.filter(a => (statusFilter==='all'||(statusFilter==='installed'?appStatus(a)!=='uninstalled':appStatus(a)==='uninstalled')) && (filter==='all'||(filter==='favorite'?state.favorites.includes(a.id):filter==='recent'?appStatus(a)==='installed'&&state.recent.includes(a.id):a.category===filter)) && (!needle || `${a.name} ${a.description} ${a.id} ${translations[state.language][a.category]||''}`.toLocaleLowerCase(state.language).includes(needle)));
  const rank = id => {const i=state.recent.indexOf(id);return i<0?Infinity:i;};
  const sort = filter==='recent'&&state.sort==='default'?'recent':state.sort;
  return match.sort((a,b)=>sort==='name'?a.name.localeCompare(b.name,state.language)||a.index-b.index:sort==='recent'?(rank(a.id)-rank(b.id)||a.index-b.index):sort==='favorite'?(Number(state.favorites.includes(b.id))-Number(state.favorites.includes(a.id))||a.index-b.index):(Number(appStatus(a)!=='installed')-Number(appStatus(b)!=='installed')||a.index-b.index));
}
export function recordRecent(state,id) {
  if (!validId(id)) return;
  state.recent=[id,...state.recent.filter(item=>item!==id)].slice(0,20);
}
// Keep the local tile visible until the remote image has actually loaded.
export function bindOfficialIcon(img) {
  const frame=img.closest('.icon-frame');
  if(!frame)return;
  const show=()=>{if(img.naturalWidth>0){img.hidden=false;frame.classList.add('has-official');}};
  const hide=()=>{img.hidden=true;frame.classList.remove('has-official');};
  img.addEventListener('load',show);
  img.addEventListener('error',hide);
  if(img.complete){if(img.naturalWidth>0)show();else hide();}
}
export function initLauncher(doc=document) {
  const get = id=>doc.getElementById(id);
  const cards=Array.from(doc.querySelectorAll('.app-card')).map((el,index)=>({el,index,id:el.dataset.id,category:el.dataset.category,status:el.dataset.status,name:el.querySelector('.app-name').textContent,description:el.querySelector('.description').textContent}));
  const key='smartsafehub.launcher.v1';
  const ids=cards.map(a=>a.id);
  let raw;
  try {raw=JSON.parse(localStorage.getItem(key)||'null');} catch {raw=null;}
  const state=normalizeState(raw,ids,(navigator.language||'ko').split('-')[0]);
  let filter='all', statusFilter='all';
  state.recent=state.recent.filter(id=>cards.some(a=>a.id===id&&a.status==='installed'));
  const save=()=>{try{localStorage.setItem(key,JSON.stringify(state));}catch{/* browsing/storage restrictions must not prevent app launch */}};
  const t=()=>translations[state.language];
  function applyTheme(){if(state.theme) doc.documentElement.dataset.theme=state.theme;else delete doc.documentElement.dataset.theme;get('theme').querySelector('span').textContent=(state.theme|| (matchMedia('(prefers-color-scheme:dark)').matches?'dark':'light'))==='dark'?'☀︎':'☾';}
  function render(){
    const matched=selectApps(cards,state,filter,get('search').value,statusFilter),visible=new Set(matched.map(a=>a.id));
    for (const app of cards){app.el.hidden=!visible.has(app.id);const button=app.el.querySelector('.favorite');const active=state.favorites.includes(app.id);button.setAttribute('aria-pressed',String(active));button.setAttribute('aria-label',`${app.name}: ${active?t().removeFavorite:t().addFavorite}`);button.querySelector('span').textContent=active?'★':'☆';}
    const grid=get('apps');const ordered=[...matched,...cards.filter(a=>!visible.has(a.id))];
    // Avoid moving focused nodes when order is unchanged.
    if(ordered.some((a,i)=>grid.children[i]!==a.el)) {const active=doc.activeElement;for(const app of ordered)grid.append(app.el);if(active?.isConnected && !active.closest('[hidden]'))active.focus({preventScroll:true});}
    get('app-count').textContent=t().count(matched.length,cards.length);
    get('no-results').hidden=cards.length===0||matched.length!==0;
    for(const button of doc.querySelectorAll('[data-filter]'))button.setAttribute('aria-pressed',String(button.dataset.filter===filter));
    for(const button of doc.querySelectorAll('[data-status-filter]'))button.setAttribute('aria-pressed',String(button.dataset.statusFilter===statusFilter));
  }
  function applyLanguage(){
    doc.documentElement.lang=state.language;get('language').value=state.language;
    get('language-flag').textContent=languageFlags[state.language];
    get('share').setAttribute('aria-label',t().share);
    for(const el of doc.querySelectorAll('[data-i18n]')){const value=t()[el.dataset.i18n];if(typeof value==='string')el.textContent=value;}
    get('search').placeholder=t().search;get('search').setAttribute('aria-label',t().search);get('theme').setAttribute('aria-label',t().theme);get('close-share').setAttribute('aria-label',t().close);
    // Catalog names and summaries are authoritative; only launcher UI is localized.
    for(const app of cards)app.el.querySelector('.category').textContent=t()[app.category]||t().other;
    render();
  }
  for(const app of cards){const button=app.el.querySelector('.favorite');button.hidden=false;button.addEventListener('click',()=>{state.favorites=state.favorites.includes(app.id)?state.favorites.filter(id=>id!==app.id):[app.id,...state.favorites];save();render();if(app.el.hidden)get('filters').querySelector('[aria-pressed=true]')?.focus();});
    const link=app.el.querySelector('.app');const opened=()=>{if(app.status==='installed'){recordRecent(state,app.id);save();}};link.addEventListener('click',opened);link.addEventListener('auxclick',event=>{if(event.button===1)opened();});
    const img=app.el.querySelector('.official-icon');if(img)bindOfficialIcon(img);
  }
  for(const id of ['preferences','library-tools','filters','status-filters'])get(id).hidden=false;
  for(const button of doc.querySelectorAll('[data-filter]')){const category=button.dataset.filter;if(!['all','favorite','recent'].includes(category)&&!cards.some(a=>a.category===category))button.hidden=true;button.addEventListener('click',()=>{filter=category;render();});}
  for(const button of doc.querySelectorAll('[data-status-filter]'))button.addEventListener('click',()=>{statusFilter=button.dataset.statusFilter;render();});
  const separator=doc.querySelector('.filter-divider');if(!cards.length)separator.hidden=true;
  get('search').addEventListener('input',render);get('sort').value=state.sort;get('sort').addEventListener('change',()=>{state.sort=get('sort').value;save();render();});get('reset').addEventListener('click',()=>{filter='all';statusFilter='all';get('search').value='';render();get('search').focus();});
  get('language').addEventListener('change',()=>{state.language=get('language').value;save();applyLanguage();});
  get('theme').addEventListener('click',()=>{const current=state.theme||(matchMedia('(prefers-color-scheme:dark)').matches?'dark':'light');state.theme=current==='dark'?'light':'dark';save();applyTheme();});
  const dialog=get('share-dialog');get('share').addEventListener('click',()=>{get('copy-status').textContent='';dialog.showModal();});get('close-share').addEventListener('click',()=>dialog.close());dialog.addEventListener('click',event=>{if(event.target===dialog){const r=dialog.getBoundingClientRect();if(event.clientX<r.left||event.clientX>r.right||event.clientY<r.top||event.clientY>r.bottom)dialog.close();}});
  get('copy').addEventListener('click',async()=>{const input=get('share-url');let ok=false;try{if(navigator.clipboard&&window.isSecureContext){await navigator.clipboard.writeText(input.value);ok=true;}else{input.focus();input.select();ok=doc.execCommand('copy');}}catch{/* HTTP or browser permissions */}if(!ok){input.focus();input.select();}get('copy-status').textContent=ok?t().copied:t().copyManual;});
  applyTheme();applyLanguage();save();
  // A back/forward cache restore needs to reflect the most recent launch.
  window.addEventListener('pageshow',event=>{if(event.persisted)render();});
}
if(typeof document!=='undefined')initLauncher();

// SPDX-License-Identifier: GPL-3.0-or-later
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {normalizeState, selectApps, recordRecent, initLauncher, bindOfficialIcon} from '../../root/usr/lib/smartsafehub/launcher/launcher.mjs';
const apps=[{id:'retro-arcade',name:'Retro Arcade',description:'Classic games',category:'entertainment',index:0},{id:'image-studio',name:'Image Studio',description:'Edit photos',category:'utilities',index:1},{id:'sudoku',name:'Sudoku',description:'Number puzzle',category:'entertainment',index:2}];
const ids=apps.map(a=>a.id);
const initial=()=>normalizeState(null,ids,'en');
test('stored preferences are typed, bounded, de-duplicated and pruned to installed apps',()=>{
  assert.deepEqual(normalizeState({language:'constructor',theme:'javascript:',sort:'bad',favorites:['sudoku','sudoku','missing',3],recent:['retro-arcade','../admin','image-studio']},ids,'ja'),{language:'ja',theme:null,sort:'default',favorites:['sudoku'],recent:['retro-arcade','image-studio']});
  assert.deepEqual(normalizeState({language:'en',theme:'dark',sort:'favorite'},ids),{language:'en',theme:'dark',sort:'favorite',favorites:[],recent:[]});
});
test('search matches name, description, id and translated category; filters combine with search',()=>{
  const s=initial();
  assert.deepEqual(selectApps(apps,s,'all',' EDIT ').map(a=>a.id),['image-studio']);
  assert.deepEqual(selectApps(apps,s,'entertainment','edit'),[]);
  assert.deepEqual(selectApps(apps,s,'all','games').map(a=>a.id),['retro-arcade','sudoku']);
  assert.deepEqual(selectApps(apps,s,'all','retro-arcade').map(a=>a.id),['retro-arcade']);
  assert.deepEqual(selectApps(apps,s,'all','nothing'),[]);
});
test('favorites, recent ordering, name sorting and reset to catalog order',()=>{
  const s=initial();s.favorites=['sudoku'];
  recordRecent(s,'retro-arcade');recordRecent(s,'image-studio');recordRecent(s,'retro-arcade');recordRecent(s,'../admin');
  assert.deepEqual(s.recent,['retro-arcade','image-studio']);
  assert.deepEqual(selectApps(apps,s,'favorite','').map(a=>a.id),['sudoku']);
  assert.deepEqual(selectApps(apps,s,'recent','').map(a=>a.id),['retro-arcade','image-studio']);
  s.sort='name';assert.deepEqual(selectApps(apps,s,'all','').map(a=>a.id),['image-studio','retro-arcade','sudoku']);
  s.sort='favorite';assert.deepEqual(selectApps(apps,s,'all','').map(a=>a.id),['sudoku','retro-arcade','image-studio']);
  s.sort='recent';assert.deepEqual(selectApps(apps,s,'all','').map(a=>a.id),['retro-arcade','image-studio','sudoku']);
  s.sort='default';assert.deepEqual(selectApps(apps,s,'all','').map(a=>a.id),ids);
  assert.deepEqual(apps.map(a=>a.id),ids,'do not mutate the original catalog order');
  for(let i=0;i<30;i++)recordRecent(s,`app-${i}`);
  assert.equal(s.recent.length,20);assert.equal(s.recent[0],'app-29');
});
test('launcher assets use only the LAN CGI, with no remote scripts or network APIs',()=>{
  const asset=name=>readFileSync(new URL(`../../root/usr/lib/smartsafehub/launcher/${name}`,import.meta.url),'utf8');
  const html=asset('page-start.html')+asset('page-end.html');
  assert.ok(html.includes('value="http://apps.smartsafehub.com/"'));
  for(const match of html.matchAll(/(?:src|href)="([^"]+)"/g))assert.match(match[1],/^\/cgi-bin\/smartsafehub-app-launcher\/(?:style\.css|launcher\.mjs|qr\.svg)$/);
  assert.doesNotMatch(asset('launcher.mjs'),/\b(?:fetch|XMLHttpRequest|WebSocket|eval)\s*\(|\.innerHTML\s*=/);
  assert.doesNotMatch(asset('style.css'),/@import|url\s*\(/);
  assert.match(asset('style.css'),/prefers-reduced-motion/);
});

test('installation status combines with categories, search and favorites; recent includes only runnable apps',()=>{
  const catalog=[{...apps[0],status:'uninstalled'},{...apps[1],status:'installed'},{...apps[2],status:'unavailable'}];
  const s=initial();s.favorites=['retro-arcade','sudoku'];s.recent=['retro-arcade','sudoku','image-studio'];
  const ids=(filter='all',query='',status='all')=>selectApps(catalog,s,filter,query,status).map(a=>a.id);
  assert.deepEqual(ids(),['image-studio','retro-arcade','sudoku']);
  assert.deepEqual(ids('all','','installed'),['image-studio','sudoku']);
  assert.deepEqual(ids('all','','uninstalled'),['retro-arcade']);
  assert.deepEqual(ids('entertainment','retro','uninstalled'),['retro-arcade']);
  assert.deepEqual(ids('entertainment','retro','installed'),[]);
  assert.deepEqual(ids('favorite','','uninstalled'),['retro-arcade']);
  assert.deepEqual(ids('recent'),['image-studio']);
  assert.deepEqual(ids('recent','','uninstalled'),[]);
});

test('reviewed management apps share the library filters and recent ordering',()=>{
  const catalog=[...apps,{id:'jarbis',name:'Jarbis',description:'Smart home',category:'smart_home',status:'installed',index:3},{id:'travelmate',name:'Travelmate',description:'Wi-Fi',category:'network',status:'uninstalled',index:4}];
  const state=normalizeState({recent:['jarbis','travelmate'],favorites:['travelmate']},catalog.map(a=>a.id),'en');
  assert.deepEqual(selectApps(catalog,state,'smart_home','','installed').map(a=>a.id),['jarbis']);
  assert.deepEqual(selectApps(catalog,state,'network','travel','uninstalled').map(a=>a.id),['travelmate']);
  assert.deepEqual(selectApps(catalog,state,'favorite','','uninstalled').map(a=>a.id),['travelmate']);
  assert.deepEqual(selectApps(catalog,state,'recent','').map(a=>a.id),['jarbis']);
});


test('known app names and summaries remain authoritative when the launcher language changes',()=>{
  // Lightweight DOM fixture: exercise the real initializer and language/search
  // event handlers rather than just testing the input data or a static string.
  const element=(textContent='')=>({textContent,value:'',dataset:{},children:[],listeners:{},attributes:{},hidden:false,
    setAttribute(k,v){this.attributes[k]=v;},addEventListener(k,fn){this.listeners[k]=fn;},
    querySelector(){return null;},append(child){this.children=this.children.filter(x=>x!==child);this.children.push(child);}});
  const name=element('ArcDrop from Hub'), summary=element('Updated Hub summary & details'), category=element('유용한 도구');
  const favorite=element(), star=element(), link=element();favorite.querySelector=()=>star;
  const card=element();card.dataset={id:'arcdrop',category:'utilities',status:'installed'};
  const parts={'.app-name':name,'.description':summary,'.category':category,'.favorite':favorite,'.app':link};
  card.querySelector=selector=>parts[selector]||null;
  const nodes=new Map();const get=id=>{if(!nodes.has(id))nodes.set(id,element());return nodes.get(id);};
  get('apps').children=[card];get('theme').querySelector=()=>element();
  const separator=element(), doc={getElementById:get,documentElement:element(),querySelector:()=>separator,
    querySelectorAll:selector=>selector==='.app-card'?[card]:[]};
  const globals={localStorage:{getItem:()=>null,setItem(){}},navigator:{language:'ko'},matchMedia:()=>({matches:false}),window:{addEventListener(){}}};
  const saved=Object.fromEntries(Object.keys(globals).map(k=>[k,Object.getOwnPropertyDescriptor(globalThis,k)]));
  try{
    for(const [k,v] of Object.entries(globals))Object.defineProperty(globalThis,k,{value:v,configurable:true,writable:true});
    initLauncher(doc);
    for(const [language,label] of [['ko','유용한 도구'],['en','Utilities'],['ja','便利なツール']]){
      get('language').value=language;get('language').listeners.change();
      assert.equal(name.textContent,'ArcDrop from Hub');
      assert.equal(summary.textContent,'Updated Hub summary & details');
      assert.equal(category.textContent,label);
      assert.equal(get('language-flag').textContent, {ko:'🇰🇷', en:'🇺🇸', ja:'🇯🇵'}[language]);
      assert.equal(get('share').attributes['aria-label'], {ko:'공유', en:'Share', ja:'共有'}[language]);
      get('search').value='Updated Hub summary';get('search').listeners.input();assert.equal(card.hidden,false);
      get('search').value='no match';get('search').listeners.input();assert.equal(card.hidden,true);
      get('search').value='';
    }
  }finally{for(const [k,d] of Object.entries(saved)){if(d)Object.defineProperty(globalThis,k,d);else delete globalThis[k];}}
});


test('sort keeps the native select with a single inset, non-interactive chevron',()=>{
  const asset=name=>readFileSync(new URL(`../../root/usr/lib/smartsafehub/launcher/${name}`,import.meta.url),'utf8');
  const html=asset('page-start.html'), css=asset('style.css');
  assert.match(html,/<label[^>]*for="sort"[^>]*>.*?<\/label><span class="sort-control"><select id="sort">/);
  assert.match(html,/<\/select><svg class="sort-chevron"[^>]*aria-hidden="true"[^>]*focusable="false"/);
  assert.equal((html.match(/class="sort-chevron"/g)||[]).length,1);
  assert.match(css,/\.library-tools \.sort-control select\{[^}]*appearance:none[^}]*padding-right:40px/);
  assert.match(css,/\.sort-chevron\{[^}]*right:14px[^}]*pointer-events:none/);
  assert.doesNotMatch(css,/\.library-tools select\{max-width:48%/);
});


test('launcher brand uses the original router Apps outline, not a custom four-square mark',()=>{
  const icons=readFileSync(new URL('../../frontend/src/components/Icons.tsx',import.meta.url),'utf8');
  const html=readFileSync(new URL('../../root/usr/lib/smartsafehub/launcher/page-start.html',import.meta.url),'utf8');
  const admin=icons.match(/export function AppsIcon\(props: IconProps\) \{[\s\S]*?<IconBase \{\.\.\.props\}>([\s\S]*?)<\/IconBase>/);
  const launcher=html.match(/<span class="brand-mark" aria-hidden="true"><svg([^>]*)>([\s\S]*?)<\/svg>/);
  assert.ok(admin && launcher);
  const normalize=svg=>svg.replace(/>\s+</g,'><').replace(/\s+\/>/g,'/>').trim();
  assert.equal(normalize(launcher[2]),normalize(admin[1]));
  assert.match(launcher[1],/viewBox="0 0 24 24"/);
  assert.match(launcher[1],/fill="none"/);
  assert.match(launcher[1],/stroke="currentColor"/);
  assert.match(launcher[1],/stroke-width="1.8"/);
  assert.match(launcher[1],/stroke-linecap="round"/);
  assert.match(launcher[1],/stroke-linejoin="round"/);
});

test('official Hub icons use a clipped tile with no mobile padding or extra border',()=>{
  const css=readFileSync(new URL('../../root/usr/lib/smartsafehub/launcher/style.css',import.meta.url),'utf8');
  const cgi=readFileSync(new URL('../../root/www/cgi-bin/smartsafehub-app-launcher',import.meta.url),'utf8');
  assert.match(css,/\.icon-frame\{[^}]*border-radius:25%[^}]*overflow:hidden/);
  assert.match(css,/\.official-icon\{[^}]*object-fit:cover[^}]*border:0[^}]*transform:scale\(1\.12\)/);
  assert.match(css,/\.icon-frame\.has-official \.app-icon\{visibility:hidden\}/);
  assert.match(css,/\.art\{height:64px;width:64px;background:none/);
  assert.match(cgi,/<div class="art"><div class="icon-frame"><span class="app-icon"/);
  assert.match(cgi,/\[ -z "\$official_icon" \] \|\| printf '<img class="official-icon"/);
});

test('official icon switches only after success and restores fallback on error',()=>{
  const image=(complete,naturalWidth)=>{
    const classes=new Set(), listeners={};
    const img={complete,naturalWidth,hidden:false,closest:()=>({classList:{
      add:k=>classes.add(k),remove:k=>classes.delete(k)}}),addEventListener:(k,v)=>listeners[k]=v};
    bindOfficialIcon(img);
    return {img,classes,listeners};
  };
  const pending=image(false,0);
  assert.equal(pending.classes.has('has-official'),false);
  pending.img.naturalWidth=512;pending.listeners.load();
  assert.equal(pending.classes.has('has-official'),true);
  pending.listeners.error();
  assert.equal(pending.classes.has('has-official'),false);
  assert.equal(pending.img.hidden,true);
  assert.equal(image(true,512).classes.has('has-official'),true);
  const broken=image(true,0);
  assert.equal(broken.classes.has('has-official'),false);
  assert.equal(broken.img.hidden,true);
});

test('theme toggle uses the router console SVG outlines',()=>{
  const icons=readFileSync(new URL('../../frontend/src/components/Icons.tsx',import.meta.url),'utf8');
  const html=readFileSync(new URL('../../root/usr/lib/smartsafehub/launcher/page-start.html',import.meta.url),'utf8');
  const normalize=svg=>svg.replace(/>\s+</g,'><').replace(/\s+\/>/g,'/>').trim();
  for(const name of ['Sun','Moon']){
    const admin=icons.split(`export function ${name}Icon(`)[1].match(/<IconBase \{\.\.\.props\}>([\s\S]*?)<\/IconBase>/);
    const launcher=html.match(new RegExp(`<svg class="theme-${name.toLowerCase()}"([^>]*)>([\\s\\S]*?)</svg>`));
    assert.ok(admin && launcher);
    assert.equal(normalize(launcher[2]),normalize(admin[1]));
    assert.match(launcher[1],/stroke="currentColor"/);
    assert.match(launcher[1],/aria-hidden="true"/);
  }
});


test('discovery view, category, install status and search intersect independently',()=>{
  const catalog=[{...apps[0],status:'installed'},{...apps[1],status:'uninstalled'},
    {...apps[2],status:'unavailable'}];
  const state=normalizeState({favorites:['retro-arcade','image-studio'],recent:['retro-arcade']},ids,'en');
  assert.deepEqual(selectApps(catalog,state,'favorite','','uninstalled','utilities').map(a=>a.id),['image-studio']);
  assert.deepEqual(selectApps(catalog,state,'favorite','','installed','utilities'),[]);
  assert.deepEqual(selectApps(catalog,state,'recent','classic','installed','entertainment').map(a=>a.id),['retro-arcade']);
  assert.deepEqual(selectApps(catalog,state,'all','','installed','entertainment').map(a=>a.id),['retro-arcade','sudoku']);
  assert.deepEqual(selectApps(catalog,state,'all','edit','all','entertainment'),[]);
});

/* Vizuální výběr předmětů: dialog "Dát předměty" a editor výbav (stejná komponenta).
   Mřížka je virtuální (v DOM je jen to, co je vidět), ikony se načítají líně. Závisí na kc.js a admin.js (cmd, PLY, TEAMS). */
const IT={list:null,by:new Map()};
const nz=s=>String(s||'').normalize('NFD').replace(/[̀-ͯ]/g,'').toLowerCase();
const CZ={diamant:'diamond',mec:'sword',krumpac:'pickaxe',sekera:'axe',lopata:'shovel',motyka:'hoe',zelezo:'iron',zelezny:'iron',zlato:'gold',zlaty:'gold',drevo:'wood planks',dreveny:'wooden',kamen:'stone cobblestone',kamenny:'stone',jablko:'apple',chleb:'bread',maso:'beef porkchop steak',brneni:'armor chestplate',helma:'helmet',boty:'boots',nohavice:'leggings',luk:'bow',sip:'arrow',uhli:'coal',smaragd:'emerald',pochoden:'torch',postel:'bed',truhla:'chest',vejce:'egg',vedro:'bucket',nuzky:'shears',stit:'shield',kniha:'book',pisek:'sand',sklo:'glass',vlna:'wool',cerveny:'red',modry:'blue',zeleny:'green',zluty:'yellow',cerny:'black',bily:'white',ohen:'fire flint',mrkev:'carrot',brambora:'potato',ryba:'fish',kure:'chicken',kost:'bone',nit:'string',pero:'feather',zrni:'seeds',psenice:'wheat',dvere:'door',zebrik:'ladder',plot:'fence',schody:'stairs',cihla:'brick',ruda:'ore',prut:'rod',perla:'pearl',lektvar:'potion',vybusnina:'tnt'};
function altsOf(tok){const a=[tok];if(CZ[tok]){a.push(...CZ[tok].split(' '))}else if(tok.length>=3){for(const k in CZ){if(tok.startsWith(k)||(k.startsWith(tok)))a.push(...CZ[k].split(' '))}}return a}
async function itemsLoad(){if(IT.list)return IT.list;try{const j=await jget('/api/items');IT.list=(Array.isArray(j.items)?j.items:[]);IT.list.forEach(i=>{i._s=nz(i.name+' '+(i.desc||'')+' '+(i.cat||''));IT.by.set(i.name,i)})}catch(e){IT.list=[]}return IT.list}
const jarr=(k)=>{try{const v=JSON.parse(lsGet(k,'[]'));return Array.isArray(v)?v:[]}catch(e){return[]}};
const ARMOR_RE=/_(helmet|chestplate|leggings|boots)$/;

async function openPicker(o){
  const kit=o.mode==='kit',K=o.kit||null;
  const P={cart:new Map(),cat:'all',q:'',sel:0,view:[],ver:0,rk:'',fav:new Set(jarr('kc_fav')),recent:jarr('kc_recent'),R:{names:new Set(o.names||[]),target:o.target||''},cw:92,ch:106,all:[]};
  const teams=(typeof TEAMS==='function'?TEAMS():[]);
  const d=kdlg(`<div class="dhead"><h2 id="p_t">${kit?(K?'Upravit výbavu':'Nová výbava'):'Dát předměty'}</h2><button type="button" class="x" data-x aria-label="Zavřít">×</button></div>
  <div class="gbody"><div class="gleft">
   <input type="search" id="p_q" placeholder="Hledat: česky, anglicky nebo ID (např. diamant, sword, mcl_core:…)" aria-label="Hledat předměty" autocomplete="off">
   <div class="chips" id="p_cats" role="group" aria-label="Kategorie"></div>
   <div class="igrid" id="p_g" role="group" aria-label="Předměty (šipky = pohyb, Enter = přidat do košíku)"><div id="igi"><div id="igw"></div></div></div>
   <div class="small mut" id="p_st" aria-live="polite">Načítám katalog…</div></div>
  <div class="gright">
   ${kit?`<label for="p_kn" style="margin-top:0">Název výbavy</label><input id="p_kn" maxlength="40" value="${esc(K?K.name:'')}" placeholder="Např. Stavitel">`:''}
   <h3 style="margin:0">Košík <span id="p_cc" class="mut"></span></h3><div id="p_cart" aria-live="polite"></div>
   <div class="row" style="gap:6px"><input id="p_id" placeholder="ID ručně, např. mcl_core:diamond" aria-label="ID předmětu" style="flex:1;min-width:0"><button type="button" id="p_idb">Přidat</button></div>
   ${kit?'':`<h3 style="margin:8px 0 0">Příjemci</h3><div class="chips" id="p_q2" role="group" aria-label="Rychlá volba příjemců"></div><div class="rlist" id="p_rl" role="group" aria-label="Online hráči"></div>
   <div class="row"><label for="p_me" style="margin:0;font-weight:500">Můj herní účet</label><input id="p_me" value="${esc(lsGet('kc_me',''))}" placeholder="pro volbu Já" style="flex:1;min-width:120px"></div>
   <label for="p_of" style="margin:4px 0 0;font-weight:500">Když má hráč plný inventář</label><select id="p_of"><option value="drop">Zahodit předmět k nohám</option><option value="skip">Přeskočit</option></select>`}
   <div class="gfoot"><div id="p_w"></div><div class="sum" id="p_sum" aria-live="polite"></div><ul class="res" id="p_res" aria-live="polite"></ul>
   <div class="row end"><button type="button" data-x>Zavřít</button>${kit&&K?'<button type="button" class="d" id="p_del">Smazat výbavu</button>':''}<button type="button" class="p" id="p_go">${kit?'Uložit výbavu':'Dát'}</button></div></div>
  </div></div>`,{cls:'wide',label:kit?'Editor výbavy':'Dát předměty',onclose:()=>{ro.disconnect()}});
  const $q=s=>d.querySelector(s),g=$q('#p_g'),win=$q('#igw'),inner=$q('#igi');
  d.setAttribute('aria-labelledby','p_t');
  /* --- filtr --- */
  function filt(){const q=nz(P.q).trim(),toks=q?q.split(/\s+/).map(altsOf):[];let L=P.all;
    if(P.cat==='fav')L=L.filter(i=>P.fav.has(i.name));else if(P.cat==='recent')L=P.recent.map(n=>IT.by.get(n)).filter(Boolean);else if(P.cat!=='all')L=L.filter(i=>i.cat===P.cat);
    if(toks.length)L=L.filter(i=>toks.every(a=>a.some(t=>i._s.includes(t))));
    if(toks.length===1){const t=toks[0][0];L=L.slice().sort((a,b)=>(nz(b.desc).startsWith(t)-nz(a.desc).startsWith(t)))}
    P.view=L;if(P.sel>=L.length)P.sel=Math.max(0,L.length-1);P.ver++;g.scrollTop=0;grid();
    $q('#p_st').textContent=P.all.length?`${L.length} z ${P.all.length} předmětů`+(L.length===0?' – nic nenalezeno, zkus jiné slovo nebo přidej ID ručně.':''):'Katalog předmětů není dostupný (server ještě nevytvořil items.json). Použij „ID ručně“.'}
  function cats(){const c={};P.all.forEach(i=>c[i.cat||'ostatní']=(c[i.cat||'ostatní']||0)+1);const mk=(k,l)=>`<button type="button" data-cat="${esc(k)}" aria-pressed="${P.cat===k}">${esc(l)}</button>`;
    $q('#p_cats').innerHTML=mk('all','Vše')+mk('recent','Naposledy ('+P.recent.length+')')+mk('fav','★ Oblíbené ('+P.fav.size+')')+Object.keys(c).sort().map(k=>mk(k,`${k} (${c[k]})`)).join('')}
  /* --- virtuální mřížka --- */
  const cell=(it,i)=>{const n=P.cart.get(it.name),f=P.fav.has(it.name),ini=esc((it.desc||it.name||'?').trim()[0]||'?');
    const ic=it.icon?`<img src="/api/icon/${encodeURIComponent(it.icon)}" alt="" width="40" height="40" loading="lazy" decoding="async" data-l="${ini}">`:`<span class="ph" aria-hidden="true">${ini}</span>`;
    return `<div class="cell${n?' in':''}${it.danger?' dg':''}"><button type="button" class="ic" data-i="${i}" tabindex="${i===P.sel?0:-1}" aria-label="${esc(it.desc)}${it.danger?' (nebezpečný)':''}, ${esc(it.name)}${n?', v košíku '+n.count+'×':''}" title="${esc(it.desc+' · '+it.name)}">${ic}<span class="nm">${esc(it.desc)}</span></button>${n?`<span class="badge" aria-hidden="true">${n.count}</span>`:''}<button type="button" class="fv" data-f="${i}" aria-pressed="${f}" aria-label="Oblíbený: ${esc(it.desc)}">${f?'★':'☆'}</button></div>`};
  function dims(){const w=Math.max(100,g.clientWidth-8);const cols=Math.max(1,Math.floor(w/P.cw));return{cols,h:g.clientHeight||300}}
  function grid(force){const{cols,h}=dims();const rows=Math.ceil(P.view.length/cols),top=g.scrollTop,r0=Math.max(0,Math.floor(top/P.ch)-1),r1=Math.min(rows,Math.ceil((top+h)/P.ch)+1);
    const key=[cols,r0,r1,P.view.length,P.ver].join();if(key===P.rk&&!force)return;P.rk=key;const had=g.contains(document.activeElement);
    let html='';for(let i=r0*cols;i<Math.min(P.view.length,r1*cols);i++)html+=cell(P.view[i],i);
    inner.style.height=rows*P.ch+'px';win.style.transform=`translateY(${r0*P.ch}px)`;win.style.gridTemplateColumns=`repeat(${cols},minmax(0,1fr))`;win.style.gridAutoRows=P.ch+'px';win.innerHTML=html;
    if(had&&P.refocus!==false){const b=win.querySelector(`[data-i="${P.sel}"]`);if(b)b.focus({preventScroll:true})}}
  function selTo(i){const{cols,h}=dims();P.sel=Math.max(0,Math.min(P.view.length-1,i));const t=Math.floor(P.sel/cols)*P.ch;if(t<g.scrollTop)g.scrollTop=t;else if(t+P.ch>g.scrollTop+h)g.scrollTop=t+P.ch-h;P.ver++;grid(true);const b=win.querySelector(`[data-i="${P.sel}"]`);if(b)b.focus({preventScroll:true})}
  let sraf=0;g.addEventListener('scroll',()=>{if(sraf)return;sraf=requestAnimationFrame(()=>{sraf=0;grid()})},{passive:true});
  const ro=new ResizeObserver(()=>grid(true));ro.observe(g);
  g.addEventListener('error',e=>{const im=e.target;if(im.tagName==='IMG'){const s=document.createElement('span');s.className='ph';s.setAttribute('aria-hidden','true');s.textContent=im.dataset.l||'?';im.replaceWith(s)}},true);
  g.addEventListener('keydown',e=>{const{cols,h}=dims();const pg=Math.max(1,Math.floor(h/P.ch))*cols;const m={ArrowRight:1,ArrowLeft:-1,ArrowDown:cols,ArrowUp:-cols,PageDown:pg,PageUp:-pg}[e.key];
    if(m!==undefined){e.preventDefault();if(e.key==='ArrowUp'&&P.sel<cols){$q('#p_q').focus();return}selTo(P.sel+m)}else if(e.key==='Home'){e.preventDefault();selTo(0)}else if(e.key==='End'){e.preventDefault();selTo(P.view.length-1)}});
  g.addEventListener('click',e=>{const f=e.target.closest('[data-f]');if(f){const it=P.view[+f.dataset.f];if(!it)return;P.fav.has(it.name)?P.fav.delete(it.name):P.fav.add(it.name);lsSet('kc_fav',JSON.stringify([...P.fav]));P.ver++;grid(true);cats();return}
    const b=e.target.closest('[data-i]');if(b){P.sel=+b.dataset.i;const it=P.view[P.sel];if(it)add(it)}});
  /* --- košík --- */
  function add(it,n=1){const c=P.cart.get(it.name);if(c)c.count=Math.min(9999,c.count+n);else P.cart.set(it.name,{it,count:n});P.ver++;grid(true);cart()}
  const stackOf=it=>Math.max(1,+it.stack||64);
  function cart(){const L=[...P.cart.values()];$q('#p_cc').textContent=L.length?`(${L.length} druhů, ${L.reduce((a,c)=>a+c.count,0)} ks)`:'';
    $q('#p_cart').innerHTML=L.map(c=>{const it=c.it,st=stackOf(it),pre=[1,16,32,64].filter(x=>x<=st||x===1);if(st>1&&!pre.includes(st)&&st<=999)pre.push(st);
      const ic=it.icon?`<img src="/api/icon/${encodeURIComponent(it.icon)}" alt="" loading="lazy" data-l="${esc((it.desc||'?')[0])}">`:`<span class="ph" aria-hidden="true">${esc((it.desc||it.name||'?')[0])}</span>`;
      return `<div class="crow" data-n="${esc(it.name)}">${ic}<div class="cn"><b>${esc(it.desc||it.name)}</b>${it.danger?' <span class="chip bad">nebezpečné</span>':''}<div class="small mut">${esc(it.name)}${c.count>st?` · ${Math.floor(c.count/st)} st. + ${c.count%st}`:''}</div></div><button type="button" data-c="rm" aria-label="Odebrat ${esc(it.desc||it.name)}" style="min-width:44px;padding:0">×</button>
      <div class="st"><button type="button" data-c="dec" aria-label="Méně">−</button><input type="number" min="1" max="9999" value="${c.count}" aria-label="Množství: ${esc(it.desc||it.name)}" data-c="num"><button type="button" data-c="inc" aria-label="Více">+</button><span class="pre">${pre.map(x=>`<button type="button" data-c="set" data-v="${x}">${x===st&&x>1&&![16,32,64].includes(x)?'Stack':x}</button>`).join('')}</span></div></div>`}).join('')||'<div class="empty small">Klikni na předmět v mřížce.</div>';
    warn();sum()}
  $q('#p_cart').addEventListener('click',e=>{const b=e.target.closest('[data-c]');if(!b||b.tagName==='INPUT')return;const row=b.closest('.crow'),c=P.cart.get(row.dataset.n);if(!c)return;const k=b.dataset.c;
    if(k==='rm')P.cart.delete(row.dataset.n);else if(k==='inc')c.count=Math.min(9999,c.count+1);else if(k==='dec')c.count=Math.max(1,c.count-1);else if(k==='set')c.count=+b.dataset.v;P.ver++;grid(true);cart()});
  $q('#p_cart').addEventListener('input',e=>{if(e.target.dataset.c!=='num')return;const c=P.cart.get(e.target.closest('.crow').dataset.n);if(c){c.count=Math.max(1,Math.min(9999,Math.floor(+e.target.value)||1));sum()}});
  $q('#p_cart').addEventListener('change',e=>{if(e.target.dataset.c==='num'){P.ver++;grid(true);cart()}});
  const addId=()=>{const v=$q('#p_id').value.trim();if(!/^[a-z0-9_]+:[a-z0-9_.\-]+$/i.test(v)){toast('ID má tvar modul:název, např. mcl_core:diamond','bad');return}const it=IT.by.get(v)||{name:v,desc:v,cat:'',stack:64,icon:'',danger:false};add(it);$q('#p_id').value=''};
  $q('#p_idb').onclick=addId;$q('#p_id').addEventListener('keydown',e=>{if(e.key==='Enter'){e.preventDefault();addId()}});
  function warn(){const dg=[...P.cart.values()].filter(c=>c.it.danger);$q('#p_w').innerHTML=dg.length?`<div class="warnbox" role="alert"><b>Pozor, nebezpečné předměty:</b> ${dg.map(c=>esc(c.it.desc||c.it.name)).join(', ')}.<label class="chk" style="margin:4px 0 0"><input type="checkbox" id="p_ok"> Rozumím, chci je opravdu ${kit?'uložit':'dát'}</label></div>`:'';const ok=$q('#p_ok');if(ok)ok.onchange=sum}
  /* --- příjemci --- */
  const PL=()=>typeof PLY==='function'?PLY():[];
  const targetSet=k=>{const p=PL();return new Set(p.filter(x=>k==='all'||(k==='ingame'&&x.ingame)||(k==='lobby'&&!x.ingame)||(k.startsWith('team:')&&x.team===k.slice(5))).map(x=>x.name))};
  const resolve=()=>{const on=new Set(PL().map(x=>x.name));return[...(P.R.target?targetSet(P.R.target):P.R.names)].filter(n=>on.has(n))};
  function recv(){if(kit)return;const pl=PL(),cur=new Set(P.R.target?targetSet(P.R.target):P.R.names);const mk=(k,l)=>`<button type="button" data-q="${esc(k)}" aria-pressed="${P.R.target===k&&k!==''}">${esc(l)}</button>`;
    $q('#p_q2').innerHTML=mk('all','Všichni online')+mk('ingame','Jen ve hře')+mk('lobby','Jen lobby')+teams.map(t=>mk('team:'+t.id,'Tým '+t.name)).join('')+mk('me','Já')+mk('none','Nikdo');
    $q('#p_rl').innerHTML=pl.map(p=>`<label class="chk"><input type="checkbox" data-pn="${esc(p.name)}" ${cur.has(p.name)?'checked':''}> ${esc(p.name)} <span class="chip" style="min-height:22px;padding:0 8px">${esc(ST_LABEL[p.state]||'')}</span></label>`).join('')||'<span class="mut small">Nikdo není online.</span>';sum()}
  if(!kit){$q('#p_q2').addEventListener('click',e=>{const b=e.target.closest('[data-q]');if(!b)return;const k=b.dataset.q;
      if(k==='none'){P.R={names:new Set(),target:''}}else if(k==='me'){const me=$q('#p_me').value.trim();lsSet('kc_me',me);if(!me){$q('#p_me').focus();toast('Zadej svůj herní účet','bad');return}if(!PL().some(p=>p.name===me)){toast('Účet „'+me+'“ není online','bad');return}P.R={names:new Set([me]),target:''}}else P.R={names:new Set(),target:k};recv()});
    $q('#p_rl').addEventListener('change',e=>{const n=e.target.dataset.pn;if(!n)return;const s=new Set(P.R.target?targetSet(P.R.target):P.R.names);e.target.checked?s.add(n):s.delete(n);P.R={names:s,target:''};sum();const qs=$q('#p_q2').querySelectorAll('button');qs.forEach(b=>b.setAttribute('aria-pressed','false'))});
    $q('#p_me').addEventListener('change',e=>lsSet('kc_me',e.target.value.trim()))}
  function sum(){const L=[...P.cart.values()];let ok=L.length>0;let t;
    if(kit){t=L.length?`Výbava: ${L.length} druhů, ${L.reduce((a,c)=>a+c.count,0)} ks`:'Přidej aspoň jeden předmět.'}
    else{const r=resolve();const what=L.slice(0,3).map(c=>`${c.count}× ${c.it.desc||c.it.name}`).join(', ')+(L.length>3?` a ${L.length-3} dalších`:'');ok=ok&&r.length>0;
      t=!L.length?'Vyber předměty.':!r.length?'Vyber příjemce.':`Dát ${what} → ${r.length} ${r.length===1?'hráč':r.length<5?'hráči':'hráčů'}`}
    const dg=$q('#p_ok');if(dg&&!dg.checked)ok=false;$q('#p_sum').textContent=t;$q('#p_go').disabled=!ok}
  /* --- vyhledávání, kategorie --- */
  let qt=0;$q('#p_q').addEventListener('input',e=>{clearTimeout(qt);qt=setTimeout(()=>{P.q=e.target.value;filt()},120)});
  $q('#p_q').addEventListener('keydown',e=>{if(e.key==='ArrowDown'&&P.view.length){e.preventDefault();selTo(P.sel)}else if(e.key==='Enter'){e.preventDefault();clearTimeout(qt);P.q=e.target.value;filt();if(P.view[0])add(P.view[0])}});
  $q('#p_cats').addEventListener('click',e=>{const b=e.target.closest('[data-cat]');if(!b)return;P.cat=b.dataset.cat;cats();filt()});
  d.addEventListener('click',e=>{if(e.target.closest('[data-x]'))d.close()});
  /* --- akce --- */
  const recAdd=ns=>{P.recent=[...ns,...P.recent.filter(x=>!ns.includes(x))].slice(0,24);lsSet('kc_recent',JSON.stringify(P.recent))};
  $q('#p_go').onclick=async()=>{const go=$q('#p_go'),res=$q('#p_res');go.disabled=true;res.innerHTML='';const L=[...P.cart.values()];
    if(kit){const nm=$q('#p_kn').value.trim();if(!nm){toast('Zadej název výbavy','bad');$q('#p_kn').focus();sum();return}
      const items=[],armor=[];L.forEach(c=>{if(c.it.cat==='brnění'||ARMOR_RE.test(c.it.name))armor.push(c.it.name);else items.push(c.count>1?`${c.it.name} ${c.count}`:c.it.name)});
      const id=K?K.id:'k_'+nm.toLowerCase().replace(/[^a-z0-9]/g,'')+Date.now()%1000;const r=await cmd({cmd:'kit_save',kit_id:id,name:nm,items,armor});if(r.ok){recAdd(L.map(c=>c.it.name));d.close();soon()}else sum();return}
    const body=P.R.target?{target:P.R.target}:{names:resolve()};if(!P.R.target&&!body.names.length){toast('Vyber příjemce','bad');return}
    const of=$q('#p_of').value;let fail=0;
    for(const c of L){const r=await cmd({cmd:'give_item',...body,item:c.it.name,count:c.count,on_full:of},null,true);const li=document.createElement('li');li.className=r.ok?'ok':'bad';li.textContent=(r.ok?'✓ ':'✗ ')+(c.it.desc||c.it.name)+': '+(r.msg||'');res.appendChild(li);if(r.ok){P.cart.delete(c.it.name);recAdd([c.it.name])}else fail++}
    P.ver++;grid(true);cart();if(!fail){toast(`Hotovo: předměty předány (${L.length} druhů).`,'ok');setTimeout(()=>d.close(),700)}else toast(`${fail} z ${L.length} předmětů se nepodařilo dát.`,'bad');soon()};
  const del=$q('#p_del');if(del)del.onclick=async()=>{if(!await kconfirm('Smazat výbavu?',`Výbava <b>${esc(K.name)}</b> bude odstraněna.`,{ok:'Smazat',danger:true}))return;const r=await cmd({cmd:'kit_delete',kit:K.id});if(r.ok){d.close();soon()}};
  /* --- start --- */
  cart();recv();
  P.all=await itemsLoad();
  if(K){const mk=(s)=>{const m=/^(\S+)(?:\s+(\d+))?$/.exec(String(s).trim());return m?{id:m[1],n:+m[2]||1}:null};
    [...(K.items||[]).map(mk),...(K.armor||[]).map(mk)].filter(Boolean).forEach(x=>{const it=IT.by.get(x.id)||{name:x.id,desc:x.id,cat:'',stack:64,icon:'',danger:false};P.cart.set(x.id,{it,count:x.n})});cart()}
  cats();filt();$q('#p_q').focus();
  return d}

/* společné pomůcky: překlad, téma, formátování, grafy */
const I18N={cs:{},en:{}};
function lang(){try{return localStorage.getItem('kc_lang')||'cs'}catch(e){return'cs'}}
function t(k){const d=I18N[lang()]||{};return d[k]??I18N.cs[k]??k}
function applyI18n(){document.querySelectorAll('[data-i]').forEach(e=>e.textContent=t(e.dataset.i));document.documentElement.lang=lang()}
function setLang(l){try{localStorage.setItem('kc_lang',l)}catch(e){}applyI18n();document.dispatchEvent(new Event('kc-lang'))}
function setTheme(m){try{if(m==='auto')localStorage.removeItem('kc_theme');else localStorage.setItem('kc_theme',m)}catch(e){}initTheme()}
function initTheme(){let m=null;try{m=localStorage.getItem('kc_theme')}catch(e){}if(m)document.documentElement.dataset.theme=m;else delete document.documentElement.dataset.theme}
initTheme();
const $=(s,r=document)=>r.querySelector(s),$$=(s,r=document)=>[...r.querySelectorAll(s)];
async function jget(u){const r=await fetch(u,{cache:'no-store'});if(!r.ok)throw new Error(r.status);return r.json()}
async function jpost(u,b){const r=await fetch(u,{method:'POST',headers:{'content-type':'application/json','x-kc':'1'},body:JSON.stringify(b||{})});const j=await r.json().catch(()=>({}));if(!r.ok)throw new Error(j.error||r.status);return j}
function fmtDur(s){s=Math.floor(s);const h=Math.floor(s/3600),m=Math.floor(s%3600/60);return h?`${h} h ${m} min`:`${m} min ${s%60} s`}
function fmtBytes(b){const u=['B','KB','MB','GB','TB'];let i=0;b=+b||0;while(b>=1024&&i<4){b/=1024;i++}return b.toFixed(i?1:0)+' '+u[i]}
function esc(s){return String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]))}
function toast(m,kind){let box=document.getElementById('toasts');if(!box){box=document.createElement('div');box.id='toasts';document.body.appendChild(box)}
const d=document.createElement('div');d.className='toast '+(kind||'');d.setAttribute('role',kind==='bad'?'alert':'status');const sp=document.createElement('span');sp.textContent=m;d.appendChild(sp);
const x=document.createElement('button');x.type='button';x.className='tx';x.setAttribute('aria-label','Zavřít oznámení');x.textContent='×';x.onclick=()=>d.remove();d.appendChild(x);
box.appendChild(d);while(box.children.length>4)box.firstChild.remove();setTimeout(()=>d.remove(),kind==='bad'?9000:3500)}
/* dialogy místo prompt()/confirm() */
function kdlg(html,o={}){const d=document.createElement('dialog');d.className='kdlg '+(o.cls||'');if(o.label)d.setAttribute('aria-label',o.label);d.innerHTML=html;document.body.appendChild(d);
d.addEventListener('close',()=>{o.onclose&&o.onclose(d);setTimeout(()=>d.remove(),0)});d.addEventListener('mousedown',e=>{if(e.target===d)d.close()});d.showModal();return d}
function kconfirm(title,textHtml,o={}){return new Promise(res=>{const d=kdlg(`<form method="dialog" class="dlgin"><h2>${esc(title)}</h2><p>${textHtml||''}</p><div class="row end"><button value="no" ${o.danger?'autofocus':''}>Zrušit</button><button value="yes" class="${o.danger?'d':'p'}" ${o.danger?'':'autofocus'}>${esc(o.ok||'Potvrdit')}</button></div></form>`,{cls:'sm',label:title});d.addEventListener('close',()=>res(d.returnValue==='yes'))})}
function kprompt(title,label,val='',o={}){return new Promise(res=>{const d=kdlg(`<form method="dialog" class="dlgin"><h2>${esc(title)}</h2><label for="kp_i">${esc(label)}</label><input id="kp_i" value="${esc(val)}" ${o.ph?`placeholder="${esc(o.ph)}"`:''} autofocus autocomplete="off"><div class="row end" style="margin-top:14px"><button value="no">Zrušit</button><button value="yes" class="p">${esc(o.ok||'OK')}</button></div></form>`,{cls:'sm',label:title});d.addEventListener('close',()=>res(d.returnValue==='yes'?d.querySelector('#kp_i').value:null))})}
/* polling, který se zastaví na skryté záložce */
function poll(fn,ms){let t=null,busy=false;const run=async()=>{if(document.hidden||busy)return;busy=true;try{await fn()}catch(e){}busy=false};
const start=()=>{if(!t)t=setInterval(run,ms)},stop=()=>{clearInterval(t);t=null};
document.addEventListener('visibilitychange',()=>{if(document.hidden)stop();else{run();start()}});start();run();return{run,start,stop}}
function lsGet(k,d){try{const v=localStorage.getItem(k);return v==null?d:v}catch(e){return d}}
function lsSet(k,v){try{localStorage.setItem(k,v)}catch(e){}}
function todStr(t){const m=Math.floor((t||0)/24000*1440),h=Math.floor(m/60)%24;return String(h).padStart(2,'0')+':'+String(m%60).padStart(2,'0')}
/* jednoduchý čárový graf */
function chart(cv,series,opt={}){const dpr=devicePixelRatio||1,W=cv.clientWidth,H=opt.h||130;cv.width=W*dpr;cv.height=H*dpr;cv.style.height=H+'px';const c=cv.getContext('2d');c.scale(dpr,dpr);
const css=getComputedStyle(document.documentElement);const line=css.getPropertyValue('--line'),mut=css.getPropertyValue('--mut');
let max=opt.max||Math.max(1e-9,...series.flatMap(s=>s.data));const n=Math.max(...series.map(s=>s.data.length));
c.strokeStyle=line;c.fillStyle=mut;c.font='11px system-ui';for(let i=0;i<=4;i++){const y=8+(H-22)*i/4;c.beginPath();c.moveTo(34,y);c.lineTo(W,y);c.stroke();c.fillText((max*(1-i/4)).toFixed(max<10?1:0),0,y+4)}
series.forEach(s=>{c.strokeStyle=s.color;c.lineWidth=2;c.beginPath();s.data.forEach((v,i)=>{const x=34+(W-38)*(n<2?0:i/(n-1)),y=8+(H-22)*(1-Math.min(v,max)/max);i?c.lineTo(x,y):c.moveTo(x,y)});c.stroke()});
if(opt.legend){let x=36;series.forEach(s=>{c.fillStyle=s.color;c.fillRect(x,H-9,10,4);c.fillStyle=mut;c.fillText(s.name,x+14,H-4);x+=c.measureText(s.name).width+34})}}
/* společná horní lišta (navigace, jazyk, motiv) */
function topbar(active){const el=document.getElementById('top');if(!el)return;
const L=[['/','nav_play','Hrát'],['/map','nav_map','Mapa'],['/stats','nav_stats','Statistiky'],['/display','nav_board','Tabule'],['/help','nav_help','Nápověda']];
el.className='top';el.innerHTML=`<div class="container"><a class="brand" href="/"><span class="logo" aria-hidden="true"></span><span>KomenskyCraft</span></a><nav class="nav" aria-label="Hlavní">${L.map(l=>`<a href="${l[0]}" ${l[0]===active?'aria-current="page"':''} data-i="${l[1]}">${l[2]}</a>`).join('')}</nav><span class="sp"></span><div class="tools"><select id="lg" class="compact" aria-label="Jazyk"><option value="cs">CZ</option><option value="en">EN</option></select><select id="th" class="compact" aria-label="Motiv"><option value="auto">Auto</option><option value="light">☀</option><option value="dark">☾</option></select></div></div>`;
const nv=$('.nav',el),fade=()=>{nv.classList.toggle('more-r',nv.scrollLeft+nv.clientWidth<nv.scrollWidth-4);nv.classList.toggle('more-l',nv.scrollLeft>4)};nv.addEventListener('scroll',fade,{passive:true});addEventListener('resize',fade);setTimeout(fade,0);const cur=$('[aria-current=page]',nv);if(cur&&cur.scrollIntoView)setTimeout(()=>{nv.scrollLeft=Math.max(0,cur.offsetLeft-12);fade()},0);
const lg=$('#lg',el),th=$('#th',el);lg.value=lang();lg.onchange=e=>setLang(e.target.value);th.value=lsGet('kc_theme','auto');th.onchange=e=>setTheme(e.target.value)}

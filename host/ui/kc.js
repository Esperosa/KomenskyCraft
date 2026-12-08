/* společné pomůcky: překlad, téma, formátování, grafy */
const I18N={cs:{},en:{}};
function lang(){return localStorage.getItem('kc_lang')||'cs'}
function t(k){const d=I18N[lang()]||{};return d[k]??I18N.cs[k]??k}
function applyI18n(){document.querySelectorAll('[data-i]').forEach(e=>e.textContent=t(e.dataset.i));document.documentElement.lang=lang()}
function setLang(l){localStorage.setItem('kc_lang',l);applyI18n();document.dispatchEvent(new Event('kc-lang'))}
function setTheme(m){if(m==='auto')localStorage.removeItem('kc_theme');else localStorage.setItem('kc_theme',m);initTheme()}
function initTheme(){const m=localStorage.getItem('kc_theme');if(m)document.documentElement.dataset.theme=m;else delete document.documentElement.dataset.theme}
initTheme();
const $=(s,r=document)=>r.querySelector(s),$$=(s,r=document)=>[...r.querySelectorAll(s)];
async function jget(u){const r=await fetch(u,{cache:'no-store'});if(!r.ok)throw new Error(r.status);return r.json()}
async function jpost(u,b){const r=await fetch(u,{method:'POST',headers:{'content-type':'application/json','x-kc':'1'},body:JSON.stringify(b||{})});const j=await r.json().catch(()=>({}));if(!r.ok)throw new Error(j.error||r.status);return j}
function fmtDur(s){s=Math.floor(s);const h=Math.floor(s/3600),m=Math.floor(s%3600/60);return h?`${h} h ${m} min`:`${m} min ${s%60} s`}
function fmtBytes(b){const u=['B','KB','MB','GB','TB'];let i=0;b=+b||0;while(b>=1024&&i<4){b/=1024;i++}return b.toFixed(i?1:0)+' '+u[i]}
function esc(s){return String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]))}
function toast(m){const d=document.createElement('div');d.className='toast';d.setAttribute('role','status');d.textContent=m;document.body.appendChild(d);setTimeout(()=>d.remove(),3500)}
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
const lg=$('#lg',el),th=$('#th',el);lg.value=lang();lg.onchange=e=>setLang(e.target.value);th.value=localStorage.getItem('kc_theme')||'auto';th.onchange=e=>setTheme(e.target.value)}

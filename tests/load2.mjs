import { chromium } from 'playwright-core';
import fs from 'node:fs';
const N=+process.argv[2]||15, DUR=(+process.argv[3]||300)*1000, TAG=process.argv[4]||('n'+N);
const base='https://192.168.1.133:8443';
const LAUNCH=()=>chromium.launch({ executablePath:'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe', args:['--enable-gpu','--ignore-gpu-blocklist','--disable-background-timer-throttling','--disable-renderer-backgrounding','--disable-backgrounding-occluded-windows'] });
const browsers=[];
const run=Date.now()%100000; const pages=[]; let stop=false;
async function bot(i){
  const b=await LAUNCH(); browsers.push(b);
  const ctx = await b.newContext({viewport:{width:320,height:180}, ignoreHTTPSErrors:true});
  const p = await ctx.newPage(); pages.push(p);
  await p.goto(base+'/'); await p.evaluate(()=>sessionStorage.setItem('kc_pw','heslo1234'));
  await p.goto(`${base}/play/?go&name=B${run}_${i}&address=192.168.1.133&port=30000&q=low&storage=memory`);
  await p.waitForTimeout(45000);
  await p.mouse.click(160,90);
  const keys=['w','a','s','d','w','w'];
  while(!stop){
    try{
      const k=keys[Math.floor(Math.random()*keys.length)];
      await p.keyboard.down(k); if(Math.random()<.5){await p.keyboard.press('Space')}
      if(Math.random()<.4){await p.mouse.down(); await p.waitForTimeout(1500); await p.mouse.up()}
      await p.waitForTimeout(1000+Math.random()*2000); await p.keyboard.up(k);
      if(Math.random()<.05){await p.keyboard.press('t'); await p.keyboard.type('ahoj'); await p.keyboard.press('Enter')}
    }catch(e){break}
  }
}
const t0=Date.now(); const starts=[];
for(let i=0;i<N;i++){starts.push(bot(i).catch(e=>console.log('BOT',i,'ERR',String(e).slice(0,200)))); await new Promise(r=>setTimeout(r,8000));}
const samples=[]; const tEnd=Date.now()+DUR+60000;
while(Date.now()<tEnd){
  await new Promise(r=>setTimeout(r,5000));
  try{const m=await (await fetch('http://127.0.0.1:8099/api/metrics')).json(); const l=m.samples[m.samples.length-1]; if(l) samples.push({t:Date.now()-t0,...l});
    const st=await (await fetch('http://127.0.0.1:8099/api/state')).json(); samples[samples.length-1].online=st.stats.online;}catch(e){}
}
stop=true; for(const x of browsers) await x.close().catch(()=>{});
const act=samples.filter(s=>s.online>=Math.min(N,N-1));
const agg=(k)=>{const v=act.map(s=>s[k]).filter(x=>x!=null);return v.length?{avg:v.reduce((a,c)=>a+c,0)/v.length,max:Math.max(...v)}:null};
const res={tag:TAG,requested:N,duration_s:DUR/1000,samples:samples.length,at_full_load:act.length,online_max:Math.max(0,...samples.map(s=>s.online||0)),cpu_total:agg('cpu'),srv_cpu:agg('srv_cpu'),srv_mem_mb:agg('srv_mem'),lag_ms:agg('lag_ms'),net_rx:agg('net_rx'),net_tx:agg('net_tx')};
console.log(JSON.stringify(res,null,1));
fs.writeFileSync(`load_${TAG}.json`,JSON.stringify({res,samples},null,1));

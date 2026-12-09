/* Živá mapa: dlaždice 16x16 bloků (dekódované jednou na ImageBitmap), hráči, zóna miniher.
   Kreslí se jen na vyžádání (requestAnimationFrame), jen viditelné dlaždice. Jen čtení. */
const TEAM_COL={red:'#e5483d',blue:'#3d86e5',green:'#2e9d4a',yellow:'#d9a400'};
class LiveMap{
  constructor(cv,opt={}){
    this.cv=cv;this.opt=opt;this.tiles=new Map();this.chunks=new Map();this.players=[];this.spawn=null;this.zone=null;this.view={x:0,z:0,s:3};
    this.followName=null;this.hover=null;this.fit=false;this.rev=null;this.etag=null;this.raf=0;this.dead=false;this.ptrs=new Map();this.moved=0;this.timers=[];this.liveFails=0;
    this.ac=new AbortController();const sg={signal:this.ac.signal};
    cv.tabIndex=0;if(!cv.getAttribute('aria-label'))cv.setAttribute('aria-label','Mapa světa. Šipky posun, plus a mínus přiblížení, Home vycentrovat, Mezerník sleduje vybraného hráče.');
    cv.addEventListener('wheel',e=>{if(opt.wheelCtrl&&!(e.ctrlKey||e.metaKey)){this.hint=Date.now()+1800;this.req();return}e.preventDefault();this.zoomAt(e.deltaY<0?1.2:1/1.2,e.clientX,e.clientY)},{passive:false,signal:this.ac.signal});
    cv.addEventListener('pointerdown',e=>{this.ptrs.set(e.pointerId,{x:e.clientX,y:e.clientY});this.moved=0;this.down={x:e.clientX,y:e.clientY};try{cv.setPointerCapture(e.pointerId)}catch(x){}},sg);
    cv.addEventListener('pointermove',e=>{const r=cv.getBoundingClientRect();const p=this.ptrs.get(e.pointerId);
      if(!p){this.hover=this.toWorld(e.clientX-r.left,e.clientY-r.top);this.req();return}
      if(this.ptrs.size>=2){const a=[...this.ptrs.values()],id=[...this.ptrs.keys()];const m0={x:(a[0].x+a[1].x)/2,y:(a[0].y+a[1].y)/2},d0=Math.hypot(a[0].x-a[1].x,a[0].y-a[1].y);
        this.ptrs.set(e.pointerId,{x:e.clientX,y:e.clientY});const b=[...this.ptrs.values()];const m1={x:(b[0].x+b[1].x)/2,y:(b[0].y+b[1].y)/2},d1=Math.hypot(b[0].x-b[1].x,b[0].y-b[1].y);
        this.unfollow();this.moved=99;this.panPx(m1.x-m0.x,m1.y-m0.y);if(d0>0)this.zoomAt(d1/d0,m1.x,m1.y);return}
      const dx=e.clientX-p.x,dy=e.clientY-p.y;this.ptrs.set(e.pointerId,{x:e.clientX,y:e.clientY});this.moved+=Math.abs(dx)+Math.abs(dy);
      if(this.moved>5){this.unfollow();this.panPx(dx,dy);cv.style.cursor='grabbing'}this.hover=this.toWorld(e.clientX-r.left,e.clientY-r.top);this.req()},sg);
    const up=e=>{const was=this.ptrs.has(e.pointerId);this.ptrs.delete(e.pointerId);cv.style.cursor='';if(was&&e.type==='pointerup'&&this.moved<=5&&this.ptrs.size===0)this.click(e.clientX,e.clientY)};
    cv.addEventListener('pointerup',up,sg);cv.addEventListener('pointercancel',up,sg);
    cv.addEventListener('pointerleave',()=>{this.hover=null;this.req()},sg);
    cv.addEventListener('keydown',e=>{const st=60/this.view.s;let h=true;
      if(e.key==='ArrowLeft')this.pan(-st,0);else if(e.key==='ArrowRight')this.pan(st,0);else if(e.key==='ArrowUp')this.pan(0,st);else if(e.key==='ArrowDown')this.pan(0,-st);
      else if(e.key==='+'||e.key==='=')this.zoomBy(1.3);else if(e.key==='-'||e.key==='_')this.zoomBy(1/1.3);
      else if(e.key==='Home'||e.key==='0')this.fitAll();else if(e.key===' '&&this.players.length){this.cycle()}else h=false;
      if(h)e.preventDefault()},sg);
    this.ro=new ResizeObserver(()=>this.resize());this.ro.observe(cv);this.resize();
    this.hatch=null}
  /* --- souřadnice --- */
  resize(){const d=devicePixelRatio||1,r=this.cv.getBoundingClientRect();if(!r.width||!r.height)return;const w=Math.round(r.width*d),h=Math.round(r.height*d);if(this.cv.width!==w||this.cv.height!==h){this.cv.width=w;this.cv.height=h}this.W=r.width;this.H=r.height;this.req()}
  toWorld(px,py){return{x:this.view.x+(px-this.W/2)/this.view.s,z:this.view.z-(py-this.H/2)/this.view.s}}
  toScreen(x,z){return{x:this.W/2+(x-this.view.x)*this.view.s,y:this.H/2-(z-this.view.z)*this.view.s}}
  panPx(dx,dy){this.view.x-=dx/this.view.s;this.view.z+=dy/this.view.s;this.req()}
  pan(dx,dz){this.unfollow();this.view.x+=dx;this.view.z+=dz;this.req()}
  zoomAt(f,cx,cy){const r=this.cv.getBoundingClientRect(),px=cx-r.left,py=cy-r.top,b=this.toWorld(px,py);this.view.s=Math.min(24,Math.max(.25,this.view.s*f));const a=this.toWorld(px,py);this.view.x+=b.x-a.x;this.view.z+=b.z-a.z;this.req()}
  zoomBy(f){const r=this.cv.getBoundingClientRect();this.zoomAt(f,r.left+this.W/2,r.top+this.H/2)}
  centerOn(x,z,s){this.view.x=x;this.view.z=z;if(s)this.view.s=s;this.req()}
  /* --- sledování --- */
  unfollow(){if(this.followName){this.followName=null;this.opt.onfollow&&this.opt.onfollow(null)}}
  follow(name){this.followName=name;const p=this.players.find(q=>q.name===name);if(p&&p.x!=null){this.view.x=p.x;this.view.z=p.z;if(this.view.s<2)this.view.s=3}this.opt.onfollow&&this.opt.onfollow(name);this.req()}
  cycle(){const l=this.players.filter(p=>p.x!=null);if(!l.length)return;const i=l.findIndex(p=>p.name===this.followName);this.follow(l[(i+1)%l.length].name)}
  click(cx,cy){const r=this.cv.getBoundingClientRect(),px=cx-r.left,py=cy-r.top;let best=null,bd=18;for(const p of this.players){if(p.x==null)continue;const s=this.toScreen(p.x,p.z),d=Math.hypot(s.x-px,s.y-py);if(d<bd){bd=d;best=p}}
    if(best)this.follow(best.name);else{/* šipka na okraji */const a=(this._arrows||[]).find(q=>Math.hypot(q.x-px,q.y-py)<20);if(a)this.follow(a.name)}}
  fitBox(x1,z1,x2,z2,pad=24){if(!this.W)return;const w=Math.max(8,x2-x1),h=Math.max(8,z2-z1);this.unfollow();this.view.x=(x1+x2)/2;this.view.z=(z1+z2)/2;this.view.s=Math.max(.25,Math.min(12,Math.min((this.W-pad*2)/w,(this.H-pad*2)/h)));this.req()}
  fitPlayers(){const l=this.players.filter(p=>p.x!=null);if(!l.length)return false;let a=1e9,b=-1e9,c=1e9,d=-1e9;for(const p of l){a=Math.min(a,p.x);b=Math.max(b,p.x);c=Math.min(c,p.z);d=Math.max(d,p.z)}this.fitBox(a-12,c-12,b+12,d+12,40);return true}
  fitZone(){if(!this.zone)return false;const z=this.zone;this.fitBox(Math.min(z.x1,z.x2),Math.min(z.z1,z.z2),Math.max(z.x1,z.x2),Math.max(z.z1,z.z2));return true}
  fitTiles(){if(!this.tiles.size)return false;let a=1e9,b=-1e9,c=1e9,d=-1e9;for(const t of this.tiles.values()){a=Math.min(a,t.bx);b=Math.max(b,t.bx);c=Math.min(c,t.bz);d=Math.max(d,t.bz)}this.fitBox(a*16,c*16,(b+1)*16,(d+1)*16);this.view.s=Math.max(.6,Math.min(6,this.view.s));return true}
  fitAll(){if(!this.fitPlayers()&&!this.fitTiles()&&this.spawn)this.centerOn(this.spawn.x,this.spawn.z,3)}
  /* --- data --- */
  setPlayers(p,spawn){this.players=(p||[]).filter(x=>x&&x.name);if(spawn)this.spawn=spawn;
    if(this.followName){const f=this.players.find(q=>q.name===this.followName);if(f&&f.x!=null){this.view.x=f.x;this.view.z=f.z}}
    if(!this.fit&&!this.tiles.size&&this.players.some(q=>q.x!=null)){this.fit=true;this.fitPlayers();this.view.s=Math.min(this.view.s,4)}
    this.req()}
  setZone(z){this.zone=z&&z.x1!=null?z:null;this.req()}
  async decode(s){const i=s.indexOf(',');const bin=atob(i>=0?s.slice(i+1):s),u=new Uint8Array(bin.length);for(let k=0;k<bin.length;k++)u[k]=bin.charCodeAt(k);const blob=new Blob([u],{type:'image/png'});
    if(self.createImageBitmap)return createImageBitmap(blob);
    return new Promise((ok,no)=>{const im=new Image();im.onload=()=>ok(im);im.onerror=no;im.src=URL.createObjectURL(blob)})}
  async loadTiles(){
    try{
      if(this.rev!=null){const r=await fetch('/api/map?rev_only=1',{cache:'no-store'});if(r.ok){const j=await r.json();if(j&&j.rev!=null&&j.rev===this.rev)return}}
      const h={};if(this.etag)h['If-None-Match']=this.etag;
      const r=await fetch('/api/map',{cache:'no-store',headers:h});if(r.status===304||!r.ok)return;
      this.etag=r.headers.get('ETag');let j=await r.json();const T=j&&j.tiles&&typeof j.tiles==='object'?j.tiles:j;this.rev=j&&j.rev!=null?j.rev:this.rev;j=null;
      const jobs=[];
      for(const k in T){const m=/^(-?\d+),(-?\d+)$/.exec(k);if(!m)continue;let v=T[k];if(v&&typeof v==='object')v=v.png||v.data||v.src||v.img;if(typeof v!=='string')continue;
        const fp=v.length+':'+v.slice(-32),old=this.tiles.get(this.key(+m[1],+m[2]));if(old&&old.fp===fp)continue;
        jobs.push(this.decode(v).then(b=>{this.paint(+m[1],+m[2],b);this.tiles.set(this.key(+m[1],+m[2]),{fp,bx:+m[1],bz:+m[2]});if(jobs.length<40)this.req()}).catch(()=>{}));
        if(jobs.length%64===63)await Promise.allSettled(jobs.splice(0))}
      await Promise.allSettled(jobs);
      if(!this.fit&&this.tiles.size){this.fit=true;if(!this.fitPlayers())this.fitTiles()}
    }catch(e){}this.req()}
  /* dlaždice se kreslí do chunků 8x8 dlaždic (128x128 px); ImageBitmapy se hned uvolní. Vykreslení = pár drawImage místo tisíců. */
  paint(bx,bz,b){const cx=bx>>3,cz=bz>>3,k=this.key(cx,cz);let c=this.chunks.get(k);if(!c){const cv=document.createElement('canvas');cv.width=cv.height=128;c={cv,cx,cz};this.chunks.set(k,c)}
    const g=c.cv.getContext('2d');g.imageSmoothingEnabled=false;const tx=(bx&7)*16,ty=(7-(bz&7))*16;g.clearRect(tx,ty,16,16);g.drawImage(b,tx,ty);if(b.close)b.close();this.dirtyAt=Date.now()}
  key(x,z){return(x+32768)*65536+(z+32768)}
  /* automatické načítání: dlaždice (revize) a živé pozice; pauza na skryté záložce */
  start(o={}){const tms=o.tiles||15000,lms=o.live||1500;this.fallback=o.fallback;
    const tl=async()=>{if(document.hidden||this.dead)return;await this.loadTiles()};
    const lv=async()=>{if(document.hidden||this.dead||this._lb)return;this._lb=1;try{let pl=null;
        if(this.liveFails<3){try{const j=await jget('/api/live');pl=Array.isArray(j)?j:(j.players||[]);if(j&&j.zone)this.setZone(j.zone);this.liveFails=0}catch(e){this.liveFails++}}
        if(pl===null&&this.fallback){const s=await this.fallback();pl=s.players||[];if(s.spawn)this.spawn=s.spawn}
        if(pl){this.setPlayers(pl);this.opt.onplayers&&this.opt.onplayers(this.players)}}catch(e){}this._lb=0};
    tl();lv();this.timers.push(setInterval(tl,tms),setInterval(lv,lms));
    this._vis=()=>{if(!document.hidden){tl();lv()}};document.addEventListener('visibilitychange',this._vis)}
  stop(){this.timers.forEach(clearInterval);this.timers=[];if(this._vis)document.removeEventListener('visibilitychange',this._vis);this._vis=null}
  destroy(){this.dead=true;this.stop();this.ac.abort();this.ro.disconnect();cancelAnimationFrame(this.raf);this.tiles.clear();this.chunks.clear()}
  /* --- kreslení --- */
  req(){if(this.raf||this.dead)return;this.raf=requestAnimationFrame(()=>{this.raf=0;this.draw()})}
  draw(){if(this.dead||!this.W)return;const c=this.cv.getContext('2d'),d=devicePixelRatio||1;c.setTransform(d,0,0,d,0,0);
    const css=this._css||(this._css=getComputedStyle(document.documentElement));c.fillStyle=css.getPropertyValue('--panel2')||'#111';c.fillRect(0,0,this.W,this.H);c.imageSmoothingEnabled=false;
    const s=this.view.s,tl=this.toWorld(0,0),br=this.toWorld(this.W,this.H);
    const cx0=Math.floor(tl.x/128)-1,cx1=Math.floor(br.x/128)+1,cz0=Math.floor(br.z/128)-1,cz1=Math.floor(tl.z/128)+1,bx0=cx0*8,bx1=cx1*8+7,bz0=cz0*8,bz1=cz1*8+7;
    if((cx1-cx0+1)*(cz1-cz0+1)>this.chunks.size*2){for(const q of this.chunks.values()){if(q.cx<cx0||q.cx>cx1||q.cz<cz0||q.cz>cz1)continue;const p=this.toScreen(q.cx*128,q.cz*128+128);c.drawImage(q.cv,p.x,p.y,128*s+.6,128*s+.6)}}
    else for(let x=cx0;x<=cx1;x++)for(let z=cz0;z<=cz1;z++){const q=this.chunks.get(this.key(x,z));if(!q)continue;const p=this.toScreen(x*128,z*128+128);c.drawImage(q.cv,p.x,p.y,128*s+.6,128*s+.6)}
    if(s>=3){c.strokeStyle='rgba(255,255,255,.07)';c.lineWidth=1;c.beginPath();for(let x=bx0;x<=bx1;x++){const p=this.toScreen(x*16,0).x;c.moveTo(p,0);c.lineTo(p,this.H)}for(let z=bz0;z<=bz1;z++){const p=this.toScreen(0,z*16).y;c.moveTo(0,p);c.lineTo(this.W,p)}c.stroke()}
    if(!this.tiles.size){c.fillStyle=css.getPropertyValue('--mut')||'#888';c.font='600 14px system-ui';c.textAlign='center';c.fillText('Zatím nikdo nic neprozkoumal – mapa se vykreslí kolem hráčů.',this.W/2,this.H/2-24);c.textAlign='left'}
    this.drawZone(c);
    if(this.spawn){const p=this.toScreen(this.spawn.x,this.spawn.z);c.fillStyle='#ffd23f';c.strokeStyle='#000';c.lineWidth=1.5;c.beginPath();c.moveTo(p.x,p.y-10);c.lineTo(p.x+7,p.y+5);c.lineTo(p.x-7,p.y+5);c.closePath();c.fill();c.stroke();this.label(c,'Spawn',p.x+10,p.y+4,12,'#fff')}
    this.drawPlayers(c);
    if(this.hover&&!this.opt.big){c.fillStyle='rgba(0,0,0,.65)';c.fillRect(8,this.H-28,150,22);c.fillStyle='#fff';c.font='12px system-ui';c.fillText(`X ${Math.floor(this.hover.x)}  Z ${Math.floor(this.hover.z)}`,14,this.H-12)}
    if(this.hint&&this.hint>Date.now()){const t='Ctrl + kolečko = přiblížení mapy';c.font='600 13px system-ui';const w=c.measureText(t).width+20;c.fillStyle='rgba(0,0,0,.75)';c.fillRect((this.W-w)/2,10,w,26);c.fillStyle='#fff';c.textAlign='center';c.fillText(t,this.W/2,28);c.textAlign='left';setTimeout(()=>this.req(),1900)}
  }
  drawZone(c){const z=this.zone;if(!z)return;const a=this.toScreen(Math.min(z.x1,z.x2),Math.max(z.z1,z.z2)),b=this.toScreen(Math.max(z.x1,z.x2),Math.min(z.z1,z.z2));
    if(!this.hatch){const k=document.createElement('canvas');k.width=k.height=10;const g=k.getContext('2d');g.strokeStyle='rgba(255,140,0,.55)';g.lineWidth=2;g.beginPath();g.moveTo(0,10);g.lineTo(10,0);g.moveTo(-2,2);g.lineTo(2,-2);g.moveTo(8,12);g.lineTo(12,8);g.stroke();this.hatch=c.createPattern(k,'repeat')}
    c.save();c.fillStyle=this.hatch;c.fillRect(a.x,a.y,b.x-a.x,b.y-a.y);c.strokeStyle='#ff8c00';c.lineWidth=2;c.setLineDash([8,5]);c.strokeRect(a.x,a.y,b.x-a.x,b.y-a.y);c.restore();
    if(b.x-a.x>90)this.label(c,'Zóna miniher',a.x+8,a.y+18,13,'#ffd9a0')}
  label(c,t,x,y,sz,col){c.font=`600 ${sz}px system-ui`;c.lineWidth=3;c.strokeStyle='rgba(0,0,0,.8)';c.strokeText(t,x,y);c.fillStyle=col||'#fff';c.fillText(t,x,y)}
  drawPlayers(c){const big=this.opt.big,R=big?11:8,placed=[],arrows=[];const m=18;
    const list=this.players.filter(p=>p.x!=null).sort((a,b)=>(b.name===this.followName)-(a.name===this.followName));
    for(const p of list){const s=this.toScreen(p.x,p.z);const col=TEAM_COL[p.team]||'#e8ecef';
      if(s.x<-R||s.y<-R||s.x>this.W+R||s.y>this.H+R){if(this.opt.arrows!==false){const cx=this.W/2,cy=this.H/2,dx=s.x-cx,dy=s.y-cy,k=Math.min((cx-m)/Math.abs(dx||1e-9),(cy-m)/Math.abs(dy||1e-9));const ax=cx+dx*k,ay=cy+dy*k,ang=Math.atan2(dy,dx);
          const near=arrows.find(q=>Math.hypot(q.x-ax,q.y-ay)<26);if(near){near.n=(near.n||1)+1;near.ang=near.ang;continue}
          c.save();c.translate(ax,ay);c.rotate(ang);c.fillStyle=col;c.strokeStyle='#000';c.lineWidth=1.5;c.beginPath();c.moveTo(11,0);c.lineTo(-7,-8);c.lineTo(-7,8);c.closePath();c.fill();c.stroke();c.restore();
          arrows.push({x:ax,y:ay,name:p.name,ang,n:1,ini:(p.name[0]||'?').toUpperCase()})}continue}
      c.fillStyle=col;c.strokeStyle=p.name===this.followName?'#ffd23f':'#fff';c.lineWidth=p.name===this.followName?3.5:2;c.beginPath();c.arc(s.x,s.y,R,0,7);c.fill();c.stroke();
      c.fillStyle=p.team==='yellow'||!p.team?'#111':'#fff';c.font=`800 ${R+2}px system-ui`;c.textAlign='center';c.fillText((p.name[0]||'?').toUpperCase(),s.x,s.y+(R+2)*.35);c.textAlign='left';
      const fs=big?17:12;c.font=`600 ${fs}px system-ui`;const w=c.measureText(p.name).width,h=fs+2;
      const cand=[[R+4,fs*.35],[-R-4-w,fs*.35],[-w/2,-R-5],[-w/2,R+fs+3]];
      for(const[ox,oy]of cand){const bx=s.x+ox,by=s.y+oy-h+3;const r={x:bx,y:by,w,h};if(placed.some(q=>r.x<q.x+q.w&&r.x+r.w>q.x&&r.y<q.y+q.h&&r.y+r.h>q.y))continue;placed.push(r);this.label(c,p.name,bx,s.y+oy,fs,'#fff');break}}
    c.textAlign='center';for(const q of arrows)this.label(c,q.n>1?'+'+q.n:q.ini,q.x-Math.cos(q.ang)*20,q.y-Math.sin(q.ang)*20+4,11,'#fff');c.textAlign='left';
    this._arrows=arrows}
}

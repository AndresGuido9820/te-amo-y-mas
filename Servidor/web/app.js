'use strict';
const $=id=>document.getElementById(id);
const paths={
 settings:'M4 7h4m5 0h7M4 17h8m5 0h3 M13 7a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0M17 17a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0',
 frame:'M2 4h20v16H2z M5 7h14v10H5z',
 play:'M6 4l13 8-13 8Z',pause:'M6 5h3v14H6zM15 5h3v14h-3z',
 next:'M5 5l10 7-10 7zM18 5v14',prev:'M19 5L9 12l10 7zM6 5v14',
 plus:'M5 12h14M12 5v14',close:'M5 5l14 14M5 19L19 5',
 shuffle:'M3 6h2c5 0 8 12 13 12h3m-3-3 3 3-3 3M3 18h2c2 0 3-1 5-4m4-5c2-3 3-3 5-3h2m-3-3 3 3-3 3',
 heart:'M12 21C5 15 2 13 2 8a5.5 5.5 0 0 1 10-3 5.5 5.5 0 0 1 10 3c0 5-3 7-10 13Z',
 order:'M4 6h10M4 12h8M4 18h7M18 5v14m-3-3 3 3 3-3',
 clock:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M12 6v6l4 2',
 rotate:'M3 10a9 9 0 1 1 2 8M3 4v6h6',
 delete:'M4 6h16 M9 3h6M6 6l1 15h10l1-15M10 10v7m4-7v7',
 up:'M6 15l6-6 6 6',down:'M6 9l6 6 6-6'
};
function icon(name){
 const fill=['play','pause','next','prev'].includes(name)?'currentColor':'none';
 return '<svg viewBox="0 0 24 24" aria-hidden="true" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" fill="'+fill+'"><path d="'+paths[name]+'"/></svg>'
}
for(const el of document.querySelectorAll('[data-icon]'))el.insertAdjacentHTML('afterbegin',icon(el.dataset.icon));
for(const el of document.querySelectorAll('[data-close]'))el.onclick=()=>el.closest('dialog').close();
let state, favOnly=false, inFlight=false, noticeTimeout, reading=false;
const byID=id=>state.photos.find(p=>p.id===id);
const current=()=>byID(state.current);
function notice(msg){
 $('notice').textContent=msg;
 clearTimeout(noticeTimeout);
 noticeTimeout=setTimeout(()=>$('notice').textContent='',3400)
}
function error(id,msg=''){
 $(id).textContent=msg;$(id).hidden=!msg
}
function status(net,ok=false){
 $('net').textContent=net;$('net').classList.toggle('online',ok)
}
function pressed(id,x){$(id).setAttribute('aria-pressed',String(Boolean(x)))}
function pairing(){
 state=null;galleryKey='';showInk=false;
 document.querySelectorAll('dialog[open]').forEach(d=>d.close());
 $('wait').hidden=$('studio').hidden=$('settings').hidden=true;$('pair').hidden=false;
 $('grid').replaceChildren();$('current').removeAttribute('src');$('current').dataset.id='';$('large').removeAttribute('src');$('current').removeAttribute('data-id');
 $('coverart').src='/assets/demo.jpg';status('Sin vincular')
}
function requestID(){return Array.from(crypto.getRandomValues(new Uint32Array(4)),n=>n.toString(16).padStart(8,'0')).join('')}
async function api(path,body,key,attempt=1){
 const ctrl=new AbortController(), form=body instanceof FormData;
 const timeout=setTimeout(()=>ctrl.abort(),form?60000:10000);
 try{
  const headers={};
  if(key)headers['Idempotency-Key']=key;
  if(body&&!form)headers['Content-Type']='application/json';
  const res=await fetch('/api/'+path,{method:body?'POST':'GET',headers,body:form?body:JSON.stringify(body),cache:'no-store',signal:ctrl.signal});
  if(res.status===401&&path!=='pair'){pairing();if(path==='state')return;throw new Error('Vuelve a vincular el celular.')}
  const data=await res.json();
  if(!res.ok)throw new Error(data.error||'No se pudo completar la operación.');
  if(!state||data.revision>state.revision||path==='pair'||(data.revision===state.revision&&(data.displayStatus!==state.displayStatus||data.lastDisplayed!==state.lastDisplayed||data.simulation!==state.simulation))){
   state=data;
   $('wait').hidden=$('pair').hidden=true;$('settings').hidden=$('studio').hidden=false;
   render()
  }
  status('En línea',true);
  return res.headers.get('X-Photo-ID')
 }catch(err){
  if(err.name==='AbortError'||err instanceof TypeError||err instanceof SyntaxError){
   // Reuse the action receipt after a lost reply. Never retry a pairing code.
   if(key&&attempt===1&&navigator.onLine!==false){
    status('Reintentando…');
    await new Promise(done=>setTimeout(done,300));
    return api(path,body,key,2)
   }
   status('Sin conexión');
   throw new Error('No hay respuesta del marco. Revisa el Wi-Fi y vuelve a intentar.')
  }
  throw err
 }finally{clearTimeout(timeout)}
}
async function refresh(){
 if(document.hidden||reading||inFlight||!$('pair').hidden)return;
 reading=true;
 try{await api('state')}
 catch(e){if(!state){$('connecting').textContent=e.message;$('retry').hidden=false}}
 finally{reading=false}
}
$('pairform').onsubmit=async e=>{
 e.preventDefault();$('pairbutton').disabled=true;error('pairerror');
 try{await api('pair',{code:$('code').value});$('code').value=''}
 catch(e){error('pairerror',e.message)}
 finally{$('pairbutton').disabled=false}
};
$('retry').onclick=refresh;
document.addEventListener('visibilitychange',refresh);
window.addEventListener('online',refresh);
window.addEventListener('offline',()=>status('Sin conexión'));
setInterval(refresh,10000);
function action(name,params={}){return api('action',{action:name,...params},requestID())}
async function run(fn,err){
 if(inFlight||!state)return;
 inFlight=true;
 if(err)error(err);
 try{await fn()}
 catch(e){
  if(err)error(err,e.message);
  else notice(e.message)
 }finally{inFlight=false}
}
function imgURL(id,thumb=false){return (thumb?'/thumb/':'/photo/')+encodeURIComponent(id)+'.jpg'}
let galleryKey='';
function syncViewer(){
 if(!$('viewer').open)return;
 if(!current()){$('viewer').close();return}
 const image=$('current');
 if($('large').src!==image.src)$('large').src=image.src;
 $('large').alt=image.alt;
 $('large').dataset.type=image.dataset.type;
 $('vtitle').textContent=current().name;
 $('vindex').textContent=(state.photos.indexOf(current())+1)+' de '+state.photos.length;
 $('vink').textContent=showInk?'Ver foto':'Ver tinta';
 $('vprev').disabled=$('vnext').disabled=state.photos.length<2
}
$('vprev').onclick=()=>$('prev').click();
$('vnext').onclick=()=>$('next').click();
$('vink').onclick=()=>$('ink').click();
$('expand').onclick=()=>{
 if(Date.now()<(swipeUntil||0)||!state||!current())return;
 $('viewer').showModal();syncViewer()
};
let swipeUntil=0;
for(const id of ['expand','large']){
 const target=$(id);let begin;
 target.ontouchstart=e=>{const t=e.touches[0];begin=e.touches.length===1?[t.clientX,t.clientY]:null};
 target.ontouchcancel=()=>{begin=null};
 target.ontouchend=e=>{
  if(!begin||e.touches.length)return;
  const t=e.changedTouches[0], dx=t.clientX-begin[0],dy=t.clientY-begin[1];begin=null;
  if(Math.abs(dx)>55&&Math.abs(dx)>2*Math.abs(dy)){
    swipeUntil=Date.now()+400;$(dx<0?'next':'prev').click()
  }
 }
}
$('viewer').onkeydown=e=>{
 if(e.key==='ArrowRight')$('next').click();
 if(e.key==='ArrowLeft')$('prev').click()
};
function drawGallery(){
 const key=JSON.stringify([state.photos,favOnly]);
 if(key===galleryKey){
  for(const tile of $('grid').querySelectorAll('[data-id]'))tile.setAttribute('aria-current',String(tile.dataset.id===state.current));
  return
 }
 galleryKey=key;
 const list=state.photos.filter(p=>p.favorite||!favOnly), frag=document.createDocumentFragment();
 for(const p of list){
  const tile=document.createElement('button');
  tile.className='tile';tile.dataset.id=p.id;
  tile.setAttribute('aria-label','Mostrar '+p.name);tile.setAttribute('aria-current',String(p.id===state.current));
  const img=new Image();img.alt='';img.loading='lazy';img.src=imgURL(p.id,true);
  tile.append(img);
  if(p.favorite){const mark=document.createElement('span');mark.textContent='♥';tile.append(mark)}
  tile.onclick=()=>run(async()=>{await action('show',{id:p.id});notice('Foto seleccionada · Carrusel en pausa')});
  frag.append(tile)
 }

 $('grid').replaceChildren(frag);
 const n=list.length;
 $('total').textContent=n+(favOnly?' favorita':' foto')+(n===1?'':'s');
 const empty=$('empty');empty.hidden=n!==0;
 empty.querySelector('h3').textContent=favOnly?'Sin favoritas':'Tu álbum está vacío';
 empty.querySelector('p').textContent=favOnly?'Pulsa el corazón en una foto para verla aquí.':'Añade fotos para crear tu primer carrusel.';
 pressed('favorites',favOnly)
}
function panelStatus(){
 const sim=state.simulation!==false;
 $('modeText').textContent=sim?'Simulación':'Panel físico';
 $('mode').classList.toggle('real',!sim);
 $('output').textContent=sim?'El carrusel se reproduce aquí. El envío automático al panel está apagado.':(state.displayStatus||'Elige una foto y actualiza la pantalla.');
 const sent=byID(state.lastDisplayed);
 $('last').hidden=sim||!sent;
 $('livehint').hidden=sim;
 $('last').textContent=sent?'Último envío al panel · '+sent.name:'';
 $('refreshpanel').disabled=sim||!current()||updating;
}
let updating=false;
$('refreshpanel').onclick=()=>run(async()=>{
 if(state.simulation!==false||!current()||updating)return;
 updating=true;panelStatus();
 try{
  await action('refresh');
  notice('Solicitud enviada al marco.')
 }finally{updating=false;if(state)panelStatus()}
});
let showInk=false;
function drawMain(){
 const c=current(),id=c?.id||'empty';
 if(!c)showInk=false;
 const ink=showInk?'ink':'photo';
 $('ink').disabled=!c;
 $('ink').textContent=showInk?'Ver foto':'Ver tinta';
 $('expand').disabled=!c;
 pressed('ink',showInk);
 const image=$('current');
 if(image.dataset.id===id&&image.dataset.type===ink)return;
 image.dataset.id=id;image.dataset.type=ink;
 image.src=!c?'/assets/demo.jpg':showInk?'/ink/'+encodeURIComponent(id)+'.png':imgURL(id);
 image.alt=(showInk?'Vista tricolor · ':'')+(c?.name||'Ejemplo');
 syncViewer()
}
$('ink').onclick=()=>{showInk=!showInk;drawMain()};
$('current').onerror=()=>{
 if(state&&showInk){showInk=false;drawMain();notice('No se pudo cargar la vista de tinta.')}
};
function render(){
 const c=current(), n=state.photos.length;
 drawMain();
 $('title').textContent=c?.name||'Ejemplo · Añade tu primera foto';
 $('index').textContent=c?(state.photos.indexOf(c)+1)+' / '+n:'';
 $('toggle').innerHTML=icon(state.playing?'pause':'play');
 $('toggle').setAttribute('aria-label',state.playing?'Pausar':'Reproducir');
 $('favorite').setAttribute('aria-label',c?.favorite?'Quitar de favoritas':'Marcar favorita');
 pressed('favorite',c?.favorite);pressed('shuffle',state.shuffle);
 for(const key of ['next','prev','shuffle'])$(key).disabled=n<2;
 $('toggle').disabled=!state.playing&&n<2;
 $('favorite').disabled=$('order').disabled=!n;
 panelStatus();drawGallery();tick();syncViewer()
}
function duration(s){
 const [size,unit]=s%86400===0?[86400,'día']:s%3600===0?[3600,'h']:s%60===0?[60,'min']:[1,'s'];
 return s/size+' '+unit+(size===86400&&s>86400?'s':'')
}
function tick(){
 if(!state||document.hidden)return;
 const remaining=Math.max(0,state.nextAt-Math.floor(Date.now()/1000));
 const play=state.playing, quiet=play&&state.quietEnd&&(!state.nextAt||remaining>state.interval+5);
 $('progress').hidden=!play||quiet;
 $('progress').value=Math.min(100,Math.max(0,100-100*remaining/state.interval));
 const txt=state.photos.length<2?'Necesitas dos fotos para reproducir el carrusel.':
  quiet?'Programado · Pausa hasta las '+state.quietEnd:
  play?'Siguiente en '+(remaining>=3600?Math.floor(remaining/3600)+' h ':'')+String(Math.floor(remaining/60)%60).padStart(2,'0')+':'+String(remaining%60).padStart(2,'0'):
  'En pausa · Cada '+duration(state.interval);
 if($('timing').textContent!==txt)$('timing').textContent=txt;
 if(play&&state.nextAt&&remaining===0&&state.nextAt!==tick.expired){tick.expired=state.nextAt;refresh()}
}
setInterval(tick,1000);
$('prev').onclick=()=>run(()=>action('prev'));
$('next').onclick=()=>run(()=>action('next'));
$('toggle').onclick=()=>run(()=>action(state.playing?'pause':'play'));
$('favorite').onclick=()=>run(()=>action('favorite',{id:state.current,favorite:!current().favorite}));
$('favorites').onclick=()=>{favOnly=!favOnly;drawGallery()};
$('shuffle').onclick=()=>run(()=>{const {quietStart,quietEnd,interval,shuffle}=state;return action('settings',{quietStart,quietEnd,interval,shuffle:!shuffle})});
function editNight(){
 $('night').hidden=!$('quiet').checked;
 for(const id of ['from','until'])$(id).required=$('quiet').checked
}
$('quiet').onchange=editNight;
$('schedule').onclick=$('settings').onclick=()=>{
 if(!Array.from($('interval').options).some(o=>Number(o.value)===state.interval))$('interval').add(new Option(duration(state.interval),state.interval));
 for(const option of $('interval').options)option.disabled=option.hidden=!state.simulation&&Number(option.value)<180;
 $('interval').value=state.simulation?state.interval:Math.max(180,state.interval);$('random').checked=state.shuffle;
 $('quiet').checked=Boolean(state.quietStart);$('from').value=state.quietStart||'22:00';$('until').value=state.quietEnd||'07:00';
 editNight();error('preferror');
 $('device').textContent=state.name+(state.simulation?' · Simulación':' · Panel físico');
 $('storage').textContent=(state.freeMB/1024).toLocaleString('es-CO',{maximumFractionDigits:1})+' GB libres en la Raspberry';
 $('prefs').showModal()
};
$('prefsform').onsubmit=e=>{
 e.preventDefault();
 run(async()=>{
  const quietStart=$('quiet').checked?$('from').value:'', quietEnd=$('quiet').checked?$('until').value:'';
  if(!state.simulation&&Number($('interval').value)<180)throw new Error('El panel necesita 3 minutos de reposo.');
  if(quietStart&&quietStart===quietEnd)throw new Error('Elige horas distintas para la pausa.');
  await action('settings',{interval:Number($('interval').value),shuffle:$('random').checked,quietStart,quietEnd});
  $('prefs').close();notice('Programación guardada')
 },'preferror')
};
let sorted=[];
function drawOrder(){
 $('rows').replaceChildren();
 sorted.forEach((p,i)=>{
  const row=document.createElement('div');row.className='item';
  const image=new Image();image.src=imgURL(p.id,true);image.alt='';image.loading='lazy';
  const title=document.createElement('b');title.textContent=(i+1)+'. '+p.name;
  row.append(image,title);
  for(const [glyph,label,step] of [['up','Subir',-1],['down','Bajar',1],['delete','Eliminar',0]]){
   const button=document.createElement('button');button.className='icon'+(!step?' danger':'');
   button.innerHTML=icon(glyph);button.setAttribute('aria-label',label+' '+p.name);
   button.disabled=!sorted[i+step];
   button.onclick=()=>{
    if(inFlight)return;
    if(step){
     [sorted[i],sorted[i+step]]=[sorted[i+step],sorted[i]];drawOrder()
    }else if(confirm('¿Eliminar «'+p.name+'» del marco ahora? La foto original seguirá en tu celular.')){
     run(async()=>{
      await action('delete',{id:p.id});sorted.splice(i,1);drawOrder();
      if(!sorted.length)$('sort').close()
     },'sorterror')
    }
   };
   row.append(button)
  }
  $('rows').append(row)
 })
}
$('order').onclick=()=>{sorted=state.photos.slice();error('sorterror');drawOrder();$('sort').showModal()};
$('saveorder').onclick=()=>run(async()=>{
 await action('order',{ids:sorted.map(p=>p.id)});$('sort').close();notice('Orden guardado')
},'sorterror');
// Only one full-resolution source is decoded at a time, even with a large selection.
const cv=$('canvas'),ctx=cv.getContext('2d',{willReadFrequently:true});
let selection=[], active, drag, bitmap, sending=false, serial=0, paintToken=0;
const defaults=()=>({fit:'cover',tone:'paper',rotate:0,x:.5,y:.5});
const clamp=(n,max=1)=>Math.min(max,Math.max(n,0));
function pickFiles(){if(!inFlight)$('files').click()}
$('add').onclick=pickFiles;
function release(){
 ++serial;
 selection.forEach(p=>URL.revokeObjectURL(p.url));
 selection=[];bitmap=drag=active=null;
 ctx.clearRect(0,0,cv.width,cv.height)
}
$('editor').onclose=release;
$('editor').oncancel=e=>{if(sending)e.preventDefault()};
$('files').onchange=e=>{
 const files=Array.from(e.target.files);e.target.value='';
 if(!files.length)return;
 release();
 selection=files.map(file=>({name:file.name.replace(/\.[^.]+$/,'').slice(0,60)||'Foto',url:URL.createObjectURL(file),...defaults()}));
 $('editor').showModal();populate()
};
function populate(){
 $('queue').replaceChildren();
 for(const [i,p] of selection.entries()){
  const b=document.createElement('button');b.className='tile';b.setAttribute('aria-label','Editar foto '+(i+1));
  b.textContent=i+1;b.onclick=()=>select(p);p.btn=b;$('queue').append(b)
 }
 select(selection[0])
}
async function prepare(p){
 if(p.blob)return;
 const im=new Image();im.src=p.url;
 try{await im.decode()}catch{throw new Error('No se puede abrir «'+p.name+'». Prueba con una foto JPEG o quítala del grupo.')}
 const maxSide=1920,k=Math.min(1,maxSide/Math.max(im.naturalWidth,im.naturalHeight));
 const aux=document.createElement('canvas');
 aux.width=Math.max(1,Math.round(im.naturalWidth*k));aux.height=Math.max(1,Math.round(im.naturalHeight*k));
 const cx=aux.getContext('2d');cx.fillStyle='#fff';cx.fillRect(0,0,aux.width,aux.height);
 cx.imageSmoothingQuality='high';cx.drawImage(im,0,0,aux.width,aux.height);
 p.blob=await new Promise(resolve=>aux.toBlob(resolve,'image/jpeg',.92));
 if(!p.blob)throw new Error('No se pudo preparar la foto. Prueba con una más pequeña.');
 const t=document.createElement('canvas');t.width=t.height=90;
 const s=Math.min(aux.width,aux.height);
 t.getContext('2d').drawImage(aux,(aux.width-s)/2,(aux.height-s)/2,s,s,0,0,90,90);
 const thumb=new Image();thumb.alt='';thumb.src=t.toDataURL('image/jpeg',.75);
 p.btn.replaceChildren(thumb);aux.width=t.width=0
}
let preparations=Promise.resolve();
async function select(p){
 if(sending||!selection.includes(p))return;
 const now=++serial;
 active=p;bitmap=drag=null;
 error('ederror');$('filename').textContent=p.name;$('qnum').textContent=(selection.indexOf(p)+1)+' / '+selection.length;
 for(const item of selection)item.btn.setAttribute('aria-current',String(item===p));
 p.btn.scrollIntoView({block:'nearest',inline:'nearest'});
 cv.classList.add('busy');
 $('save').disabled=$('send').disabled=true;
 updateButtons();
 try{
  preparations=preparations.catch(()=>{}).then(()=>now===serial?prepare(p):null);
  await preparations;
  if(now!==serial)return;
  const im=new Image(),url=URL.createObjectURL(p.blob);
  im.src=url;
  try{await im.decode()}finally{URL.revokeObjectURL(url)}
  if(now!==serial)return;
  bitmap=im;paint();
  $('save').disabled=$('send').disabled=false
 }catch(e){
  if(now===serial){ctx.clearRect(0,0,cv.width,cv.height);error('ederror',e.message)}
 }finally{if(now===serial)cv.classList.remove('busy')}
}
function updateButtons(){
 for(const key of ['cover','contain','color','mono','paper','bold'])pressed(key,key===active.fit||key===active.tone)
}
// The panel has three physical inks. Match imagen/tone.go, including dither phase.
const bayer=[0,8,2,10,12,4,14,6,3,11,1,9,15,7,13,5];
function applyTone(tone){
 if(tone==='color')return;
 const data=ctx.getImageData(0,0,cv.width,cv.height),p=data.data;
 for(let y=0,i=0;y<cv.height;y++)for(let x=0;x<cv.width;x++,i+=4){
  const t=8+16*bayer[(y&3)*4+(x&3)];
  let r=p[i],g=p[i+1],b=p[i+2];
  if(tone==='bold'){
   const d=r-Math.max(g,b), y0=(77*r+150*g+29*b+128)>>8;
   const base=clamp(Math.trunc((3*y0-216)/2),255), sat=clamp(2*d-55,255);
   r=clamp(base+sat,255); g=b=clamp(base-sat,255)
  }
  const l=(77*r+150*g+29*b+128)>>8;
  const a=tone==='mono'?0:clamp(Math.floor((r-Math.max(g,b)-48)*255/160),255);
  const red=t<a, white=!red&&t<l+((179*a+128)>>8);
  p[i]=(red||white)?255:0;p[i+1]=p[i+2]=white?255:0
 }
 ctx.putImageData(data,0,0)
}
function geometry(){
 const swap=active.rotate%180!==0;
 const w=swap?bitmap.height:bitmap.width,h=swap?bitmap.width:bitmap.height;
 const k=(active.fit==='cover'?Math.max:Math.min)(cv.width/w,cv.height/h);
 return {dx:cv.width-w*k,dy:cv.height-h*k,k}
}
function paint(){
 if(!bitmap)return;
 const {dx,dy,k}=geometry();
 ctx.fillStyle='white';ctx.fillRect(0,0,cv.width,cv.height);
 ctx.save();ctx.translate(cv.width/2+(active.x-.5)*dx,cv.height/2+(active.y-.5)*dy);
 ctx.rotate(active.rotate*Math.PI/180);
 const w=bitmap.width*k,h=bitmap.height*k;
 ctx.drawImage(bitmap,-w/2,-h/2,w,h);ctx.restore();applyTone(active.tone);
 $('hint').textContent=(Math.abs(dx)<1&&Math.abs(dy)<1)?'La foto ya coincide con la proporción del marco.':'Arrastra la foto para ajustar su posición.'
}
for(const el of document.querySelectorAll('[data-fit],[data-tone]'))el.onclick=()=>{
 if(el.dataset.fit){active.fit=el.dataset.fit;active.x=active.y=.5}
 else active.tone=el.dataset.tone;
 updateButtons();paint()
};
$('rotate').onclick=()=>{active.rotate=(active.rotate+90)%360;active.x=active.y=.5;paint()};
$('reset').onclick=()=>{Object.assign(active,defaults());updateButtons();paint()};
cv.onpointerdown=e=>{
 if(!bitmap||sending)return;
 cv.setPointerCapture(e.pointerId);
 drag={...geometry(),x:active.x,y:active.y,px:e.clientX,py:e.clientY,id:e.pointerId}
};
cv.onpointermove=e=>{
 if(!drag||e.pointerId!==drag.id||sending)return;
 const scale=cv.width/cv.clientWidth;
 if(Math.abs(drag.dx)>1)active.x=clamp(drag.x+(e.clientX-drag.px)*scale/drag.dx);
 if(Math.abs(drag.dy)>1)active.y=clamp(drag.y+(e.clientY-drag.py)*scale/drag.dy);
 cancelAnimationFrame(paintToken);paintToken=requestAnimationFrame(paint)
};
cv.onpointerup=cv.onpointercancel=cv.onlostpointercapture=()=>{drag=null};
$('omit').onclick=()=>{
 const i=selection.indexOf(active);URL.revokeObjectURL(active.url);selection.splice(i,1);
 if(!selection.length)$('editor').close();else populate()
};
function save(show){
 run(async()=>{
  sending=true;
  const enabled=Array.from($('editor').querySelectorAll('button:not(:disabled)'));
  enabled.forEach(b=>b.disabled=true);
  const target=active;
  try{
   for(const [i,p] of selection.entries()){
    $('save').textContent=(i+1)+' / '+selection.length;
    await prepare(p);
    const form=new FormData();form.append('file',p.blob,'foto.jpg');
    for(const key of ['name','tone','fit','rotate','x','y'])form.append(key,String(p[key]));
    const ids=new Set(state.photos.map(s=>s.id));
    p.saved=await api('upload',form,requestID());
    if(!state)return;
    p.saved=p.saved||state.photos.find(s=>!ids.has(s.id))?.id
   }
   if(show){
    if(!target.saved)throw new Error('La foto ya está en el álbum. Selecciónala allí.');
    await action('show',{id:target.saved})
   }
   favOnly=false;drawGallery();$('editor').close();
   notice(show?'Foto seleccionada en el marco':'Álbum actualizado')
  }finally{
   sending=false;enabled.forEach(b=>b.disabled=false);$('save').textContent='Agregar'
  }
 },'ederror')
}
$('send').onclick=()=>save(true);$('save').onclick=()=>save(false);
refresh();

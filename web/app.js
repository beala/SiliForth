'use strict'
const $=id=>document.getElementById(id), fmt=n=>Math.round(n).toLocaleString('en-US')
const time=n=>[Math.floor(n/3600),Math.floor(n/60)%60,Math.floor(n%60)].map(x=>String(x).padStart(2,'0')).join(':')
let state={}, offset=0, busy=false, serial=Promise.resolve(), online=false
const term=new Terminal({fontSize:innerWidth<700?12:15,fontFamily:'"DejaVu Sans Mono",monospace',
  cursorBlink:true,convertEol:true,scrollback:8000,disableStdin:true,theme:{background:'#060b11',foreground:'#d3e3ed',cursor:'#50ebc4'}})
term.open($('term'))
function fit(){
  const rect=$('term').getBoundingClientRect(),cell=document.querySelector('.xterm-screen').getBoundingClientRect()
  if(cell.width && cell.height)term.resize(Math.max(20,Math.floor((rect.width-16)*term.cols/cell.width)),Math.max(5,Math.floor(rect.height*term.rows/cell.height)))
}
new ResizeObserver(fit).observe($('term'))
async function api(path,payload){
  const r=await fetch('/'+path,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(payload),signal:AbortSignal.timeout(5000)})
  if(!r.ok)throw Error('Request failed ('+r.status+'). Check the board log.')
  return r.json()
}
function send(data){
  if(!state.ready||!online)return
  const id=state.id
  for(let i=0;i<data.length;i+=240){
    const chunk=data.slice(i,i+240)
    serial=serial.then(()=>api('input',{id,data:chunk})).catch(e=>{$('notice').textContent=e.message})
  }
}
term.onData(send)
$('clear').onclick=()=>term.clear()
$('save').onclick=()=>{
  const a=document.createElement('a'),b=term.buffer.active
  const text=Array.from({length:b.length},(_,i)=>b.getLine(i).translateToString(true)).join('\n')
  a.href=URL.createObjectURL(new Blob([text],{type:'text/plain'}));a.download='quadrf-console.txt';a.click()
  setTimeout(()=>URL.revokeObjectURL(a.href),1000)
}
document.querySelectorAll('[data-key]').forEach(b=>b.onclick=()=>{send(b.dataset.key+'\r');term.focus()})
// Type lines into Forth one at a time, each after the previous one has
// answered ok>, so the echo and the prompts do not run into each other.
let typing=false
async function type(lines){
  if(typing||!state.ready||$('fabric').hidden)return
  typing=true
  document.querySelectorAll('#fabric .keys button').forEach(b=>b.disabled=true)
  const id=state.id
  try{
    for(const [k,line] of lines.entries()){
      const before=total,until=Date.now()+120000
      $('progress').textContent='Typing line '+(k+1)+' of '+lines.length
      send(line+'\r')
      while(!(total>before && transcript.endsWith('ok> '))){
        if(state.id!==id||$('fabric').hidden)throw Error('Stopped typing: Forth went away')
        if(Date.now()>until)throw Error('Stopped typing: no ok> after line '+(k+1))
        await new Promise(r=>setTimeout(r,30))
      }
    }
  }catch(e){$('notice').textContent=e.message}
  finally{
    typing=false;$('progress').textContent=''
    document.querySelectorAll('#fabric .keys button').forEach(b=>b.disabled=false)
  }
  term.focus()
}
document.querySelectorAll('[data-lines]').forEach(b=>b.onclick=()=>type(b.dataset.lines.split('|')))
// Type a demo file. Comments and blank lines are left out.
async function define(url,keep){
  try{
    const response=await fetch(url)
    if(!response.ok)throw Error('Cannot load the definitions')
    await type((await response.text()).split('\n').filter(keep))
  }catch(e){$('notice').textContent=e.message}
}
$('mandelbrot').onclick=()=>define('/mandelbrot.fs',line=>line.startsWith(': '))
$('life').onclick=()=>define('/life.fs',line=>line.trim() && !line.startsWith('\\'))
$('life32').onclick=()=>define('/life32.fs',line=>line.trim() && !line.startsWith('\\'))
$('cpu').onclick=()=>define('/cpu.fs',line=>line.trim() && !line.startsWith('\\'))
$('draw').onclick=()=>define('/draw.fs',line=>line.trim() && !line.startsWith('\\'))
$('sound').onclick=()=>define('/sound.fs',line=>line.trim() && !line.startsWith('\\'))
$('lifebig').onclick=()=>define('/lifebig.fs',line=>line.trim() && !line.startsWith('\\'))
$('interrupt').onclick=()=>{send('\x03');term.focus()}
$('action').onclick=async()=>{
  if(busy||!online)return
  if(state.active&&!confirm('Stop Linux and restore the factory image? All guest files will be lost.'))return
  busy=true;$('action').disabled=true
  try{await api(state.active?'stop':'boot',{id:state.id})}
  catch(e){$('notice').textContent=e.message}
  finally{busy=false}
}
for(const name of ['Demand fills','Prefetch hits','Prefetch use','Dirty writebacks','Zero fills','Retries','Rejected records']){
  const row=document.createElement('div');row.className='row';row.textContent=name;row.append(document.createElement('b'));$('stats').append(row)
}
function graph(samples){
  const last=samples.at(-1),values=[],t=last?.[0]||0
  for(let i=1;i<samples.length;i++){
    const a=samples[i-1],b=samples[i]
    values.push([360-(t-b[0])*12,(b[1]-a[1])/(b[0]-a[0])])
  }
  const peak=Math.max(1,...values.map(v=>v[1]))
  const points=values.map(([x,y])=>x.toFixed(1)+' '+(88-y*84/peak).toFixed(1))
  const path=points.length?'M'+points.join('L'):''
  $('curve').setAttribute('d',path)
  $('area').setAttribute('d',path?path+'L360 90L'+values[0][0]+' 90Z':'')
  $('peak').textContent=path?'Peak '+fmt(peak):'Waiting for data'
  $('rate').textContent=path?fmt(values.at(-1)[1]):'—'
  const metrics=last?[fmt(last[2]),fmt(last[6]),last[7]?(100*last[6]/last[7]).toFixed(1)+'%':'—',fmt(last[3]),fmt(last[4]),fmt(last[5]),fmt(last[8])]:[]
  document.querySelectorAll('.row b').forEach((b,i)=>b.textContent=metrics[i]||'—')
}
function show(s){
  const fresh=s.id!==state.id||s.offset!==offset
  if(fresh){term.reset();offset=s.offset;transcript='';total=0;diagram=''}
  if(s.output){const bytes=Uint8Array.from(atob(s.output),x=>x.charCodeAt(0));term.write(bytes);offset+=bytes.length;const text=new TextDecoder().decode(bytes).replace(/\r/g,'');total+=text.length;transcript=(transcript+text).slice(-16384)}
  $('idle').hidden=offset>0
  $('idle').querySelector('h1').textContent=s.active?s.phase+'…':s.phase==='Check log'?'Launcher stopped':'Ready to boot'
  $('idle').querySelector('p').textContent=s.active?'Follow the hardware checks in the board log below.':'Booting pauses the radio GUI until restoration.'
  $('phase').textContent=s.phase;$('phase').className=s.ready?'on':''
  $('action').textContent=s.active?'■  Stop & restore':'▶  Boot Linux'
  $('action').className=s.active?'stop':''
  $('action').disabled=busy||s.stopping
  $('clock').textContent=time(s.elapsed)
  $('temp').textContent=s.active&&s.temp!=null?s.temp.toFixed(1)+'°C':'—'
  $('rpm').textContent=s.active&&s.rpm!=null?fmt(s.rpm):'—'
  if(s.fault)$('notice').textContent=s.fault
  else if(state.fault)$('notice').textContent=''
  $('boot').textContent=s.boot?s.boot.toFixed(2)+' s':'—'
  $('live').textContent=s.active&&s.samples.length&&!s.stopping?'LIVE':s.samples.length?'LAST RUN':'IDLE'
  $('live').className=$('live').textContent==='LIVE'?'on':''
  $('last').textContent=s.log.at(-1)||'No active session'
  $('logs').textContent=s.log.join('\n')
  $('tip').textContent=s.ready?'At qr> type forth or sh. Return with bye or exit.':s.active?'Terminal input unlocks at the Linux prompt.':'Guest files live in RAM for this session only.'
  term.options.disableStdin=!s.ready
  document.querySelectorAll('.keys button').forEach(b=>b.disabled=!s.ready)
  if(s.ready&&!state.ready)term.focus()
  if(s.phase==='Check log'&&state.phase!==s.phase)document.querySelector('details').open=true
  forthPanel(s);updateMap(s);graph(s.samples);state=s
}
async function poll(){
  try{
    const s=await api('state',{id:state.id,offset,after:lastMap})
    if(!online)$('notice').textContent=''
    online=true;show(s)
  }catch(e){
    online=false;$('action').disabled=true;$('phase').textContent='Offline';$('notice').textContent=e.message
  }
  setTimeout(poll,typing?50:online&&state.active?240:700)
}

// Transfer sparse deltas only. Pin the first window independently of live history.
let playback=null,early=[],recent=[],frozen=null,lastMap=0,source='recent',layer=0,selected=-1
const colors=['#74afff','#50ebc4','#c3a0ff','#ffae70']
const address=n=>'0x'+(0x40000000+n).toString(16).toUpperCase()
function decode([id,t,data]){
  const depth=data[0],used=data[1],cells=new Uint32Array(513*4),sum=[0,0,0,0]
  for(let i=11+depth;i<data.length;i+=5){
    const cell=data[i]
    for(let j=0;j<4;j++){
      cells[4*cell+j]=data[i+1+j]
      sum[j]+=data[i+1+j]
    }
  }
  return {id,t,cells,sum,used,distribution:data.slice(3+depth,11+depth),chain:depth?data.slice(2,3+depth):[]}
}
function updateMap(s){
  if(s.id!==state.id){
    stopPlayback();early=[];recent=[];frozen=null;lastMap=0;source='recent';selected=-1
  }
  for(const raw of s.maps||[]){
    const f=decode(raw)
    if(f.id<=151)early.push(f)
    recent.push(f)
    if(recent.length>151)recent.shift()
    lastMap=f.id
  }
  if(!$('memory').hidden)drawMap()
}
function view(memory){
  if(!memory)stopPlayback()
  $('memory').hidden=memory!==true
  $('grid').hidden=memory!=='grid'
  $('display').hidden=memory!=='display'
  document.querySelector('.console').hidden=!!memory
  $('terminalTab').setAttribute('aria-pressed',!memory)
  $('memoryTab').setAttribute('aria-pressed',memory===true)
  $('gridTab').setAttribute('aria-pressed',memory==='grid')
  $('displayTab').setAttribute('aria-pressed',memory==='display')
  if(memory===true)drawMap()
  else if(!memory){fit();term.focus()}
}
$('memoryTab').onclick=()=>view(true)
$('gridTab').onclick=()=>view('grid')
$('displayTab').onclick=()=>view('display')
// Typing on the display: browser keys become Linux key codes for the guest's
// keyboard. Order matters, so they go through the same queue as the terminal.
const keyCodes={Escape:1,Digit1:2,Digit2:3,Digit3:4,Digit4:5,Digit5:6,Digit6:7,Digit7:8,Digit8:9,Digit9:10,Digit0:11,Minus:12,Equal:13,Backspace:14,Tab:15,
  KeyQ:16,KeyW:17,KeyE:18,KeyR:19,KeyT:20,KeyY:21,KeyU:22,KeyI:23,KeyO:24,KeyP:25,BracketLeft:26,BracketRight:27,Enter:28,ControlLeft:29,
  KeyA:30,KeyS:31,KeyD:32,KeyF:33,KeyG:34,KeyH:35,KeyJ:36,KeyK:37,KeyL:38,Semicolon:39,Quote:40,Backquote:41,ShiftLeft:42,Backslash:43,
  KeyZ:44,KeyX:45,KeyC:46,KeyV:47,KeyB:48,KeyN:49,KeyM:50,Comma:51,Period:52,Slash:53,ShiftRight:54,AltLeft:56,Space:57,CapsLock:58,
  ControlRight:97,AltRight:100,Home:102,ArrowUp:103,PageUp:104,ArrowLeft:105,ArrowRight:106,End:107,ArrowDown:108,PageDown:109,Insert:110,Delete:111}
const modifiers={Shift:false,Control:false,Alt:false}
for(const [type,down] of [['keydown',1],['keyup',0]])$('pixels').addEventListener(type,event=>{
  const code=keyCodes[event.code]
  if(!code||!state.ready)return
  event.preventDefault()
  // The guest repeats a held key by itself.
  if(event.repeat)return
  // Shift, Ctrl and Alt follow what the browser says is held, in case one
  // went down or up while the picture did not have the keyboard.
  const keys=[]
  for(const [name,held,mod] of [['Shift',event.shiftKey,42],['Control',event.ctrlKey,29],['Alt',event.altKey,56]]){
    if(event.key===name)modifiers[name]=!!down
    else if(modifiers[name]!==held){modifiers[name]=held;keys.push([mod,held?1:0])}
  }
  keys.push([code,down])
  const id=state.id
  serial=serial.then(()=>api('key',{id,keys})).catch(e=>{$('notice').textContent=e.message})
})
// The guest's display, straight from the Pi's copy of its pixels.
async function drawDisplay(){
  try{
    if($('display').hidden||!state.active)return
    const response=await fetch('/display',{signal:AbortSignal.timeout(4000)})
    if(response.status!==200){$('displayInfo').textContent='No picture yet';return}
    const from=new Uint32Array(await response.arrayBuffer()),ctx=$('pixels').getContext('2d')
    const image=ctx.createImageData(320,240),to=new Uint32Array(image.data.buffer)
    let lit=0
    for(let k=0;k<76800;k++){
      const p=from[k]&0xffffff
      if(p)lit++
      to[k]=0xff000000|(p&255)<<16|p&0xff00|p>>16
    }
    ctx.putImageData(image,0,0)
    $('displayInfo').textContent='320 × 240 · '+lit.toLocaleString()+' pixels lit'
  }catch(e){}
  finally{setTimeout(drawDisplay,250)}
}
drawDisplay()
// The guest's sound. Forth or a frozen machine writes samples into a ring in
// coprocessor memory and then a count of how many it has written. We play
// what the count covers, half a second after first seeing that count, by
// when the guest has sent those samples home from the FPGA's cache.
let sound=null,soundAt=null,soundNext=0,soundSeen=[]
$('listen').onclick=()=>{
  if(sound){sound.close();sound=null;$('listen').setAttribute('aria-pressed',false);$('soundInfo').textContent='';return}
  // On an iPhone the ring/silent switch mutes Web Audio unless the page
  // says it is playing media.
  if(navigator.audioSession)try{navigator.audioSession.type='playback'}catch(e){}
  sound=new AudioContext();soundAt=null;soundSeen=[]
  $('listen').setAttribute('aria-pressed',true)
  hear(sound)
}
async function hear(mine){
  if(sound!==mine)return
  try{
    const reply=state.active&&await fetch('/audio',{signal:AbortSignal.timeout(4000)})
    if(reply&&reply.status===200){
      const [count,said]=new Uint32Array(await reply.arrayBuffer()),rate=said>=8000&&said<=48000?said:16000,now=performance.now()
      // A count that went backwards is a producer that started again.
      if(soundAt===null||count<soundAt){soundAt=soundAt===null?count:0;soundSeen=[]}
      soundSeen.push([now,count])
      let ready=soundAt
      while(soundSeen.length&&soundSeen[0][0]<=now-500)ready=soundSeen.shift()[1]
      if(ready-soundAt>32768)soundAt=ready-32768
      if(ready>soundAt){
        const data=await fetch('/audio?from='+soundAt+'&to='+ready,{signal:AbortSignal.timeout(4000)})
        const cells=new Int32Array(await data.arrayBuffer())
        if(sound===mine&&cells.length){
          const buffer=mine.createBuffer(1,cells.length,rate),out=buffer.getChannelData(0)
          for(let k=0;k<cells.length;k++)out[k]=Math.max(-1,Math.min(1,cells[k]/32768))
          const node=mine.createBufferSource()
          node.buffer=buffer;node.connect(mine.destination)
          // After silence, wait a moment so the samples that follow can join on.
          if(soundNext<mine.currentTime)soundNext=mine.currentTime+0.4
          node.start(soundNext);soundNext+=buffer.duration
          soundAt=ready
        }
      }
      $('soundInfo').textContent=count.toLocaleString()+' samples · '+rate/1000+' kHz'+(mine.currentTime<soundNext?' · playing':'')
    }
  }catch(e){}
  finally{setTimeout(()=>hear(mine),150)}
}
// The Life grid, straight from the Pi's copy of coprocessor memory.
let gridShown=null
async function drawGrid(){
  try{
    if($('grid').hidden||!state.active)return
    const response=await fetch('/copro',{signal:AbortSignal.timeout(4000)})
    if(response.status!==200){$('gridInfo').textContent='No grid yet';return}
    const words=new Uint32Array(await response.arrayBuffer())
    const rows=words[2],canvas=$('cells'),ctx=canvas.getContext('2d')
    if(canvas.height!==rows)canvas.height=rows
    const image=ctx.createImageData(1024,rows),pixels=new Uint32Array(image.data.buffer)
    let alive=0
    for(let k=0;k<32*rows;k++){
      const word=words[3+k]
      for(let b=0;b<32;b++){
        const on=word>>>b&1
        alive+=on
        pixels[32*k+b]=on?0xffc4eb50:0xff1a1108
      }
    }
    ctx.putImageData(image,0,0)
    gridShown={gen:words[1],rows,alive,words}
    $('gridInfo').textContent='generation '+words[1].toLocaleString()+' · 1024 × '+rows+' · '+alive.toLocaleString()+' alive'
  }catch(e){}
  finally{setTimeout(drawGrid,500)}
}
drawGrid()
$('terminalTab').onclick=()=>view(false)
const frames=()=>frozen||(source==='early'?early:recent)
function stopPlayback(){
  clearInterval(playback)
  playback=null
  $('play').textContent='▶ Replay'
}
$('play').onclick=()=>{
  if(playback!==null){stopPlayback();return}
  if(!frames().length)return
  if(!frozen)frozen=frames().slice()
  const seek=$('seek')
  if(+seek.value>=frozen.length-1)seek.value=0
  $('play').textContent='Ⅱ Pause'
  drawMap()
  playback=setInterval(()=>{
    if(+seek.value>=frozen.length-1){stopPlayback();return}
    seek.value=+seek.value+1
    drawMap()
  },200)
}
function pauseAt(i){
  stopPlayback()
  if(!frames().length)return
  if(!frozen)frozen=frames().slice()
  $('seek').value=i
  drawMap()
}
$('seek').oninput=e=>pauseAt(+e.target.value)
$('history').onclick=e=>pauseAt(Math.floor(e.offsetX/$('history').clientWidth*frames().length))
$('window').onchange=()=>drawMap()
$('follow').onclick=()=>{
  stopPlayback()
  if(!frozen)return pauseAt(frames().length-1)
  source='recent';frozen=null;drawMap()
}
$('recent').onclick=()=>{stopPlayback();source='recent';frozen=null;drawMap()}
$('early').onclick=()=>{stopPlayback();source='early';frozen=null;drawMap()}
const legend=[...$('legend').children]
legend.forEach((b,i)=>{
  if(i)b.style.setProperty('--dot',colors[i-1])
  b.onclick=()=>{layer=i;drawMap()}
})
function canvas(id){
  const el=$(id),w=el.clientWidth,h=el.clientHeight,d=devicePixelRatio
  el.width=w*d;el.height=h*d
  const ctx=el.getContext('2d')
  ctx.scale(d,d);return [ctx,w,h]
}
function choose(e){
  const el=$('tiles')
  selected=Math.floor(e.offsetX/el.clientWidth*32)+32*Math.floor(e.offsetY/el.clientHeight*16)
  drawMap()
}
$('tiles').onpointermove=choose
$('tiles').onclick=choose
$('tiles').onkeydown=e=>{
  const delta={ArrowLeft:-1,ArrowRight:1,ArrowUp:-32,ArrowDown:32}[e.key]
  if(delta){e.preventDefault();selected=Math.max(0,Math.min(511,selected+delta));drawMap()}
}
function drawMap(){
  if($('memory').hidden)return
  const list=frames(),seek=$('seek')
  $('follow').textContent=frozen?'Resume':'Pause'
  for(const id of ['early','recent'])$(id).setAttribute('aria-pressed',source===id)
  legend.forEach((b,i)=>b.setAttribute('aria-pressed',layer===i))
  seek.max=Math.max(0,list.length-1)
  if(!frozen)seek.value=seek.max
  const pos=+seek.value,f=list[pos]
  $('play').disabled=list.length<2
  const resolved=f?.distribution.reduce((a,b)=>a+b,0)||0
  $('distribution').textContent=resolved?
    fmt(resolved-f.distribution[0])+' of '+fmt(resolved)+' reported chains delivered at least one hit in this sample.':''
  const [g,w,h]=canvas('history'),step=w/Math.max(1,list.length)
  const peak=Math.max(1,...list.map(v=>v.sum[0]+v.sum[1]))
  for(let i=0;i<list.length;i++){
    const a=list[i].sum,x=i*step
    let y=h
    for(const j of [0,1]){
      const height=a[j]*(h-3)/peak
      g.fillStyle=colors[j];g.fillRect(x,y-height,Math.max(1,step-1),height);y-=height
    }
  }
  g.fillStyle='white';g.fillRect(Math.min(w-2,(pos+.5)*step),0,2,h)
  const cells=new Float64Array(513*4),sum=[0,0,0,0]
  const whole=+$('window').value===151
  const start=whole?0:Math.max(0,pos+1-(+$('window').value))
  for(const v of list.slice(start,whole?list.length:pos+1)){
    for(let k=0;k<cells.length;k++)cells[k]+=v.cells[k]
    v.sum.forEach((n,i)=>sum[i]+=n)
  }
  const total=sum[0]+sum[1]
  $('share').textContent=total?(100*sum[1]/total).toFixed(1)+'%':'—'
  $('coverage').textContent=fmt(sum[1])+' hits · '+fmt(sum[0])+' demand · '+fmt(sum[2])+' offered'
  $('when').textContent=f?'T + '+f.t.toFixed(2)+' s':'Waiting for traffic'
  const [c,W,H]=canvas('tiles'),dx=W/32,dy=H/16
  let hottest=0,max=0
  const kinds=layer?[layer-1]:[0,1,3]
  for(let i=0;i<512;i++){
    const x=i%32*dx,y=Math.floor(i/32)*dy
    c.fillStyle='#1b2a39';c.fillRect(x,y,dx-1.6,dy-1.6)
    let n=0
    for(const j of kinds)n+=cells[4*i+j]
    if(n>max){max=n;hottest=i}
    if(!n)continue
    let at=x
    for(const j of kinds){
      const width=(dx-1.6)*cells[4*i+j]/n
      c.fillStyle=colors[j];c.globalAlpha=Math.min(1,.34+Math.log2(1+n)/10)
      c.fillRect(at,y,width,dy-1.6);at+=width
    }
    c.globalAlpha=1
  }
  const cell=selected<0?hottest:selected
  c.strokeStyle='#fff';c.strokeRect(cell%32*dx,Math.floor(cell/32)*dy,dx-1.6,dy-1.6)
  const a=cells.slice(cell*4,cell*4+4)
  $('inspect').textContent=(selected<0?'Hottest · ':'')+address(cell*65536)+'–'+address(cell*65536+65535)+' · '+a[0]+' demand · '+a[1]+' hits · '+a[2]+' offered · '+a[3]+' writes'
  $('chain').replaceChildren()
  $('howmany').textContent=f?.chain.length?f.used+' of '+(f.chain.length-1)+' used':'No resolved prediction'
  f?.chain.forEach((v,i)=>{
    const b=document.createElement('span')
    b.textContent=address(v).slice(2);b.className=!i?'request':i<=f.used?'hit':''
    b.onclick=()=>{selected=Math.min(511,v>>16);drawMap()}
    $('chain').append(b)
  })
}
window.addEventListener('resize',drawMap)
// Render the guest compiler's own textual route report. Never interpret
// guest text as markup or use it to trigger commands.
// transcript keeps the last 16 KiB. total counts every character received,
// so a position can still be named after older text has been dropped.
let transcript='',diagram='',total=0
function forthPanel(s){
  const entering=transcript.lastIndexOf('Forth | FPGA fabric online')
  const enabled=s.ready && entering>transcript.lastIndexOf('qr> ')
  $('normal').hidden=enabled
  $('fabric').hidden=!enabled
  if(!enabled)return
  $('tip').textContent='Try the buttons in order, or type a definition. Use bye to return to Linux.'
  // Either report: four routed fabric nodes, or the gates of a frozen
  // word's own circuit. The most recent one is drawn.
  const report=[...transcript.slice(entering).matchAll(/(FPGA|Native) (\S+) \( (.*?) -- \S+ \)\n((?:[gn]\d+ = .+\n)+)/g)].at(-1)
  const svg=$('wires')
  if(!report){
    $('word').textContent='Forth · define a word and route it to hardware'
    svg.hidden=true;svg.style.display='none';diagram='';$('open').hidden=true;return
  }
  if(report[0]===diagram)return
  diagram=report[0];svg.style.display='block';svg.replaceChildren()
  const native=report[1]==='Native'
  $('word').textContent=(native?'Frozen circuit, built into this FPGA image · ':'Last circuit · ')+report[2]
  const nodes=new Map()
  for(const id of report[3].split(' ').filter(Boolean))nodes.set(id,{level:0,label:id,from:[]})
  for(const row of report[4].trim().split('\n')){
    const separator=row.indexOf(' = '),id=row.slice(0,separator)
    const parts=row.slice(separator+3).split(' '),from=parts.filter(x=>nodes.has(x))
    const level=1+Math.max(0,...from.map(v=>nodes.get(v).level))
    // A constant operand is shown inside the gate that uses it.
    const fixed=parts.length>1?parts.filter((_,i)=>i%2===0).filter(x=>!nodes.has(x)).join(' '):''
    const label=parts.length>1?parts[1]+(fixed?' '+fixed:''):from.length?'pass':parts[0]
    nodes.set(id,{level,label,from})
  }
  const values=[...nodes.values()],max=Math.max(...values.map(n=>n.level))
  const tall=Math.max(...values.map(n=>values.filter(v=>v.level===n.level).length))
  // A small circuit is fitted to the strip. A large one keeps readable
  // gates on a sheet as big as it needs, to be opened in the viewer.
  const large=max>7||tall>8
  const wide=large?Math.max(840,150+(max+1)*190):840
  const high=large?Math.max(150,tall*44+20):Math.max(150,tall*40)
  const half=large?64:Math.min(56,350/max-7)
  for(const n of values){
    const col=values.filter(v=>v.level===n.level)
    n.x=large?85+190*n.level:68+700*n.level/max;n.y=high*(col.indexOf(n)+.5)/col.length
  }
  scene={nodes,wide,high,half,large,colour:native?'#ffc857':'#50ebc4',title:$('word').textContent,
         count:values.filter(n=>n.level).length,depth:max}
  paint(svg,scene)
  $('open').hidden=false
  $('open').textContent=large?'⤢ Open circuit · '+scene.count+' gates, '+max+' deep':'⤢ Open circuit'
  if($('viewer').open)showViewer()
}
// Draw a laid-out circuit into an SVG element.
let scene=null
function paint(svg,sc){
  svg.replaceChildren()
  svg.setAttribute('viewBox','0 0 '+sc.wide+' '+sc.high)
  function element(name,attrs,content){
    const el=document.createElementNS('http://www.w3.org/2000/svg',name)
    for(const [k,v] of Object.entries(attrs))el.setAttribute(k,v)
    if(content)el.textContent=content
    svg.append(el)
    return el
  }
  const half=sc.half
  for(const [id,n] of sc.nodes)n.from.forEach((name,i)=>{
    const a=sc.nodes.get(name),x=a.x+half+3,y=a.y,u=n.x-half-3,v=n.y+((i-(n.from.length-1)/2)*10),m=(x+u)/2
    const wire=element('path',{d:'M'+x+' '+y+' C'+m+' '+y+' '+m+' '+v+' '+u+' '+v,stroke:sc.colour,'stroke-width':sc.large?1.5:2,fill:'none'})
    const dot=element('circle',{cx:u,cy:v,r:sc.large?3:4,fill:sc.colour})
    wire.dataset.from=dot.dataset.from=name;wire.dataset.to=dot.dataset.to=id
  })
  for(const [id,n] of sc.nodes){
    const text=n.level?id+' '+n.label:id
    const box=element('rect',{x:n.x-half,y:n.y-16,width:2*half,height:32,rx:7,fill:'#132c36',stroke:n.level?sc.colour:'#74afff'})
    const words=element('text',{x:n.x,y:n.y+5,'text-anchor':'middle',fill:'#defff9','font-family':'monospace','font-size':Math.min(sc.large?15:17,2.86*half/text.length)},text)
    box.dataset.node=words.dataset.node=id
  }
}
// The viewer: the same drawing on a sheet that can be dragged and zoomed.
// Clicking a gate keeps only its own wires and neighbours lit.
let pane=null
function showViewer(){
  if(!scene)return
  const svg=$('sheet')
  paint(svg,scene)
  $('viewerTitle').textContent=scene.title+' · '+scene.count+' gates, '+scene.depth+' deep'
  if(!$('viewer').open)$('viewer').showModal()
  fitViewer()
}
function applyView(){$('sheet').setAttribute('viewBox',pane.x+' '+pane.y+' '+pane.w+' '+pane.h)}
function fitViewer(){
  const r=$('sheet').getBoundingClientRect(),ratio=r.width/r.height
  let w=scene.wide,h=scene.high
  if(w/h<ratio)w=h*ratio;else h=w/ratio
  pane={x:(scene.wide-w)/2,y:(scene.high-h)/2,w,h}
  applyView()
}
function zoomViewer(factor,px=.5,py=.5){
  const w=Math.min(scene.wide*4,Math.max(200,pane.w*factor)),h=w*pane.h/pane.w
  pane.x+=(pane.w-w)*px;pane.y+=(pane.h-h)*py;pane.w=w;pane.h=h
  applyView()
}
$('open').onclick=showViewer
$('wires').onclick=showViewer
$('viewerClose').onclick=()=>$('viewer').close()
$('viewerFit').onclick=fitViewer
$('viewerIn').onclick=()=>zoomViewer(.7)
$('viewerOut').onclick=()=>zoomViewer(1/.7)
$('viewerRead').onclick=()=>{
  // Zoom so that gate labels are about their natural size.
  const r=$('sheet').getBoundingClientRect()
  zoomViewer(r.width/pane.w)
}
$('sheet').addEventListener('wheel',e=>{
  e.preventDefault()
  const r=$('sheet').getBoundingClientRect()
  zoomViewer(e.deltaY<0?.8:1.25,(e.clientX-r.left)/r.width,(e.clientY-r.top)/r.height)
},{passive:false})
let drag=null
$('sheet').addEventListener('pointerdown',e=>{drag={x:e.clientX,y:e.clientY,moved:false};$('sheet').setPointerCapture(e.pointerId)})
$('sheet').addEventListener('pointermove',e=>{
  if(!drag)return
  const r=$('sheet').getBoundingClientRect(),dx=e.clientX-drag.x,dy=e.clientY-drag.y
  if(Math.abs(dx)+Math.abs(dy)>3)drag.moved=true
  pane.x-=dx*pane.w/r.width;pane.y-=dy*pane.h/r.height
  drag.x=e.clientX;drag.y=e.clientY
  applyView()
})
$('sheet').addEventListener('pointerup',e=>{
  const moved=drag&&drag.moved
  drag=null
  if(moved)return
  const id=document.elementFromPoint(e.clientX,e.clientY)?.dataset?.node
  const near=new Set()
  if(id){
    near.add(id)
    for(const [name,n] of scene.nodes){
      if(name===id)n.from.forEach(f=>near.add(f))
      if(n.from.includes(id))near.add(name)
    }
  }
  for(const el of $('sheet').children){
    const d=el.dataset
    const lit=!id||(d.node?near.has(d.node):d.from===id||d.to===id)
    el.style.opacity=lit?1:.13
  }
  $('viewerHint').textContent=id?id+' = '+(scene.nodes.get(id).from.length?scene.nodes.get(id).label+' ← '+scene.nodes.get(id).from.join(', '):scene.nodes.get(id).label):'Drag to move · wheel to zoom · click a gate to trace its wires'
})
poll()

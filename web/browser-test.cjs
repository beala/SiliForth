const {chromium}=require('../build/browser/node_modules/playwright')
;(async()=>{
 const browser=await chromium.launch({executablePath:'/usr/bin/chromium',args:['--disable-dev-shm-usage']})
 const page=await browser.newPage({viewport:{width:1440,height:940}})
 page.on('pageerror',e=>console.log(e.message))
 page.on('console',m=>{if(m.type()==='error')console.log(m.text())})
 page.on('dialog',d=>d.accept())
 page.on('response',r=>{if(r.status()>=400)console.log(r.status(),r.url())})
 const wait=async expr=>{for(let i=0;i<400;i++){if(await page.evaluate(expr))return;await page.waitForTimeout(200)}throw Error(expr)}
 async function snap(name){await page.screenshot({path:'build/'+name+'.png',fullPage:true})}
 let own=false
 try{
 await page.goto(process.env.QURL)
 await wait("online")
 console.log('initial',await page.evaluate('state.phase'))
 await snap('idle')
 if(await page.evaluate('state.active'))throw Error('Board busy')
 await page.click('#action')
 own=true
 await wait('state.active')
 await wait('state.ready || !state.active')
 console.log(await page.evaluate('[state.phase,state.boot,state.log.slice(-5)]'))
 if(!await page.evaluate('state.ready'))throw Error('boot failed')
 await page.click('#term')
 await page.keyboard.type('mem');await page.keyboard.press('Enter')
 const contents="Array.from({length:term.buffer.active.length},(_,i)=>term.buffer.active.getLine(i).translateToString(true)).join(' ')"
 await wait(contents+".includes('RAM test passed')")
 await page.click('[data-key=forth]')
 await wait("transcript.includes('Forth | FPGA fabric online') && transcript.endsWith('ok> ')")
 // The page keeps only the last 16 KiB of transcript, so positions are
 // taken from its running total of characters received.
 const mark=()=>page.evaluate('total')
 const since=n=>'transcript.slice(Math.max(0,transcript.length-(total-'+n+')))'
 const forth=async (text,match)=>{
   const n=await mark()
   await page.click('#term')
   await page.keyboard.type(text)
   await page.keyboard.press('Enter')
   await wait("total>"+n+" && transcript.endsWith('ok> ')")
   const reply=await page.evaluate(since(n))
   console.log(reply)
   if(!reply.includes(match))throw Error('unexpected Forth result')
   return reply
 }
 // The number a command prints on its last line.
 const value=async text=>Number((await forth(text+' .','\n')).trim().split('\n').at(-2))
 const shell=async (text,match)=>{
   const n=await mark()
   await page.click('#term')
   await page.keyboard.type(text)
   await page.keyboard.press('Enter')
   await page.waitForFunction(([n,match])=>transcript.slice(Math.max(0,transcript.length-(total-n))).includes(match) && transcript.endsWith('qr> '),[n,match],{timeout:120000})
 }
 const defined=async (button,file)=>{
   const text=require('node:fs').readFileSync(file,'utf8')
   const lines=text.split('\n').filter(line=>line.trim() && !line.startsWith('\\')).length
   const start=await mark()
   await page.click(button)
   await page.waitForFunction(([n,lines])=>(transcript.slice(Math.max(0,transcript.length-(total-n))).match(/ok> /g)||[]).length===lines,[start,lines],{timeout:120000})
 }
 await forth(': square dup * ;','ok>')
 await forth(': power square swap square + ;','ok>')
 await forth('3 4 power .','\n25\n')
 await forth('accelerate power','n2 = n0 + n1')
 await forth('5 12 power .','\n169\n')
 await forth('verify','256/256 FPGA results match software')
 await wait("document.querySelectorAll('#wires rect').length===6")
 await forth('bench','10000 calls: FPGA')
 await snap('forth')
 await forth(': mix 9 * 3 + ;','ok>')
 await forth('accelerate mix','n3 = n1 + n2')
 await forth('7 mix .','\n66\n')
 await forth('verify','256/256 FPGA results match software')
 await forth(': huge square square square square square ;','ok>')
 await forth('accelerate huge','Does not fit: needs 5 nodes')
 await forth(': k 2 3 + 4 * ;','ok>')
 await forth('accelerate k','n0 = 20')
 await forth('accelerate mix','256/256 FPGA results match software')
 await forth('7 mix .','\n66\n')
 if(process.env.ROUTE_STRESS==='1'){
   for(let i=0;i<20;i++){
     await forth('accelerate k','256/256 FPGA results match software')
     await forth('accelerate mix','256/256 FPGA results match software')
     await forth('7 mix .','\n66\n')
   }
 }
 if(process.env.DISK){
   // The Pi-backed disk. DISK=write leaves a file with the given text,
   // DISK=read expects a file left by an earlier session.
   const word=process.env.DISK_WORD||'kept'
   await shell('bye','qr> ')
   const sh=async (text,match)=>{
     const n=await mark()
     await page.click('#term')
     await page.keyboard.type(text)
     await page.keyboard.press('Enter')
     await page.waitForFunction(([n,match])=>transcript.slice(Math.max(0,transcript.length-(total-n))).includes(match) && transcript.endsWith('$ '),[n,match],{timeout:120000})
     return page.evaluate(since(n))
   }
   await sh('sh','BusyBox')
   const mounted=await sh('mount -t ext2 /dev/qda /mnt && df /mnt; echo mount-done','mount-done\n')
   console.log(mounted)
   if(!mounted.includes('/dev/qda  '))throw Error('disk not mounted')
   if(process.env.DISK==='speed'){
     // Where the time goes, one megabyte at a time, with fills counted.
     const step=async (label,text)=>{
       const a=await page.evaluate('state.samples.at(-1)'), t=Date.now()
       await sh(text+'; echo step-done','step-done\n')
       const secs=(Date.now()-t)/1000, b=await page.evaluate('state.samples.at(-1)')
       console.log(label.padEnd(34),secs.toFixed(2).padStart(6),'s',String(b[2]-a[2]).padStart(6),'fills',String(b[3]-a[3]).padStart(6),'dirty')
     }
     await step('nothing','true')
     await step('RAM: write 1 MiB to tmpfs','dd if=/dev/zero of=/tmp/r bs=4096 count=256 2>/dev/null')
     await step('RAM: cat tmpfs file','cat /tmp/r > /dev/null')
     await step('RAM: sha256sum tmpfs file','sha256sum /tmp/r > /dev/null')
     await step('disk: cat big, cold','cat /mnt/big > /dev/null')
     await step('disk: cat big, warm','cat /mnt/big > /dev/null')
     await step('disk: raw read 1 MiB','dd if=/dev/qda of=/dev/null bs=4096 skip=20000 count=256 2>/dev/null')
     await step('disk: write 1 MiB file','dd if=/dev/zero of=/mnt/speed bs=4096 count=256 2>/dev/null')
     await step('disk: sync','sync')
     await step('disk: rm and sync','rm /mnt/speed; sync')
   }
   if(process.env.DISK==='write'){
     let t=Date.now()
     await sh('echo '+word+' > /mnt/word.txt; dd if=/dev/zero of=/mnt/big bs=1024 count=1024 2>/dev/null; sync; echo wrote-ok','wrote-ok\n')
     console.log('wrote 1 MiB and synced in',((Date.now()-t)/1000).toFixed(2),'s')
     await page.waitForTimeout(1500)
   }
   let t=Date.now()
   console.log(await sh('cat /mnt/word.txt; sha256sum /mnt/big; echo read-ok','read-ok\n'))
   console.log('read back in',((Date.now()-t)/1000).toFixed(2),'s')
   const text=await sh('cat /mnt/word.txt; echo again-ok','again-ok\n')
   if(!text.includes('\n'+word))throw Error('disk word missing: '+text)
   await sh('umount /mnt; echo left-ok','left-ok\n')
   await shell('exit','qr> ')
   await page.click('[data-key=forth]')
   await wait("transcript.endsWith('ok> ')")
 }
 if(process.env.BUSY==='1'){
   // How hard Linux leans on the memory link: fills a second while it sits
   // at the prompt, and the time interpreted programs take. No freeze.
   const fills=async seconds=>{
     const a=await page.evaluate('state.samples.at(-1)')
     await page.waitForTimeout(seconds*1000)
     const b=await page.evaluate('state.samples.at(-1)')
     return Math.round((b[2]-a[2])/(b[0]-a[0]))
   }
   const timed=async text=>{
     const n=await mark(), t=Date.now()
     await page.click('#term')
     await page.keyboard.type(text)
     await page.keyboard.press('Enter')
     await page.waitForFunction(n=>total>n && transcript.endsWith('ok> '),n,{timeout:900000})
     return [(Date.now()-t)/1000,await page.evaluate(since(n))]
   }
   console.log('idle at ok>:',await fills(10),'fills a second')
   const start=await mark()
   await page.click('#mandelbrot')
   await page.waitForFunction(n=>(transcript.slice(Math.max(0,transcript.length-(total-n))).match(/ok> /g)||[]).length===9,start)
   await timed(': spin 0 swap 0 do i + loop ;')
   const draws=[]
   let picture
   const before=await page.evaluate('state.samples.at(-1)')
   for(let i=0;i<3;i++){const [t,text]=await timed('mandel');draws.push(t.toFixed(2));picture=text}
   const then=await page.evaluate('state.samples.at(-1)')
   console.log('fills during the three runs:',then[2]-before[2],'dirty',then[3]-before[3])
   if(picture.length<1650 || !picture.includes('#####'))throw Error('Mandelbrot output '+picture.length)
   const [loop,sum]=await timed('clear 200000 spin .s clear')
   if(!sum.includes('<1> -1474936480'))throw Error('spin '+sum)
   console.log('interpreted Mandelbrot:',draws.join(', '),'s. 200000 loop passes:',loop.toFixed(2),'s')
   console.log('idle afterwards:',await fills(10),'fills a second')
   // Timekeeping has to survive a suspend and an FPGA reload.
   await shell('bye','qr> ')
   await shell('suspend','Resumed')
   await shell('sh -c "sleep 2; echo slept"','slept')
   await page.click('[data-key=forth]')
   await wait("transcript.endsWith('ok> ')")
   const [after]=await timed('mandel')
   console.log('after suspend: Mandelbrot',after.toFixed(2),'s, idle',await fills(5),'fills a second')
 }
 if(['1','full'].includes(process.env.MANDELBROT)){
   const full=process.env.MANDELBROT==='full'
   const start=await mark()
   await page.click('#mandelbrot')
   await page.waitForFunction(n=>(transcript.slice(Math.max(0,transcript.length-(total-n))).match(/ok> /g)||[]).length===9,start)
   const word=full?'mandel':'pixel'
   await page.click('[data-key="freeze '+word+'"]')
   const message=full?'Frozen mandel: 1650 output bytes match software':'Frozen pixel: 256/256'
   await page.waitForFunction(m=>transcript.includes(m) && transcript.endsWith('ok> '),message,{timeout:600000})
   if(full){
     await wait("transcript.includes('Controller: do do begin until emit loop cr loop done')")
     await wait("document.querySelector('#word').textContent.includes('mandel')")
     await forth('bench','1650 bytes, hardware and drain')
     await page.addStyleTag({content:'#screen{min-height:560px}'})
   }else{
     await wait("document.querySelectorAll('#wires rect').length===20")
     await wait("document.querySelector('#wires').textContent.includes('g4 = 31')")
     await forth('0 0 native .','\n32\n')
   }
   const before=await mark()
   await page.click('[data-key="mandel"]')
   await page.waitForFunction(n=>total>n+1600 && transcript.endsWith('ok> '),before,{timeout:180000})
   const picture=require('node:fs').readFileSync('build/mandel-host.log','utf8').split('\n').slice(0,25).join('\n')
   if(!await page.evaluate(pic=>transcript.includes(pic),picture))throw Error('Mandelbrot image differs')
   await snap(full?'mandelbrot-full':'mandelbrot')
 }
 if(process.env.LIFE==='1'){
   // The rule again, cell by cell, to check what the board shows.
   const picture=g=>{
     let grid=['.#......','..#.....','###.....','........','........','........','........','........'].map(r=>[...r].map(c=>c==='#'))
     for(let n=0;n<g%32;n++)grid=grid.map((row,r)=>row.map((alive,c)=>{
       let k=0
       for(const dr of [-1,0,1])for(const dc of [-1,0,1])if(dr||dc)k+=grid[(r+dr)&7][(c+dc)&7]
       return k===3||(k===2&&alive)
     }))
     return grid.map(row=>row.map(c=>c?'#':'.').join('')+'\n').join('')
   }
   await defined('#life','demo/life.fs')
   await forth('show',picture(0))
   await forth('4 watch',picture(4))
   if(await value('gen @')!==4)throw Error('software generations')
   await forth('459778 lo ! 0 hi ! 0 gen !','ok>')
   await page.click('[data-key$="freeze life 0 fuel !"]')
   await page.waitForFunction(()=>transcript.includes('Frozen life: 256/256 native results match software') && transcript.endsWith('ok> '),null,{timeout:600000})
   await wait("document.querySelector('#word').textContent.includes('life')")
   // Verification used 256 random grids and put the glider back.
   await forth('show',picture(0))
   await forth('life','ok>')
   if(await value('gen @')!==0)throw Error('ran without fuel')
   // Exactly 32 generations carry the glider once round the torus.
   await forth('32 fuel !','ok>')
   await forth('show',picture(32))
   if(await value('gen @')!==32 || await value('fuel @')!==0)throw Error('fuel accounting')
   await forth('5 watch',picture(37))
   // Free run. Linux only looks in.
   await forth('-1 fuel !','ok>')
   const g0=await value('gen @'),t0=Date.now()
   await page.waitForTimeout(10000)
   const g1=await value('gen @'),t1=Date.now()
   const rate=((g1-g0)>>>0)/(t1-t0)*1000
   console.log('free run',g0,g1,'about',Math.round(rate),'generations per second')
   if(rate<1e6)throw Error('machine is not running by itself')
   await forth('peek','#')
   await forth('0 fuel !','ok>')
   const paused=await value('gen @')>>>0
   await forth('show',picture(paused))
   if((await value('gen @')>>>0)!==paused)throw Error('pause did not hold')
   await forth('halt','ok>')
   await forth('7 fuel !','ok>')
   if((await value('gen @')>>>0)!==paused)throw Error('halted machine moved')
   // A second suspend reloads the FPGA. The grid and counters survive.
   await shell('bye','qr> ')
   await shell('suspend','Resumed')
   await page.click('[data-key=forth]')
   await wait("transcript.endsWith('ok> ')")
   await forth('show',picture(paused))
   if((await value('gen @')>>>0)!==paused || await value('fuel @')!==7)throw Error('state lost in suspend')
   await forth('life','ok>')
   await forth('show',picture(paused+7))
   if((await value('gen @')>>>0)!==paused+7)throw Error('restart after suspend')
   // Back to the interpreter with the same state.
   await forth('software','ok>')
   await forth('3 watch',picture(paused+10))
   if((await value('gen @')>>>0)!==paused+10)throw Error('software fallback')
   await snap('life')
   await shell('bye','qr> ')
   await shell('mem','RAM test passed')
   await page.click('[data-key=forth]')
   await wait("transcript.endsWith('ok> ')")
 }
 if(process.env.LIFE32==='1'){
   // 32x32 Life in coprocessor memory. The rule again, on row words.
   let rows=Array(32).fill(0),at=0
   rows[14]=196608;rows[15]=98304;rows[16]=65536
   const rotl=w=>((w<<1)|(w>>>31))>>>0,rotr=w=>((w>>>1)|(w<<31))>>>0
   const advance=()=>{
     rows=rows.map((mid,r)=>{
       let next=0
       const up=rows[(r+31)&31],down=rows[(r+1)&31]
       const all=[up,mid,down].flatMap(w=>[rotl(w),w,rotr(w)])
       for(let c=0;c<32;c++){
         const alive=(mid>>>c)&1,k=all.reduce((s,w)=>s+((w>>>c)&1),0)-alive
         if(k===3||(k===2&&alive))next|=1<<c
       }
       return next>>>0
     })
     at++
   }
   const picture=g=>{
     if(g<at)throw Error('reference cannot go back')
     while(at<g)advance()
     return rows.map(w=>Array.from({length:32},(_,c)=>(w>>>c)&1?'#':'.').join('')+'\n').join('')
   }
   await defined('#life32','demo/life32.fs')
   // The memory window, before anything is frozen.
   await forth('12345 1000 m! 1000 m@ .','\n12345\n')
   await forth('show',picture(0))
   await forth('2 watch',picture(2))
   if(await value('gen @')!==2)throw Error('software generations')
   await forth('wipe 196608 14 m! 98304 15 m! 65536 16 m!','ok>')
   rows=Array(32).fill(0);rows[14]=196608;rows[15]=98304;rows[16]=65536;at=0
   await page.click('[data-key$="freeze life 0 fuel !"]')
   await page.waitForFunction(()=>transcript.includes('Frozen life: 64/64 passes match software') && transcript.endsWith('ok> '),null,{timeout:900000})
   await wait("transcript.includes('Controller: if do m@ m@ m@ m! loop then again')")
   // The check wrote random pages of real memory and put every cell back.
   await forth('show',picture(0))
   await forth('1000 m@ .','\n12345\n')
   await forth('life','ok>')
   if(await value('gen @')!==0)throw Error('ran without fuel')
   await forth('100 fuel !','ok>')
   await page.waitForTimeout(500)
   if(await value('gen @')!==100 || await value('fuel @')!==0 || await value('page @')!==0)throw Error('fuel accounting')
   await forth('show',picture(100))
   // Free run. Linux only looks in.
   await forth('-1 fuel !','ok>')
   const g0=await value('gen @'),t0=Date.now()
   await page.waitForTimeout(10000)
   const g1=await value('gen @'),t1=Date.now()
   const rate=(g1-g0)/(t1-t0)*1000
   console.log('free run',g0,g1,'about',Math.round(rate),'generations per second')
   if(rate<100)throw Error('machine is not running by itself')
   await forth('peek','#')
   await forth('0 fuel !','ok>')
   const paused=await value('gen @')
   console.log('paused at',paused)
   await forth('show',picture(paused))
   if(await value('gen @')!==paused || await value('page @')!==32*(paused&1))throw Error('pause did not hold')
   await forth('halt','ok>')
   await forth('3 fuel !','ok>')
   if(await value('gen @')!==paused)throw Error('halted machine moved')
   // A second suspend reloads the FPGA. Registers come back from the
   // guest and the grid from the Pi.
   await shell('bye','qr> ')
   await shell('suspend','Resumed')
   await page.click('[data-key=forth]')
   await wait("transcript.endsWith('ok> ')")
   await forth('show',picture(paused))
   await forth('1000 m@ .','\n12345\n')
   if(await value('gen @')!==paused || await value('fuel @')!==3)throw Error('state lost in suspend')
   await forth('life','ok>')
   await page.waitForTimeout(500)
   await forth('show',picture(paused+3))
   if(await value('gen @')!==paused+3)throw Error('restart after suspend')
   // Back to the interpreter with the same memory and registers.
   await forth('software','ok>')
   await forth('2 watch',picture(paused+5))
   if(await value('gen @')!==paused+5)throw Error('software fallback')
   await snap('life32')
   await shell('bye','qr> ')
   await shell('mem','RAM test passed')
   await page.click('[data-key=forth]')
   await wait("transcript.endsWith('ok> ')")
 }
 if(process.env.CPU==='1'){
   // The Forth CPU of demo/cpu.fs: programs run directly, on the
   // interpreted step and on the frozen circuit must agree.
   const fs=require('node:fs')
   const slow=async text=>{
     const n=await mark()
     await page.click('#term')
     await page.keyboard.type(text)
     await page.keyboard.press('Enter')
     await page.waitForFunction(n=>total>n && transcript.endsWith('ok> '),n,{timeout:900000})
     const reply=await page.evaluate(since(n))
     return reply.slice(reply.indexOf('\n')+1)
   }
   const programs=[
     ': fact 1 swap 1 + 1 do i * loop ;',
     ': collatz 0 swap begin dup 1 and if 3 * 1 + else 1 rshift then swap 1 + swap dup 1 = until drop ;',
     ': hello 72 emit 105 emit cr 33 emit ;',
     ': shuffle 1 2 3 rot 4 5 2swap over 3 pick dup 0= swap drop ;',
     ': memory 123456789 100 m! -77 101 m! 100 m@ 101 m@ + 100 m@ 101 m@ < 1 31 lshift 3 rshift ;',
     ': grid 3 0 do 4 0 do i 48 + emit loop cr loop 5 2 = 5 5 = 3 4 or 6 and ;',
     ': spin 0 swap 0 do i + loop ;']
   for(const line of fs.readFileSync('demo/mandelbrot.fs','utf8').split('\n').filter(l=>l.startsWith(':')).concat(programs))
     await forth(line,'ok>')
   await defined('#cpu','demo/cpu.fs')
   const cases=['5 fact','27 collatz','hello','shuffle','memory','grid','1000 spin']
   const direct={}
   for(const c of cases)direct[c]=await slow('clear '+c+' .s clear')
   const onCpu=async label=>{
     for(const c of cases){
       const words=c.split(' ')
       const got=await slow('clear '+words.slice(0,-1).concat('run',words.at(-1)).join(' ')+' .s clear')
       if(got!==direct[c])throw Error(label+' '+c+': '+JSON.stringify(got)+' expected '+JSON.stringify(direct[c]))
     }
     console.log(label+':',cases.length,'programs agree with the interpreter')
   }
   console.log(direct)
   await onCpu('interpreted step')
   await slow('load selftest')
   await page.click('[data-key="freeze cpu"]')
   await page.waitForFunction(()=>transcript.includes('Frozen cpu: 64/64 passes match software') && transcript.endsWith('ok> '),null,{timeout:900000})
   await onCpu('frozen CPU')
   // Speed: the same loop interpreted by Linux and run by the coprocessor.
   let t=Date.now()
   const sum=await slow('clear 200000 spin .s clear')
   const soft=(Date.now()-t)/1000
   t=Date.now()
   const hard=await slow('clear 200000 run spin .s clear')
   const fast=(Date.now()-t)/1000
   if(sum!==hard)throw Error('spin '+hard)
   console.log('200000 loop passes: interpreter',soft.toFixed(2),'s, Forth CPU',fast.toFixed(2),'s')
   console.log('spin on the CPU:',(await slow('timing')).trim())
   // The same program with nobody polling: Linux sits idle at the prompt.
   await slow('clear 200000 load spin cpu')
   await page.waitForTimeout(3000)
   console.log('spin, Linux idle:',(await slow('timing')).trim())
   await slow('halt clear')
   t=Date.now()
   const picture=await slow('mandel')
   const drawSoft=(Date.now()-t)/1000
   t=Date.now()
   const again=await slow('run mandel')
   const drawHard=(Date.now()-t)/1000
   if(picture.length<1650 || picture!==again)throw Error('Mandelbrot on the CPU differs')
   console.log('Mandelbrot on the CPU:',(await slow('timing')).trim())
   console.log('Mandelbrot, 1650 bytes: interpreter',drawSoft.toFixed(2),'s, Forth CPU',drawHard.toFixed(2),'s')
   await snap('cpu')
   // The loaded machine survives a second suspend and FPGA reload.
   await shell('bye','qr> ')
   await shell('suspend','Resumed')
   await page.click('[data-key=forth]')
   await wait("transcript.endsWith('ok> ')")
   const after=await slow('clear 27 run collatz .s clear')
   if(after!==direct['27 collatz'])throw Error('after reload '+after)
   await slow('software')
   const back=await slow('clear 5 run fact .s clear')
   if(back!==direct['5 fact'])throw Error('software fallback '+back)
   await shell('bye','qr> ')
   await shell('mem','RAM test passed')
   await page.click('[data-key=forth]')
   await wait("transcript.endsWith('ok> ')")
 }
 if(process.env.LIFEBIG==='1'){
   // 1024x1024 Life in coprocessor memory, drawn from the Pi's copy.
   const W=1024,H=1024
   let grid=new Uint8Array(W*H),at=0
   {
     let x=7
     for(let i=0;i<32*H;i++){
       x^=x<<13;x^=x>>>17;x^=x<<5;x>>>=0
       for(let b=0;b<32;b++)grid[32*i+b]=x>>>b&1
     }
   }
   const advance=()=>{
     const next=new Uint8Array(W*H)
     for(let r=0;r<H;r++){
       const up=((r+H-1)%H)*W,mid=r*W,down=((r+1)%H)*W
       for(let c=0;c<W;c++){
         const l=(c+W-1)&1023,e=(c+1)&1023
         const k=grid[up+l]+grid[up+c]+grid[up+e]+grid[mid+l]+grid[mid+e]+grid[down+l]+grid[down+c]+grid[down+e]
         next[mid+c]=k===3||(k===2&&grid[mid+c])?1:0
       }
     }
     grid=next;at++
   }
   // What the Pi holds: header and current page. Compared with the rule.
   const held=async g=>{
     if(g<at)throw Error('reference cannot go back')
     while(at<g)advance()
     const words=await page.evaluate(async()=>Array.from(new Uint32Array(await (await fetch('/copro')).arrayBuffer())))
     if(words.length!==3+32*H || words[1]!==g || words[2]!==H)throw Error('header '+words.slice(0,3))
     let wrong=0,alive=0
     for(let i=0;i<32*H;i++)for(let b=0;b<32;b++){
       const bit=words[3+i]>>>b&1
       alive+=bit
       if(bit!==grid[32*i+b])wrong++
     }
     console.log('generation',g,'alive',alive,'cells differing from the rule',wrong)
     if(wrong)throw Error('grid does not match the rule')
   }
   const slow=async text=>{
     const n=await mark()
     await page.click('#term')
     await page.keyboard.type(text)
     await page.keyboard.press('Enter')
     await page.waitForFunction(n=>total>n && transcript.endsWith('ok> '),n,{timeout:900000})
     return page.evaluate(since(n))
   }
   const press=async button=>{
     const n=await mark()
     await page.click(button)
     await page.waitForFunction(n=>total>n+8 && transcript.endsWith('ok> '),n,{timeout:900000})
   }
   await defined('#lifebig','demo/lifebig.fs')
   await page.click('[data-key$="freeze life 0 fuel !"]')
   await page.waitForFunction(()=>transcript.includes('Frozen life: 64/64 passes match software') && transcript.endsWith('ok> '),null,{timeout:900000})
   await wait("transcript.includes('Controller: if do m@ m@ m@ m@ m@ m@ do m@ m@ m@ m! loop loop m! m! m! then again')")
   if(await value('gen @')!==0 || await value('rows @')!==4)throw Error('check did not put the registers back')
   let t=Date.now()
   await press('[data-key^="1024 rows !"]')
   console.log('filled 32768 cells from the prompt in',((Date.now()-t)/1000).toFixed(1),'s')
   await slow('sync')
   await held(0)
   await forth('life','ok>')
   t=Date.now()
   await slow('5 fuel !')
   for(let i=0;i<600 && await value('fuel @')!==0;i++)await page.waitForTimeout(500)
   const five=(Date.now()-t)/1000
   console.log('5 generations in about',five.toFixed(1),'s')
   if(await value('gen @')!==5)throw Error('fuel accounting')
   await slow('sync')
   await held(5)
   // Free run with the live view open.
   await page.click('#gridTab')
   await page.click('#terminalTab')
   const g0=await value('gen @'),t0=Date.now()
   await slow('-1 fuel !')
   await page.click('#gridTab')
   await page.waitForFunction(()=>gridShown && gridShown.rows===1024,null,{timeout:20000})
   // One frame per generation for a video. Right after the header changes
   // the Pi can still lack the last rows, so keep the last look at each.
   const fs=require('node:fs'),frames='build/lifebig-frames'
   fs.rmSync(frames,{recursive:true,force:true});fs.mkdirSync(frames)
   let last=null,count=0
   const until=Date.now()+Number(process.env.LIFEBIG_MS||60000)
   while(Date.now()<until){
     const look=await page.evaluate(()=>({gen:gridShown.gen,png:document.getElementById('cells').toDataURL('image/png')}))
     if(last && look.gen!==last.gen)
       fs.writeFileSync(frames+'/'+String(count++).padStart(5,'0')+'.png',Buffer.from(last.png.split(',')[1],'base64'))
     last=look
     await page.waitForTimeout(250)
   }
   console.log('saved',count,'frames')
   await snap('lifebig-running')
   await page.click('#terminalTab')
   await press('[data-key="0 fuel ! sync"]')
   const g1=await value('gen @'),t1=Date.now()
   console.log('free run',g0,'to',g1,'about',((g1-g0)/(t1-t0)*1000).toFixed(2),'generations per second')
   if(g1<=g0)throw Error('machine is not running by itself')
   await held(g1)
   await page.click('#gridTab')
   await page.waitForFunction(g=>gridShown && gridShown.gen===g,g1,{timeout:20000})
   await page.waitForTimeout(700)
   await snap('lifebig')
   await page.locator('#cells').screenshot({path:'build/lifebig-grid.png'})
   await page.click('#terminalTab')
   await forth('halt','ok>')
   await shell('bye','qr> ')
   await shell('mem','RAM test passed')
   await page.click('[data-key=forth]')
   await wait("transcript.endsWith('ok> ')")
 }
 await page.click('[data-key=bye]')
 await wait("transcript.endsWith('qr> ')")
 await page.click('[data-key=sh]')
 await wait(contents+".includes('rv32$')")
 await page.reload()
 await wait('online && state.ready')
 await page.click('#term')
 await page.keyboard.type('uname -smr');await page.keyboard.press('Enter')
 await wait(contents+".includes('Linux 6.12.0 riscv32')")
 await page.click('button[data-key^=head]')
 await wait(contents+".includes('MemAvailable')")
 await page.waitForTimeout(800)
 console.log(await page.evaluate(contents+'.slice(-470)'))
 console.log(await page.evaluate('state.samples.at(-1)'))
 console.log(await page.evaluate('[state.temp,state.rpm]'))
 if(!await page.evaluate('state.temp>0 && state.rpm>0 && !document.getElementById("left")'))throw Error('Cooling telemetry missing')
 await snap('running')
 await page.click('#memoryTab')
 await page.click('#early')
 await page.click('#follow')
 await page.evaluate('pauseAt(Math.min(57,early.length-1))')
 await page.waitForTimeout(500)
 await snap('memory')
 console.log(await page.evaluate(`[early.length,frames().length,$('coverage').textContent,$('howmany').textContent]`))
 await page.click('#play')
 await page.waitForTimeout(600)
 if(!await page.evaluate("Number($('seek').value)>57"))throw Error('Replay did not advance')
 await page.click('#play')
 await page.click('#legend button:nth-child(3)')
 await page.click('#tiles')
 await page.selectOption('#window','151')
 await page.click('#terminalTab')
 await page.click('#memoryTab')
 await page.click('#legend button:first-child')
 await page.selectOption('#window','5')
 await page.setViewportSize({width:390,height:844});await page.waitForTimeout(500)
 await snap('phone')
 await page.click('#terminalTab')
 await page.waitForTimeout(300)
 await snap('mobile-console')
 }finally{
 console.log(await page.evaluate('[state.phase,state.log?.slice(-3)]'))
 if(own && await page.evaluate('state.active&&!state.stopping')){
  await page.click('#action')
  await wait('!state.active')
  console.log(await page.evaluate('[state.phase,state.log.slice(-8)]'))
  await page.reload()
  await wait('online && lastMap>0')
  console.log(await page.evaluate(`[lastMap,early.length,recent.length]`))
  const valid=await page.evaluate(`(()=>{
    const rows=[...early,...recent.filter(f=>f.id>151)]
    if(rows.length!==lastMap)return null
    const totals=rows.reduce((s,f)=>s.map((v,i)=>v+f.sum[i]),[0,0,0,0])
    const last=state.samples.at(-1)
    return [totals,[last[2],last[6],last[7],last[3]]]
  })()`)
  console.log('map / counters',valid)
  if(valid && String(valid[0])!==String(valid[1]))throw Error('Map totals differ')
  if(await page.evaluate("state.phase!=='Restored'"))throw Error('Check restoration')
 }
 await browser.close()
 }
})().catch(e=>{console.error(e);process.exit(1)})

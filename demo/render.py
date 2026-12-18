"""Replay the timed PTY capture with wall-clock telemetry. Run from project root."""
import json,re,subprocess,bisect,sys,functools,textwrap
from PIL import Image,ImageDraw,ImageFont
events=[json.loads(l) for l in open('results/console.jsonl')]
log=''.join(d for t,d in events)
metrics=list(re.finditer(r'@STAT ([^@]+)@',log))
wall=[t for t,d in events for _ in d]
points=[]
for m in metrics:
    sec,seq,fills,dirty,z,retry,cmd=m[1].split()
    points.append((wall[m.end()-1],float(sec),int(seq),int(fills),int(dirty),int(z),int(retry),cmd))
start=points[0][0]-points[0][1]
def timeof(s):return wall[log.index(s)+len(s)-1]
finish=timeof('checks=31 steps=9')
shell=timeof('QuadRF RV32 Linux')
done=events[-1][0]
times=[t for t,d in events]
summary=re.search(r'([\d.]+)s seq=(\d+) fills=(\d+) dirty=(\d+) bad=\d+ retry=(\d+) full=\d+ uart=\d+\s+compressed=(\d+)',log)
s,q,f,d,r,z=summary.groups()
points.append((finish,float(s),int(q),int(f),int(d),int(z),int(r),'--------'))
phase=[(-3,'Prepare'),(timeof('detected LFE5U-25F'),'Program'),(start,'Boot Linux'),(shell,'Test RAM'),(timeof('BusyBox v'),'BusyBox'),(finish,'Restore'),(done,'Verified')]
stats=[p[0] for p in points]
mint='#5ef2bd';blue='#80bdff';white='#f0f6ff';muted='#a1b4ca';gold='#ffc078';edge='#2b4156';panel='#101e2c';bg='#08111b'
@functools.cache
def font(n,b):
    return ImageFont.truetype('/usr/share/fonts/TTF/'+('DejaVuSans-Bold' if b==2 else 'JetBrainsMono-'+('Bold' if b else 'Regular'))+'.ttf',n)
def label(x,y,s,n=24,c=white,b=0):
    draw.text((x,y),s,font=font(n,b),fill=c,anchor='lt')
def box(x,y,u,v,c=panel,r=18):
    draw.rounded_rectangle((x,y,u,v),r,fill=c,outline=edge,width=2)
def line(x,y,u,v,c=edge,w=2):draw.line((x,y,u,v),fill=c,width=w)
def terminal(t):
    raw=log[:bisect.bisect_right(wall,t)]
    raw=re.sub(r'@STAT [^@]*(@|$)','',raw)
    raw=re.sub(r'\n\[prompt [^\n]*\n?','',raw)
    rows=['$ ./run-linux.sh shell-test']
    for row in raw.expandtabs(4).split('\n'):
        if not row.strip():continue
        if row.startswith(('Info : Note','Licensed','For bug','    http','Warn :','Error:','quadrf-load: unexpected',' 0 lfe5u45','   TapName','-- --')):continue
        rows.extend(textwrap.wrap(row,74,replace_whitespace=False,drop_whitespace=False))
    for j,s in enumerate(rows[-20:]):
        c=mint if s.startswith(('qr>','rv32$','$ ','RAM test','Linux 6','answer=','linux-works','- Tx is OFF','checks=')) or s.endswith(': OK') else blue if s.startswith(('OpenSBI','Platform','BusyBox','QuadRF','svf ','quadrf-load: detected','Mem')) else white
        label(80,270+j*33,s,24,c,c==mint)
def frame(t):
    global draw
    im=Image.new('RGB',(1920,1080),bg);draw=ImageDraw.Draw(im)
    idx=max(i for i,(a,b) in enumerate(phase) if t>=a)
    label(52,36,'QuadRF',45,mint,2);label(291,36,'Linux on a 25F FPGA',45,white,2)
    label(1420,49,'HARDWARE REPLAY',22,muted,1)
    tm=max(0,min(t,done));label(1720,44,'%02d:%04.1f'%(tm//60,tm%60),30,white,1)
    for i,(a,b) in enumerate(phase):
        x=52+i*261
        line(x,116,x+246,116,mint if i<=idx else edge,5)
        label(x,135,'%02d  %s'%(i+1,b),22,mint if i==idx else muted,1)
    box(50,186,1178,944,'#0b1622')
    label(80,209,'TERMINAL   /   '+('RV32 GUEST' if start<=t<finish else 'QUADRF HOST'),22,muted,1)
    label(892,209,'SCRIPTED TEST',22,gold,1)
    line(52,249,1176,249)
    terminal(t)
    box(1202,186,1870,449)
    label(1230,211,'MEMORY PATH',21,muted,1)
    label(1230,265,'ECP5-25F',29,white,2); label(1645,265,'Pi 5',29,white,2)
    label(1230,318,'RV32IMA',22,blue,1);label(1645,318,'32 MiB RAM',22,blue,1)
    label(1230,358,'40 MHz',22,muted);label(1645,358,'Backing RAM',22,muted)
    label(1230,397,'64 KiB L2',22,muted);label(1645,397,'128 B lines',22,muted)
    for y,cap,c,sign in [(305,'CSI-2',gold,1),(397,'DSI',mint,-1)]:
        label(1480,y-36,cap,21,c,1)
        line(1424,y,1606,y,c,3)
        x=1606 if sign==1 else 1424
        draw.polygon([(x,y),(x-sign*14,y-9),(x-sign*14,y+9)],c)
    if idx==2 and t>=start+7:
        box(1202,186,1870,449)
        label(1230,211,'DSI ENCODING   /   EXAMPLE',21,muted,1)
        label(1230,256,'Gap + pulse = four bits',28,white,2)
        x=1234
        for j,pixels in enumerate([2,4,6,8]):
            y=307 if j%2 else 353
            c=mint if j%2 else blue
            line(x,y,x+pixels*29,y,c,5)
            if j:line(x,307,x,353,c,4)
            label(x+pixels*14-12,375,f'{pixels//2-1:02b}',21,c,1)
            x+=pixels*29
        label(1230,413,'Widths in pixels     2  /  4  /  6  /  8',20,muted)
    if idx>=5:
        box(1202,186,1870,449)
        label(1230,211,'FIRST PROMPT   /   SEPARATE BENCHMARK',21,muted,1)
        for j,(name,v,c) in enumerate([('Wide CSI',50.71,muted),('Short CSI',30.92,blue),('New DSI',23.53,mint)]):
            y=265+j*61
            label(1230,y,name,22,c,1)
            line(1380,y+10,1380+v*6.4,y+10,c,15)
            label(1730,y,'%.2f s'%v,22,c,1)
    box(1202,468,1870,944)
    p=bisect.bisect_right(stats,t)
    a,sec,seq,fills,dirty,z,retry,cmd=points[p-1] if p else [0]*7+['--------']
    label(1230,494,'PI MEMORY SERVER',22,mint,1)
    label(1695,494,'%6.2f s'%sec,22,white)
    for i,(key,value) in enumerate([('Commands',seq),('Line fills',fills),('Dirty writebacks',dirty),('Compressed fills',z),('Retries',retry)]):
        y=547+i*48
        label(1230,y,key,25,muted)
        label(1640,y,f'{value:>10,}',27,white if i!=3 else mint,1)
    line(1230,784,1840,784)
    label(1230,806,'COMMANDS / SECOND',19,muted,1)
    end=min(t,finish)
    for j in range(max(1,p-130),p):
        a,b=points[j-1],points[j]
        rate=(b[2]-a[2])/max(.001,b[1]-a[1])
        x=1839-(end-b[0])*50
        if x<1235:continue
        line(x,916,x,916-min(69,rate*.012),mint,5)
    label(1650,806,'12 s window',19,muted)
    caption=['The Pi builds a temporary CSI driver. The FPGA image loads into SRAM.',
             'JTAG identifies the 25F. The wrapper keeps RF transmission off.',
             'OpenSBI starts one RISC-V core. Linux fetches its code and data from the Pi.',
             'The 128 KiB memory test is twice the size of the FPGA’s L2 cache.',
             'BusyBox runs on the FPGA. Commands are spaced out for readability.',
             'The wrapper reloads the factory FPGA image and checks the radio state.',
             'All nine commands completed. Factory image verified and RF transmission off.'][idx]
    if idx==2 and t>start+7:caption='Each DSI row carries 32 bytes. Both the white pulse and the black gap encode data.'
    if idx==2 and t>start+14:caption='A zero fill also identifies nearby zero lines. The FPGA can fetch those locally.'
    if idx==5 and t>finish+4:caption='The stock loader probes the 45F first, then selects the detected 25F.'
    line(52,992,52,1037,mint,6);label(77,1000,caption,29,white,2)
    return im
if __name__=='__main__':
    print(phase,flush=True)
    if len(sys.argv)>1:
        for t in map(float,sys.argv[1:]):
            frame(t).resize((960,540)).save('/tmp/qr%d.png'%t)
    else:
        fps=10
        proc=subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s','1920x1080','-r',str(fps),'-i','-','-c:v','libx264','-preset','veryfast','-crf','15','-pix_fmt','yuv420p','-movflags','+faststart','build/QuadRF-Linux.mp4'],stdin=subprocess.PIPE)
        for k in range(int((done+8)*fps)):proc.stdin.write(frame(k/fps-3).tobytes())
        proc.stdin.close()
        assert proc.wait()==0

"""Single-board LAN console. No arbitrary host commands or file serving.
No login: anyone on the LAN can use it. Host and Origin are still checked
so that other web pages cannot drive the board through a visitor's browser."""
import base64, ipaddress, json, os, secrets, selectors, subprocess, threading, time
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

# Where to listen and who may connect. web/deploy.sh passes these from site.env.
IP, PORT = os.environ['QUADRF_DASH'].rsplit(':', 1)
PORT = int(PORT)
LAN = ipaddress.ip_network(os.environ['QUADRF_LAN'], strict=False)
STATIC = {url: (Path('web/'+name).read_bytes(), mime) for url,name,mime in [
    ('/', 'index.html', 'text/html; charset=utf-8'),('/app.js','app.js','text/javascript'),
    ('/style.css','style.css','text/css'),('/xterm.js','xterm.js','text/javascript'),
    ('/xterm.css','xterm.css','text/css')]}
for name in ('mandelbrot', 'life', 'life32', 'lifebig', 'cpu', 'draw', 'sound'):
    STATIC['/%s.fs' % name] = (Path('demo/%s.fs' % name).read_bytes(), 'text/plain; charset=utf-8')
LOCK = threading.Lock()
MAX = 262144

class Machine:
    def __init__(self):
        self.id = secrets.token_hex(8)
        self.terminal = bytearray()
        self.offset = 0
        self.log = deque(maxlen=90)
        self.series = deque(maxlen=151)
        self.maps = deque(maxlen=151)
        self.boot_maps = []
        self.map_id = 0
        self.pending_map = None
        self.phase = 'Standby' 
        self.active = self.stopping = self.ready = False
        self.boot = self.temp = self.rpm = self.fault = None
        self.proc = None
        self.started = self.elapsed = 0
        self.restoring = self.verified = False
        self.build_at = 0

    def label(self):
        # A build takes minutes, so show that it is still moving.
        if self.phase != 'Building circuit': return self.phase
        spent = int(time.monotonic()-self.build_at)
        return 'Building circuit %d:%02d' % (spent//60, spent%60)

    def snapshot(self, session, offset, after):
        if session != self.id: after = 0
        if session != self.id or not self.offset <= offset <= self.offset+len(self.terminal):
            offset = self.offset
        frames = [f for f in self.boot_maps if f[0]>after]
        frames.extend(f for f in self.maps if f[0]>max(151,after))
        return dict(maps=frames,id=self.id, offset=offset, output=base64.b64encode(
            self.terminal[offset-self.offset:]).decode(), phase=self.label(),
            temp=self.temp, rpm=self.rpm, fault=self.fault,
            active=self.active, ready=self.ready and not self.stopping, boot=self.boot,
            elapsed=round(time.monotonic()-self.started if self.active else self.elapsed,1),
            stopping=self.stopping, log=list(self.log), samples=list(self.series))

    def diagnostic(self, line):
        if line.startswith('@stats '):
            self.series.append([float(x) for x in line.split()[1:]])
            if self.pending_map is not None:
                self.map_id += 1
                frame = [self.map_id,self.series[-1][0],self.pending_map]
                if self.map_id<=151:
                    self.boot_maps.append(frame)
                self.maps.append(frame)
                self.pending_map = None
        elif line.startswith('@map '):
            self.pending_map = [int(x) for x in line.split()[1:]]
        elif line.startswith('@cooling '):
            _, temp, rpm = line.split()
            self.temp, self.rpm = int(temp)/1000, int(rpm)
        elif line.startswith('@fault '):
            self.fault = line[7:]
            self.log.append(self.fault)
        elif line == '@guest':
            self.phase = 'Booting'
        elif line.startswith('@ready '):
            self.boot = float(line.split()[1])
            self.ready = True
            self.phase = 'Running'
        elif line.startswith('@freeze '):
            self.phase = 'Building circuit'
            self.build_at = time.monotonic()
        elif line.startswith('@build '):
            failed = line.startswith('@build failed')
            self.phase = 'Build failed' if failed else 'Building circuit'
            self.log.append('Circuit build: '+line[7:200])
        elif line.startswith('@image '):
            self.phase = 'Circuit ready'
            self.log.append('Circuit built in %d s' % (time.monotonic()-self.build_at))
        elif line == '@reload':
            # The guest suspended itself and the server is reprogramming.
            self.phase = 'Reloading FPGA'
        elif line.startswith('@reloaded '):
            self.phase = 'Running'
        elif line == '@restore':
            self.phase = 'Restoring'
            self.restoring = self.stopping = True
            self.ready = False
        else:
            if not self.restoring and not self.ready and 'svf processing file: "build/linux/top.svf"' in line:
                self.phase = 'Programming'
            if self.restoring and line == '/usr/share/quadrf/fpga/quadrf-25.svf: OK':
                self.verified = True
            self.log.append(line[:500])

    def start(self):
        self.__init__()
        self.phase = 'Preparing'
        self.started = time.monotonic()
        self.proc = subprocess.Popen(['sudo','-n','systemd-run','--quiet','--wait',
            '--pipe','--collect','--working-directory='+os.getcwd(),
            '/bin/bash','board/test-pi.sh','linux','web'],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0)
        os.set_blocking(self.proc.stdin.fileno(), False)
        self.active = True
        threading.Thread(target=self.watch,daemon=True).start()

    def watch(self):
        p = self.proc
        pending = b''
        with selectors.DefaultSelector() as sel:
            for fd in (p.stdout,p.stderr):
                sel.register(fd,selectors.EVENT_READ)
            while sel.get_map():
                for key,_ in sel.select():
                    data = os.read(key.fd,16384)
                    if not data:
                        sel.unregister(key.fd)
                        continue
                    with LOCK:
                        if key.fileobj is p.stdout:
                            self.terminal.extend(data)
                            if len(self.terminal)>MAX:
                                self.offset += len(self.terminal)-MAX
                                del self.terminal[:-MAX]
                        else:
                            *lines,pending = (pending+data).split(b'\n')
                            for line in lines:
                                self.diagnostic(line.decode(errors='replace').strip())
        rc = p.wait()
        with LOCK:
            self.elapsed = time.monotonic()-self.started
            self.active = self.ready = self.stopping = False
            self.phase = 'Restored' if self.verified and rc==0 else 'Check log'
            self.log.append(f'Launcher exited with status {rc}')
            for stream in (p.stdin,p.stdout,p.stderr):
                stream.close()
            self.proc = None

machine = Machine()

class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def reply(self,status,body=b'',mime='application/json'):
        self.send_response(status)
        self.send_header('Content-Type',mime)
        self.send_header('Content-Length',str(len(body)))
        self.send_header('Cache-Control','no-store')
        self.send_header('Referrer-Policy','no-referrer')
        self.send_header('X-Content-Type-Options','nosniff')
        self.send_header('Content-Security-Policy',"default-src 'self'; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'")
        self.end_headers()
        try: self.wfile.write(body)
        except (BrokenPipeError,ConnectionResetError): pass

    def do_GET(self):
        if self.path in STATIC: self.reply(200,*STATIC[self.path])
        elif self.path == '/copro': self.grid()
        elif self.path == '/display': self.display()
        elif self.path.split('?')[0] == '/audio': self.audio()
        else: self.reply(404)

    def grid(self):
        """The Life grid a frozen machine keeps in coprocessor memory, as
        the Pi holds it: page, generation and row count, then the current
        page. Cells still in the FPGA's cache may be a generation or two
        old until the guest runs sync. No Linux memory is reachable here."""
        try:
            with open('build/copro.ram','rb') as f:
                f.seek(262144)
                head = f.read(12)
                page, _, rows = (int.from_bytes(head[i:i+4],'little') for i in (0,4,8))
                if page not in (0,32768) or not 1 <= rows <= 1024 or not machine.active:
                    return self.reply(204)
                f.seek(4*page)
                self.reply(200, head+f.read(128*rows), 'application/octet-stream')
        except OSError: self.reply(204)

    def audio(self):
        """The guest's sound as the Pi holds it. Without a query: the count
        of samples written and the sample rate. With ?from=A&to=B: samples
        A up to B from the ring, one 32-bit cell each. No Linux memory is
        reachable here."""
        try:
            if not machine.active: return self.reply(204)
            # Tells the memory server someone is listening, so the guest
            # sends the samples home as they are written.
            Path('build/audio.seen').touch()
            query = dict(part.split('=',1) for part in self.path.partition('?')[2].split('&') if '=' in part)
            with open('build/display.ram','rb') as f:
                if not query:
                    f.seek(0x80000)
                    return self.reply(200, f.read(8), 'application/octet-stream')
                start, end = int(query['from']), int(query['to'])
                if not 0 <= end-start <= 32768: return self.reply(400)
                f.seek(0xa0000)
                ring = f.read(131072)
                a, n = 4*(start%32768), 4*(end-start)
                self.reply(200, (ring+ring)[a:a+n], 'application/octet-stream')
        except (OSError,ValueError,KeyError): self.reply(204)

    def display(self):
        """The guest's display as the Pi holds it: 320x240 pixels, 32 bits
        each. Pixels still in the FPGA's cache show up when they leave it.
        No Linux memory is reachable here."""
        try:
            if not machine.active: return self.reply(204)
            # Tells the memory server someone is watching, so the guest
            # keeps the picture here up to date.
            Path('build/display.seen').touch()
            with open('build/display.ram','rb') as f:
                self.reply(200, f.read(320*240*4), 'application/octet-stream')
        except OSError: self.reply(204)

    def do_POST(self):
        host=f'{IP}:{PORT}'
        if self.headers.get('Host') != host or self.headers.get('Origin') != 'http://'+host:
            return self.reply(403)
        try:
            size=int(self.headers.get('Content-Length','-1'))
            if not 0<=size<=4096: return self.reply(413)
            obj=json.loads(self.rfile.read(size))
            if not isinstance(obj,dict): return self.reply(400)
            status,body=200,{}
            with LOCK:
                if self.path=='/state':
                    body=machine.snapshot(obj.get('id'),int(obj.get('offset',0)),int(obj.get('after',0)))
                elif obj.get('id')!=machine.id: status=409
                elif self.path=='/boot' and not machine.active:
                    machine.start()
                elif self.path=='/stop' and machine.active and not machine.stopping:
                    if os.write(machine.proc.stdin.fileno(),b'\x1d')!=1: raise BlockingIOError()
                    machine.stopping=True
                    machine.phase='Stopping'
                elif self.path=='/input' and machine.ready and not machine.stopping:
                    data=obj['data'].encode()
                    if not 0<len(data)<=1024 or b'\x1d' in data: status=400
                    elif os.write(machine.proc.stdin.fileno(),data)!=len(data): status=503
                elif self.path=='/key' and machine.ready and not machine.stopping:
                    # Keys for the console on the guest's display: Linux key
                    # codes, each with whether it went down.
                    keys=obj['keys']
                    if not (isinstance(keys,list) and 0<len(keys)<=64 and
                            all(isinstance(k,list) and len(k)==2 and isinstance(k[0],int) and 0<k[0]<128 for k in keys)): status=400
                    else:
                        with open('build/keys','ab') as f:
                            f.write(bytes(b for code,down in keys for b in (code,1 if down else 0)))
                else: status=409
            self.reply(status,json.dumps(body).encode())
        except (ValueError,TypeError,KeyError,AttributeError): self.reply(400)
        except OSError: self.reply(503)

class Server(ThreadingHTTPServer):
    def verify_request(self,request,client):
        request.settimeout(5)
        return ipaddress.ip_address(client[0]) in LAN

if __name__=='__main__':
    Server((IP,PORT),Handler).serve_forever()

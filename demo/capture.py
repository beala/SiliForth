"""Run in a staged project copy compiled with -DRECORD. Never log input."""
import json, time, pexpect
child=pexpect.spawn('./run-linux.sh',['shell-test'],encoding='utf8',timeout=180)
child.expect('password: ')
import getpass
child.sendline(getpass.getpass('SSH password: '))
start=time.monotonic()
with open('events.jsonl','w') as f:
    while True:
        try: data=child.read_nonblocking(8192,timeout=180)
        except pexpect.EOF: break
        f.write(json.dumps([round(time.monotonic()-start,4),data.replace('\r','')])+'\n')
        f.flush()
child.close()
print('Session exit',child.exitstatus,child.signalstatus)
if child.exitstatus!=0: raise SystemExit(1)

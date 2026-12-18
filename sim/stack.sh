#!/bin/bash
# Run on the Linux build host with sw/root.sh and sim/build.sh prerequisites.
# Instrument a private copy. Never replace the dashboard's initramfs.
set -euo pipefail
root=$PWD
mkdir -p build
work=$(mktemp -d "$root/build/stack.XXXXXX")
echo "Stack probe in $work"
cp -r sw "$work/"
cd "$work"
ln -s "$root"/{linux-6.12,sim,rtl,cluster.v,ram.v} .
mkdir build
ln -s "$root"/build/{Image,fw_jump.bin,busybox} build/
python3 - <<'PY'
from pathlib import Path
path = Path('sw/forth.h')
text = path.read_text()
entry = 'static void forth(void){'
dispatch = '            if(same(p,"bye"))return;'
assert text.count(entry) == text.count(dispatch) == 1
text = text.replace(entry, r'''
// Set the page offset at the execute call site. Force allocation to stay live.
__attribute__((noinline)) static int one_offset(int id,unsigned low) {
    unsigned here;
    asm volatile("mv %0,sp":"=r"(here));
    char *space=__builtin_alloca((here-low)&4095);
    asm volatile("":: "r"(space):"memory");
    sp=1;stack[0]=5000;
    cell t=now();
    if(!execute(id,stack,&sp,0)||sp!=1||stack[0]!=12497500)return -1;
    return now()-t;
}
''' + entry)
path.write_text(text.replace(dispatch,dispatch+r'''
            if(same(p,"sweep")){
                int spin=lookup("spin");
                for(int k=0;k<64;k++){
                    int dt=one_offset(spin,k*64);
                    number(k*64);print(" ");number(dt);print("\n");
                }
                sp=0;continue;
            }'''))
PY
bash sw/root.sh
bash sim/build.sh
QR_INPUT=$'forth\n: spin 0 swap 0 do i + loop ;\nsweep\nbye\nmem\n' obj_dir/Vsoc | tee probe.log
tr -d '\r' <probe.log | awk '/[0-9]+ -?[0-9]+$/ && ($0 ~ /^ok> / || NF==2) {
    if ($(NF-1) != n*64 || $NF <= 0) exit 1
    n++
} END { if(n!=64)exit 1 }'

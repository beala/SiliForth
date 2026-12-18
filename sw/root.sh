#!/bin/bash
set -euo pipefail
test -s build/busybox
test -s build/dropbear
test -s build/guest_host_key
build/tool/rv-gcc -Os -o build/show sw/show.c
build/tool/rv-strip build/show
riscv64-unknown-elf-gcc -DBUSYBOX -march=rv32ima -mabi=ilp32 -Os -ffreestanding -nostdlib -msmall-data-limit=0 -Wl,--no-relax -o build/init sw/init.c
# Who may log in over SSH: the public keys in build/guest_authorized_keys,
# which the developer's machine supplies. None means nobody.
touch build/guest_authorized_keys
echo 'root:x:0:0:root:/root:/bin/sh' >build/etc-passwd
# Run once by init before its prompt. The Pi says which address is ours and
# which is its own; everything else is reached through it.
cat >build/etc-rc <<'RC'
mount -t devpts devpts /dev/pts
if read ours pi names </proc/qr_net 2>/dev/null && ifconfig qr0 $ours pointopoint $pi up; then
    route add default dev qr0
    echo "nameserver $names" >/etc/resolv.conf
    dropbear -r /etc/dropbear/host_key -P /tmp/dropbear.pid 2>/dev/null
fi
# A shell on the display's console, started again whenever it ends. Opening
# the terminal as the leader of a new session makes it the shell's own.
if [ -c /dev/tty1 ] && echo >/dev/tty1 2>/dev/null; then
    (while true; do TERM=linux PS1='rv32$ ' setsid sh -c 'exec sh -i </dev/tty1 >/dev/tty1 2>&1'; sleep 1; done) &
fi
RC
cat >build/files <<LIST
dir /dev 755 0 0
dir /bin 755 0 0
dir /proc 755 0 0
dir /tmp 1777 0 0
nod /dev/console 600 0 0 c 5 1
nod /dev/null 666 0 0 c 1 3
nod /dev/zero 666 0 0 c 1 5
nod /dev/tty 666 0 0 c 5 0
nod /dev/fabric 600 0 0 c 240 0
nod /dev/qda 600 0 0 b 242 0
dir /mnt 755 0 0
dir /dev/pts 755 0 0
nod /dev/ptmx 666 0 0 c 5 2
nod /dev/fb0 666 0 0 c 29 0
nod /dev/tty0 600 0 0 c 4 0
nod /dev/tty1 600 0 0 c 4 1
file /bin/show $PWD/build/show 755 0 0
nod /dev/random 666 0 0 c 1 8
nod /dev/urandom 666 0 0 c 1 9
dir /etc 755 0 0
dir /etc/dropbear 700 0 0
dir /root 700 0 0
dir /root/.ssh 700 0 0
file /etc/passwd $PWD/build/etc-passwd 644 0 0
file /etc/rc $PWD/build/etc-rc 755 0 0
file /etc/dropbear/host_key $PWD/build/guest_host_key 600 0 0
file /root/.ssh/authorized_keys $PWD/build/guest_authorized_keys 600 0 0
file /bin/dropbear $PWD/build/dropbear 755 0 0
slink /bin/forth /init 777 0 0
file /init $PWD/build/init 755 0 0
file /bin/busybox $PWD/build/busybox 755 0 0
LIST
for cmd in sh ash cat ls pwd echo printf uname free ps uptime date sleep head tail wc tr sort grep true false mkdir rm cp mv mount df dmesg dd sha256sum test env clear umount sync mke2fs ifconfig route ping kill chmod setsid cut vi wget nc httpd top awk sed tar gzip gunzip nslookup; do
    echo "slink /bin/$cmd busybox 777 0 0" >>build/files
done
linux-6.12/usr/gen_init_cpio build/files >build/root.cpio
test "$(stat -c %s build/root.cpio)" -le 1048576
dtc -I dts -O dtb -o build/quad.dtb sw/quad.dts
fdtput -t x build/quad.dtb /chosen linux,initrd-end 41100000

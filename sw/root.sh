#!/bin/bash
set -euo pipefail
test -s build/busybox
riscv64-unknown-elf-gcc -DBUSYBOX -march=rv32ima -mabi=ilp32 -Os -ffreestanding -nostdlib -msmall-data-limit=0 -Wl,--no-relax -o build/init sw/init.c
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
file /init $PWD/build/init 755 0 0
file /bin/busybox $PWD/build/busybox 755 0 0
LIST
for cmd in sh ash cat ls pwd echo printf uname free ps uptime date sleep head tail wc tr sort grep true false mkdir rm cp mv mount df dmesg dd sha256sum test env clear umount sync mke2fs; do
    echo "slink /bin/$cmd busybox 777 0 0" >>build/files
done
linux-6.12/usr/gen_init_cpio build/files >build/root.cpio
test "$(stat -c %s build/root.cpio)" -le 524288
dtc -I dts -O dtb -o build/quad.dtb sw/quad.dts
fdtput -t x build/quad.dtb /chosen linux,initrd-end 41080000

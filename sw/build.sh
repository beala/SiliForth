#!/bin/bash
set -euo pipefail
export ARCH=riscv
mkdir -p build
if [[ ! -d linux-6.12 ]]; then
    curl -fLSs https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.tar.xz | tar xJ
fi
if [[ ! -d sbi ]]; then
    git clone --depth 1 -b 1.3.1-linux-on-litex-vexriscv https://github.com/litex-hub/opensbi sbi
fi
test "$(git -C sbi rev-parse HEAD)" = 84c6dc17f7d41c5c02760a5533d7268b57369837
sed -i 's/VEX_DEFAULT_ACLINT_MTIMER_FREQ[[:space:]]*100000000/VEX_DEFAULT_ACLINT_MTIMER_FREQ 40000000/;s/VEX_DEFAULT_HART_COUNT[[:space:]]*8$/VEX_DEFAULT_HART_COUNT 1/' sbi/platform/litex/vexriscv/platform.c
python3 sw/sbi_suspend.py sbi
make -C sbi -j"$(nproc)" CROSS_COMPILE=riscv64-unknown-elf- PLATFORM=litex/vexriscv \
    PLATFORM_RISCV_ISA=rv32ima_zicsr_zifencei FW_DYNAMIC=n FW_PAYLOAD=n FW_JUMP=y
cp sbi/build/platform/litex/vexriscv/firmware/fw_jump.bin build/
cp sw/qr_fabric.c linux-6.12/drivers/char/qr_fabric.c
grep -q "qr_fabric.o" linux-6.12/drivers/char/Makefile || echo "obj-y += qr_fabric.o" >>linux-6.12/drivers/char/Makefile
cp sw/qr_disk.c linux-6.12/drivers/block/qr_disk.c
grep -q "qr_disk.o" linux-6.12/drivers/block/Makefile || echo "obj-y += qr_disk.o" >>linux-6.12/drivers/block/Makefile
cp sw/qr_net.c linux-6.12/drivers/block/qr_net.c
grep -q "qr_net.o" linux-6.12/drivers/block/Makefile || echo "obj-y += qr_net.o" >>linux-6.12/drivers/block/Makefile
# Timer ticks a second. Linux offers 100 at the least, and each tick evicts
# about a third of the 64 KiB cache, so a lower rate is patched in here.
sed -i "s/default [0-9]* if HZ_100/default ${KERNEL_HZ:-100} if HZ_100/" linux-6.12/kernel/Kconfig.hz
cp sw/linux.config linux-6.12/.config
# KERNEL_NOHZ=1 stops the tick while the CPU is idle.
if [[ ${KERNEL_NOHZ:-0} == 1 ]]; then echo CONFIG_NO_HZ_IDLE=y >>linux-6.12/.config; fi
make -C linux-6.12 CROSS_COMPILE=riscv64-linux-gnu- olddefconfig
make -C linux-6.12 -j"$(nproc)" CROSS_COMPILE=riscv64-linux-gnu- Image
cp linux-6.12/arch/riscv/boot/Image build/
bash sw/init.sh
bash sw/smoke.sh
dtc -I dts -O dtb -o build/quad.dtb sw/quad.dts

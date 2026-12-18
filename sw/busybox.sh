#!/bin/bash
set -euo pipefail
root=$PWD
export ARCH=riscv
if [[ ! -d musl/lib ]]; then
    curl -fsSL https://musl.libc.org/releases/musl-1.2.5.tar.gz -o musl.tgz
    echo "a9a118bbe84d8764da0ea0d28b3ab3fae8477fc7e4085d90102b8596fc7c75e4  musl.tgz" | sha256sum -c -
    tar xzf musl.tgz
    (cd musl-1.2.5 && unset ARCH && CC='riscv64-unknown-elf-gcc -march=rv32ima -mabi=ilp32' CROSS_COMPILE=riscv64-unknown-elf- ./configure --target=riscv32-linux-musl --disable-shared --prefix="$root/musl" && make -j16 install)
fi
if [[ ! -d busybox-1.37.0 ]]; then
    curl -fsSL https://busybox.net/downloads/busybox-1.37.0.tar.bz2 -o bb.tbz
    echo "3311dff32e746499f4df0d5df04d7eb396382d7e108bb9250e7b519b837043a4  bb.tbz" | sha256sum -c -
    tar xjf bb.tbz
fi
make -C linux-6.12 ARCH=riscv headers_install INSTALL_HDR_PATH="$PWD/musl" -j12
mkdir -p build/tool
for tool in ar as ld nm objcopy objdump ranlib strip; do
    ln -sf "$(command -v riscv64-unknown-elf-$tool)" build/tool/rv-$tool
done
cat >build/tool/rv-gcc <<'GCC'
#!/bin/bash
sys=$(dirname "$(realpath "$0")")/../../musl
args=(riscv64-unknown-elf-gcc -march=rv32ima -mabi=ilp32 -D__linux__ -D__unix__ -nostdinc -isystem "$sys/include" -isystem "$(riscv64-unknown-elf-gcc -print-file-name=include)")
for arg; do
    case $arg in -c|-S|-E|-r|-nostdlib|-dump*|--version|-print*) exec "${args[@]}" "$@";; esac
done
exec "${args[@]}" -static -nostdlib "$sys/lib/crt1.o" "$sys/lib/crti.o" -L"$sys/lib" "$@" -Wl,--start-group -lc -lgcc -Wl,--end-group "$sys/lib/crtn.o"
GCC
chmod +x build/tool/rv-gcc
export CROSS_COMPILE="$root/build/tool/rv-"
cd busybox-1.37.0
make allnoconfig >../bbconf.log
for item in STATIC LFS ASH ASH_OPTIMIZE_FOR_SIZE ASH_ECHO ASH_PRINTF ASH_TEST ASH_ALIAS SH_IS_ASH FEATURE_SH_STANDALONE FEATURE_SH_NOFORK FEATURE_SH_MATH CAT LS PWD ECHO PRINTF UNAME FREE PS UPTIME DATE SLEEP HEAD TAIL WC TR SORT GREP TRUE FALSE MKDIR RM CP MV MOUNT DF DMESG DD SHA256SUM TEST ENV CLEAR UMOUNT SYNC MKE2FS IFCONFIG FEATURE_IFCONFIG_STATUS ROUTE PING FEATURE_FANCY_PING KILL CHMOD SETSID CUT \
    VI FEATURE_VI_COLON FEATURE_VI_YANKMARK FEATURE_VI_SEARCH FEATURE_VI_DOT_CMD FEATURE_VI_USE_SIGNALS FEATURE_VI_WIN_RESIZE FEATURE_VI_ASK_TERMINAL \
    WGET FEATURE_WGET_STATUSBAR NC NC_SERVER HTTPD TOP FEATURE_TOP_CPU_USAGE_PERCENTAGE FEATURE_TOP_CPU_GLOBAL_PERCENTS \
    AWK SED TAR FEATURE_TAR_CREATE FEATURE_SEAMLESS_GZ GZIP GUNZIP NSLOOKUP; do
    sed -i "s/^# CONFIG_$item is not set$/CONFIG_$item=y/" .config
done
sed -i 's/CONFIG_SH_IS_NONE=y/# CONFIG_SH_IS_NONE is not set/' .config
# Options with a number take their default.
(yes '' || true) | make oldconfig >>../bbconf.log
make -j16
cp busybox ../build/busybox

#!/bin/bash
# Build the SSH server for the guest, and the host key it will present.
# Run on the Linux build host after sw/busybox.sh, which makes the compiler
# wrapper and C library used here.
set -euo pipefail
root=$PWD
v=2024.86
if [[ ! -d dropbear-$v ]]; then
    curl -fsSL https://matt.ucc.asn.au/dropbear/releases/dropbear-$v.tar.bz2 -o db.tbz
    echo "e78936dffc395f2e0db099321d6be659190966b99712b55c530dd0a1822e0a5e  db.tbz" | sha256sum -c -
    tar xjf db.tbz
fi
# Key login only, one modern algorithm of each kind: the CPU runs at 40 MHz.
cat >dropbear-$v/localoptions.h <<'OPTIONS'
#define DROPBEAR_SVR_PASSWORD_AUTH 0
#define DROPBEAR_SVR_PAM_AUTH 0
#define DROPBEAR_RSA 0
#define DROPBEAR_DSS 0
#define DROPBEAR_ECDSA 0
#define DROPBEAR_ED25519 1
#define DROPBEAR_SK_KEYS 0
#define DROPBEAR_ECDH 0
#define DROPBEAR_DH_GROUP14_SHA1 0
#define DROPBEAR_DH_GROUP14_SHA256 0
#define DROPBEAR_DH_GROUP16 0
#define DROPBEAR_DH_GROUP1 0
#define DROPBEAR_CURVE25519 1
#define DROPBEAR_AES128 0
#define DROPBEAR_AES256 0
#define DROPBEAR_3DES 0
#define DROPBEAR_ENABLE_CTR_MODE 0
#define DROPBEAR_ENABLE_CBC_MODE 0
#define DROPBEAR_ENABLE_GCM_MODE 0
#define DROPBEAR_CHACHA20POLY1305 1
#define DROPBEAR_X11FWD 0
#define DROPBEAR_SVR_AGENTFWD 0
#define DROPBEAR_SVR_LOCALTCPFWD 0
#define DROPBEAR_SVR_REMOTETCPFWD 0
#define DROPBEAR_SVR_LOCALSTREAMFWD 0
#define DROPBEAR_SFTPSERVER 0
#define DROPBEAR_USE_PASSWORD_ENV 0
#define DROPBEAR_REEXEC 0
#define INETD_MODE 0
#define DO_MOTD 0
#define DROPBEAR_PATH_SSH_PROGRAM "/bin/dbclient"
#define DEFAULT_PATH "/bin"
#define DEFAULT_ROOT_PATH "/bin"
OPTIONS
if [[ ! -s build/dropbear ]] || [[ dropbear-$v/localoptions.h -nt build/dropbear ]]; then
    rm -rf build/dropbear-rv && mkdir -p build/dropbear-rv && cd build/dropbear-rv
    cp "$root/dropbear-$v/localoptions.h" .
    CC="$root/build/tool/rv-gcc" AR="$root/build/tool/rv-ar" RANLIB="$root/build/tool/rv-ranlib" STRIP="$root/build/tool/rv-strip" \
        CFLAGS="-Os" "$root/dropbear-$v/configure" --host=riscv32-linux-musl --disable-zlib --disable-syslog \
        --disable-lastlog --disable-utmp --disable-utmpx --disable-wtmp --disable-wtmpx --disable-pututline \
        --disable-pututxline --disable-loginfunc --disable-shadow --disable-harden >configure.log 2>&1
    make -j16 PROGRAMS=dropbear >make.log 2>&1
    "$root/build/tool/rv-strip" dropbear
    cp dropbear "$root/build/dropbear"
    cd "$root"
fi
# The host key is made once and kept, so the guest is the same host to its
# clients across rebuilds. It never leaves the build folder but inside the
# guest's root filesystem.
if [[ ! -s build/guest_host_key ]]; then
    rm -rf build/dropbear-host && mkdir -p build/dropbear-host && cd build/dropbear-host
    cp "$root/dropbear-$v/localoptions.h" .
    "$root/dropbear-$v/configure" --disable-zlib --disable-harden >configure.log 2>&1
    make -j16 PROGRAMS=dropbearkey >make.log 2>&1
    ./dropbearkey -t ed25519 -f "$root/build/guest_host_key" | grep -i fingerprint
    cd "$root"
fi
ls -la build/dropbear | awk '{print "dropbear", $5, "bytes"}'

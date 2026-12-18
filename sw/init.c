// Freestanding RV32 PID 1 and memory test. The optional shell uses
// real kernel mount, clone, execve and wait4 syscalls.
#ifdef BUSYBOX
static int call5(int op,long x,long y,long z,long u,long v) {
    register long a0 asm("a0")=x;
    register long a1 asm("a1")=y;
    register long a2 asm("a2")=z;
    register long a3 asm("a3")=u;
    register long a4 asm("a4")=v;
    register long a7 asm("a7")=op;
    asm volatile("ecall" : "+r"(a0) : "r"(a1),"r"(a2),"r"(a3),"r"(a4),"r"(a7) : "memory");
    return a0;
}
#endif
static int io(int op, int fd, char *s, int size) {
    register int a0 asm("a0") = fd;
    register char *a1 asm("a1") = s;
    register int a2 asm("a2") = size;
    register int a7 asm("a7") = op;
    asm volatile("ecall" : "+r"(a0) : "r"(a1),"r"(a2),"r"(a7) : "memory");
    return a0;
}
static void print(char *s) {
    int n=0;
    while (s[n]) n++;
    while (n>0) {
        int w=io(64,1,s,n);
        if(w<=0) return;
        s+=w;
        n-=w;
    }
}
static int same(char *a,char *b) {
    while (*a && *a==*b) a++,b++;
    return *a==*b;
}
static volatile unsigned words[32768];
static void test(void) {
    for(unsigned i=0;i<32768;i++) words[i]=i*2654435761u;
    for(unsigned i=0;i<32768;i++) {
        if(words[i]!=i*2654435761u) {
            print("RAM test failed\n");
            return;
        }
    }
    print("RAM test passed\n");
}
#ifdef BUSYBOX
// Freestanding support for compiler-generated structure initialization and copies.
void *memset(void *to,int value,unsigned long n) {
    unsigned char *p=to;
    while(n--)*p++=value;
    return to;
}
void *memcpy(void *to,const void *from,unsigned long n) {
    char *d=to; const char *f=from;
    while(n--) *d++=*f++;
    return to;
}
// Set when this program was started as the command "forth", not as PID 1:
// then the end of its input ends it.
static int visitor;
#include "forth.h"
// Terminal echo, turned off while a hidden reply is expected.
static void echo(int on) {
    unsigned t[16];
    if(call5(29,0,0x5401,(long)t,0,0)) return;
    t[3]=on ? t[3]|8 : t[3]&~8u;
    call5(29,0,0x5402,(long)t,0,0);
}
// Suspend Linux so the Pi can reload the FPGA. Returns after resume.
static void suspend(void) {
    connect();
    cell before=hw ? hw[3] : 0;
    int fd=call5(56,-100,(long)"/dev/fabric",1,0,0);
    if(fd<0) { print("No fabric device\n"); return; }
    save_bank();
    int wrote=io(64,fd,"s",1);
    call5(57,fd,0,0,0,0);
    if(wrote!=1) { print("Suspend failed\n"); return; }
    reprogram();
    print("Resumed\n");
    if(!hw) return;
    print("Fabric ");hex(before);print(" -> ");hex(hw[3]);print("\n");
    thaw();
}
#endif
// This freestanding PID 1 takes no arguments and never returns. Keep its
// stack frames at a fixed offset within a page, leaving the page address
// randomized. The interpreter is sensitive to stack placement on this CPU.
asm(".text\n.global _start\n_start:\n"
    "srli sp,sp,12\n"
    "slli sp,sp,12\n"
    "j init_main\n");
void init_main(void) {
#ifdef BUSYBOX
    // /bin/forth is this same program. From a shell it is only the Forth.
    if(call5(172,0,0,0,0,0)!=1) {
        visitor=1;
        forth();
        call5(93,0,0,0,0,0);
    }
    call5(40,(long)"proc",(long)"/proc",(long)"proc",0,0);
    // Bring up the network and the SSH server, if the Pi offers a link.
    {
        int pid=call5(220,17,0,0,0,0);
        if(!pid) {
            static char *args[]={"sh","/etc/rc",0};
            static char *env[]={"PATH=/bin","HOME=/",0};
            call5(221,(long)"/bin/sh",(long)args,(long)env,0,0);
            call5(93,127,0,0,0,0);
        } else if(pid>0) {
            long info[32];
            int rc;
            do rc=call5(95,1,pid,(long)info,4,0); while(rc==-4);
        }
    }
#endif
    print("QuadRF RV32 Linux\n");
    for (;;) {
        char cmd[32], c;
        unsigned n=0;
        print("qr> ");
        while (1) {
            if (io(63,0,&c,1)!=1) continue;
            if (c=='\n' || c=='\r') break;
            if(n<sizeof(cmd)-1) cmd[n++]=c;
        }
        cmd[n]=0;
#ifdef BUSYBOX
        if(same(cmd,"forth")) forth();
        else if(same(cmd,"suspend")) suspend();
        else if(same(cmd,"sh")) {
            int pid=call5(220,17,0,0,0,0);
            if(!pid) {
                static char *args[]={"sh","-i",0};
                static char *env[]={"PATH=/bin","HOME=/","PS1=rv32$ ",0};
                call5(221,(long)"/bin/sh",(long)args,(long)env,0,0);
                print("exec failed\n");
                call5(93,127,0,0,0,0);
            } else if(pid>0) {
                long info[32];
                int rc;
                do rc=call5(95,1,pid,(long)info,4,0); while(rc==-4);
                if(rc<0) print("waitid failed\n");
            } else print("clone failed\n");
        } else if(same(cmd,"help")) print("help  forth  sh  mem  suspend  echo TEXT\n");
        else
#endif
        if(same(cmd,"mem")) test();
        else if(same(cmd,"help")) print("help  mem  echo TEXT\n");
        else if(n>=5 && cmd[0]=='e' && cmd[1]=='c' && cmd[2]=='h' && cmd[3]=='o' && cmd[4]==' ') {
            print(cmd+5);
            print("\n");
        } else print("Try help\n");
    }
}

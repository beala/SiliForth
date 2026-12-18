#include "Vsoc.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <cassert>
static std::vector<unsigned char> mem(128<<20);
static void load(const char *file, unsigned offset, unsigned max) {
    FILE *f = fopen(file,"rb");
    if (!f) { perror(file); exit(1); }
    size_t n = fread(mem.data()+offset,1,max,f);
    if (!n || fgetc(f)!=EOF) exit(2);
    fclose(f);
}
int main(int argc,char **argv) {
    Verilated::commandArgs(argc,argv);
    Vsoc cpu;
    FILE *trace = getenv("TRACE") ? fopen(getenv("TRACE"), "wb") : nullptr;
    load("build/fw_jump.bin",0xf00000,1<<20);
    load("build/Image",0,0xef0000);
    load("build/root.cpio",0x1000000,1048576);
    load("build/quad.dtb",0xef0000,65536);
    // An optional disk image, for device requests. The Pi's part is played
    // here: copy a block to or from a guest page and answer at once.
    std::vector<unsigned char> disk;
    if(FILE *f=fopen("build/disk.img","rb")){
        fseek(f,0,SEEK_END); disk.resize(ftell(f)&~4095l); rewind(f);
        if(fread(disk.data(),1,disk.size(),f)){}
        fclose(f);
    }
    unsigned asked=0;
    unsigned last=0, reads=0, writes=0;
    const char *input=getenv("QR_INPUT");
    if(!input) input="help\nmem\n";
    std::string line;
    bool accepting=false;
    // A suspended guest announces itself with three bytes. Model an FPGA
    // reload by resetting the processor while the memory array survives.
    unsigned marker=0, reloads=0, reload_until=0;
    for(unsigned cycle=0; cycle<800000000; ++cycle) {
        cpu.reset = cycle<10 || cycle<reload_until;
        cpu.clk=0;
        cpu.rx_valid=*input!=0 && accepting;
        cpu.rx=*input;
        cpu.ready=1;
        cpu.eval();
        cpu.dev_ack=cpu.dev;
        if(cpu.dev){
            unsigned long long at=(unsigned long long)cpu.dev_arg*4096;
            unsigned page=cpu.dev_page*4096u, status=~0u;
            if(cpu.dev_op==3)status=disk.size()/4096;
            else if(at+4096<=disk.size()){
                if(cpu.dev_op==1){memcpy(&mem[page],&disk[at],4096);status=0;}
                if(cpu.dev_op==2){memcpy(&disk[at],&mem[page],4096);status=0;}
            }
            cpu.dev_reply=status;
            ++asked;
        }
        if(cpu.valid && (cpu.addr>>27)==8) {
            unsigned off=cpu.addr-0x40000000;
            last=cpu.addr;
            if(trace){ unsigned event=off|cpu.we; fwrite(&event,4,1,trace); }
            if(cpu.we) {
                ++writes;
                for(int j=0;j<4;j++) if(cpu.mask>>j&1) mem[off+j]=cpu.wdata>>(8*j);
            } else {
                ++reads;
                memcpy(&cpu.rdata,&mem[off],4);
            }
        }
        cpu.eval();
        if(cpu.pop) input++;
        if(cpu.tx) {
            static const unsigned char sign[3]={0x1e,'Q','S'};
            marker = cpu.ch==sign[marker] ? marker+1 : cpu.ch==sign[0];
            if(marker==3) {
                marker=0;
                reload_until=cycle+20;
                printf("\n[reload %u at cycle %u, reads=%u writes=%u]\n",++reloads,cycle,reads,writes);
            }
            if(cpu.ch>=32 || cpu.ch=='\n' || cpu.ch=='\r') putchar(cpu.ch);
            fflush(stdout);
            line += char(cpu.ch);
            if(line.find("qr> ")!=std::string::npos) accepting=true;
            if (line.find("RAM test passed")!=std::string::npos) {
                printf("\nPASS cycles=%u reads=%u writes=%u device=%u\n",cycle,reads,writes,asked);
                return 0;
            }
            if(cpu.ch=='\n') line.clear();
        }
        cpu.clk=1; cpu.eval();
        if (cycle%10000000==0) fprintf(stderr,"%u addr=%08x R%u W%u\n",cycle,last,reads,writes);
    }
    return 1;
}

// Workstation test of sw/forth.h. No RISC-V toolchain or board needed.
// The fabric here is a settled-value model of rtl/fabric.sv, so it checks
// the compiler's routing and not the 12-clock latency or the bus.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define FORTH_HOST
static char out[1<<16];
static const char *in="";
static int outlen;
static void print(char *s){
    int n=strlen(s);
    if(outlen+n>=(int)sizeof out){fprintf(stderr,"output overflow\n");exit(1);}
    memcpy(out+outlen,s,n+1);outlen+=n;
}
static int same(char *a,char *b){return !strcmp(a,b);}
static int io(int op,int fd,char *s,int size){
    if(op==64 && fd==1 && size>0 && outlen+size<(int)sizeof out){
        memcpy(out+outlen,s,size);outlen+=size;out[outlen]=0;return size;
    }
    if(op!=63){fprintf(stderr,"unexpected syscall\n");exit(1);}
    if(!*in){fprintf(stderr,"script ended without bye\n");exit(1);}
    *s=*in++;return 1;
}
static unsigned clock_us;
static int call5(int op,long x,long y,long z,long u,long v){
    (void)x;(void)z;(void)u;(void)v;
    if(op!=403){fprintf(stderr,"unexpected syscall\n");exit(1);}
    clock_us+=1500;
    ((long long*)y)[0]=clock_us/1000000;((long long*)y)[1]=clock_us%1000000*1000;
    return 0;
}
#include "../sw/forth.h"

static cell regs[64];
// Coprocessor memory, shared by the window and the frozen machine.
static cell cells[CELLS];
static int mem_read(cell i,cell *v){*v=cells[i&(CELLS-1)];return 1;}
static int mem_write(cell i,cell v){cells[i&(CELLS-1)]=v;return 1;}
// The local RAM of a generated circuit.
static cell ram[LOCAL];
static cell local_get(cell i){return ram[i&(LOCAL-1)];}
static void local_put(cell i,cell v){ram[i&(LOCAL-1)]=v;}
// Its code memory, which only rom_put fills.
static cell hrom[ROM];
static void rom_put(cell i,cell v){hrom[i&(ROM-1)]=v;}
static void connect(void){hw=regs;if(!regs[3])regs[3]=0x51465231;}
static cell fabric(cell x,cell y){
    cell source[6]={x,y};
    for(int i=0;i<4;i++){
        cell cfg=regs[4+i]&511,ia=cfg&7,ib=(cfg>>3)&7;
        cell a=ia<(cell)i+2?source[ia]:0,b=ib<(cell)i+2?source[ib]:0,v;
        switch(cfg>>6){
            case 0:v=a;break;   case 1:v=a+b;break; case 2:v=a-b;break;
            case 3:v=a*b;break; case 4:v=a&b;break; case 5:v=a|b;break;
            case 6:v=a^b;break; default:v=regs[8+i];
        }
        source[i+2]=v;
    }
    return source[5];
}
static cell run_hw(cell x,cell y){hw[0]=x;hw[1]=y;return fabric(x,y);}
// Stand-in for a rebuilt bitstream: parse the request the guest exported
// and evaluate that graph, without using anything from the compiler.
static struct circuit asked;
static int calls;
static void fail(const char *why);
static void adopt(void){
    char *p=strstr(out,"\x1e" "F ");
    if(!p)fail("no freeze request");
    p+=2;
    cell sign=strtoul(p,&p,16),check=2166136261u;
#define READ(v) do{v=strtoul(p,&p,16);check=(check^(cell)(v))*16777619u;}while(0)
    cell version;
    READ(version);
    asked.blocks=asked.persistent=asked.machine=asked.continuous=asked.local=0;
    if(version==0xf005||version==0xf006){
        asked.local=version==0xf006;
        asked.machine=asked.persistent=1;
        asked.inputs=asked.outputs=asked.states=0;
        READ(asked.continuous);READ(asked.blocks);READ(asked.count);
        if(asked.continuous>1||asked.blocks>BLOCKS||asked.count>MAXG)fail("machine header");
        for(int i=0;i<asked.blocks;i++){
            struct block *b=&asked.block[i];
            READ(b->op);READ(b->target);READ(b->width);
            if(b->width>10)fail("block width");
            for(int j=0;j<b->width;j++)READ(b->wire[j]);
            for(int j=0;j<4;j++)READ(b->next[j]);
            if(asked.local)for(int j=0;j<3;j++)READ(b->store[j]);
        }
    }else if(version==0xf004){
        asked.persistent=1;asked.states=0;
        READ(asked.inputs);READ(asked.outputs);READ(asked.continuous);READ(asked.count);
        if(asked.inputs>2||asked.outputs>4||asked.count>MAXG)fail("register header");
    }else if(version==0xf003){
        asked.inputs=asked.outputs=asked.states=0;
        READ(asked.blocks);READ(asked.count);
        if(asked.blocks>BLOCKS||asked.count>MAXG)fail("stream header");
        for(int i=0;i<asked.blocks;i++){
            struct block *b=&asked.block[i];
            READ(b->op);READ(b->target);READ(b->width);
            if(b->width>10)fail("block width");
            for(int j=0;j<b->width;j++)READ(b->wire[j]);
        }
    }else{
    READ(asked.inputs);READ(asked.outputs);READ(asked.states);
    READ(asked.flag);READ(asked.count);
    if(version!=0xf002||asked.inputs>8||asked.outputs>8||asked.states>8||asked.count>MAXG)
        fail("invalid header");
    }
    for(int i=0;i<asked.outputs;i++)READ(asked.out[i]);
    if(asked.persistent&&!asked.machine)for(int i=0;i<4;i++)READ(asked.next[i]);
    for(int i=0;i<asked.states;i++){READ(asked.init[i]);READ(asked.next[i]);}
    for(int i=0;i<asked.count;i++){
        struct gate *g=&asked.gate[i];
        READ(g->op);READ(g->a);READ(g->b);READ(g->arg);
    }
#undef READ
    if(*p!='\n'||sign!=check)fail("invalid request");
    regs[13]=sign;regs[14]=1;
}
static void settle(cell *wire){
    for(int i=0;i<asked.count;i++){
        struct gate g=asked.gate[i];
        if(g.a>=16u+i||g.b>=16u+i||(g.op==32&&g.arg>=16u+i))fail("gate order");
        cell a=wire[g.a],b=wire[g.b],v;
        switch(g.op){
            case 1:v=a+b;break;case 2:v=a-b;break;case 3:v=a*b;break;
            case 4:v=a&b;break;case 5:v=a|b;break;case 6:v=a^b;break;
            case 7:v=g.arg;break;case 13:v=-((int)a<(int)b);break;
            case 14:v=-(a==b);break;case 16:v=a<<(b%32);break;
            case 17:v=a>>(b%32);break;case 18:v=(int)a>>(b%32);break;
            case 32:v=wire[g.arg]?a:b;break;
            case 38:if(!asked.local)fail("local read");v=ram[a&(LOCAL-1)];break;
            case 40:if(!asked.local)fail("code read");v=hrom[a&(ROM-1)];break;
            default:fail("unknown gate");return;
        }
        wire[16+i]=v;
    }
}
static int run_native(cell *args,cell *out){
    cell wire[GATES]={0},next[8];
    calls++;
    if(asked.blocks){
        cell limits[4],values[10];
        int level=0,pc=0;
        native_size=0;
        for(int tick=0;tick<1000000;tick++){
            if(pc>=asked.blocks)fail("block address");
            struct block *b=&asked.block[pc++];
            if(asked.machine)for(int j=0;j<4;j++)wire[12+j]=regs[28+j];
            settle(wire);
            int n=b->width;
            for(int j=0;j<n;j++)values[j]=wire[b->wire[j]];
            if(asked.machine){
                cell update[4];
                for(int j=0;j<4;j++)update[j]=wire[b->next[j]];
                for(int j=0;j<4;j++)regs[28+j]=update[j];
                if(asked.local&&wire[b->store[0]])ram[wire[b->store[1]]&(LOCAL-1)]=wire[b->store[2]];
            }
            switch(b->op){
                case PASS:case AGAIN:return 1;
                case IF:if(!values[--n])pc=b->target;break;
                case ELSE:pc=b->target;break;
                case THEN:break;
                case MFETCH:n--;values[n]=cells[values[n]&(CELLS-1)];n++;break;
                case MSTORE:n-=2;cells[values[n+1]&(CELLS-1)]=values[n];break;
                case DO:wire[8+level]=values[--n];limits[level++]=values[--n];break;
                case LOOP:
                    if(++wire[7+level]!=limits[level-1])pc=b->target;
                    else level--;
                    break;
                case BEGIN:break;
                case UNTIL:if(!values[--n])pc=b->target;break;
                case EMIT:case CR:
                    if(native_size==STREAM_MAX)return 0;
                    native_bytes[native_size++]=b->op==CR?10:values[--n];
                    break;
                default:fail("block op");
            }
            for(int j=0;j<n;j++)wire[j]=values[j];
        }
        return 0;
    }
    for(int j=0;j<asked.inputs;j++)wire[j]=args[j];
    if(asked.persistent)for(int j=0;j<4;j++)wire[8+j]=regs[28+j];
    settle(wire);
    if(asked.persistent)for(int j=0;j<4;j++)regs[28+j]=wire[asked.next[j]];
    if(asked.states){
        for(int j=0;j<asked.states;j++)wire[8+j]=wire[asked.init[j]];
        for(int k=0;;k++){
            if(k==4096)return 0;
            settle(wire);
            int stop=wire[asked.flag]!=0;
            for(int j=0;j<asked.states;j++)next[j]=wire[asked.next[j]];
            for(int j=0;j<asked.states;j++)wire[8+j]=next[j];
            if(stop)break;
        }
        settle(wire);
    }
    for(int j=0;j<asked.outputs;j++)out[j]=wire[asked.out[j]];
    return 1;
}
// One pass of a machine that is running by itself.
static void host_machine(void){cell none[8];if(!run_native(none,none))fail("machine pass");}
static void save_request(const char *path){
    FILE *req=fopen(path,"w");
    char *p=strstr(out,"\x1e" "F ");
    if(!req||!p)fail(path);
    p+=2;
    fwrite(p,1,strchr(p,'\n')-p,req);
    fclose(req);
}
// A reload in the test adopts the image for the last request.
static void suspend(void){save_bank();adopt();print("Resumed\n");thaw();}
static void echo(int on){(void)on;}

// Independent evaluator, written without reference to step().
static int reference(char **t,int count,cell *s,int n){
    for(int i=0;i<count;i++){
        char *w=t[i];cell a,b,c;
#define NEED(k) if(n<k)return -1
        if(!strcmp(w,"dup")){NEED(1);s[n]=s[n-1];n++;}
        else if(!strcmp(w,"drop")){NEED(1);n--;}
        else if(!strcmp(w,"swap")){NEED(2);a=s[n-1];s[n-1]=s[n-2];s[n-2]=a;}
        else if(!strcmp(w,"over")){NEED(2);s[n]=s[n-2];n++;}
        else if(!strcmp(w,"rot")){NEED(3);a=s[n-3];b=s[n-2];c=s[n-1];s[n-3]=b;s[n-2]=c;s[n-1]=a;}
        else if(strchr("+-*",w[0])&&!w[1]){NEED(2);b=s[--n];a=s[--n];s[n++]=w[0]=='+'?a+b:w[0]=='-'?a-b:a*b;}
        else if(!strcmp(w,"and")){NEED(2);b=s[--n];s[n-1]&=b;}
        else if(!strcmp(w,"or")){NEED(2);b=s[--n];s[n-1]|=b;}
        else if(!strcmp(w,"xor")){NEED(2);b=s[--n];s[n-1]^=b;}
        else s[n++]=(cell)strtol(w,0,10);
    }
    return n;
}
static unsigned seed=1;
static unsigned rnd(void){seed=seed*1103515245+12345;return seed>>16;}
static void fail(const char *why){fprintf(stderr,"FAIL %s\n%s\n",why,out);exit(1);}
static void session(const char *script,const char *expect){
    in=script;outlen=0;out[0]=0;
    forth();
    if(expect && strcmp(out,expect))fail("transcript differs");
}
#define BANNER "Forth | FPGA fabric online\n: square dup * ;   accelerate square   7 square .\n" \
    "words   .s   see NAME   circuit   verify   bench   freeze NAME   native   bye\n"
#define OK "256/256 FPGA results match software\n"
static void mandelbrot(void){
    FILE *f=fopen("demo/mandelbrot.fs","r");
    char script[4096];
    if(!f)fail("open Mandelbrot demo");
    size_t n=fread(script,1,sizeof script-5,f);
    if(!feof(f))fail("read Mandelbrot demo");
    fclose(f);
    strcpy(script+n,"bye\n");
    session(script,0);
    char *p=strstr(out,"ok>  ");
    if(!p)fail("missing Mandelbrot output");
    p+=4;
    int pixel=lookup("pixel");
    if(pixel<0)fail("no pixel definition");
    char picture[1651];
    memcpy(picture,p,1650);picture[1650]=0;
    for(int y=-4608;y<=4608;y+=384){
        for(int x=-8192;x<=4096;x+=192){
            int r=0,i=0,k=0;
            do{
                int next=x+((r*r-i*i)>>12);
                i=y+((r*i)>>11);
                r=next;k++;
            }while(r*r+i*i<=4*4096*4096 && k<32);
            cell pair[128]={x,y};
            int depth=2;
            if(!execute(pixel,pair,&depth,0)||depth!=1||pair[0]!=(cell)k)
                fail("Mandelbrot count");
            if(*p++!=(k==32?'#':k<3?' ':k<5?'.':k<9?'+':'*'))fail("Mandelbrot shade");
        }
        if(*p++!='\n')fail("Mandelbrot row");
    }
    if(sp || strcmp(p,"ok> "))fail("Mandelbrot stack or trailing output");
    session("freeze pixel\n\x1eR\nbye\n",0);
    if(frozen!=pixel||asked.states!=5)fail("pixel adoption");
    save_request("build/pixel.req");
    calls=0;
    session("mandel\nbye\n",0);
    if(calls!=1625||sp||!strstr(out,picture))fail("native rendering");
    session("freeze mandel\n\x1eR\nbye\n",0);
    if(frozen!=lookup("mandel")||!strstr(out,"1650 output bytes match software"))fail("mandel adoption");
    save_request("build/mandel.req");
    calls=0;
    session("123 mandel .\nbye\n",0);
    if(calls!=1||sp||!strstr(out,picture)||!strstr(out,"\n123\n"))fail("whole mandel");
    session(": letters 3 0 do i 65 + emit 2 0 do i 48 + emit loop cr loop ;\n"
            "freeze letters\n\x1eR\nletters\nbye\n",0);
    if(frozen!=lookup("letters")||!strstr(out,"A01\nB01\nC01\n"))fail("nested output");
    save_request("build/letters.req");
    session(": growing 2 0 do 3 cr loop ;\nfreeze growing\n: consumes emit ;\nfreeze consumes\n"
            ": side 1 if 65 emit then ;\nfreeze side\nbye\n",0);
    if(pending>=0||strstr(out,"Build requested"))fail("invalid stream");
    puts(picture);
    puts("PASS mandel: one hardware invocation, 1650 bytes");
    puts("PASS Mandelbrot: 1625 escape counts, shades and native calls");
    session(": choice rot if swap else 1 + then ;\nfreeze choice\n\x1eR\n"
            "1 3 7 choice . . 0 3 7 choice . .\nbye\n",0);
    if(frozen!=lookup("choice")||!strstr(out,"ok> 3\n7\n8\n3\n"))fail("select");
    save_request("build/choice.req");
    session(": bounded 0 begin 1 + over over = until swap drop ;\nfreeze bounded\n\nbye\n",0);
    save_request("build/bounded.req");
    pending=-1;
    session(": shifts dup 35 lshift swap dup 0= if drop 9 else 1 rshift then ;\n"
            "freeze shifts\n\x1eR\n-2 shifts . . 0 shifts . .\nbye\n",0);
    if(frozen!=lookup("shifts")||!strstr(out,"ok> 2147483647\n-16\n9\n0\n"))fail("shifts");
    save_request("build/shifts.req");
    session(": unequal if 1 then ;\nfreeze unequal\n: nested-loop begin begin 1 until 1 until ;\n"
            "freeze nested-loop\nbye\n",0);
    if(strstr(out,"Build requested")||pending>=0)fail("invalid graph");
    frozen=-1;
}
// Conway's rule on an 8x8 torus, written without the Forth bit planes.
static void generation(cell *lo,cell *hi){
    unsigned char g[8][8];
    cell next[2]={0,0};
    for(int r=0;r<8;r++)for(int c=0;c<8;c++)g[r][c]=((r<4?*lo:*hi)>>(8*(r&3)+c))&1;
    for(int r=0;r<8;r++)for(int c=0;c<8;c++){
        int k=0;
        for(int dr=-1;dr<=1;dr++)for(int dc=-1;dc<=1;dc++)
            if(dr||dc)k+=g[(r+dr)&7][(c+dc)&7];
        if(k==3||(k==2&&g[r][c]))next[r>>2]|=1u<<(8*(r&3)+c);
    }
    *lo=next[0];*hi=next[1];
}
static void life(void){
    FILE *f=fopen("demo/life.fs","r");
    static char script[8192];
    if(!f)fail("open Life demo");
    size_t n=fread(script,1,sizeof script-200,f);
    if(!feof(f))fail("read Life demo");
    fclose(f);
    strcpy(script+n,"show 4 fuel ! step step step step step show gen @ . fuel @ .\nbye\n");
    nwords=here=sp=reg_count=0;active=frozen=pending=-1;
    session(script,0);
    // Four generations move the glider one cell down and right. The fifth
    // step finds no fuel and changes nothing.
    if(sp||!strstr(out,".#......\n..#.....\n###.....\n........\n........\n........\n........\n........\n"
                       "........\n..#.....\n...#....\n.###....\n........\n........\n........\n........\n4\n0\nok> "))
        fail("glider");
    int step=lookup("step");
    for(int t=0;t<20000;t++){
        cell lo=rnd()*65537u^rnd(),hi=rnd()*65537u^rnd(),s[128];
        if(t%3==0){lo&=rnd()*65537u^rnd();hi&=rnd()*65537u^rnd();}
        int fuel=t%7!=0,depth=0;
        bank[0]=lo;bank[1]=hi;bank[2]=fuel?5:0;bank[3]=7;
        if(!execute(step,s,&depth,0)||depth)fail("Life step");
        if(fuel)generation(&lo,&hi);
        if(bank[0]!=lo||bank[1]!=hi||bank[2]!=(fuel?4u:0u)||bank[3]!=(fuel?8u:7u))fail("Life rule");
    }
    session("459778 lo ! 0 hi ! 0 gen ! 0 fuel !\nfreeze life\n\x1eR\nlife 7 fuel ! halt show\nbye\n",0);
    if(frozen!=lookup("life")||!asked.continuous||running||!strstr(out,"256/256 native"))fail("Life adoption");
    // The model does not advance a running machine. A write while it runs
    // must still land in the hardware bank and leave it restartable.
    if(regs[28]!=459778||regs[30]!=7)fail("write to a running machine");
    save_request("build/life.req");
    printf("PASS Life: 20000 random grids against the plain rule, %d gates frozen\n",asked.count);
    session("software\nbye\n",0);
    nwords=here=sp=reg_count=0;active=frozen=pending=-1;
}
// The same rule on a 32x32 torus of row words.
static void generation32(cell *g){
    cell n[32];
    for(int r=0;r<32;r++){
        n[r]=0;
        for(int c=0;c<32;c++){
            int k=0;
            for(int dr=-1;dr<=1;dr++)for(int dc=-1;dc<=1;dc++)
                if(dr||dc)k+=(g[(r+dr)&31]>>((c+dc)&31))&1;
            if(k==3||(k==2&&((g[r]>>c)&1)))n[r]|=1u<<c;
        }
    }
    memcpy(g,n,sizeof n);
}
// 1024 columns in 32 words per row, any number of rows, both wrapping.
static void generation_big(cell *g,int rows){
    static cell next[1024*32];
    for(int r=0;r<rows;r++)for(int w=0;w<32;w++){
        cell v=0;
        for(int b=0;b<32;b++){
            int c=w*32+b,k=0,alive=0;
            for(int dr=-1;dr<=1;dr++)for(int dc=-1;dc<=1;dc++){
                int rr=(r+dr+rows)%rows,cc=(c+dc+1024)&1023;
                int bit=(g[rr*32+cc/32]>>(cc&31))&1;
                if(dr||dc)k+=bit;else alive=bit;
            }
            if(k==3||(k==2&&alive))v|=1u<<b;
        }
        next[r*32+w]=v;
    }
    memcpy(g,next,sizeof(cell)*rows*32);
}
// Nested loops, six setup fetches, a row count held in a register.
static void lifebig(void){
    FILE *f=fopen("demo/lifebig.fs","r");
    static char script[8192];
    static cell g[1024*32];
    if(!f)fail("open big Life demo");
    size_t n=fread(script,1,sizeof script-200,f);
    if(!feof(f))fail("read big Life demo");
    fclose(f);
    strcpy(script+n,"bye\n");
    session("software\nbye\n",0);
    memset(cells,0,sizeof cells);
    nwords=here=sp=reg_count=0;active=frozen=pending=-1;
    session(script,0);
    if(sp||strstr(out,"?")||strstr(out,"Invalid")||strstr(out,"error"))fail("big Life definitions");
    int step=lookup("step");
    for(int t=0;t<12;t++){
        int rows=t<4?4:t<8?5:t<10?1:2,page=(t&1)*32768,depth=0;
        cell s[128];
        for(int i=0;i<rows*32;i++){
            g[i]=rnd()*65537u^rnd();
            if(t%3==0)g[i]&=rnd()*65537u^rnd();
            cells[page+i]=g[i];
        }
        bank[0]=page;bank[1]=3;bank[2]=9;bank[3]=rows;
        if(!execute(step,s,&depth,0)||depth)fail("big Life step");
        generation_big(g,rows);
        for(int i=0;i<rows*32;i++)if(cells[(page^32768)+i]!=g[i])fail("big Life rule");
        if(bank[0]!=(cell)(page^32768)||bank[1]!=2||bank[2]!=10||cells[65536]!=bank[0]||cells[65537]!=10||cells[65538]!=(cell)rows)
            fail("big Life registers or header");
    }
    session("0 page ! 0 gen ! 4 rows ! 1 soup 64 fuel !\nfreeze life\n\x1eR\ngen @ . fuel @ .\nbye\n",0);
    if(frozen!=lookup("life")||!asked.machine||!strstr(out,"64/64 passes match software")||!strstr(out,"ok> 0\n64\nok> ")||
       !strstr(out,"Controller: if do m@ m@ m@ m@ m@ m@ do m@ m@ m@ m! loop loop m! m! m! then again\n"))fail("big Life adoption");
    save_request("build/lifebig.req");
    printf("PASS big Life: 12 random strips of 1024 columns, %d gates and %d blocks frozen\n",asked.count,asked.blocks);
}
// Local memory: reads, a conditional store, the window and the way back.
static void locals(void){
    session("software\nbye\n",0);
    nwords=here=sp=reg_count=0;active=frozen=pending=-1;
    memset(local,0,sizeof local);memset(ram,0x55,sizeof ram);
    session("register sp\nregister acc\n"
            ": tick sp @ 1 - s@ acc @ + dup acc ! dup 1 and if sp @ s! else drop then sp @ 1 + sp ! ;\n"
            ": bad 1 0 s! 0 s@ drop ;\nfreeze bad\n"
            "1 sp ! 5 0 s! 7 3 s! 0 acc ! tick tick tick acc @ . 1 s@ . 2 s@ .\n"
            "freeze tick\n\x1eR\nacc @ . sp @ . 1 s@ . 600 s@ .\ntick tick acc @ . 4 s@ . sp @ .\n"
            "9 5 s! tick acc @ . 517 s@ .\nsoftware 5 s@ . 4 s@ . tick acc @ .\nbye\n",0);
    if(sp||!strstr(out,"Cannot freeze")||!strstr(out,"ok> 10\n5\n0\nok> ")||
       !asked.machine||!asked.local||!strstr(out,"64/64 passes match software")||
       !strstr(out,"ok> 10\n4\n5\n0\nok> ")||!strstr(out,"ok> 34\n17\n6\nok> ")||
       !strstr(out,"ok> 43\n9\nok> ")||!strstr(out,"ok> 9\n17\n86\nok> "))fail("local memory");
    save_request("build/local.req");
    printf("PASS local memory: %d gates and %d blocks frozen\n",asked.count,asked.blocks);
}
// The Forth CPU of demo/cpu.fs. Each program is run directly and then on
// the CPU, first with step interpreted and then with cpu frozen. Stack and
// output must agree every time.
static void processor(void){
    static const char *programs=
        ": sums 3 4 + 5 * 7 - -3 arshift 100000000 xor ;\n"
        ": tens 10 0 do i loop + + + + + + + + + ;\n"
        ": fact 1 swap 1 + 1 do i * loop ;\n"
        ": collatz 0 swap begin dup 1 and if 3 * 1 + else 1 rshift then swap 1 + swap dup 1 = until drop ;\n"
        ": hello 72 emit 105 emit cr 33 emit ;\n"
        ": shuffle 1 2 3 rot 4 5 2swap over 3 pick dup 0= swap drop ;\n"
        ": memory 123456789 100 m! -77 101 m! 100 m@ 101 m@ + 100 m@ 101 m@ < 1 31 lshift 3 rshift ;\n"
        ": grid 3 0 do 4 0 do i 48 + emit loop cr loop 5 2 = 5 5 = 3 4 or 6 and ;\n"
        ": mix over over - rot rot and or ;\n";
    static const char *runs[][2]={{"","sums"},{"","tens"},{"5","fact"},{"10","fact"},{"27","collatz"},{"97","collatz"},
        {"","hello"},{"","shuffle"},{"","memory"},{"","grid"},{"12 10","mix"},{"7 8 9 1000","mix"}};
    FILE *f=fopen("demo/cpu.fs","r");
    static char script[16384];
    if(!f)fail("open CPU source");
    size_t n=fread(script,1,8000,f);
    if(!feof(f))fail("read CPU source");
    fclose(f);
    script[n]=0;
    strcat(script,programs);strcat(script,"bye\n");
    session("software\nbye\n",0);
    nwords=here=sp=reg_count=0;active=frozen=pending=-1;
    memset(local,0,sizeof local);
    session(script,0);
    if(sp||strstr(out,"?")||strstr(out,"Invalid")||strstr(out,"error"))fail("CPU definitions");
    int total=sizeof runs/sizeof runs[0],steps=0;
    for(int pass=0;pass<2;pass++){
        for(int k=0;k<total;k++){
            char text[256];
            static char direct[4096];
            snprintf(text,sizeof text,"clear %s %s .s clear\nbye\n",runs[k][0],runs[k][1]);
            session(text,0);
            strcpy(direct,strstr(out,"ok> "));
            snprintf(text,sizeof text,"clear %s run %s .s clear\nbye\n",runs[k][0],runs[k][1]);
            calls=0;
            session(text,0);
            if(strcmp(direct,strstr(out,"ok> "))){
                fprintf(stderr,"%s on the CPU, pass %d:\n%s\nexpected:\n%s\n",runs[k][1],pass,strstr(out,"ok> "),direct);
                fail("CPU result");
            }
            if(pass&&!calls)fail("the frozen CPU was not used");
            steps+=calls;
        }
        if(pass)break;
        // Loaded images for the RTL test: registers, halt address, code
        // and the local memory holding the handed-over stack.
        static const char *images[][2]={{"27","collatz"},{"","grid"},{"","memory"},{"","shuffle"},{"6","fact"}};
        for(int k=0;k<5;k++){
            char text[256];
            snprintf(text,sizeof text,"clear %s load %s\nbye\n",images[k][0],images[k][1]);
            session(text,0);
            snprintf(text,sizeof text,"build/cpu-%s.img",images[k][1]);
            FILE *img=fopen(text,"w");
            if(!img)fail(text);
            for(int j=0;j<4;j++)fprintf(img,"%x\n",bank[j]);
            fprintf(img,"%x\n",cpu_halt);
            for(cell j=CPU_CODE;j<=cpu_halt;j++)fprintf(img,"%x\n",rom[j]);
            for(int j=0;j<LOCAL;j++)fprintf(img,"%x\n",local[j]);
            fclose(img);
        }
        // Freeze with a program loaded, so the check walks real instructions.
        session("selftest .s clear run selftest .s clear\nload selftest\nfreeze cpu\n\x1eR\nbye\n",0);
        if(!strstr(out,"ok> ABC<1> 0 \nABC<1> 0 \nok> "))fail("CPU self test");
        if(frozen!=lookup("cpu")||!asked.machine||!asked.local||!asked.continuous||!strstr(out,"64/64 passes match software"))
            fail("CPU adoption");
        save_request("build/cpu.req");
    }
    // The Mandelbrot renderer as a program for the frozen CPU.
    f=fopen("demo/mandelbrot.fs","r");
    if(!f)fail("open Mandelbrot demo");
    n=fread(script,1,8000,f);
    fclose(f);
    script[n]=0;
    char *last=strstr(script,"\nmandel\n");
    if(!last)fail("Mandelbrot demo shape");
    strcpy(last+1,"bye\n");
    session(script,0);
    static char direct[4096];
    session("mandel\nbye\n",0);
    strcpy(direct,strstr(out,"ok> "));
    calls=0;
    session("run mandel\nbye\n",0);
    if(strlen(direct)!=1650+8||strcmp(direct,strstr(out,"ok> ")))fail("Mandelbrot on the CPU");
    int drawn=calls;
    printf("PASS Mandelbrot on the Forth CPU: 1650 bytes in %d instructions\n",drawn);
    printf("PASS Forth CPU: %d programs interpreted and frozen, %d gates, %d blocks, %d instructions in the model\n",
           total,asked.count,asked.blocks,steps);
}
// A machine with registers, branches, a counted loop and memory.
static void life32(void){
    FILE *f=fopen("demo/life32.fs","r");
    static char script[8192];
    if(!f)fail("open Life 32 demo");
    size_t n=fread(script,1,sizeof script-200,f);
    if(!feof(f))fail("read Life 32 demo");
    fclose(f);
    strcpy(script+n,"2 watch gen @ . page @ . 7 100 m! 100 m@ . 4194404 m@ .\nbye\n");
    nwords=here=sp=reg_count=0;active=frozen=pending=-1;
    session(script,0);
    // Addresses wrap at 4 Mi cells, and two generations return to page 0.
    if(sp||!strstr(out,"\n2\n0\n7\n7\nok> "))fail("Life 32 session");
    int step=lookup("step");
    for(int t=0;t<300;t++){
        cell g[32],s[128];
        for(int r=0;r<32;r++){g[r]=rnd()*65537u^rnd();if(t%2)g[r]&=rnd()*65537u^rnd();}
        int page=(t&1)*32,depth=0;
        for(int r=0;r<32;r++)cells[page+r]=g[r];
        bank[0]=page;bank[1]=3;bank[2]=9;
        if(!execute(step,s,&depth,0)||depth)fail("Life 32 step");
        generation32(g);
        for(int r=0;r<32;r++)if(cells[(page^32)+r]!=g[r])fail("Life 32 rule");
        if(bank[0]!=(cell)(page^32)||bank[1]!=2||bank[2]!=10)fail("Life 32 registers");
    }
    session("wipe 196608 14 m! 98304 15 m! 65536 16 m!\n64 fuel ! freeze life\n\x1eR\nfuel @ . gen @ . 5 fuel ! life halt\nbye\n",0);
    if(frozen!=lookup("life")||!asked.machine||!asked.continuous||running||!strstr(out,"64/64 passes match software")||
       !strstr(out,"ok> 64\n0\nok> ")||
       !strstr(out,"Controller: if do m@ m@ m@ m! loop then again\n"))fail("Life 32 adoption");
    // The check ran 64 generations and put every cell and register back.
    if(cells[14]!=196608||cells[15]!=98304||cells[16]!=65536||regs[29]!=5)fail("Life 32 memory restored");
    for(int i=0;i<CELLS;i++)if(cells[i]&&i!=14&&i!=15&&i!=16&&i!=100)fail("stray cell");
    save_request("build/life32.req");
    printf("PASS Life 32: 300 random grids in coprocessor memory, %d gates and %d blocks frozen\n",asked.count,asked.blocks);
    // Registers and printing in one frozen word, with a real branch.
    session("software\n: spell 3 0 do i fuel @ + dup 1 and if 65 + emit else drop 45 emit 45 emit then loop cr gen @ 1 + gen ! ;\n"
            "0 fuel ! 0 gen ! spell\nfreeze spell\n\x1eR\n1 fuel ! spell spell gen @ .\nbye\n",0);
    if(frozen!=lookup("spell")||!asked.machine||asked.continuous||
       !strstr(out,"--B--\nok> ")||!strstr(out,"64/64 passes")||!strstr(out,"ok> B--D\nB--D\n3\nok> "))fail("printing machine");
    save_request("build/spell.req");
    puts("PASS machine with registers, a branch and printing");
    lifebig();
    locals();
    processor();
    session("software\nbye\n",0);
    memset(cells,0,sizeof cells);
    nwords=here=sp=reg_count=0;active=frozen=pending=-1;
}
int main(void){
    session(": abs dup 0 < if 0 swap - then ;\n: test 1 + abs 2 * ;\n-6 test . 2 test .\n"
            ": countdown begin 1 - dup 0= until ;\n: twice countdown 3 countdown + ;\n4 twice .\n"
            "-5 1 arshift . -1 1 rshift . 1 31 lshift . 4 4 = . 1 0= .\n"
            ": nested 3 1 do 2 0 do i 65 + emit loop i 48 + emit loop cr ;\nnested\nbye\n",
            BANNER "ok> ok> ok> 10\n6\nok> ok> ok> 0\nok> -3\n2147483647\n-2147483648\n-1\n0\nok> ok> AB1AB2\nok> ");
    session(": bad if ;\n: bad do until ;\n: bad begin loop ;\n: bad i ;\n: bad if else else then ;\n"
            ": bad then ;\n: bad loop ;\n: bad until ;\nbye\n",0);
    if(lookup("bad")>=0)fail("unbalanced control flow");
    session(": noisy 65 emit ;\naccelerate noisy\naccelerate abs\nbye\n",BANNER
            "ok> ok> Does not fit: unsupported word emit. Kept software word.\n"
            "ok> Does not fit: unsupported word <. Kept software word.\nok> ");
    mandelbrot();
    nwords=here=0;
    // Same session as results/forth-sim.txt.
    session(": square dup * ;\n: power square swap square + ;\n3 4 power .\naccelerate power\n"
            "5 12 power .\nverify\n: mix 9 * 3 + ;\naccelerate mix\n7 mix .\nverify\nbench\nbye\n",
        BANNER
        "ok> ok> ok> 25\nok> FPGA power ( x y -- n3 )\nn0 = y * y\nn1 = x * x\nn2 = n0 + n1\nn3 = n2\n" OK
        "ok> 169\nok> " OK
        "ok> ok> FPGA mix ( x -- n3 )\nn0 = 9\nn1 = x * n0\nn2 = 3\nn3 = n1 + n2\n" OK
        "ok> 66\nok> " OK "ok> 10000 calls: FPGA 1500 us, software 1500 us\nok> ");
    // A rejected word leaves the previous circuit routed and usable.
    session(": huge square square square square square ;\naccelerate huge\n7 mix .\nverify\n"
            "-5 3 - . 1 2 3 rot .s clear +\nnope\nsee mix\nbye\n",
        BANNER
        "ok> ok> Does not fit: needs 5 nodes, fabric has 4. Kept software word.\n"
        "ok> 66\nok> " OK
        "ok> -8\n<3> 2 3 1 \nStack error, cleared\nok> ? nope\nok> 9 * 3 + \nok> ");
    // Each refusal names its reason.
    session(": two dup ;\naccelerate two\n: none drop drop ;\naccelerate none\n"
            ": three + + ;\naccelerate three\nbye\n",
        BANNER
        "ok> ok> Does not fit: leaves 2 results, needs exactly 1. Kept software word.\n"
        "ok> ok> Does not fit: leaves no result. Kept software word.\n"
        "ok> ok> Does not fit: needs more than 2 inputs. Kept software word.\nok> ");
    // Folding, sharing, dead gates and a result that was not created last.
    session(": k 2 3 + 4 * ;\naccelerate k\nk .\n"
            ": share dup * over over * drop swap dup * + ;\naccelerate share\n3 4 share .\n"
            ": dead over over xor drop over over and drop over over or drop over over - drop * ;\n"
            "accelerate dead\n6 7 dead .\n"
            ": early dup * dup 1 + drop dup 2 + drop dup 3 + drop dup 4 + drop ;\naccelerate early\n9 early .\n"
            ": quad square square square square ;\naccelerate quad\n3 quad .\nbye\n",
        BANNER
        "ok> ok> FPGA k (  -- n3 )\nn0 = 20\nn1 = n0\nn2 = n0\nn3 = n0\n" OK "ok> 20\n"
        "ok> ok> FPGA share ( x y -- n3 )\nn0 = y * y\nn1 = x * x\nn2 = n0 + n1\nn3 = n2\n" OK "ok> 25\n"
        "ok> ok> FPGA dead ( x y -- n3 )\nn0 = x * y\nn1 = n0\nn2 = n0\nn3 = n0\n" OK "ok> 42\n"
        "ok> ok> FPGA early ( x -- n3 )\nn0 = x * x\nn1 = n0\nn2 = n0\nn3 = n0\n" OK "ok> 81\n"
        "ok> ok> FPGA quad ( x -- n3 )\nn0 = x * x\nn1 = n0 * n0\nn2 = n1 * n1\nn3 = n2 * n2\n" OK "ok> 43046721\nok> ");
    // Route all four nodes from a literal, then switch back to a product.
    for(int i=0;i<100;i++){
        session("accelerate k\naccelerate mix\n7 mix .\nbye\n",0);
        if(!strstr(out,"n3 = n1 + n2\n" OK "ok> 66\n")||strstr(out,"Mismatch"))
            fail("switch between constant and input-dependent circuits");
    }
    // Freeze exports a graph too large for the fabric. Adopting it makes
    // the word run on the exported graph and checks it against software.
    // The reply R reloads in place, after which the word runs on the
    // exported graph. Enter stops the wait and X reports a failed build.
    session(": poly dup dup * 3 * swap 5 * + 7 + ;\nfreeze poly\n\n2 poly .\nfreeze poly\n\x1eX\nbye\n",0);
    if(!strstr(out,"\x1e" "W\x1e" "CStopped waiting. The build continues. Type suspend at qr> once it is ready.\nok> 29\n") ||
       !strstr(out,"\x1e" "WBuild failed. Kept software word.\nok> ") || pending>=0)
        fail("freeze wait");
    in=": poly dup dup * 3 * swap 5 * + 7 + ;\naccelerate poly\nfreeze poly\n\x1eR\n2 poly . -4 poly .\nbye\n";
    nwords=here=0;active=frozen=pending=-1;
    outlen=0;out[0]=0;forth();
    if(!strstr(out,"Does not fit: needs 8 nodes, fabric has 4. Kept software word.\n") ||
       !strstr(out,"\nBuild requested for poly, 8 gates. Waiting here, about 3 minutes. Enter stops waiting.\n"
                   "\x1e" "WResumed\nFrozen poly: 256/256 native results match software\nNative poly ( x -- g4 )\ng0 = x * x\n") ||
       !strstr(out,"\ng4 = g3 + 7\nok> 29\n35\nok> "))
        fail("freeze session");
    save_request("build/poly.req");
    if(asked.count!=8 || asked.inputs!=1 || frozen<0)fail("poly graph");
    // The circuit answers directly even after the word is redefined.
    regs[3]=0x51465232;
    session(": poly 1 + ;\n2 poly . 2 0 native . bench\nbye\n",0);
    regs[3]=0x51465231;
    if(!strstr(out,"ok> 3\n29\npoly, 10000 calls: native circuit "))fail("native peek");
    nwords=here=0;active=pending=-1;
    regs[13]=0;outlen=0;out[0]=0;thaw();
    if(strcmp(out,"Native poly is not in this image. Back to software.\n")||frozen>=0)fail("image change");
    session(": none drop drop ;\nfreeze none\nbye\n",BANNER "ok> ok> Cannot freeze: leaves no result. Kept software word.\nok> ");
    // Random straight-line words: interpreter against the reference, and
    // every word the compiler accepts against the fabric model.
    static char *vocab[]={"dup","drop","swap","over","rot","+","-","*","and","or","xor"};
    int fitted=0,rejected=0,by_inputs[3]={0},small=0,thawed=0;
    for(int round=0;round<200000;round++){
        char line[520],text[512],*t[16],lits[16][12];
        int count=1+rnd()%10,pos=0,gates_typed=0;
        for(int i=0;i<count;i++){
            int k=rnd()%11;
            if(rnd()%5==0){sprintf(lits[i],"%d",(int)(rnd()%2001)-1000);t[i]=lits[i];gates_typed++;}
            else{t[i]=vocab[k];gates_typed+=k>4;}
            pos+=sprintf(text+pos,"%s ",t[i]);
        }
        sprintf(line,"w %s;",text);
        nwords=here=0;active=frozen=pending=-1;outlen=0;out[0]=0;
        char *cursor=line;
        if(!define(&cursor))fail(text);
        int arity=-1;
        for(int depth=0;depth<=3;depth++){
            cell s[128],r[128];
            for(int i=0;i<depth;i++)s[i]=r[i]=rnd()*65537u^rnd();
            int n=depth,ok=execute(0,s,&n,0),m=reference(t,count,r,depth);
            if(ok!=(m>=0)||(ok&&(n!=m||memcmp(s,r,n*sizeof(cell)))))fail(text);
            if(arity<0&&depth<3&&m==1)arity=depth;
        }
        // Every word with one result freezes, whatever its size, and the
        // exported graph agrees with the reference evaluator.
        if(arity>=0){
            freeze(0);adopt();
            outlen=0;out[0]=0;thaw();
            if(frozen!=0||!strstr(out,"256/256 native"))fail(text);
            for(int i=0;i<16;i++){
                cell r[128]={rnd()*65537u^rnd(),rnd()*65537u^rnd()};
                cell x=r[0],y=r[1],sout[8];
                if(reference(t,count,r,arity)!=1||!run_native((cell[]){x,y},sout)||sout[0]!=r[0])fail(text);
            }
            thawed++;outlen=0;out[0]=0;
        }
        // Anything the unoptimised compiler could place must still route.
        int must=arity>=0&&gates_typed<=4;
        small+=must;
        if(!accelerate(0)){
            if(must||!strstr(out,"Does not fit: "))fail(text);
            rejected++;continue;
        }
        if(inputs!=arity||!strstr(out,"256/256"))fail(text);
        fitted++;by_inputs[inputs]++;
        for(int i=0;i<64;i++){
            cell r[128]={rnd()*65537u^rnd(),rnd()*65537u^rnd()};
            cell x=r[0],y=r[1];
            if(i<9){x=r[0]=(cell[]){0,1,0xffffffffu}[i%3];y=r[1]=(cell[]){0,0x80000000u,0x7fffffffu}[i/3];}
            if(reference(t,count,r,inputs)!=1||run_hw(inputs?x:0,inputs==2?y:0)!=r[0])fail(text);
        }
    }
    nwords=here=sp=0;active=frozen=pending=-1;
    session("register counter 40 counter !\n: tick counter @ 1 + counter ! ;\n"
            "tick freeze tick\n\x1eR\ncounter @ . tick counter @ .\nbye\n",0);
    if(frozen!=lookup("tick")||!strstr(out,"41\n42\n"))fail("persistent tick");
    save_request("build/tick.req");
    session(": clock begin tick again ;\nfreeze clock\n\x1eR\ncounter @ . clock halt\nbye\n",0);
    if(frozen!=lookup("clock")||!asked.continuous||running||regs[28]!=42)fail("clock");
    save_request("build/clock.req");
    session("register total : acc dup 0 < if drop else total @ + total ! then total @ ;\n"
            "freeze acc\n\x1eR\n4 acc . -5 acc . 8 acc . software total @ . counter @ .\nbye\n",0);
    if(!strstr(out,"4\n4\n12\n12\n42\n"))fail("conditional register");
    save_request("build/acc.req");
    puts("PASS persistent register verification, handoff and fallback");
    life();
    life32();
    printf("PASS forth host: 200000 random words, %d routed (%d/%d/%d by inputs, %d within the old limit), %d rejected, %d frozen\n",
           fitted,by_inputs[0],by_inputs[1],by_inputs[2],small,rejected,thawed);
    return 0;
}

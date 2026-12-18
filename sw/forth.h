// Small 32-bit Forth for the freestanding guest. Definitions are compiled
// into flat instruction sequences. Reusing a word inlines its current body.
// accelerate runs a word on a stack of wire references to build a graph,
// folds constants, shares equal gates, drops unused ones and routes what
// is left onto the four fabric nodes.
typedef unsigned cell;
// Provided by the program that includes this file.
static void suspend(void);
static void echo(int on);
enum { PASS,ADD,SUB,MUL,AND,OR,XOR,LIT,DUP,SWAP,OVER,DROP,ROT,
       LT,EQ,ZERO,LSHIFT,RSHIFT,ARSHIFT,PICK,TWOSWAP,EMIT,CR,
       IF,ELSE,THEN,BEGIN,UNTIL,DO,LOOP,INDEX,FETCH,SELECT=32,STORE,AGAIN,MFETCH,MSTORE,ROLL,SFETCH,SSTORE,CFETCH,CSTORE,OPS };
static char *names[OPS]={"pass","+","-","*","and","or","xor","lit","dup","swap","over","drop","rot",
    "<","=","0=","lshift","rshift","arshift","pick","2swap","emit","cr",
    "if","else","then","begin","until","do","loop","i","@","select","!","again","m@","m!","roll","s@","s!","c@","c!"};
// Emitted bytes go out a line at a time. One system call a byte costs far
// more than the byte does on this CPU.
static char pending_out[256];
static int pending_size;
static void flush_out(void){
    for(int i=0;i<pending_size;){
        int sent=io(64,1,pending_out+i,pending_size-i);
        if(sent<=0)break;
        i+=sent;
    }
    pending_size=0;
}
#define print(s) (flush_out(),print(s))
struct ins { cell op,arg; };
struct word { char name[24]; int begin,end; };
static struct word dict[64];
enum { CODE=16384, MAXG=256 };
static struct ins code[CODE];
static int here,nwords,sp,active=-1,inputs;
// A frozen word runs on a circuit generated for it in a rebuilt bitstream.
static int frozen=-1,pending=-1;
static cell frozen_sign,pending_sign;
struct gate { cell op,a,b,arg; };
enum { BLOCKS=24, STREAM_MAX=4096 };
struct block { int op,target,width; cell wire[10],next[4],store[3]; };
struct circuit {
    // machine: a block controller with registers and coprocessor memory.
    // local: the machine has its own 512-cell RAM for s@ and s!.
    // rom: it also reads the 1,024-cell code memory with c@.
    int persistent,continuous,blocks,machine,local,rom;
    struct block block[BLOCKS];
    int inputs,outputs,states,count;
    cell out[8],init[8],next[8],flag;
    struct gate gate[MAXG];
};
static struct circuit plan,made;
static int native_call(cell *s,int *depth);
static void drawing(void);
static cell stack[128],route[4],constant[4];
// Wires 0 and 1 are the inputs x and y. Gates start at 2.
enum { GATES=16+MAXG };
static struct gate graph[GATES];
static int gates,overflow,base;
static volatile cell *hw;
// Four named cells. Software owns them until a stateful circuit is adopted.
static cell bank[4],wires[4];
static int reg_id[4],reg_count,testing,running;
static int resident(void){return frozen>=0 && made.persistent && !testing;}
// Local memory: 512 cells for s@ and s!. Like the registers, software holds
// them until a machine that uses them is adopted. Then they live in a RAM
// inside the generated circuit, one clock away, and slots 36..38 reach it:
// address, write data, read data.
enum { LOCAL=512 };
static cell local[LOCAL],stores[3];
#ifdef FORTH_HOST
static cell local_get(cell i);
static void local_put(cell i,cell v);
#else
static cell local_get(cell i){hw[36]=i;return hw[38];}
static void local_put(cell i,cell v){hw[36]=i;hw[37]=v;}
#endif
// Code memory: 1,024 cells that a frozen machine reads with c@ in one clock.
// Only the prompt writes it, with c!, so this copy is always the truth and
// the circuit's copy is filled from it through slots 39 and 40.
enum { ROM=1024 };
static cell rom[ROM];
#ifdef FORTH_HOST
static void rom_put(cell i,cell v);
#else
static void rom_put(cell i,cell v){hw[39]=i;hw[40]=v;}
#endif
static void load_bank(void){
    for(int i=0;i<4;i++)hw[18+i]=bank[i];
    hw[16]=1;
#ifdef FORTH_HOST
    for(int i=0;i<4;i++)hw[28+i]=bank[i];
#endif
    if(frozen>=0&&made.local)for(int i=0;i<LOCAL;i++)local_put(i,local[i]);
    if(frozen>=0&&made.rom)for(int i=0;i<ROM;i++)rom_put(i,rom[i]);
}
static void halt_machine(void){
    if(!running)return;
    hw[23]=2;hw[15]=1;(void)hw[3];running=0;
    // A block machine stops at the end of its step, never inside one.
    if(made.machine){
        for(int i=0;i<4000000;i++)if(hw[15]==1)return;
        print("The machine did not reach the end of its step\n");
    }
}
static void save_bank(void){
    halt_machine();
    if(resident())for(int i=0;i<4;i++)bank[i]=hw[28+i];
    if(resident()&&made.local)for(int i=0;i<LOCAL;i++)local[i]=local_get(i);
}
// Coprocessor memory: 4 Mi cells of Pi-backed RAM that Linux never maps,
// reached through the fabric window so that the CPU's own caches are not
// involved. A frozen machine uses the same cells directly.
enum { CELLS=1<<22, SHADOW=256 };
#ifdef FORTH_HOST
static int mem_read(cell i,cell *v);
static int mem_write(cell i,cell v);
#else
static int mem_idle(void){
    for(int i=0;i<4000000;i++)if(!hw[35])return 1;
    return 0;
}
static int mem_read(cell i,cell *v){
    if(!hw)return 0;
    hw[32]=i;hw[34]=1;
    if(!mem_idle())return 0;
    *v=hw[34];return 1;
}
static int mem_write(cell i,cell v){
    if(!hw)return 0;
    hw[32]=i;hw[33]=v;
    return mem_idle();
}
#endif
// While a frozen machine is being checked, each software pass writes to a
// shadow instead. The hardware pass then writes the real cells, which are
// compared with the shadow. At the end every touched cell is put back.
static cell shadow_at[SHADOW],shadow_new[SHADOW];
// What each touched cell held before the check began.
enum { UNDO=1024 };
static cell undo_at[UNDO],undo_old[UNDO];
static int shadows,shadowing,undos;
static int cell_fetch(cell i,cell *v){
    i&=CELLS-1;
    if(shadowing)for(int j=0;j<shadows;j++)if(shadow_at[j]==i){*v=shadow_new[j];return 1;}
    return mem_read(i,v);
}
static int cell_store(cell i,cell v){
    i&=CELLS-1;
    if(!shadowing)return mem_write(i,v);
    for(int j=0;j<shadows;j++)if(shadow_at[j]==i){shadow_new[j]=v;return 1;}
    if(shadows==SHADOW)return 0;
    int known=0;
    for(int j=0;j<undos;j++)if(undo_at[j]==i)known=1;
    if(!known){
        if(undos==UNDO||!mem_read(i,&undo_old[undos]))return 0;
        undo_at[undos++]=i;
    }
    shadow_at[shadows]=i;shadow_new[shadows++]=v;
    return 1;
}
static int reg_number(int id){
    for(int i=0;i<reg_count;i++)if(reg_id[i]==id)return i;
    return -1;
}

static void number(cell n){
    char s[12]; int i=11;
    if(n>>31){print("-");n=0-n;}
    s[i]=0;
    do{s[--i]='0'+n%10;n/=10;}while(n);
    print(s+i);
}
static int parse(char *p,cell *v){
    int neg=*p=='-';
    p+=neg;
    if(!*p)return 0;
    cell n=0;
    while(*p){
        if(*p<'0'||*p>'9')return 0;
        n=n*10+*p++-'0';
    }
    *v=neg?0-n:n;
    return 1;
}
static int lookup(char *name){
    for(int i=nwords-1;i>=0;i--)if(same(name,dict[i].name))return i;
    return -1;
}
static int primitive(char *name){
    for(int i=1;i<OPS;i++)if(i!=LIT && i!=SELECT && same(name,names[i]))return i;
    return -1;
}
static cell alu(int op,cell a,cell b){
    switch(op){
        case ADD:return a+b;
        case SUB:return a-b;
        case MUL:return a*b;
        case AND:return a&b;
        case OR:return a|b;
        case LT:return -((int)a<(int)b);
        case EQ:return -(a==b);
        case LSHIFT:return a<<(b&31);
        case RSHIFT:return a>>(b&31);
        case ARSHIFT:return (int)a>>(b&31);
        default:return a^b;
    }
}
static int gate(cell op,cell a,cell b,cell arg){
    if(op==SELECT && graph[arg].op==LIT)return graph[arg].arg?a:b;
    if(op!=SELECT && op!=LIT && op!=SFETCH && op!=CFETCH && graph[a].op==LIT && graph[b].op==LIT){
        arg=alu(op,graph[a].arg,graph[b].arg);op=LIT;
    }
    if(op==LIT)a=b=0;
    else if(op!=SELECT){
        arg=0;
        if((op==ADD||op==MUL||op==AND||op==OR||op==XOR||op==EQ) && a>b){cell t=a;a=b;b=t;}
    }
    for(int i=base;i<gates;i++)
        if(graph[i].op==op && graph[i].a==a && graph[i].b==b && graph[i].arg==arg)return i;
    if(gates==base+MAXG){overflow=1;return -1;}
    graph[gates]=(struct gate){op,a,b,arg};
    return gates++;
}
// Capture one reference run without sending its bytes to the terminal.
static unsigned char reference_bytes[STREAM_MAX],native_bytes[STREAM_MAX];
static int capturing,reference_size,native_size;
static int emit_byte(unsigned char c){
    if(!capturing){
        pending_out[pending_size++]=c;
        if(c=='\n'||pending_size==(int)sizeof pending_out)flush_out();
        return 1;
    }
    if(reference_size==STREAM_MAX)return 0;
    reference_bytes[reference_size++]=c;
    return 1;
}
// The symbolic stack uses the exact same shuffles as the interpreter.
static int step(cell *s,int *depth,struct ins ins,int symbolic){
    int op=ins.op,n=*depth;
    int need=(op==LIT||op==CR)?0:op==TWOSWAP?4:op==ROT?3:
             (op==DROP||op==DUP||op==ZERO||op==EMIT||op==FETCH||op==MFETCH||op==SFETCH||op==CFETCH)?1:2;
    if(n<need || (n>=128&&(op==DUP||op==OVER||op==LIT)))return 0;
    cell a,b;
    switch(op){
        case FETCH:
            a=s[n-1];if(a>=(cell)reg_count)return 0;
            s[n-1]=resident()?hw[28+a]:bank[a];break;
        case STORE:
            a=s[--n];if(a>=(cell)reg_count)return 0;
            // A running machine is halted for the write and then restarted.
            {int was=running;
            save_bank();bank[a]=s[--n];if(resident())load_bank();
            if(was&&resident()){hw[23]=1;hw[15]=1;running=1;}}
            break;
        case CFETCH:s[n-1]=rom[s[n-1]&(ROM-1)];break;
        case CSTORE:
            a=s[--n]&(ROM-1);rom[a]=s[--n];
            if(resident()&&made.rom){halt_machine();rom_put(a,rom[a]);}
            break;
        case SFETCH:
            a=s[n-1]&(LOCAL-1);
            s[n-1]=resident()&&made.local?local_get(a):local[a];break;
        case SSTORE:
            a=s[--n]&(LOCAL-1);b=s[--n];
            if(resident()&&made.local){
                // As for a register: stop at the end of a step, then write.
                int was=running;
                halt_machine();local_put(a,b);
                if(was){hw[23]=1;hw[15]=1;running=1;}
            }else local[a]=b;
            break;
        case MFETCH:if(!cell_fetch(s[n-1],&s[n-1]))return 0;break;
        case MSTORE:a=s[--n];if(!cell_store(a,s[--n]))return 0;break;
        case ZERO:s[n-1]=-(s[n-1]==0);break;
        case PICK:
            if(s[n-1]>=(cell)(n-1))return 0;
            s[n-1]=s[n-2-s[n-1]];break;
        case ROLL:
            // u roll moves the cell u places down to the top.
            a=s[--n];if(a>=(cell)n)return 0;
            b=s[n-1-a];
            for(cell j=n-1-a;j<(cell)n-1;j++)s[j]=s[j+1];
            s[n-1]=b;break;
        case TWOSWAP:
            a=s[n-4];b=s[n-3];s[n-4]=s[n-2];s[n-3]=s[n-1];
            s[n-2]=a;s[n-1]=b;break;
        case EMIT:if(!emit_byte(s[--n]))return 0;break;
        case CR:if(!emit_byte(10))return 0;break;
        case DUP:s[n]=s[n-1];n++;break;
        case OVER:s[n]=s[n-2];n++;break;
        case DROP:n--;break;
        case SWAP:a=s[n-1];s[n-1]=s[n-2];s[n-2]=a;break;
        case ROT:a=s[n-3];s[n-3]=s[n-2];s[n-2]=s[n-1];s[n-1]=a;break;
        default:
            a=b=0;
            if(op!=LIT){b=s[--n];a=s[--n];}
            if(symbolic){
                int j=gate(op,a,b,ins.arg);
                if(j<0)return 0;
                s[n++]=j;
            }else s[n++]=op==LIT?ins.arg:alu(op,a,b);
    }
    *depth=n;
    return 1;
}
enum { NEST=32 };
static int execute(int id,cell *s,int *depth,int symbolic){
    struct { cell index,limit; } loops[NEST];
    int level=0,pc=dict[id].begin;
    // Bound backward branches so a runaway definition returns to the prompt.
    cell remaining=(s==stack||capturing)?1000000:4095;
    while(pc<dict[id].end){
        struct ins ins=code[pc++];
        if(symbolic && ins.op>ROT)return 0;
        switch(ins.op){
            case PASS:
                // A call marker precedes the inlined software fallback.
                if(s==stack && frozen==(int)ins.arg){
                    if(!native_call(s,depth))return 0;
                    pc+=dict[frozen].end-dict[frozen].begin;
                }
                break;
            case AGAIN:
                if(!testing){print("Freeze this machine before starting it\n");return 0;}
                break;
            case IF:case UNTIL:
                if(!*depth)return 0;
                if(!s[--*depth]){
                    if(ins.op==UNTIL && !remaining--)return 0;
                    pc+=(int)ins.arg;
                }
                break;
            case ELSE:pc+=(int)ins.arg;break;
            case THEN:case BEGIN:break;
            case DO:
                if(*depth<2 || level==NEST)return 0;
                loops[level].index=s[--*depth];
                loops[level++].limit=s[--*depth];
                break;
            case INDEX:
                if(!level || *depth==128)return 0;
                s[(*depth)++]=loops[level-1].index;
                break;
            case LOOP:
                if(!level)return 0;
                if(++loops[level-1].index==loops[level-1].limit)level--;
                else{
                    if(!remaining--)return 0;
                    pc+=(int)ins.arg;
                }
                break;
            default:if(!step(s,depth,ins,symbolic))return 0;
        }
    }
    return level==0;
}
// sim/forth_host.c supplies these two against a model of rtl/fabric.sv.
#ifdef FORTH_HOST
static void connect(void);
static cell run_hw(cell x,cell y);
static int run_native(cell *args,cell *out);
#else
static void connect(void){
    if(hw)return;
    int fd=call5(56,-100,(long)"/dev/fabric",2,0,0);
    if(fd<0)return;
    register long a0 asm("a0")=0,a1 asm("a1")=4096,a2 asm("a2")=3;
    register long a3 asm("a3")=1,a4 asm("a4")=fd,a5 asm("a5")=0,a7 asm("a7")=222;
    asm volatile("ecall":"+r"(a0):"r"(a1),"r"(a2),"r"(a3),"r"(a4),"r"(a5),"r"(a7):"memory");
    long base=a0;
    call5(57,fd,0,0,0,0);
    if((cell)base<0xfffff001u && base && ((volatile cell*)base)[3]>>4==0x5146523)
        hw=(volatile cell*)base;
}
static cell run_hw(cell x,cell y){
    hw[0]=x; hw[1]=y;
    // Start the settling delay after a bus round trip. A buffered store
    // can otherwise consume the delay and leave the previous result at 2.
    asm volatile("fence iorw,iorw":::"memory");
    (void)hw[3];
    asm volatile("fence iorw,iorw\n.rept 12\nnop\n.endr\nfence iorw,iorw":::"memory");
    return hw[2];
}
static int run_native(cell *args,cell *out){
    if(made.persistent)hw[23]=0;
    for(int i=0;i<made.inputs;i++)hw[i<2?i:16+i]=args[i];
    asm volatile("fence iorw,iorw":::"memory");
    hw[15]=1;
    asm volatile("fence iorw,iorw":::"memory");
    native_size=0;
    for(int i=0;i<(made.blocks?2000000:100000);i++){
        cell status=hw[15];
        if(status==2)return 0;
        if(status==3){
            if(!made.blocks||native_size==STREAM_MAX)return 0;
            native_bytes[native_size++]=hw[12];
            asm volatile("fence iorw,iorw":::"memory");
            hw[16]=1;
            asm volatile("fence iorw,iorw":::"memory");
        }
        if(status==1){
            for(int j=0;j<made.outputs;j++)out[j]=hw[24+j];
            return 1;
        }
    }
    return 0;
}
#endif
static int native_call(cell *s,int *depth){
    if(made.continuous){
        if(!resident())return 0;
        hw[23]=1;hw[15]=1;running=1;return 1;
    }
    int at=*depth-made.inputs;
    if(at<0||at+made.outputs>128)return 0;
    if(!run_native(s+at,s+at)){
        print("Native timeout. Back to software.\n");frozen=-1;return 0;
    }
    if(made.blocks){
        flush_out();
        for(int i=0;i<native_size;){
            int sent=io(64,1,(char *)native_bytes+i,native_size-i);
            if(sent<=0)return 0;
            i+=sent;
        }
    }
    *depth=at+made.outputs;
    return 1;
}
// Fabric registers reset when the FPGA is reloaded. Write them again.
static void reprogram(void){
    if(hw)for(int i=0;i<4;i++){hw[8+i]=constant[i];hw[4+i]=route[i];}
}
static void hex(cell n){
    char s[9];
    for(int i=7;i>=0;i--){s[i]="0123456789abcdef"[n&15];n>>=4;}
    s[8]=0;print(s);
}
static void wire_name(cell i){
    if(i<2)print(i?"y":"x");
    else {print("n");number(i-2);}
}
static void circuit(void){
    // Read straight from the FPGA, not from what Forth remembers.
    if(hw && hw[3]==0x51465232){
        print("Native circuit in this FPGA image: signature ");hex(hw[13]);
        print(", ");number(hw[14]);print(made.states && hw[13]==frozen_sign?" pipeline clocks per step":" pipeline clocks");
        if(frozen>=0){print(", serving ");print(dict[frozen].name);}
        print("\n");
        if(frozen>=0)drawing();
    }
    if(active<0){print("No routed circuit\n");return;}
    print("FPGA ");print(dict[active].name);print(" ( ");print(inputs==2?"x y":inputs?"x":"");print(" -- n3 )\n");
    for(int i=0;i<4;i++){
        int op=route[i]>>6;
        wire_name(i+2);print(" = ");
        if(op==LIT)number(constant[i]);
        else{
            wire_name(route[i]&7);
            if(op){print(" ");print(names[op]);print(" ");wire_name((route[i]>>3)&7);}
        }
        print("\n");
    }
}
// 25 corner pairs, then random inputs. Software is the plain interpreter,
// which shares nothing with the graph builder beyond the stack shuffles.
static int matches(void){
    static const cell edge[5]={0,1,0xffffffffu,0x80000000u,0x7fffffffu};
    cell seed=0x51465231;
    for(int i=0;i<256;i++){
        cell s[128];
        int n=inputs;
        cell x=seed=seed*1664525+1013904223;
        cell y=seed=seed*1664525+1013904223;
        if(i<25){x=edge[i%5];y=edge[i/5];}
        s[0]=x;s[1]=y;
        if(!execute(active,s,&n,0)||n!=1){
            print("Reference failed at case ");number(i);print("\n");return 0;
        }
        cell got=run_hw(x,y);
        if(got!=s[0]){
            cell later=hw[2],again=run_hw(x,y);
            print("Case ");number(i);print(" x ");hex(x);print(" y ");hex(y);
            print(" software ");hex(s[0]);print(" FPGA ");hex(got);
            print(" reread ");hex(later);print(" retried ");hex(again);print("\n");
            return 0;
        }
    }
    return 1;
}
static void verify(void){
    if(active<0){print("Use accelerate NAME first\n");return;}
    if(matches())print("256/256 FPGA results match software\n");
    else{active=-1;print("Mismatch! Disabled hardware word.\n");}
}
// Build the gate graph for the smallest number of inputs that leaves one
// result and mark the gates that result depends on. Returns their count,
// or -1 with the reason left in ran and results.
static int ran,results,unsupported;
static int analyse(int id,int *arity,cell *result,char *live){
    ran=results=overflow=unsupported=0;
    for(int i=dict[id].begin;i<dict[id].end;i++)
        if(code[i].op>ROT){unsupported=code[i].op;return -1;}
    for(int a=0;a<=2 && !overflow;a++){
        cell sym[128];
        int n=a,count=0;
        sym[0]=0;sym[1]=1;gates=base=2;
        if(!execute(id,sym,&n,1))continue;
        ran=1;results=n;
        if(n>1)break;
        if(n!=1)continue;
        for(int i=0;i<gates;i++)live[i]=0;
        live[sym[0]]=1;
        for(int i=gates-1;i>=2;i--){
            if(!live[i])continue;
            count++;
            if(graph[i].op!=LIT)live[graph[i].a]=live[graph[i].b]=1;
        }
        *arity=a;*result=sym[0];
        return count;
    }
    return -1;
}
static void refuse(char *what,int size,int limit){
    print(what);
    if(unsupported){print("unsupported word ");print(names[unsupported]);}
    else if(overflow)print("too large to analyse");
    else if(size>limit){print("needs ");number(size);print(" nodes, fabric has 4");}
    else if(results>1){print("leaves ");number(results);print(" results, needs exactly 1");}
    else if(ran)print("leaves no result");
    else print("needs more than 2 inputs");
    print(". Kept software word.\n");
}
static int accelerate(int id){
    if(!hw){print("Fabric unavailable\n");return 0;}
    cell result,map[GATES];
    char live[GATES];
    int arity,count=0,size=analyse(id,&arity,&result,live);
    if(size<0 || size>4){refuse("Does not fit: ",size,4);return 0;}
    // Gates only read earlier gates, so creation order is a valid
    // placement and the result is always the last one placed.
    map[0]=0;map[1]=1;
    for(int i=2;i<gates;i++){
        if(!live[i])continue;
        route[count]=(graph[i].op<<6)|(map[graph[i].b]<<3)|map[graph[i].a];
        constant[count]=graph[i].arg;
        map[i]=2+count++;
    }
    for(;count<4;count++){route[count]=map[result];constant[count]=0;}
    for(int i=0;i<4;i++){hw[8+i]=constant[i];hw[4+i]=route[i];}
    active=id;inputs=arity;
    circuit();verify();
    return active>=0;
}
// Version 2 wires: 0..7 arguments, 8..15 loop state, 16..79 gates.
// Walk each branch with its own stack and merge live cells at THEN.
static int stream_index;
static int symbolic(int pc,int end,cell *s,int *n,int nesting){
    if(nesting>NEST)return 0;
    while(pc<end){
        struct ins ins=code[pc++];
        if(ins.op==PASS)continue;
        if(ins.op==FETCH||ins.op==STORE){
            if(*n<(ins.op==FETCH?1:2))return 0;
            cell addr=s[--*n];
            if(graph[addr].op!=LIT||graph[addr].arg>=(cell)reg_count)return 0;
            int r=graph[addr].arg;
            if(ins.op==STORE)wires[r]=s[--*n];
            else s[(*n)++]=wires[r];
        }else if(ins.op==SFETCH||ins.op==SSTORE){
            // A block reads local memory as it was when the block began and
            // makes at most one store when it ends. So no read or second
            // store may follow a store, except in the other arm of an IF.
            if(!stores[0]||graph[stores[0]].op!=LIT||graph[stores[0]].arg)return 0;
            if(ins.op==SFETCH){
                if(!*n)return 0;
                int g=gate(SFETCH,s[*n-1],s[*n-1],0);
                if(g<0)return 0;
                s[*n-1]=g;
            }else{
                if(*n<2)return 0;
                int on=gate(LIT,0,0,0xffffffffu);
                if(on<0)return 0;
                stores[0]=on;stores[1]=s[--*n];stores[2]=s[--*n];
            }
        }else if(ins.op==CFETCH){
            // Nothing frozen writes code memory, so a read is just a gate.
            if(!*n)return 0;
            int g=gate(CFETCH,s[*n-1],s[*n-1],0);
            if(g<0)return 0;
            s[*n-1]=g;
        }else if(ins.op==CSTORE)return 0;
        else if(ins.op==INDEX){
            if(!stream_index||*n==128)return 0;
            s[(*n)++]=stream_index;
        }else if(ins.op==IF){
            if(!*n)return 0;
            cell cond=s[--*n],other[128];
            int m=*n,alt=pc+ins.arg,join=alt;
            for(int i=0;i<m;i++)other[i]=s[i];
            cell before[4],yes[4],kept[3],did[3];
            for(int i=0;i<4;i++)before[i]=wires[i];
            for(int i=0;i<3;i++)kept[i]=stores[i];
            if(!symbolic(pc,alt-1,s,n,nesting+1))return 0;
            for(int i=0;i<4;i++){yes[i]=wires[i];wires[i]=before[i];}
            for(int i=0;i<3;i++){did[i]=stores[i];stores[i]=kept[i];}
            if(code[alt-1].op==ELSE){
                join=alt+code[alt-1].arg;
                if(!symbolic(alt,join-1,other,&m,nesting+1))return 0;
            }
            if(m!=*n)return 0;
            if(did[0]!=stores[0]){
                // A store in one arm only keeps its own address and data.
                int both=stores[0]!=kept[0]&&did[0]!=kept[0];
                for(int i=2;i>=0;i--){
                    int g=(i&&!both)?(int)(did[0]!=kept[0]?did[i]:stores[i]):gate(SELECT,did[i],stores[i],cond);
                    if(g<0)return 0;
                    stores[i]=g;
                }
            }else if(did[1]!=stores[1]||did[2]!=stores[2]){
                for(int i=1;i<3;i++){
                    int g=gate(SELECT,did[i],stores[i],cond);
                    if(g<0)return 0;
                    stores[i]=g;
                }
            }
            for(int i=0;i<4;i++)if(yes[i]!=wires[i]){
                int g=gate(SELECT,yes[i],wires[i],cond);
                if(g<0)return 0;
                wires[i]=g;
            }
            for(int i=0;i<m;i++)if(s[i]!=other[i]){
                int g=gate(SELECT,s[i],other[i],cond);
                if(g<0)return 0;
                s[i]=g;
            }
            pc=join;
        }else if(ins.op==PICK){
            if(!*n || graph[s[*n-1]].op!=LIT)return 0;
            cell k=graph[s[*n-1]].arg;
            if(k>=(cell)(*n-1))return 0;
            s[*n-1]=s[*n-2-k];
        }else if(ins.op==ROLL){
            if(!*n || graph[s[*n-1]].op!=LIT)return 0;
            cell k=graph[s[--*n]].arg;
            if(k>=(cell)*n)return 0;
            cell moved=s[*n-1-k];
            for(cell j=*n-1-k;j<(cell)*n-1;j++)s[j]=s[j+1];
            s[*n-1]=moved;
        }else if(ins.op==ZERO){
            int z=gate(LIT,0,0,0);
            if(!*n||z<0)return 0;
            int g=gate(EQ,s[*n-1],z,0);
            if(g<0)return 0;
            s[*n-1]=g;
        }else if(ins.op>=EMIT || !step(s,n,ins,1))return 0;
    }
    return 1;
}
// A stream is a closed ( -- ) word. Each block consumes the previous
// block's registered stack, then commits a new stack and a control action.
// Wires 0..7 are stack registers, 8..11 are counted-loop indices and, in a
// machine, 12..15 are the persistent registers.
// A machine also cuts at memory accesses and at any IF whose arms contain
// a cut, which then becomes a real branch instead of a selection.
static int cut(int op){
    return op==BEGIN||op==UNTIL||op==DO||op==LOOP||op==EMIT||op==CR||op==MFETCH||op==MSTORE;
}
static int compile_stream(int pc,int end,struct circuit *c){
    int n=0,depth=0,level=0;
    int kind[NEST],target[NEST],height[NEST],other[NEST];
    cell s[128];
    gates=base=16;overflow=0;
    for(int i=0;i<16;i++)graph[i].op=PASS;
    for(;;){
        if(c->blocks==BLOCKS)return 0;
        for(int i=0;i<n;i++)s[i]=i;
        int stop=pc;
        while(stop<end){
            int op=code[stop].op;
            if(op==IF){
                int alt=stop+1+(int)code[stop].arg,heavy=0;
                int join=code[alt-1].op==ELSE?alt+(int)code[alt-1].arg:alt;
                for(int i=stop+1;i<join;i++)if(cut(code[i].op))heavy=1;
                if(heavy&&c->machine)break;
                stop=join;continue;
            }
            if(cut(op)||op==ELSE||op==THEN)break;
            stop++;
        }
        stream_index=level?7+level:0;
        for(int i=0;i<4;i++)wires[i]=12+i;
        stores[0]=stores[1]=stores[2]=0;
        if(c->local){
            int off=gate(LIT,0,0,0);
            if(off<0)return 0;
            stores[0]=stores[1]=stores[2]=off;
        }
        if(!symbolic(pc,stop,s,&n,0))return 0;
        int op=stop==end?(c->continuous?AGAIN:PASS):(int)code[stop].op;
        int pop=(op==DO||op==MSTORE)?2:(op==UNTIL||op==EMIT||op==IF||op==MFETCH);
        if(n<pop||n-pop>8)return 0;
        struct block *b=&c->block[c->blocks++];
        b->op=op;b->width=n;b->target=0;
        for(int i=0;i<n;i++)b->wire[i]=s[i];
        for(int i=0;i<4;i++)b->next[i]=wires[i];
        for(int i=0;i<3;i++)b->store[i]=stores[i];
        n-=pop;
        if(op==MFETCH && ++n>8)return 0;
        if(op==DO||op==BEGIN||op==IF){
            if(depth==NEST || (op==DO && ++level>4))return 0;
            kind[depth]=op;target[depth]=op==IF?c->blocks-1:c->blocks;height[depth++]=n;
        }else if(op==LOOP||op==UNTIL){
            if(!depth||kind[--depth]!=(op==LOOP?DO:BEGIN)||height[depth]!=n)return 0;
            b->target=target[depth];
            if(op==LOOP)level--;
        }else if(op==ELSE){
            // The block before ELSE ends the first arm and jumps to the join.
            if(!depth||kind[depth-1]!=IF)return 0;
            c->block[target[depth-1]].target=c->blocks;
            kind[depth-1]=ELSE;target[depth-1]=c->blocks-1;
            other[depth-1]=n;n=height[depth-1];
        }else if(op==THEN){
            if(!depth||(kind[depth-1]!=IF&&kind[depth-1]!=ELSE))return 0;
            depth--;
            if(n!=(kind[depth]==IF?height[depth]:other[depth]))return 0;
            c->block[target[depth]].target=c->blocks;
        }else if(op==PASS||op==AGAIN)break;
        pc=stop+1;
    }
    if(depth||n)return 0;
    // The FPGA has four block RAMs to spare. Each local read is one, and
    // code memory with its single read port is two.
    int reads=0,fetches=0;
    for(int i=16;i<gates;i++){reads+=graph[i].op==SFETCH;fetches+=graph[i].op==CFETCH;}
    if(reads>3||fetches>1||reads+2*fetches>4)return 0;
    c->count=gates-16;
    for(int i=0;i<c->count;i++)c->gate[i]=graph[16+i];
    return 1;
}
static int compile_native(int id,struct circuit *c){
    int start=dict[id].begin,end=dict[id].end,begin=end,until=end;
    ran=results=overflow=unsupported=stream_index=0;
    int stream=0,memory=0;
    for(int i=start;i<end;i++){
        int op=code[i].op;
        if(op==FETCH||op==STORE)c->persistent=1;
        if(op==EMIT||op==CR)stream=1;
        if(op==MFETCH||op==MSTORE)memory=1;
        if(op==SFETCH||op==SSTORE)c->local=1;
        if(op==CFETCH)c->local=c->rom=1;
    }
    if(memory||c->local||(c->persistent&&stream)){
        // Registers move into the FPGA with the machine, as for F004.
        c->machine=c->persistent=1;
        if(code[end-1].op==AGAIN){
            if(code[start].op!=BEGIN||stream)return 0;
            c->continuous=1;start++;end--;
        }
        return compile_stream(start,end,c);
    }
    if(c->persistent){
        if(code[end-1].op==AGAIN){
            if(code[start].op!=BEGIN)return 0;
            c->continuous=1;start++;end--;
        }
        for(int a=0;a<=(c->continuous?0:2);a++){
            cell s[128]={0,1};
            int n=a;
            gates=base=16;overflow=0;
            for(int j=0;j<16;j++)graph[j].op=PASS;
            for(int j=0;j<4;j++)wires[j]=8+j;
            if(!symbolic(start,end,s,&n,0))continue;
            if(n>4||(c->continuous&&n))return 0;
            c->inputs=a;c->outputs=n;c->count=gates-16;
            for(int j=0;j<n;j++)c->out[j]=s[j];
            for(int j=0;j<4;j++)c->next[j]=wires[j];
            for(int j=0;j<c->count;j++)c->gate[j]=graph[16+j];
            return 1;
        }
        return 0;
    }
    for(int i=start;i<end;i++)
        if(code[i].op==EMIT||code[i].op==CR)return compile_stream(start,end,c);
    for(int i=start;i<end;i++){
        int op=code[i].op;
        if(op==BEGIN && begin==end)begin=i;
        else if(op==UNTIL && until==end)until=i;
        else if(op==BEGIN||op==UNTIL||op==EMIT||op==CR||(op>=DO&&op!=SELECT)){
            unsupported=op;return 0;
        }
    }
    for(int a=0;a<=8;a++){
        cell s[128];
        int n=a;
        gates=base=16;overflow=0;
        for(int i=0;i<16;i++)graph[i].op=PASS;
        for(int i=0;i<a;i++)s[i]=i;
        c->states=c->flag=0;
        if(!symbolic(start,begin,s,&n,0))continue;
        if(begin<end){
            if(!n||n>8)continue;
            c->states=n;
            for(int i=0;i<n;i++){c->init[i]=s[i];s[i]=8+i;}
            if(!symbolic(begin+1,until,s,&n,0)||n!=c->states+1)continue;
            c->flag=s[--n];
            for(int i=0;i<n;i++){c->next[i]=s[i];s[i]=8+i;}
            if(!symbolic(until+1,end,s,&n,0))continue;
        }
        ran=1;results=n;
        // Keep the original two-input convention for words like DROP.
        if(!n&&a<2)continue;
        if(!n||n>8)return 0;
        c->inputs=a;c->outputs=n;
        char live[GATES]={0};
        cell map[GATES];
        for(int i=0;i<16;i++)map[i]=i;
        for(int i=0;i<n;i++)live[s[i]]=1;
        for(int i=0;i<c->states;i++)live[c->init[i]]=live[c->next[i]]=1;
        live[c->flag]=1;
        for(int i=gates-1;i>=16;i--)if(live[i]){
            struct gate g=graph[i];
            live[g.a]=live[g.b]=1;
            if(g.op==SELECT)live[g.arg]=1;
        }
        c->count=0;
        for(int i=16;i<gates;i++)if(live[i]){
            struct gate g=graph[i];
            g.a=map[g.a];g.b=map[g.b];
            if(g.op==SELECT)g.arg=map[g.arg];
            map[i]=16+c->count;
            c->gate[c->count++]=g;
        }
        for(int i=0;i<n;i++)c->out[i]=map[s[i]];
        for(int i=0;i<c->states;i++){
            c->init[i]=map[c->init[i]];c->next[i]=map[c->next[i]];
        }
        c->flag=map[c->flag];
        return 1;
    }
    return 0;
}
static int freeze(int id){
    struct circuit c={0};
    if(!compile_native(id,&c)){
        if(unsupported||overflow||(!results&&ran))refuse("Cannot freeze: ",0,0);
        else print("Cannot freeze: check stack effects, loop shape and 8-cell limits. Kept software word.\n");
        return 0;
    }
    cell fields[6+BLOCKS*20+4*MAXG],sign=2166136261u;
    int n=0;
    if(c.machine){
        // F006 is F005 with a local store (enable, address, data) per block.
        fields[n++]=c.local?0xf006:0xf005;fields[n++]=c.continuous;fields[n++]=c.blocks;fields[n++]=c.count;
        for(int i=0;i<c.blocks;i++){
            struct block *b=&c.block[i];
            fields[n++]=b->op;fields[n++]=b->target;fields[n++]=b->width;
            for(int j=0;j<b->width;j++)fields[n++]=b->wire[j];
            for(int j=0;j<4;j++)fields[n++]=b->next[j];
            if(c.local)for(int j=0;j<3;j++)fields[n++]=b->store[j];
        }
    }else if(c.persistent){
        fields[n++]=0xf004;fields[n++]=c.inputs;fields[n++]=c.outputs;
        fields[n++]=c.continuous;fields[n++]=c.count;
        for(int i=0;i<c.outputs;i++)fields[n++]=c.out[i];
        for(int i=0;i<4;i++)fields[n++]=c.next[i];
    }else if(c.blocks){
        fields[n++]=0xf003;fields[n++]=c.blocks;fields[n++]=c.count;
        for(int i=0;i<c.blocks;i++){
            struct block *b=&c.block[i];
            fields[n++]=b->op;fields[n++]=b->target;fields[n++]=b->width;
            for(int j=0;j<b->width;j++)fields[n++]=b->wire[j];
        }
    }else{
        fields[n++]=0xf002;fields[n++]=c.inputs;fields[n++]=c.outputs;
        fields[n++]=c.states;fields[n++]=c.flag;fields[n++]=c.count;
        for(int i=0;i<c.outputs;i++)fields[n++]=c.out[i];
        for(int i=0;i<c.states;i++){fields[n++]=c.init[i];fields[n++]=c.next[i];}
    }
    for(int i=0;i<c.count;i++){
        struct gate g=c.gate[i];
        fields[n++]=g.op;fields[n++]=g.a;fields[n++]=g.b;fields[n++]=g.arg;
    }
    // Fields are sent without leading zeros. The signature and terminator
    // must also fit in the memory server's 8192-byte request buffer.
    int size=10;
    for(int i=0;i<n;i++){
        size+=2;
        for(cell v=fields[i]>>4;v;v>>=4)size++;
    }
    if(size>8000){print("Request too large\n");return 0;}
    for(int i=0;i<n;i++)sign=(sign^fields[i])*16777619u;
    print("\x1e" "F ");hex(sign);
    for(int i=0;i<n;i++){
        char digits[9];
        int at=8;
        cell v=fields[i];
        digits[8]=0;
        do{digits[--at]="0123456789abcdef"[v&15];v>>=4;}while(v);
        print(" ");print(digits+at);
    }
    print("\n");
    plan=c;
    pending=id;pending_sign=sign;
    print("Build requested for ");print(dict[id].name);print(", ");number(c.count);
    print(" gates. Waiting here, about 3 minutes. Enter stops waiting.\n");
    return 1;
}
// Wait at this spot for the build. 0x1e W tells the memory server someone
// is waiting, and it answers with a hidden input line: 0x1e R once the
// image is staged or 0x1e X if the build failed. Echo is off meanwhile so
// that line is not shown. On R the FPGA is reloaded from right here.
static void await(void){
    char buf[8],c;
    int len=0;
    print("\x1e" "W");
    echo(0);
    for(;;){
        flush_out();
        if(io(63,0,&c,1)!=1)continue;
        if(c=='\n'||c=='\r')break;
        if(len<7)buf[len++]=c;
    }
    buf[len]=0;
    echo(1);
    if(buf[0]==0x1e && buf[1]=='R')suspend();
    else if(buf[0]==0x1e && buf[1]=='X'){print("Build failed. Kept software word.\n");pending=-1;}
    else{
        print("\x1e" "C");
        print("Stopped waiting. The build continues. Type suspend at qr> once it is ready.\n");
    }
}
// After a reload, adopt the native circuit if this image carries the one
// that was asked for, and check it before trusting it.
static void thaw(void){
    if(!hw)return;
    cell sign=hw[13];
    if(frozen>=0 && sign!=frozen_sign){
        print("Native ");print(dict[frozen].name);print(" is not in this image. Back to software.\n");
        frozen=-1;
    }
    if(resident())load_bank();
    if(pending<0)return;
    if(sign!=pending_sign){
        print("No native image for ");print(dict[pending].name);print(" yet\n");
        return;
    }
    frozen=pending;frozen_sign=sign;pending=-1;made=plan;
    if(made.blocks&&!made.machine){
        cell scratch[128];
        int n=0;
        print("Checking hardware output against software...\n");
        capturing=1;reference_size=0;
        int ok=execute(frozen,scratch,&n,0)&&!n;
        capturing=0;
        ok=ok&&run_native(scratch,scratch)&&native_size==reference_size;
        for(int i=0;ok&&i<native_size;i++)if(native_bytes[i]!=reference_bytes[i])ok=0;
        if(!ok){
            print("Native output mismatch or limit exceeded. Kept software word.\n");
            made.blocks=0;frozen=-1;return;
        }
        print("Frozen ");print(dict[frozen].name);print(": ");number(native_size);
        print(" output bytes match software\n");
        drawing();return;
    }
    cell saved[4];
    static cell kept[LOCAL];
    for(int j=0;j<4;j++)saved[j]=bank[j];
    for(int j=0;j<LOCAL;j++)kept[j]=local[j];
    testing=made.persistent;
    static const cell edge[5]={0,1,0xffffffffu,0x80000000u,0x7fffffffu};
    cell seed=0x51465231;
    // A plain circuit is tried on 256 random inputs and register values.
    // A machine may loop over whatever its registers say, so it is instead
    // run for 64 passes in a row from the registers and memory it has now,
    // in step with the interpreter. Set up a small case before freezing.
    int cases=made.machine?64:256,ok=1;
    undos=0;
    if(made.machine)load_bank();
    for(int i=0;ok&&i<cases;i++){
        cell s[128],args[8],out[8];
        int n=made.inputs;
        for(int j=0;j<n;j++){
            seed=seed*1664525+1013904223;
            s[j]=args[j]=i<25?edge[(j?i/5:i%5)]:seed;
        }
        if(testing&&!made.machine){
            for(int j=0;j<4;j++)bank[j]=seed=seed*1664525+1013904223;
            load_bank();
        }
        if(made.machine){shadowing=capturing=1;shadows=reference_size=0;}
        ok=execute(frozen,s,&n,0)&&n==made.outputs;
        shadowing=capturing=0;
        ok=ok&&run_native(args,out);
        for(int j=0;ok&&j<n;j++)if(out[j]!=s[j])ok=0;
        if(made.machine){
            // Every cell the software pass wrote must now hold that value.
            if(native_size!=reference_size)ok=0;
            for(int j=0;ok&&j<native_size;j++)if(native_bytes[j]!=reference_bytes[j])ok=0;
            for(int j=0;ok&&j<shadows;j++){
                cell now;
                if(!mem_read(shadow_at[j],&now)||now!=shadow_new[j])ok=0;
            }
        }
        if(testing)for(int j=0;j<4;j++)if(hw[28+j]!=bank[j])ok=0;
        if(made.local)for(int j=0;j<LOCAL;j++)if(local_get(j)!=local[j])ok=0;
        if(testing&&!made.machine){
            for(int j=0;j<4;j++)bank[j]=saved[j];
            load_bank();
        }
    }
    if(made.machine){
        // Put the registers and every touched cell back as they were.
        for(int j=0;j<4;j++)bank[j]=saved[j];
        for(int j=0;j<LOCAL;j++)local[j]=kept[j];
        load_bank();
        for(int j=0;j<undos;j++)mem_write(undo_at[j],undo_old[j]);
    }
    testing=0;
    if(!ok){
        print("Native mismatch for ");print(dict[frozen].name);print(". Kept software word.\n");
        made.outputs=0;frozen=-1;return;
    }
    print("Frozen ");print(dict[frozen].name);
    print(made.machine?": 64/64 passes match software\n":": 256/256 native results match software\n");
    drawing();
}
// Guest time counts runnable clocks, so this excludes Pi memory stalls.
static cell now(void){
    long long t[2]={0,0};
    call5(403,1,(long)t,0,0,0);
    return (cell)t[0]*1000000u+(cell)t[1]/1000u;
}
// List the frozen circuit in the form the dashboard draws: constants are
// written into the gates that use them and the rest are numbered g0 up.
static void operand(int w,int *label){
    if(made.machine&&w>=12&&w<16)print(w-12<reg_count?dict[reg_id[w-12]].name:"unused");
    else if(made.persistent&&!made.machine&&w>=8&&w<12)print(w-8<reg_count?dict[reg_id[w-8]].name:"unused");
    else if(made.blocks&&w<16){print(w<8?"s":"i");number(w%8);}
    else if(w<2)print(w?"y":"x");
    else if(w<16){print(w<8?"x":"s");number(w<8?w:w-8);}
    else if(made.gate[w-16].op==LIT)number(made.gate[w-16].arg);
    else{print("g");number(label[w-16]);}
}
static void drawing(void){
    int label[MAXG],n=0;
    for(int i=0;i<made.count;i++)label[i]=made.gate[i].op==LIT?-1:n++;
    print("Native ");print(dict[frozen].name);print(" ( ");
    for(int i=0;i<made.inputs;i++){if(i)print(" ");operand(i,label);}
    for(int i=0;i<made.states;i++){print(" ");operand(8+i,label);}
    if(made.blocks){
        int width=0,level=0,maxlevel=0;
        for(int i=0;i<made.blocks;i++){
            struct block *b=&made.block[i];
            int n=b->width-((b->op==DO||b->op==MSTORE)?2:(b->op==UNTIL||b->op==EMIT||b->op==IF));
            if(n>width)width=n;
            level+=(b->op==DO)-(b->op==LOOP);
            if(level>maxlevel)maxlevel=level;
        }
        for(int i=0;i<width;i++){if(i)print(" ");operand(i,label);}
        for(int i=0;i<maxlevel;i++){print(" ");operand(8+i,label);}
    }
    print(" -- ");
    if(made.blocks&&!made.machine)print("stream");
    if(made.persistent&&!made.outputs)print(made.continuous?"running-loop":made.machine?"machine":"state");
    for(int i=0;i<made.outputs;i++){if(i)print(",");operand(made.out[i],label);}
    print(" )\n");
    for(int i=0;i<made.count;i++){
        struct gate g=made.gate[i];
        if(g.op==LIT)continue;
        print("g");number(label[i]);print(" = ");operand(g.a,label);
        if(g.op==SELECT){print(" select ");operand(g.b,label);print(" if ");operand(g.arg,label);}
        else{print(" ");print(names[g.op]);print(" ");operand(g.b,label);}
        print("\n");
    }
    for(int i=0;i<made.states;i++){
        operand(8+i,label);print(" starts ");operand(made.init[i],label);
        print(" next ");operand(made.next[i],label);print("\n");
    }
    if(made.blocks){
        print("Controller:");
        for(int i=0;i<made.blocks;i++){
            print(" ");print(made.block[i].op?names[made.block[i].op]:"done");
        }
        print("\n");
    }
    if(made.persistent&&!made.machine)for(int i=0;i<reg_count;i++){
        operand(8+i,label);print(" next ");operand(made.next[i],label);print("\n");
    }
    if(made.states){print("until ");operand(made.flag,label);print("\n");}
}
// The Forth CPU of demo/cpu.fs runs words from code memory. load
// translates a word's instructions for it. Jumps become absolute, and words
// that need more than one local store a step are spelled out in simpler ones.
enum { CPU_CODE=0, CPU_OUT=0x300000, CPU_RSTACK=256, CPU_COUNT=500 };
static cell cpu_halt;
static int cpu_reg[4],cpu_bad;
#ifdef FORTH_HOST
static void host_machine(void);
#endif
static int cpu_put(int at,cell op,cell arg,int dry){
    if(!dry && at<ROM)rom[at]=(arg<<8)|op;
    return at+1;
}
static int cpu_rot(int at,int dry){
    at=cpu_put(at,142,0,dry);at=cpu_put(at,18,0,dry);
    at=cpu_put(at,113,0,dry);return cpu_put(at,18,0,dry);
}
static int cpu_translate(int id,int dry,int *map){
    int at=0,begin=dict[id].begin,end=dict[id].end;
    for(int i=begin;i<end;i++){
        struct ins ins=code[i];
        int op=ins.op,jump=op==IF||op==UNTIL||op==ELSE||op==LOOP;
        cell to=dry||!jump?0:CPU_CODE+map[i+1+(int)ins.arg-begin];
        if(dry)map[i-begin]=at;
        if(op==PASS||op==THEN||op==BEGIN)continue;
        if(op>=ADD&&op<=XOR)at=cpu_put(at,127+op,0,dry);
        else if(op==LT||op==EQ)at=cpu_put(at,op==LT?134:135,0,dry);
        else if(op>=LSHIFT&&op<=ARSHIFT)at=cpu_put(at,136+op-LSHIFT,0,dry);
        else if(op==ZERO)at=cpu_put(at,1,0,dry);
        else if(op==LIT){
            int v=ins.arg;
            if((int)((cell)v<<8)>>8==v)at=cpu_put(at,64,v,dry);
            else{at=cpu_put(at,64,v>>8,dry);at=cpu_put(at,9,v&255,dry);}
        }
        else if(op==DUP)at=cpu_put(at,65,0,dry);
        else if(op==SWAP)at=cpu_put(at,18,0,dry);
        else if(op==OVER)at=cpu_put(at,82,0,dry);
        else if(op==DROP)at=cpu_put(at,140,0,dry);
        else if(op==PICK)at=cpu_put(at,19,0,dry);
        else if(op==ROT)at=cpu_rot(at,dry);
        else if(op==TWOSWAP){
            at=cpu_rot(at,dry);at=cpu_put(at,142,0,dry);
            at=cpu_rot(at,dry);at=cpu_put(at,113,0,dry);
        }
        else if(op==EMIT)at=cpu_put(at,143,0,dry);
        else if(op==CR){at=cpu_put(at,64,10,dry);at=cpu_put(at,143,0,dry);}
        else if(op==IF||op==UNTIL)at=cpu_put(at,141,to,dry);
        else if(op==ELSE)at=cpu_put(at,6,to,dry);
        else if(op==DO){at=cpu_put(at,18,0,dry);at=cpu_put(at,142,0,dry);at=cpu_put(at,142,0,dry);}
        else if(op==LOOP)at=cpu_put(at,39,to,dry);
        else if(op==INDEX)at=cpu_put(at,112,0,dry);
        else if(op==MFETCH)at=cpu_put(at,5,0,dry);
        else if(op==MSTORE)at=cpu_put(at,192,0,dry);
        else{cpu_bad=op;return -1;}
    }
    if(dry)map[end-begin]=at;
    return cpu_put(at,8,0,dry);
}
// The CPU's registers are ordinary Forth registers with these names.
static int cpu_ready(void){
    static char *want[4]={"pc","sp","top","rp"};
    for(int i=0;i<4;i++){
        cpu_reg[i]=reg_number(lookup(want[i]));
        if(cpu_reg[i]<0)return 0;
    }
    return lookup("step")>=0;
}
// Put the word's code in memory and the Forth stack on the CPU's stack.
static int cpu_load(int id){
    static int map[CODE+1];
    if(!cpu_ready()){print("Define the CPU first: it needs registers pc sp top rp and the word step\n");return 0;}
    cpu_bad=-1;
    if(cpu_translate(id,1,map)<0){
        print("The CPU has no instruction for ");print(names[cpu_bad]);print("\n");return 0;
    }
    if(cpu_translate(id,1,map)>ROM){print("Too long for the CPU's 1024 instructions of code memory\n");return 0;}
    int size=cpu_translate(id,0,map);
    if(sp>120){print("Stack too deep to hand over\n");return 0;}
    // Stop a running CPU and take its state into software before changing it.
    halt_machine();save_bank();
    for(int i=0;i+1<sp;i++)local[1+i]=stack[i];
    local[CPU_COUNT]=0;
    bank[cpu_reg[0]]=CPU_CODE;bank[cpu_reg[1]]=sp-1;
    bank[cpu_reg[2]]=sp?stack[sp-1]:0;bank[cpu_reg[3]]=CPU_RSTACK;
    if(resident())load_bank();
    cpu_halt=CPU_CODE+size-1;
    sp=0;
    return 1;
}
// Run until the halt instruction, in the frozen CPU if this image has it and
// otherwise by interpreting step. Then bring back the stack and the output.
// What the frozen machine's last start has cost so far, from the counters
// in the circuit.
static void timing(void){
    cell timed[3]={0,0,0};
    if(resident()&&made.machine)for(int i=0;i<3;i++)timed[i]=hw[25+i];
    if(!timed[2]){print("No frozen machine has completed a pass\n");return;}
    cell each=timed[0]/timed[2],part=(timed[0]%timed[2])*10/timed[2];
    number(timed[2]);print(" passes in ");number(timed[0]);print(" clocks, ");
    number(each);print(".");number(part);print(" each. Waiting for memory: ");
    number(timed[1]/timed[2]);print(".");number((timed[1]%timed[2])*10/timed[2]);print(" each\n");
}
static int cpu_run(void){
    int hard=resident()&&made.local&&frozen==lookup("cpu"),step_id=lookup("step");
    if(hard){
        hw[23]=1;hw[15]=1;running=1;
        int left=20000000;
        while(hw[28+cpu_reg[0]]!=cpu_halt&&--left){
#ifdef FORTH_HOST
            host_machine();
#endif
        }
        halt_machine();save_bank();
        if(!left){print("The CPU is still running this word. Stopped it.\n");return 0;}
    }else{
        for(int n=0;bank[cpu_reg[0]]!=cpu_halt;n++){
            cell s[8];
            int depth=0;
            if(n==2000000||!execute(step_id,s,&depth,0)||depth){print("step failed or ran too long\n");return 0;}
        }
    }
    int depth=(int)bank[cpu_reg[1]]+1;
    cell count=local[CPU_COUNT];
    if(depth<0||depth>120||bank[cpu_reg[3]]!=CPU_RSTACK||count>65536){print("The CPU left a damaged stack\n");return 0;}
    for(cell i=0;i<count;i++){
        cell v;
        if(!mem_read(CPU_OUT+i,&v)||!emit_byte(v))return 0;
    }
    for(int i=0;i+1<depth;i++)stack[i]=local[1+i];
    if(depth)stack[depth-1]=bank[cpu_reg[2]];
    sp=depth;
    return 1;
}
static void bench_native(void){
    if(made.persistent){print("Skipping stateful benchmark to preserve registers\n");return;}
    if(made.blocks){
        cell scratch[128],t=now();
        if(!run_native(scratch,scratch)){print("Benchmark failed\n");return;}
        cell dt=now()-t;
        number(native_size);print(" bytes, hardware and drain ");number(dt);print(" us\n");
        return;
    }
    cell check=0,t0=now();
    for(int pass=0;pass<2;pass++){
        for(cell i=0;i<10000;i++){
            cell s[128];
            int n=made.inputs;
            for(int j=0;j<n;j++)s[j]=i+j;
            if(!(pass?execute(frozen,s,&n,0):native_call(s,&n))){
                print("Benchmark failed\n");return;
            }
            for(int j=0;j<n;j++)check+=pass?-s[j]:s[j];
        }
        cell t1=now();
        if(!pass){print(dict[frozen].name);print(", 10000 calls: native circuit ");number(t1-t0);print(" us, software ");}
        else{number(t1-t0);print(check?" us, RESULTS DIFFER\n":" us\n");}
        t0=now();
    }
}
static void bench(void){
    if(frozen>=0)bench_native();
    if(active<0){if(frozen<0)print("Use accelerate NAME or freeze NAME first\n");return;}
    cell check=0,t0=now();
    for(cell i=0;i<10000;i++)check+=run_hw(i,i+1);
    cell t1=now();
    for(cell i=0;i<10000;i++){
        cell s[128];
        int n=inputs;
        s[0]=i;s[1]=i+1;
        execute(active,s,&n,0);
        check-=s[0];
    }
    cell t2=now();
    print("10000 calls: FPGA ");number(t1-t0);print(" us, software ");number(t2-t1);
    print(check?" us, RESULTS DIFFER\n":" us\n");
}
static char *token(char **cursor){
    char *p=*cursor;
    while(*p==' '||*p=='\t')p++;
    if(!*p||*p=='\\')return 0;
    char *t=p;
    while(*p && *p!=' ' && *p!='\t')p++;
    if(*p)*p++=0;
    *cursor=p;return t;
}
static int define(char **line){
    char *name=token(line),*p;
    if(!name||nwords>=64||primitive(name)>=0||reg_number(lookup(name))>=0||same(name,"register")||same(name,"halt"))return 0;
    cell dummy;
    if(parse(name,&dummy))return 0;
    struct word *w=&dict[nwords];
    int i=0,end=here,open[NEST],level=0;
    while(name[i]){if(i>=23)return 0;w->name[i]=name[i];i++;}
    w->name[i]=0;
    while((p=token(line))){
        if(same(p,";")){
            if(end==here||level)return 0;
            w->begin=here;w->end=end;here=end;nwords++;return 1;
        }
        int id=lookup(p),op=primitive(p);
        if(id>=0){
            if(end>=CODE)return 0;
            code[end++]=(struct ins){PASS,id};
            for(i=dict[id].begin;i<dict[id].end;i++){
                if(end>=CODE)return 0;
                code[end++]=code[i];
            }
        }else{
            if(end>=CODE)return 0;
            cell v=0;
            if(op<0){if(!parse(p,&v))return 0;op=LIT;}
            // All offsets are relative to the following instruction, so
            // copying a definition never needs a relocation pass.
            int top=level?open[level-1]:-1;
            int kind=level?(int)code[top].op:-1;
            switch(op){
                case IF:case BEGIN:case DO:
                    if(level==NEST)return 0;
                    open[level++]=end;break;
                case ELSE:case THEN:
                    if(kind!=IF && !(op==THEN && kind==ELSE))return 0;
                    code[top].arg=end-top;
                    if(op==ELSE)open[level-1]=end;
                    else level--;
                    break;
                case AGAIN:case UNTIL:case LOOP:
                    if(kind!=(op==LOOP?DO:BEGIN))return 0;
                    v=top-end;level--;break;
                case INDEX:{
                    int j=level;
                    while(j && code[open[j-1]].op!=DO)j--;
                    if(!j)return 0;
                    break;
                }
            }
            code[end++]=(struct ins){op,v};
        }
    }
    return 0;
}
// Set when this program was started as the command "forth", not as PID 1:
// then the end of its input ends it.
static int visitor;
static void forth(void){
    connect();
    print(hw?"Forth | FPGA fabric online\n":"Forth | software only\n");
    print(": square dup * ;   accelerate square   7 square .\n");
    print("words   .s   see NAME   circuit   verify   bench   freeze NAME   native   bye\n");
    for(;;){
        char buf[256],c,*line=buf,*p;
        int len=0;
        print("ok> ");
        do{
            flush_out();
            if(io(63,0,&c,1)!=1){if(visitor)call5(93,0,0,0,0,0);c=0;continue;}
            if(c=='\n'||c=='\r')break;
            if(len<255)buf[len++]=c;
        }while(1);
        if(len==255){print("Line too long\n");continue;}
        buf[len]=0;
        while((p=token(&line))){
            int id=lookup(p),op=primitive(p);
            cell v;
            if(same(p,"bye"))return;
            if(same(p,"register")){
                char *name=token(&line);
                int len=0;
                if(name)while(name[len])len++;
                if(!name||len>23||reg_count==4||nwords==64||here==CODE||
                   lookup(name)>=0||primitive(name)>=0||parse(name,&v)||
                   same(name,"register")||same(name,"halt")||same(name,";")||same(name,":")||
                   same(name,"bye")||same(name,"words")||same(name,"clear")||same(name,"software")||same(name,"reset")||
                   same(name,"native")||same(name,"verify")||same(name,"load")||same(name,"run")||same(name,"bench")||same(name,"circuit")||
                   same(name,"accelerate")||same(name,"see")||same(name,"freeze")||same(name,".s")||same(name,".")){
                    print("Invalid register or no slots left\n");break;
                }
                struct word *w=&dict[nwords];
                for(int j=0;j<=len;j++)w->name[j]=name[j];
                w->begin=here;code[here++]=(struct ins){LIT,reg_count};w->end=here;
                reg_id[reg_count++]=nwords++;
            }else if(same(p,"halt"))halt_machine();
            else if(same(p,":")){
                if(!define(&line)){print("Invalid definition or dictionary full\n");break;}
            }else if(same(p,"words")){
                for(int i=1;i<OPS;i++)if(i!=LIT&&i!=SELECT){print(names[i]);print(" ");}
                print("register halt . .s clear software reset\n");
                for(int i=0;i<nwords;i++){print(dict[i].name);print(" ");}
                print("\n");
            }else if(same(p,"clear"))sp=0;
            else if(same(p,"software")){save_bank();active=frozen=-1;}
            else if(same(p,"reset")){
                // Forget every word and register. A frozen circuit stays in
                // the FPGA, stopped and unreachable, until the next freeze.
                save_bank();active=frozen=pending=-1;frozen_sign=pending_sign=0;
                made=(struct circuit){0};
                nwords=here=reg_count=sp=0;
                for(int i=0;i<4;i++)bank[i]=0;
                for(int i=0;i<LOCAL;i++)local[i]=0;
                print("Forgot every word and register\n");
            }
            else if(same(p,"native")){
                // x y native: ask the generated circuit directly,
                // whatever the dictionary says now.
                if(!hw||hw[3]!=0x51465232){print("No native circuit in this FPGA image\n");break;}
                if((!made.outputs&&!made.blocks&&!resident()) || (made.persistent&&!resident()) || hw[13]!=frozen_sign){print("No verified native circuit\n");break;}
                if(!made.persistent && made.inputs<2 && made.outputs==1){
                    if(sp<2)goto error;
                    sp-=2-made.inputs;
                }
                if(!native_call(stack,&sp))goto error;
            }
            else if(same(p,"verify"))verify();
            else if(same(p,"bench"))bench();
            else if(same(p,"circuit"))circuit();
            else if(same(p,"timing"))timing();
            else if(same(p,"load")||same(p,"run")){
                char *name=token(&line);
                if(!name||(id=lookup(name))<0){print("Expected a defined word\n");break;}
                if(!cpu_load(id))break;
                if(same(p,"run")&&!cpu_run())break;
            }
            else if(same(p,"accelerate")||same(p,"see")||same(p,"freeze")){
                char *name=token(&line);
                if(!name||(id=lookup(name))<0){print("Expected a defined word\n");break;}
                if(same(p,"accelerate")){if(!accelerate(id))break;}
                else if(same(p,"freeze")){if(freeze(id))await();}
                else {
                    for(int i=dict[id].begin;i<dict[id].end;i++){
                        if(code[i].op==PASS)continue;
                        if(code[i].op==LIT)number(code[i].arg);else print(names[code[i].op]);
                        print(" ");
                    }
                    print("\n");
                }
            }else if(same(p,".s")){
                print("<");number(sp);print("> ");
                for(int i=0;i<sp;i++){number(stack[i]);print(" ");}print("\n");
            }else if(same(p,".")){
                if(!sp)goto error;
                number(stack[--sp]);print("\n");
            }else if(id>=0 && id==frozen){
                if(!native_call(stack,&sp))goto error;
            }else if(id>=0 && id==active){
                if(sp<inputs||sp-inputs>=128)goto error;
                sp-=inputs;
                v=run_hw(inputs?stack[sp]:0,inputs==2?stack[sp+1]:0);
                stack[sp++]=v;
            }else if(id>=0){if(!execute(id,stack,&sp,0))goto error;}
            else if(op>=IF&&op!=STORE&&op!=FETCH&&op!=MFETCH&&op!=MSTORE&&op!=ROLL&&op!=SFETCH&&op!=SSTORE&&op!=CFETCH&&op!=CSTORE){print("Control words require a definition\n");break;}
            else if(op>=0){if(!step(stack,&sp,(struct ins){op,0},0))goto error;}
            else if(parse(p,&v)){if(sp==128)goto error;stack[sp++]=v;}
            else {print("? ");print(p);print("\n");break;}
            continue;
error:      sp=0;print("Stack error, cleared\n");break;
        }
    }
}

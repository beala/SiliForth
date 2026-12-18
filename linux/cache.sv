// Blocking 64 KiB write-back cache. Eight ways, 64 sets, 128 bytes per line.
// The victim is chosen by tree PLRU: seven bits a set, each pointing at the
// half of its subtree that was used less recently.
// A device request asks the Pi to do something with guest memory itself, such
// as copying a disk block into a page. First the page's 32 lines are walked:
// op 1 (the Pi will write the page) forgets them, op 2 (the Pi will read it)
// sends the dirty ones home. Then one command goes out and its reply returns.
// The bus master holds addr and strobes until ready. A replacement request
// bundles the dirty victim and the read so it costs one round trip.
module cache(
    input wire clk,reset,valid,we, input wire [3:0] mask,
    input wire [31:0] addr,wdata, output wire ready,output wire [31:0] rdata,
    input wire tx, input wire [7:0] ch, output wire tx_ack,
    output reg rx_valid, output reg [7:0] rx, input wire pop,
    output reg [23:0] serial, output reg [63:0] command,
    output reg start, input wire [4:0] victim_index, output wire [31:0] victim_data,
    input wire incoming, input wire [23:0] number, input wire [2:0] part,
    input wire [31:0] hint, input wire [255:0] chunk,
    input wire dev, input wire [3:0] dev_op, input wire [14:0] dev_page,
    input wire [31:0] dev_arg, output wire dev_ack, output reg [31:0] dev_reply
);
    localparam CLEAR=0,IDLE=1,LOOK=2,ACCESS=3,DONE=4,WAITING=5,
               INSTALL=6,RETRY=7,UART=8,SENT=9,PREFETCH=10,COPY=11,
               SCAN=12,PICK=13,ACT=14,SEND=15,REPLY=16,FINISH=17;
    reg [4:0] state;
    reg [5:0] sweep;
    // While a page is walked the cache looks at its lines, not at the bus.
    reg walking, found, soiled;
    reg [4:0] step;
    wire [31:0] a=walking ? {5'b01000,dev_page,step,7'b0} : addr;
    wire [5:0] index=a[12:7];
    wire [13:0] tag=a[26:13];
    reg [2:0] way;
    (* ram_style = "distributed" *) reg [6:0] tree[0:63];
    reg [6:0] order;
    wire [1:0] half={order[0],order[0] ? order[2] : order[1]};
    wire [2:0] repl={half,order[3+half]};
    // The same bits after a use of way: every node on its path points away.
    reg [6:0] used;
    always @* begin
        used=order;
        used[0]=!way[2];
        used[1+way[2]]=!way[1];
        used[3+way[2:1]]=!way[0];
    end

    // An entry is valid, dirty, tag.
    reg [15:0] entry[0:7];
    wire [7:0] hits, stains;
    for(genvar w=0;w<8;w=w+1) begin
        assign stains[w]=hits[w] && entry[w][14];
        (* ram_style = "distributed" *) reg [15:0] directory[0:63];
        assign hits[w]=entry[w][15] && entry[w][13:0]==tag;
        always @(posedge clk) begin
            entry[w]<=directory[index];
            if(state==CLEAR) directory[sweep]<=0;
            else if(state==ACT && found && dev_op==1 && way==w)
                directory[index]<=0;
            else if(state==ACCESS && way==w && we)
                directory[index]<={2'b11,tag};
            else if(state==RETRY && way==w)
                directory[index]<={2'b10,tag};
        end
    end
    reg [3:0] seen;
    // A certificate describes Pi backing RAM only. Dirty copies stay in
    // the directory until eviction, which invalidates the certificate.
    // It covers 128 lines, whatever the shape of the cache.
    reg [127:0] zeros;
    reg [12:0] region;
    reg certified, clearing;
    wire predicted=certified && region==a[26:14] && zeros[a[13:7]];
    reg [255:0] block;
    reg [4:0] cursor;
    reg [31:0] ram[0:16383];
    reg [31:0] q;
`ifdef PAGE_ROWS
    // A page record has hint[31:28]=15 and its own 20-bit line address.
    // Stage zero carries the normal critical line, with bit 28 set.
    localparam PAGE_WAIT=18, PAGE_COPY=19;
    wire page_valid;
    wire [31:0] page_data;
    reg page_active;
    // Synchronous RAM read looks ahead by one word while installing.
    wire [4:0] page_offset=state==PAGE_COPY ? cursor+1'b1 : 5'b0;
    wire page_clear=reset || start || (state==IDLE && dev);
    page_buffer pages(.clk(clk),.clear(page_clear),
        .take(incoming && number==serial && hint[31:28]==15 &&
              !part[2] && hint[19:5]==command[26:12]),
        .line(hint[4:0]),.part(part[1:0]),.chunk(chunk),
        .wanted(a[11:7]),.offset(page_offset),.valid(page_valid),.data(page_data));
    wire page_copy=state==PAGE_COPY;
`else
    wire page_copy=0;
    wire [31:0] page_data=0;
`endif
    wire [4:0] offset=state==INSTALL || page_copy ? cursor :
        state==WAITING ? victim_index : addr[6:2];
    wire [13:0] location={way,index,offset};
    wire [3:0] enables=state==INSTALL || page_copy ? 4'hf : state==ACCESS && we ? mask : 0;
    wire [31:0] wd=page_copy ? page_data : state==INSTALL ? block[31:0] : wdata;
    always @(posedge clk) begin
        q<=ram[location];
        for(integer b=0;b<4;b=b+1)
            if(enables[b]) ram[location][8*b+:8]<=wd[8*b+:8];
        order<=tree[index];
        if(state==CLEAR) tree[sweep]<=0;
        else if(state==ACCESS) tree[index]<=used;
    end
    assign victim_data=q;
    assign ready=state==DONE;
    assign rdata=q;
    assign tx_ack=state==SENT;
    assign dev_ack=state==FINISH;
    reg [19:0] poll;
    reg listening;
    // Poll replies repeat the same count + up to fifteen keystrokes
    // in each numbered part. Drain them locally at the guest's pace.
    reg [3:0] queued;
    reg [111:0] backlog;
    wire accept=incoming && serial==number;
    // A demand response names the next speculative line. All four parts
    // for each stream position share its sequence and the following hint.
    reg [2:0] depth;
    reg [20:0] next_line, following;
    reg [3:0] received;
    reg [255:0] ahead[0:3];
    reg [12:0] timeout_pf;
    reg [1:0] copy_part;
    reg copying;
    wire [2:0] stage=hint[31:29];
    wire demand=accept && stage==0;
    wire eligible=next_line=={1'b1,a[26:7]} && depth!=7;
`ifdef PAGE_ROWS
    // A dirty eviction, UART exchange or device transfer changes sequence.
    // Drop the page before a new sequence could make its snapshot stale.
    always @(posedge clk) begin
        if(page_clear || (state==PAGE_WAIT && !page_valid && timeout_pf==4095))
            page_active<=0;
        else if(state==WAITING && demand && hint[28]) page_active<=1;
    end
`endif
    always @(posedge clk) begin
        start<=0;
        if(accept && !hint[28] && stage!=0 && stage==depth+1'b1 && !part[2]) begin
            ahead[part[1:0]]<=chunk;
            received[part[1:0]]<=1;
            following<=hint[20:0];
        end
        if(reset) begin
            state<=CLEAR;
            sweep<=0;
            certified<=0;
            received<=0;
            depth<=0;
            next_line<=0;
            copying<=0;
            rx_valid<=0;
            queued<=0;
            rx<=0;
            walking<=0;
            serial<=0;
            poll<=0;
            listening<=0;
        end else begin
            if(pop) begin
                if(queued!=0) begin
                    rx<=backlog[7:0];
                    backlog<=backlog>>8;
                    queued<=queued-1;
                end else begin
                    rx_valid<=0;
                    poll<=20'h80000;
                end
            end
            if(!poll[19]) poll<=poll+1;
            case(state)
                CLEAR: begin
                    sweep<=sweep+1;
                    if(sweep==63) state<=IDLE;
                end
                IDLE: if(valid) state<=LOOK;
                else if(dev) begin
                    // Nothing fetched ahead may outlive a change made by the Pi.
                    received<=0;
                    next_line<=0;
                    depth<=0;
                    copying<=0;
                    step<=0;
                    if(dev_op==1) certified<=0;
                    walking<=dev_op==1 || dev_op==2;
                    state<=dev_op==1 || dev_op==2 ? SCAN : SEND;
                end else if(tx || (listening && !rx_valid && poll[19])) begin
                    command<={32'b0,tx ? (32'h40000000|{24'b0,ch}) : 32'h20000000};
                    received<=0;
                    next_line<=0;
                    depth<=0;
                    serial<=serial+1;
                    start<=1;
                    state<=UART;
                    if(tx) listening<=1;
                end
                LOOK: if(|hits) begin
                    way<=hits[0]?0:hits[1]?1:hits[2]?2:hits[3]?3:hits[4]?4:hits[5]?5:hits[6]?6:7;
                    state<=ACCESS;
                end else begin
                    copying<=0;
                    way<=repl;
                    if(predicted && !entry[repl][14]) begin
                        block<=0;
                        cursor<=0;
                        clearing<=1;
                        state<=INSTALL;
`ifdef PAGE_ROWS
                    end else if(page_active && a[26:12]==command[26:12] && !entry[repl][14]) begin
                        timeout_pf<=0;
                        state<=PAGE_WAIT;
`endif
                    end else if(eligible && !entry[repl][14]) begin
                        timeout_pf<=0;
                        state<=PREFETCH;
                    end else begin
                        received<=0;
                        next_line<=0;
                        depth<=0;
                        if(entry[repl][14]) certified<=0;
                        command<={5'b0,entry[repl][13:0],index,7'b0,
                                  entry[repl][14],4'b0,a[26:7],4'b0,depth};
                        serial<=serial+1;
                        start<=1;
                        seen<=0;
                        state<=WAITING;
                    end
                end
`ifdef PAGE_ROWS
                PAGE_WAIT: begin
                    timeout_pf<=timeout_pf+1;
                    if(page_valid) begin
                        cursor<=0;
                        state<=PAGE_COPY;
                    end else if(timeout_pf==4095) state<=LOOK;
                end
                PAGE_COPY: begin
                    cursor<=cursor+1'b1;
                    if(cursor==31) state<=RETRY;
                end
`endif
                PREFETCH: begin
                    timeout_pf<=timeout_pf+1;
                    if(&received) begin
                        copy_part<=0;
                        copying<=1;
                        clearing<=0;
                        state<=COPY;
                    end else if(timeout_pf==6399) begin
                        // Nothing has touched the victim. Retry as a demand.
                        next_line<=0;
                        state<=LOOK;
                    end
                end
                COPY: begin
                    block<=ahead[copy_part];
                    cursor<={copy_part,3'b0};
                    if(copy_part==3) begin
                        depth<=depth+1;
                        next_line<=following;
                        received<=0;
                    end
                    state<=INSTALL;
                end
                WAITING: if(demand && part==4) begin
                    next_line<=hint[20:0];
                    zeros<=chunk[127:0];
                    region<=a[26:14];
                    certified<=1;
                    block<=0;
                    cursor<=0;
                    clearing<=1;
                    state<=INSTALL;
                end else if(demand && !part[2] && !seen[part[1:0]]) begin
                    next_line<=hint[20:0];
                    clearing<=0;
                    block<=chunk;
                    cursor<={part[1:0],3'b0};
                    seen[part[1:0]]<=1;
                    state<=INSTALL;
                end
                INSTALL: begin
                    block<=block>>32;
                    cursor<=cursor+1;
                    if(clearing) begin
                        if(cursor==31) state<=RETRY;
                    end else if(cursor[2:0]==7) begin
                        if(copying) begin
                            copy_part<=copy_part+1;
                            state<=copy_part==3 ? RETRY : COPY;
                        end else state<=(&seen) ? RETRY : WAITING;
                    end
                end
                RETRY: if(!walking) state<=ACCESS;
                else if(step==31) state<=SEND;
                else begin
                    step<=step+1;
                    state<=SCAN;
                end
                // The directory entry for this step arrives during SCAN.
                SCAN: state<=PICK;
                PICK: begin
                    way<=hits[0]?0:hits[1]?1:hits[2]?2:hits[3]?3:hits[4]?4:hits[5]?5:hits[6]?6:7;
                    found<=|hits;
                    soiled<=|stains;
                    state<=ACT;
                end
                ACT: if(found && soiled && dev_op==2) begin
                    // Send the line home and fetch it again as a clean one.
                    command<={5'b0,tag,index,7'b0,1'b1,4'b0,a[26:7],7'b0};
                    serial<=serial+1;
                    start<=1;
                    seen<=0;
                    state<=WAITING;
                end else if(step==31) state<=SEND;
                else begin
                    step<=step+1;
                    state<=SCAN;
                end
                SEND: begin
                    walking<=0;
                    command<={dev_arg,4'h1,dev_op,9'b0,dev_page};
                    received<=0;
                    next_line<=0;
                    depth<=0;
                    serial<=serial+1;
                    start<=1;
                    state<=REPLY;
                end
                REPLY: if(demand && !part[2]) begin
                    dev_reply<=chunk[31:0];
                    state<=FINISH;
                end
                FINISH: state<=IDLE;
                ACCESS: state<=DONE;
                DONE,SENT: state<=IDLE;
                UART: if(demand && !part[2]) begin
                    if(command[30]) state<=SENT;
                    else begin
                        poll<=0;
                        rx<=chunk[15:8];
                        backlog<=chunk[127:16];
                        queued<=chunk[3:0]-1;
                        rx_valid<=chunk[3:0]!=0;
                        state<=IDLE;
                    end
                end
                default: state<=CLEAR;
            endcase
        end
    end
endmodule

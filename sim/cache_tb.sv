`timescale 1ns/1ps
module cache_tb;
    reg clk=0,fast=0,reset=1,valid=0,we=0,tx=0,pop=0,din=0;
    reg [3:0] mask=15;
    reg [31:0] addr,wdata;
    reg [7:0] ch;
    wire [7:0] rx;
    wire ready,start,rx_valid,tx_ack,incoming;
    wire [23:0] serial,number;
    wire [2:0] part;
    reg [31:0] meta=0; wire [31:0] hint; wire [255:0] chunk; wire [127:0] data;
    wire [63:0] command;
    wire [31:0] rdata,victim_data;
    wire [4:0] victim_index;
    reg [4:0] line=0;
    reg dev=0; reg [3:0] dev_op=0; reg [14:0] dev_page=0; reg [31:0] dev_arg=0;
    wire dev_ack; wire [31:0] dev_reply;
    integer pushes=0, asked=0;
    task automatic device(input [3:0] op,input [14:0] page,input [31:0] arg,input [31:0] want);
        begin
            @(negedge clk);dev_op=op;dev_page=page;dev_arg=arg;dev=1;
            wait(dev_ack);#1;
            if(dev_reply!==want)$fatal(1,"device reply %h",dev_reply);
            @(negedge clk);dev=0;
            repeat(25) @(posedge clk);
        end
    endtask
    always #12.5 clk=~clk;
    always #3.125 fast=~fast;
    cache dut(.*);
    wire [47:0] diag=48'h12345; wire took;
    pack sender(.*, .sclk(fast));
    unpack receiver(.*);
    function automatic [31:0] crc(input [319:0] v,input integer n);
        reg [31:0] x;
        begin
            x='1;
            for(integer i=0;i<n;i=i+1)x=(x>>1)^((x[0]^v[i])?32'hedb88320:0);
            crc=~x;
        end
    endfunction
    task automatic pulse(input integer gap,input integer pixels);
        begin
            din=0; #(17.143*gap);
            din=1; #(17.143*pixels);
        end
    endtask
    task automatic respond(input [2:0] i,input [255:0] body,input bad);
        reg [351:0] packet;
        begin
            packet[319:0]={body,meta,serial,5'b10101,i};
            packet[351:320]=crc(packet[319:0],320)^bad;
            pulse(4,i[0]?24:16);
            for(integer j=0;j<88;j=j+1) pulse(2+2*(packet[4*j+:2]^{2{i[0]}}),2+2*(packet[4*j+2+:2]^{2{i[0]}}));
            din=0; #400;
        end
    endtask
    reg [31:0] stored[0:31];
    integer misses=0;
    always @(posedge start) begin
        misses=misses+1;
        #50000;
        line=16; #200;
        if(data!=={crc({command,serial,8'hb0},96),command,serial,8'hb0}) $fatal(1,"header %h",data);
        if(command[31:28]==1) begin
            // A device request: answer with its own fields.
            asked=asked+1;
            respond(0,{96'b0,command[63:32]^{command[27:24],13'b0,command[14:0]}},0);
        end else if(command[31] && command[26:7]=={command[58:45],command[44:39]}) begin
            // A line sent home during a walk and fetched again.
            pushes=pushes+1;
            for(integer i=0;i<16;i=i+1) begin
                line=i; #200;
                stored[i*2]=data[63:32]; stored[i*2+1]=data[95:64];
            end
            respond(1,0,1);
            for(integer i=3;i>=0;i=i-1)
                respond(i,{stored[i*8+7],stored[i*8+6],stored[i*8+5],stored[i*8+4],stored[i*8+3],stored[i*8+2],stored[i*8+1],stored[i*8+0]},0);
        end else if(command[31]) begin
            if(command[63:32]!==0 && command[63:32]!=='h20080)$fatal;
            if(dut.certified)$fatal(1,"dirty eviction retained stale bitmap");
            for(integer i=0;i<16;i=i+1) begin
                line=i; #200;
                if(data[31:0]!=={serial,3'b101,i[4:0]} || crc(data[95:0],96)!==data[127:96])$fatal;
                stored[i*2]=data[63:32]; stored[i*2+1]=data[95:64];
            end
            for(integer i=0;i<32;i=i+1) begin
                if(command[63:32]=='h20080) begin
                    if(stored[i] !== (i==31 ? 32'h00ef0000 : 0))$fatal;
                end else if(stored[i] !== (i==6 ? 32'hd0ab0006 : 32'hd0000000+i))$fatal(1,"evict %d %h",i,stored[i]);
            end
        end
        if(command[31:28]==1 || (command[31] && command[26:7]=={command[58:45],command[44:39]})) begin
        end else if(command[26:7]=='h800) begin
            // Demand 0x40040000 predicts 0x40040100. Only checked
            // stage-one fragments are allowed to supply the next miss.
            meta='h100802;
            for(integer i=0;i<4;i++)respond(i,0,0);
            meta='h20100803;
            respond(0,0,1);
            for(integer i=3;i>=0;i--)respond(i,{8{32'h12340000+i}},0);
            meta=0;
        end else if(command[26:7]=='h803) begin
            if(command[2:0]!=1)$fatal(1,"missing depth");
            for(integer i=0;i<4;i++)respond(i,{8{32'hfedcba98}},0);
        end else if(command[30]||command[29]) respond(0,128'h727102,0);
        else if(command[26:0]=='h20000 && !command[31]) respond(4,7,0);
        else begin
            respond(1,0,1);
            for(integer i=3;i>=0;i=i-1) begin
                respond(i,{stored[i*8+7],stored[i*8+6],stored[i*8+5],stored[i*8+4],stored[i*8+3],stored[i*8+2],stored[i*8+1],stored[i*8+0]},0);
            end
        end
    end
    task automatic bus(input [31:0] a,input wr,input [31:0] value);
        begin
            @(negedge clk);valid=1;addr=a;we=wr;mask=4'b0100;wdata=value;
            wait(ready);#1;if(!wr && rdata!==value)$fatal(1,"read %x got %x",a,rdata);
            @(negedge clk);valid=0;we=0;
            repeat(25) @(posedge clk);
        end
    endtask
    initial begin
        for(integer i=0;i<32;i=i+1)stored[i]=32'hd0000000+i;
        #250 reset=0;
        bus('h40000018,0,'hd0000006);
        bus('h40000018,1,'h00ab0000);
        bus('h40000018,0,'hd0ab0006);
        // Eight more lines of the same set push the first one out.
        for(integer i=1;i<=8;i=i+1)bus('h40000000+8192*i,0,'hd0000000);
        bus('h40000018,0,'hd0ab0006);
        if(misses!=10)$fatal;
        bus('h40020000,0,0);
        bus('h400200fc,0,0);
        bus('h40020100,0,0);
        if(misses!=11)$fatal;
        bus('h40020180,0,'hd0000000);
        if(misses!=12)$fatal;
        // A speculative zero becomes dirty, is evicted, then must be refetched.
        bus('h400200fc,1,'h00ef0000);
        for(integer i=1;i<=8;i=i+1)bus('h40020080+8192*i,0,i==8 ? 0 : 'hd0000000);
        bus('h400200fc,0,'h00ef0000);
        if(misses!=21)$fatal;
        bus('h40040000,0,0);
        bus('h40040100,0,'h12340000);
        bus('h4004017c,0,'h12340003);
        if(misses!=22)$fatal;
        // Missing second prediction must fall back to a fresh demand.
        bus('h40040180,0,'hfedcba98);
        if(misses!=23)$fatal;
        // Device requests. A page the Pi will read: its dirty line goes home
        // first and stays cached. A page the Pi will write: its lines are
        // forgotten, dirty or not, and nothing is sent for them.
        bus('h40300010,0,0);
        bus('h40300010,1,'h00770000);
        bus('h40300f80,0,0);
        device(2,'h300,'h1234,'h1234^{4'd2,13'b0,15'h300});
        if(pushes!=1 || asked!=1)$fatal(1,"clean walk %0d %0d",pushes,asked);
        if(stored[4]!=='h00770000)$fatal(1,"line sent home %h",stored[4]);
        bus('h40300010,0,'h00770000);
        bus('h40300f80,0,0);
        if(misses!=27)$fatal(1,"clean walk kept %0d",misses);
        bus('h40300010,1,'h00990000);
        device(1,'h300,'h77,'h77^{4'd1,13'b0,15'h300});
        if(pushes!=1 || asked!=2)$fatal(1,"drop walk %0d %0d",pushes,asked);
        bus('h40300010,0,'h00770000);
        if(misses!=29)$fatal(1,"drop walk refetched %0d",misses);
        device(3,0,5,5^{4'd3,13'b0,15'h0});
        if(misses!=30)$fatal(1,"plain request %0d",misses);
        tx=1;ch="Q";wait(tx_ack);@(negedge clk);tx=0;
        wait(rx_valid);if(rx!="q")$fatal;
        @(negedge clk);pop=1;@(negedge clk);pop=0;
        if(!rx_valid || rx!="r")$fatal;
        $display("PASS cache miss, PWM refill, masked write, dirty replacement, reload, compressed zero, prefetch, nonzero stream and timeout, page walks, device requests, UART");
        $finish;
    end
    initial #20000000 $fatal(1,"timeout state=%d serial=%d",dut.state,serial);
endmodule

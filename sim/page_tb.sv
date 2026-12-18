`timescale 1ns/1ps
module page_tb;
    reg clk=0,reset=1,valid=0,we=0,incoming=0,dev=0,tx=0;
    reg [31:0] addr=0,hint=0;
    reg [23:0] number;
    reg [2:0] part;
    reg [255:0] chunk;
    wire [23:0] serial;
    wire [31:0] rdata;
    wire [63:0] command;
    wire ready,start,dev_ack,tx_ack;
    cache dut(.clk(clk),.reset(reset),.addr(addr),.valid(valid),.ready(ready),
        .we(we),.wdata(32'hface),.mask(4'hf),.rdata(rdata),.incoming(incoming),
        .number(number),.hint(hint),.part(part),.chunk(chunk),.serial(serial),
        .start(start),.command(command),.victim_index(5'b0),.dev(dev),.dev_page(15'b0),
        .dev_op(4'd1),.dev_arg(32'b0),.dev_ack(dev_ack),.tx(tx),.tx_ack(tx_ack),.ch(8'b0),.pop(1'b0));
    always #12.5 clk=~clk;
    task automatic issue(input integer line,input integer word_no);
        @(negedge clk);addr=32'h40000000+128*line+4*word_no;valid=1;
    endtask
    task automatic send(input [23:0] seq,input [31:0] meta,input integer base,input integer skip);
        for(integer p=0;p<4;p++) begin
            @(negedge clk);number=seq;part=p;hint=meta;
            for(integer k=0;k<8;k++)chunk[k*32+:32]=base+p*8+k;
            incoming=p!=skip;
            @(negedge clk);incoming=0;
            repeat(14)@(negedge clk);
        end
    endtask
    task automatic finish(input integer value);
        wait(ready);#1;
        if(rdata!==value)$fatal(1,"at %h read %h expected %h",addr,rdata,value);
        @(negedge clk);valid=0;repeat(2)@(negedge clk);
    endtask
    task automatic demand(input integer line,input integer base);
        issue(line,0);
        wait(start);
        fork
            send(serial,32'h10000000,base,-1);
            finish(base);
        join
    endtask
    initial begin
        repeat(3)@(negedge clk);reset=0;
        demand(0,100);
        send(serial,32'hf000001f,3100,-1);
        send(serial,32'hf0000002,200,2); // no valid partial line
        send(serial-1,32'hf0000002,999,-1);
        send(serial,32'hf0000022,999,-1); // wrong page
        if(dut.pages.present!==32'h80000000)$fatal(1,"validity");
        issue(31,31);finish(3131);
        if(serial!=1)$fatal(1,"unexpected refill");
        for(integer k=0;k<32;k++)begin issue(31,k);finish(3100+k);end
        issue(1,7);
        fork send(serial,32'hf0000001,1200,-1);finish(1207);join
        if(serial!=1)$fatal(1,"early timeout");
        demand(2,2200); // damaged line times out and falls back
        if(serial!=2)$fatal(1,"no timeout");
        send(serial,32'hf0000003,300,-1);
        @(negedge clk);dev=1;
        wait(start);fork send(serial,0,0,-1);begin wait(dev_ack);@(negedge clk);dev=0;end join
        repeat(5)@(negedge clk);
        demand(3,3300); // DMA invalidated both cache and page
        send(serial,32'hf0000004,400,-1);
        @(negedge clk);tx=1;
        wait(start);fork send(serial,0,0,-1);begin wait(tx_ack);@(negedge clk);tx=0;end join
        repeat(5)@(negedge clk);
        demand(4,4400);
        // Fill all ways of set 5 with dirty lines from different pages.
        for(integer w=1;w<=8;w++)begin
            we=1;issue(64*w+5,0);wait(start);
            fork send(serial,0,800,-1);begin wait(ready);@(negedge clk);valid=0;we=0;end join
        end
        demand(6,600);
        send(serial,32'hf0000005,500,-1);
        issue(5,0);wait(start);
        if(command[31]!==1 || command[44:39]!==6'd5)$fatal(1,"lost dirty victim");
        fork send(serial,0,550,-1);finish(550);join
        $display("PASS page buffer, reordering, partial, stale, fallback, DMA, UART and dirty victim");
        $finish;
    end
    initial #2000000 $fatal(1,"timeout state=%d serial=%d",dut.state,serial);
endmodule

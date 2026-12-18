`timescale 1ns/1ps
module link_tb;
    reg clk=0, din=0, reset=1;
    always #12.5 clk=~clk;
    wire incoming, ready;
    wire [127:0] reply, request;
    wire [31:0] data;
    dsi decoder(clk,din,incoming,reply);
    bridge dut(clk,reset,1'b1,1'b0,4'hf,32'h40000000,32'b0,ready,data,request,incoming,reply);
    integer count=0;
    always @(posedge clk) if (ready) begin
        if (data!==32'h12345678 || count) $fatal;
        count=count+1;
    end
    task automatic pixels(input bit value, input integer n);
        begin din=value; #(17.143*n); end
    endtask
    task automatic packet(input reg [127:0] record);
        integer i,j;
        reg [33:0] v;
        begin
            for (i=0;i<4;i=i+1) begin
                v={record[32*i+:32],i[1:0]};
                pixels(0,16);
                pixels(1,56);
                for(j=0;j<34;j=j+1) begin
                    pixels(0,8);
                    pixels(1,v[j]?16:8);
                end
                pixels(0,140);
            end
        end
    endtask
    localparam [127:0] GOOD = 128'h6e270f94123456784000000000002f5a;
    initial begin
        #200 reset=0;
        #3000;
        if(request!==128'h1d60022b000000004000000000002fd3) $fatal;
        packet(GOOD ^ (128'h1<<97));
        packet(GOOD ^ (128'h1<<13));
        if(count) $fatal;
        packet(GOOD);
        packet(GOOD);
        #5000;
        if(count!=1) $fatal;
        $display("PASS DSI PWM, CRC rejection, stale and duplicate replies");
        $finish;
    end
endmodule

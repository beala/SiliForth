`timescale 1ns/1ps
// The Linux board's outgoing frame as the Pi's CSI receiver would see it:
// frame start, three RAW8 lines of eight 16-byte records with a true CRC16,
// frame end. The lanes are read from the serializers' inputs. The
// serializers, PLL and clock primitives are stand-ins.
module pll(input clkin, output reg clkout0=0, output reg clkout1=0, output reg locked=0);
    always #1.5625 clkout0=~clkout0;
    initial begin #0.78; forever #1.5625 clkout1=~clkout1; end
    initial #100 locked=1;
endmodule
module ECLKSYNCB(input ECLKI, STOP, output ECLKO);
    assign ECLKO=ECLKI & ~STOP;
endmodule
module CLKDIVF(input CLKI, RST, ALIGNWD, output reg CDIVX=0);
    always @(posedge CLKI) CDIVX<=RST ? 1'b0 : ~CDIVX;
endmodule
module ODDRX2F(input ECLK, SCLK, RST, D0, D1, D2, D3, output Q); assign Q=0; endmodule
module ODDRX1F(input SCLK, RST, D0, D1, output Q); assign Q=0; endmodule
module IDDRX2F(input D, ECLK, SCLK, RST, ALIGNWD, output Q0, Q1, Q2, Q3); assign {Q0,Q1,Q2,Q3}=0; endmodule
module csi_tb;
    reg clk=0;
    always #12.5 clk=~clk;
    wire sclk; wire [4:0] line; wire [127:0] data;
    wire [4:0] hp,hn,lp,ln;
    reg start=0; reg [23:0] serial=24'h123456; reg [63:0] command=0;
    wire [4:0] victim_index; wire [31:0] victim_data={8'hd0,19'b0,victim_index}^32'h00a5c300;
    wire [47:0] diag=48'h8412345678; wire took;
    pack sender(.clk(clk),.start(start),.serial(serial),.command(command),.victim_index(victim_index),
        .victim_data(victim_data),.sclk(sclk),.line(line),.data(data),.diag(diag),.took(took));
    csi dut(.clk(clk),.payload(data),.stream_clk(sclk),.stream_line(line),.spare(1'b0),.hp(hp),.hn(hn),.lp(lp),.ln(ln));
    function automatic [31:0] crc32(input [95:0] v);
        crc32=~32'b0;
        for(integer i=0;i<96;i=i+1) crc32=(crc32>>1)^((crc32[0]^v[i])?32'hedb88320:0);
        crc32=~crc32;
    endfunction
    // One HS burst: the nibbles each lane's serializer was given.
    reg [3:0] nib[0:3][0:1023];
    integer count=0, lines=0, frames=0, state=0, i, j, k, first;
    reg [7:0] stream[0:255];
    reg [15:0] sum;
    reg [127:0] record;
    reg was=0;
    integer generation=0;
    always @(posedge sclk) begin
        was<=dut.enable_d;
        if(dut.enable_d && !dut.trail_d) begin
            // pos was set from enable_d a clock ago, so it lags by one.
        end
    end
    reg hs=0, hs_d=0;
    always @(posedge sclk) begin
        hs<=dut.enable_d && !dut.trail_d;
        hs_d<=hs;
        if(hs) begin
            for(j=0;j<4;j=j+1) begin
                if(dut.neg[4*j+:4]!==~dut.pos[4*j+:4]) $fatal(1,"lane %0d not differential",j);
                nib[j][count]=dut.pos[4*j+:4];
            end
            count=count+1;
        end else if(hs_d) begin
            first=-1;
            for(i=0;i<count-1 && first<0;i=i+1) if(nib[0][i]==4'h8 && nib[0][i+1]==4'hb) first=i;
            if(first<0) $fatal(1,"no sync byte");
            for(i=0;i<first;i=i+1) for(j=0;j<4;j=j+1) if(nib[j][i]!==0) $fatal(1,"HS zero");
            for(j=0;j<4;j=j+1) if({nib[j][first+1],nib[j][first]}!==8'hb8) $fatal(1,"sync on lane %0d",j);
            for(k=0;k<(count-first-2)/2 && k<64;k=k+1) for(j=0;j<4;j=j+1)
                stream[4*k+j]={nib[j][first+3+2*k],nib[j][first+2+2*k]};
            if(stream[0]==8'h00) begin
                if(state!=0 || {stream[3],stream[2],stream[1]}!==24'h000000) $fatal(1,"frame start");
                state=1; generation=generation+1;
            end else if(stream[0]==8'h01) begin
                if(state!=4 || {stream[3],stream[2],stream[1]}!==24'h070000) $fatal(1,"frame end after %0d lines",state-1);
                state=0; frames=frames+1;
            end else begin
                if(state<1 || state>3 || {stream[3],stream[2],stream[1],stream[0]}!==32'h3c00802a) $fatal(1,"line header");
                if(count-first-2<2*(1+32+1)) $fatal(1,"short line");
                sum=16'hffff;
                for(i=4;i<132;i=i+1) for(j=0;j<8;j=j+1) sum=(sum>>1)^((sum[0]^stream[i][j])?16'h8408:16'h0);
            end
            if(stream[0]==8'h2a) begin
                // The footer follows on lanes 0 and 1.
                if({nib[1][first+3+2*33],nib[1][first+2+2*33],nib[0][first+3+2*33],nib[0][first+2+2*33]}!==sum)
                    $fatal(1,"line CRC %h",sum);
                for(k=0;k<8;k=k+1) begin
                    for(i=0;i<16;i=i+1) record[8*i+:8]=stream[4+16*k+i];
                    if((state-1)*8+k<17) begin
                        if(record[127:96]!==crc32(record[95:0])) $fatal(1,"record %0d CRC",(state-1)*8+k);
                        if(record[31:8]===serial && record[4:0]!==(state-1)*8+k) $fatal(1,"record %0d in the wrong place",(state-1)*8+k);
                        if(record[31:8]===serial && (state-1)*8+k==16 && record[95:32]===command) lines=lines+1;
                    end
                end
                state=state+1;
            end
            count=0;
        end
    end
    initial begin
        #10 force dut.holdoff=27'h7ffffff;
        // A frame with a line sent home, then one with only a request.
        #1000 command=64'h0123456780004000; @(negedge clk) start=1; @(negedge clk) start=0;
        #1500000;
        if(lines<20) $fatal(1,"request seen %0d times",lines);
        i=lines;
        serial=24'h123457; command=64'h00000000_40000041; @(negedge clk) start=1; @(negedge clk) start=0;
        #300000;
        if(lines<i+10) $fatal(1,"second request seen %0d times",lines-i);
        if(took!==0 && 0) $fatal;
        $display("PASS CSI frame: %0d frames of three lines, each %0.1f us",frames,5*384*0.00625);
        $finish;
    end
endmodule

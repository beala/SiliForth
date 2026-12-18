// Four-lane RAW8. Every line carries the same 16-byte message followed by
// its CRC16 and zero padding, giving a zero CSI payload CRC by construction.
// The Linux board instead fills each 128-byte line with eight 16-byte
// records and a true CRC16, so its 17 records make a frame of three lines.
module csi(input wire clk, input wire [127:0] payload,
`ifdef LINUX_BOARD
           // payload must be record stream_line three clocks after it is asked.
           output wire stream_clk,output wire [4:0] stream_line,
           // An unconnected pin. See hold below.
           input wire spare,
`endif
           output wire [4:0] hp,hn,lp,ln);
    wire fast, shifted, locked, sclk;
`ifdef LINUX_BOARD
    // The divider and every serializer must leave reset on the same edge
    // clock cycle, or a lane can start a bit pair out of step with the rest
    // and the Pi sees no frames until the next load. So the edge clock is
    // stopped, reset is released while nothing is clock_on, and the clock
    // is started again.
    wire fast_raw;
    pll gen(.clkin(clk),.clkout0(fast_raw),.clkout1(shifted),.locked(locked));
    reg halt=1, reset=1;
    reg [7:0] order=0;
    always @(posedge clk)
        if(!locked) begin order<=0; halt<=1; reset<=1; end
        else begin
            if(!order[7]) order<=order+1'b1;
            if(order==40) reset<=0;
            if(order==80) halt<=0;
        end
    ECLKSYNCB start(.ECLKI(fast_raw),.STOP(halt),.ECLKO(fast));
`else
    pll gen(.clkin(clk),.clkout0(fast),.clkout1(shifted),.locked(locked));
    wire reset=!locked;
`endif
    CLKDIVF div(.CLKI(fast),.RST(reset),.ALIGNWD(1'b0),.CDIVX(sclk));
`ifdef LINUX_BOARD
    // nextpnr pairs each clock divider with the edge clock of the same
    // number, and both links would be number 0 in their banks. This unused
    // input puts our edge clock on bank 7 as well, so that the display
    // link's clock becomes number 1 there and gets the other divider.
    wire [3:0] held;
    (* keep *) IDDRX2F hold(.D(spare),.ECLK(fast),.SCLK(sclk),.RST(reset),.ALIGNWD(1'b0),
        .Q0(held[0]),.Q1(held[1]),.Q2(held[2]),.Q3(held[3]));
`endif
    reg [17:0] startup=0;
    reg [26:0] holdoff=0;
    always @(posedge clk) if (!holdoff[26]) holdoff <= holdoff+1;
    always @(posedge sclk)
        if (!locked || !holdoff[26]) startup <= 0;
        else if (!startup[17]) startup <= startup+1;
    wire run = startup[17];
    assign lp[4] = startup < 65536;
    assign ln[4] = startup < 66048;
    wire clock_on = startup > 66560;
    ODDRX1F cp(.SCLK(shifted),.RST(1'b0),.D0(clock_on),.D1(1'b0),.Q(hp[4]));
    ODDRX1F cn(.SCLK(shifted),.RST(1'b0),.D0(1'b0),.D1(clock_on),.Q(hn[4]));

    reg [127:0] s1=0, s2=0, saved=0, bits=0;
    reg [15:0] crc;
    reg [7:0] line=0;
`ifdef LINUX_BOARD
    localparam END_LINE=4;
    // RAW8, 128 bytes, CSI header ECC 0x3c. Preserve LP and trail timing.
    localparam [31:0] RAW_HEADER=32'h3c00802a;
    localparam LAST=383, TAIL=337;
    assign stream_clk=sclk;
    reg [4:0] slot=0;
    assign stream_line=slot;
    function automatic [15:0] bytecrc(input [15:0] c,input [7:0] b);
        for(integer i=0;i<8;i=i+1)
            c=(c>>1)^((c[0]^b[i])?16'h8408:16'h0);
        bytecrc=c;
    endfunction
`else
    localparam END_LINE=129;
    localparam [31:0] RAW_HEADER=32'h2404002a;
    localparam LAST=1023, TAIL=785;
`endif
    reg [10:0] t=0;
    reg long_packet=0;
`ifdef LINUX_BOARD
    // The CRC pass runs while t is 32 to 159 and the sending pass while it
    // is 271 to 334, each with its own count from zero. Records are asked
    // for by number: every 16 clocks before the first pass and every 8
    // before the second.
    reg sum_on=0, send_on=0, fine=0;
    reg [6:0] summing=0;
    reg [5:0] sending=0;
    reg [2:0] sub=0;
    wire [1:0] third=line[1:0]-1'b1;
`endif
    // Units of 6.25 ns. One nibble per lane per tick.
    reg enabled=0, trail=0, phase=0;
    reg [31:0] pipeword;
    reg enable_d=0, trail_d=0;
    reg lpp=1,lpn=1;
    assign lp[3:0] = {4{lpp}};
    assign ln[3:0] = {4{lpn}};
    reg [6:0] take=0;
    reg [31:0] header=0;
    // Predecode the next byte slot to keep the large counter comparisons
    // out of the serializer data path.
    always @(posedge sclk) begin
        header <= long_packet ? RAW_HEADER : line==0 ? 0 : 32'h07000001;
        take[0] <= t==267 || t==268;
        take[1] <= t==269 || t==270;
`ifdef LINUX_BOARD
        take[2] <= long_packet && send_on && sending[2:1]==0;
        take[3] <= long_packet && send_on && sending[2:1]==1;
        take[4] <= long_packet && send_on && sending[2:1]==2;
        take[5] <= long_packet && send_on && sending[2:1]==3;
        take[6] <= long_packet && (t==335 || t==336);
`else
        take[2] <= long_packet && (t==271 || t==272);
        take[3] <= long_packet && (t==273 || t==274);
        take[4] <= long_packet && (t==275 || t==276);
        take[5] <= long_packet && (t==277 || t==278);
        take[6] <= long_packet && (t==279 || t==280);
`endif
    end
    wire [31:0] word = ({32{take[0]}} & 32'hb8b8b8b8)
        | ({32{take[1]}} & header)
        | ({32{take[2]}} & saved[31:0])
        | ({32{take[3]}} & saved[63:32])
        | ({32{take[4]}} & saved[95:64])
        | ({32{take[5]}} & saved[127:96])
        | ({32{take[6]}} & {16'b0,crc});
    reg [15:0] pos=0,neg=0;
    integer j;
    always @(posedge sclk) begin
`ifdef LINUX_BOARD
        // Eight records are summed a byte a clock while the lane is in LP,
        // then sent, each asked for in time to arrive.
        if (t==31) begin sum_on <= 1; summing <= 0; end
        else begin
            summing <= summing+1'b1;
            if (summing==127) sum_on <= 0;
        end
        if (t==270) begin send_on <= 1; sending <= 0; end
        else begin
            sending <= sending+1'b1;
            if (sending==63) send_on <= 0;
        end
        if (t==14) fine <= 0;
        if (t==261) fine <= 1;
        if (t==14 || t==261) sub <= 0;
        else if (fine ? t[2:0]==5 : t[3:0]==14) sub <= sub+1'b1;
        slot <= {third,sub};
        if (t==31 || (sum_on && summing[3:0]==15)) bits <= payload;
        else bits <= bits>>8;
        if (t==31) crc <= 16'hffff;
        else if (sum_on) crc <= bytecrc(crc,bits[7:0]);
        if (send_on && sending[2:0]==0) saved <= payload;
`else
        s1 <= payload;
        s2 <= s1;
        if (t==0 && line==0) saved <= s2;
        if (t==34) begin
            bits <= saved;
            crc <= 16'hffff;
        end else if (t>=35 && t<163) begin
            bits <= bits>>1;
            crc <= (crc>>1) ^ ((bits[0]^crc[0]) ? 16'h8408 : 16'h0);
        end
`endif
        if (!run) begin
            t <= 0;
            line <= 0;
        end else if (t==LAST) begin
            t <= 0;
            line <= line==END_LINE ? 0 : line+1;
        end else t <= t+1;
        long_packet <= line!=0 && line!=END_LINE;
        if (t==199) lpp <= 0;
        if (t==217) lpn <= 0;
        if (t==231) enabled <= 1;
        if (long_packet ? t==TAIL : t==271) trail <= 1;
        if (long_packet ? t==TAIL+18 : t==289) begin
            trail <= 0;
            enabled <= 0;
        end
        if (long_packet ? t==TAIL+26 : t==297) begin
            lpp <= 1;
            lpn <= 1;
        end
        pipeword <= word;
        phase <= t[0];
        enable_d <= enabled;
        trail_d <= trail;
        for(j=0;j<4;j=j+1) begin
            pos[j*4+:4] <= !enable_d ? 0 : trail_d ? 4'hf : phase ? pipeword[8*j+4+:4] : pipeword[8*j+:4];
            neg[j*4+:4] <= !enable_d || trail_d ? 0 : phase ? ~pipeword[8*j+4+:4] : ~pipeword[8*j+:4];
        end
    end
    for(genvar i=0;i<4;i=i+1) begin
        ODDRX2F p(.ECLK(fast),.SCLK(sclk),.RST(reset),.Q(hp[i]),
            .D0(pos[i*4]),.D1(pos[i*4+1]),.D2(pos[i*4+2]),.D3(pos[i*4+3]));
        ODDRX2F n(.ECLK(fast),.SCLK(sclk),.RST(reset),.Q(hn[i]),
            .D0(neg[i*4]),.D1(neg[i*4+1]),.D2(neg[i*4+2]),.D3(neg[i*4+3]));
    end
endmodule

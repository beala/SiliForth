// Four-lane RAW8. Every line carries the same 16-byte message followed by
// its CRC16 and zero padding, giving a zero CSI payload CRC by construction.
module csi(input wire clk, input wire [127:0] payload,
`ifdef LINUX_BOARD
           output wire stream_clk,output wire [4:0] stream_line,
`endif
           output wire [4:0] hp,hn,lp,ln);
    wire fast, shifted, locked, sclk;
    pll gen(.clkin(clk),.clkout0(fast),.clkout1(shifted),.locked(locked));
    CLKDIVF div(.CLKI(fast),.RST(!locked),.ALIGNWD(1'b0),.CDIVX(sclk));
    reg [17:0] startup=0;
    reg [26:0] holdoff=0;
    always @(posedge clk) if (!holdoff[26]) holdoff <= holdoff+1;
    always @(posedge sclk)
        if (!locked || !holdoff[26]) startup <= 0;
        else if (!startup[17]) startup <= startup+1;
    wire run = startup[17];
    assign lp[4] = startup < 65536;
    assign ln[4] = startup < 66048;
    wire clocking = startup > 66560;
    ODDRX1F cp(.SCLK(shifted),.RST(1'b0),.D0(clocking),.D1(1'b0),.Q(hp[4]));
    ODDRX1F cn(.SCLK(shifted),.RST(1'b0),.D0(1'b0),.D1(clocking),.Q(hn[4]));

    reg [127:0] s1=0, s2=0, saved=0, bits=0;
    reg [15:0] crc;
    reg [7:0] line=0;
`ifdef LINUX_BOARD
    localparam END_LINE=18;
    // RAW8, 128 bytes, CSI header ECC 0x3c. Preserve LP and trail timing.
    localparam [31:0] RAW_HEADER=32'h3c00802a;
    localparam LAST=383, TAIL=337;
    assign stream_clk=sclk;
    assign stream_line=line[4:0]-1'b1;
`else
    localparam END_LINE=129;
    localparam [31:0] RAW_HEADER=32'h2404002a;
    localparam LAST=1023, TAIL=785;
`endif
    reg [10:0] t=0;
    reg long_packet=0;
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
        take[2] <= long_packet && (t==271 || t==272);
        take[3] <= long_packet && (t==273 || t==274);
        take[4] <= long_packet && (t==275 || t==276);
        take[5] <= long_packet && (t==277 || t==278);
        take[6] <= long_packet && (t==279 || t==280);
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
        s1 <= payload;
        s2 <= s1;
`ifdef LINUX_BOARD
        if (t==32) saved <= s2;
`else
        if (t==0 && line==0) saved <= s2;
`endif
        if (t==34) begin
            bits <= saved;
            crc <= 16'hffff;
        end else if (t>=35 && t<163) begin
            bits <= bits>>1;
            crc <= (crc>>1) ^ ((bits[0]^crc[0]) ? 16'h8408 : 16'h0);
        end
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
        ODDRX2F p(.ECLK(fast),.SCLK(sclk),.RST(!locked),.Q(hp[i]),
            .D0(pos[i*4]),.D1(pos[i*4+1]),.D2(pos[i*4+2]),.D3(pos[i*4+3]));
        ODDRX2F n(.ECLK(fast),.SCLK(sclk),.RST(!locked),.Q(hn[i]),
            .D0(neg[i*4]),.D1(neg[i*4+1]),.D2(neg[i*4+2]),.D3(neg[i*4+3]));
    end
endmodule

module board (
    input wire clk,
`ifdef MIPI
    input wire dsi_n, output wire [4:0] hp,hn,lp,ln,
`endif
    output wire led_green, trx_sw_a, trx_sw_b, rx_sw_a, rx_sw_b,
    output wire m_cs, m_sclk, m_din, mr_cs, mr_sclk, mr_din
);
    // Factory TX standby is a prerequisite. Do not select either SPI device.
    assign {trx_sw_a,trx_sw_b,rx_sw_a,rx_sw_b} = 0;
    assign {m_cs,m_sclk,m_din,mr_cs,mr_sclk,mr_din} = 6'b100100;
    reg [7:0] startup = 0;
    always @(posedge clk) startup <= {startup[6:0],1'b1};
    wire reset = !startup[7];
    wire valid, we, ready, tx;
    wire [7:0] ch;
    wire [3:0] mask;
    wire [31:0] addr,wdata,rdata;
    wire [127:0] request;
    `ifdef MIPI
    wire [127:0] reply;
`else
    reg [127:0] reply = 0;
`endif
    reg [7:0] status = 0;
    always @(posedge clk) if (tx) status <= ch;
    assign led_green = status == 8'h50;
    soc #(.RESET_PC(32'h40000000)) core(
        .clk(clk),.reset(reset),.valid(valid),.we(we),.addr(addr),.wdata(wdata),
        .mask(mask),.ready(ready),.rdata(rdata),.tx(tx),.ch(ch),.rx_valid(1'b0),.rx(8'b0));
`ifdef MIPI
    csi encoder(clk,request,hp,hn,lp,ln);
    wire incoming;
    dsi decoder(clk,~dsi_n,incoming,reply);
`else
    // ER1 diagnostic transport. The reply stays stable until the next scan.
    wire tck,ce,shift,tdi;
    reg [135:0] scan = 0, sample = 0, snapshot = 0;
    reg [127:0] rx = 0;
    reg toggle = 0, accepted = 0;
    always @(negedge tck) begin
        sample <= {status,request};
        snapshot <= sample;
        if (ce && !shift) begin
            scan <= snapshot;
            rx <= 0;
            accepted <= 0;
        end else if (ce && shift) begin
            scan <= scan >> 1;
            rx <= {tdi,rx[127:1]};
            if (!accepted && rx[7:0]==8'h5a) begin
                accepted <= 1;
                reply <= rx;
                toggle <= ~toggle;
            end
        end
    end
    reg [2:0] sync = 0;
    always @(posedge clk) sync <= {sync[1:0],toggle};
    JTAGG tap(.JTCK(tck),.JCE1(ce),.JSHIFT(shift),.JTDI(tdi),.JTDO1(scan[0]),.JTDO2(1'b0));
    wire incoming = sync[2]^sync[1];
`endif
    bridge link(.clk(clk),.reset(reset),.valid(valid),.we(we),.addr(addr),.wdata(wdata),
        .mask(mask),.ready(ready),.rdata(rdata),.request(request),
        .incoming(incoming),.reply(reply));
endmodule

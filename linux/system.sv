module board (
    input wire clk, dsi_n, output wire [4:0] hp,hn,lp,ln,
    output wire led_green, trx_sw_a, trx_sw_b, rx_sw_a, rx_sw_b,
    output wire m_cs, m_sclk, m_din, mr_cs, mr_sclk, mr_din
);
    assign {trx_sw_a,trx_sw_b,rx_sw_a,rx_sw_b} = 0;
    assign {m_cs,m_sclk,m_din,mr_cs,mr_sclk,mr_din} = 6'b100100;
    reg [7:0] startup = 0;
    always @(posedge clk) startup <= {startup[6:0],1'b1};
    wire reset = !startup[7];
    wire valid,we,ready,tx,tx_ack,rx_valid,pop,start,incoming,sclk,dev,dev_ack;
    wire [3:0] dev_op;
    wire [14:0] dev_page;
    wire [31:0] dev_arg,dev_reply;
    wire [7:0] ch,rx;
    wire [3:0] mask;
    wire [31:0] addr,wdata,rdata,victim_data;
    wire [127:0] request;
    wire [255:0] chunk;
    wire [31:0] hint;
    wire [63:0] command;
    wire [23:0] serial,number;
    wire [4:0] victim_index,line;
    wire [2:0] part;
    assign led_green = serial[10];
    soc core(.*);
    cache l2(.*);
    pack sender(.*, .data(request));
    csi encoder(.clk(clk),.payload(request),.stream_clk(sclk),.stream_line(line),
                .hp(hp),.hn(hn),.lp(lp),.ln(ln));
    unpack receiver(.*, .fast(sclk),.din(~dsi_n));
endmodule

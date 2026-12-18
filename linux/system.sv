module board (
    input wire clk, dsi_n, dsi_clk, dsi1_n, spare, output wire [4:0] hp,hn,lp,ln,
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
    csi encoder(.clk(clk),.payload(request),.stream_clk(sclk),.stream_line(line),.spare(spare),
                .hp(hp),.hn(hn),.lp(lp),.ln(ln));
    // Three row formats are understood. The Pi chooses which to paint.
    wire legacy, old_incoming, new_incoming, clocked_incoming, took;
    wire [47:0] diag;
    wire [23:0] old_number, new_number, clocked_number;
    wire [2:0] old_part, new_part, clocked_part;
    wire [31:0] old_hint, new_hint, clocked_hint, rate, found, passed;
    wire [255:0] old_chunk, new_chunk, clocked_chunk;
    dense dense_rx(.fast(sclk),.clk(clk),.pad(dsi_n),.legacy(legacy),.enable(serial[23:1]!=0),.took(took),.diag(diag),
        .extra({passed,found,rate}),.probe_at(probe_at),.probe_word(probe_word),.mark(mark),.incoming(new_incoming),
        .number(new_number),.part(new_part),.hint(new_hint),.chunk(new_chunk));
    unpack receiver(.fast(sclk),.clk(clk),.din(legacy),.incoming(old_incoming),
        .number(old_number),.part(old_part),.hint(old_hint),.chunk(old_chunk));
    wire [10:0] probe_at;
    wire [7:0] probe_word;
    wire mark;
    clocked lane1(.clk(clk),.dsi_clk(dsi_clk),.pad(dsi1_n),.rate(rate),.found(found),.passed(passed),
        .probe_at(probe_at),.probe_word(probe_word),
        .incoming(clocked_incoming),.number(clocked_number),.part(clocked_part),.hint(clocked_hint),.chunk(clocked_chunk));
    assign incoming=old_incoming | new_incoming | clocked_incoming;
    assign number=clocked_incoming ? clocked_number : new_incoming ? new_number : old_number;
    assign part=clocked_incoming ? clocked_part : new_incoming ? new_part : old_part;
    assign hint=clocked_incoming ? clocked_hint : new_incoming ? new_hint : old_hint;
    assign chunk=clocked_incoming ? clocked_chunk : new_incoming ? new_chunk : old_chunk;
endmodule

// Single-hart LiteX cluster. The integrated arbiter holds requests until ACK.
`ifdef LINUX_BOARD
`define DEVICE
`endif
module soc #(parameter RESET_PC = 32'h40f00000) (
    input wire clk, reset,
`ifdef LINUX_BOARD
    input wire tx_ack,
`endif
    output wire valid, we,
    output wire [31:0] addr, wdata,
    output wire [3:0] mask,
    input wire ready, input wire [31:0] rdata,
    output wire tx, output wire [7:0] ch,
    input wire rx_valid, input wire [7:0] rx, output wire pop
`ifdef DEVICE
    // A request to whatever stands behind memory: block number at f0001010,
    // guest page at f0001014, and a write of the operation to f0001018 that
    // is held until the answer is back. Reading f0001018 gives the answer.
    , output wire dev, output wire [3:0] dev_op, output wire [14:0] dev_page,
    output wire [31:0] dev_arg, input wire dev_ack, input wire [31:0] dev_reply
`endif
);
    wire cyc, stb, ca, pa;
    wire [31:0] cr, pr;
    // The CPU's own bus. The ports toward RAM are shared with the Forth
    // coprocessor further down.
    wire [31:0] cpu_addr, cpu_wdata;
    wire [3:0] cpu_mask;
    wire cpu_we;
    assign cpu_addr[1:0] = 0;
    wire request = cyc && stb;
    wire cpu_ram = request && cpu_addr[31:27] == 5'b01000;
    wire clint = request && cpu_addr[31:16] == 16'hf001;
    wire plic = request && cpu_addr[31:22] == 10'h3c3;
    assign tx = request && cpu_we && cpu_addr == 32'hf0001000;
    assign ch = cpu_wdata[7:0];
    assign pop = request && !cpu_we && cpu_addr == 32'hf0001000 && rx_valid;
`ifdef FORTH
    // The coprocessor takes the RAM port only while the CPU and the
    // console leave it free, for one request at a time. Its cells are
    // 0x45000000 to 0x45ffffff whatever index it asks for, so it cannot
    // reach Linux memory. The grant is registered, which leaves the cache
    // an idle cycle between coprocessor requests for the console.
    wire co_valid, co_we;
    wire [21:0] co_addr;
    wire [31:0] co_wdata;
    reg co_active;
    always @(posedge clk) begin
        if(reset) co_active <= 0;
        else if(co_active) begin
            if(ready) co_active <= 0;
        end else co_active <= co_valid && !cpu_ram && !tx;
    end
    wire co_ready = co_active && ready;
    assign valid = co_active || cpu_ram;
    assign we = co_active ? co_we : cpu_we;
    assign addr = co_active ? {8'h45,co_addr,2'b00} : cpu_addr;
    assign wdata = co_active ? co_wdata : cpu_wdata;
    assign mask = co_active ? 4'hf : cpu_mask;
    wire cpu_ready = ready && !co_active;
`else
    assign valid = cpu_ram;
    assign we = cpu_we;
    assign addr = cpu_addr;
    assign wdata = cpu_wdata;
    assign mask = cpu_mask;
    wire cpu_ready = ready;
`endif
`ifdef DEVICE
    reg [31:0] dev_block, dev_last;
    reg [14:0] dev_frame;
    assign dev = request && cpu_we && cpu_addr == 32'hf0001018;
    assign dev_op = cpu_wdata[3:0];
    assign dev_page = dev_frame;
    assign dev_arg = dev_block;
    always @(posedge clk) begin
        if(request && cpu_we && cpu_addr == 32'hf0001010) dev_block <= cpu_wdata;
        if(request && cpu_we && cpu_addr == 32'hf0001014) dev_frame <= cpu_wdata[14:0];
        if(dev && dev_ack) dev_last <= dev_reply;
    end
    wire dev_hold = dev, dev_done = dev_ack;
`else
    wire dev_hold = 0, dev_done = 0;
    wire [31:0] dev_last = 0;
`endif
`ifdef LINUX_BOARD
    wire ack = dev_hold ? dev_done : tx ? tx_ack : cpu_ram ? cpu_ready : clint ? ca : plic ? pa : request;
`else
    wire ack = dev_hold ? dev_done : cpu_ram ? cpu_ready : clint ? ca : plic ? pa : request;
`endif
    // Reset trampoline at zero. The target must be 4 KiB aligned.
`ifdef FORTH
    wire fabric_select=cpu_addr[31:8]==(32'hf0020000>>8);
    wire [31:0] fabric_data;
    fabric alu(.clk(clk),.reset(reset),.wr(request && cpu_we && fabric_select),
               .slot(cpu_addr[7:2]),.data(cpu_wdata),.result(fabric_data),
               .mem_valid(co_valid),.mem_we(co_we),.mem_addr(co_addr),.mem_wdata(co_wdata),
               .mem_ready(co_ready),.mem_rdata(rdata));
`endif
    wire [31:0] local_read =
`ifdef FORTH
        fabric_select ? fabric_data :
`endif
        cpu_addr == 0 ? {RESET_PC[31:12],12'h2b7} : // lui t0, upper
        cpu_addr == 4 ? 32'h00028067 :             // jr t0
        cpu_addr == 32'hf0001000 ? {24'b0,rx} :
        cpu_addr == 32'hf0001008 ? {31'b0,!rx_valid} :
        cpu_addr == 32'hf0001018 ? dev_last : 0;
    wire [31:0] result = cpu_ram ? rdata : clint ? cr : plic ? pr : local_read;

    VexRiscvLitexSmpCluster_Cc1_Iw32Is8192Iy2_Dw32Ds8192Dy2_ITs4DTs4_Ood_Wm cpu(
`ifdef LINUX_BOARD
        .freeze_time((cpu_ram && !cpu_ready) || (tx && !tx_ack) || (dev && !dev_ack)),
`endif
        .debugCd_external_clk(clk), .debugCd_external_reset(reset), .interrupts(0),
        .debugPort_tdi(1'b0), .debugPort_enable(1'b0), .debugPort_capture(1'b0),
        .debugPort_shift(1'b0), .debugPort_update(1'b0), .debugPort_reset(1'b1), .jtag_clk(clk),
        .clintWishbone_CYC(clint), .clintWishbone_STB(clint), .clintWishbone_ADR(cpu_addr[15:2]),
        .clintWishbone_DAT_MISO(cr), .clintWishbone_ACK(ca),
        .clintWishbone_WE(cpu_we), .clintWishbone_DAT_MOSI(cpu_wdata),
        .plicWishbone_CYC(plic), .plicWishbone_STB(plic), .plicWishbone_ADR(cpu_addr[21:2]),
        .plicWishbone_DAT_MISO(pr), .plicWishbone_ACK(pa),
        .plicWishbone_WE(cpu_we), .plicWishbone_DAT_MOSI(cpu_wdata),
        .peripheral_CYC(cyc), .peripheral_STB(stb), .peripheral_ADR(cpu_addr[31:2]),
        .peripheral_DAT_MISO(result), .peripheral_ACK(ack), .peripheral_WE(cpu_we),
        .peripheral_DAT_MOSI(cpu_wdata), .peripheral_SEL(cpu_mask), .peripheral_ERR(1'b0)
    );
endmodule

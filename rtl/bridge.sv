// 16-byte little endian records. Latch only verified, matching replies.
// The transport may repeat the request until the identifier changes.
module bridge(
    input wire clk, reset, valid, we,
    input wire [3:0] mask, input wire [31:0] addr, wdata,
    output wire ready, output wire [31:0] rdata,
    output reg [127:0] request,
    input wire incoming, input wire [127:0] reply
);
    reg [31:0] serial, crc;
    reg [95:0] body;
    reg [6:0] left;
    reg [31:0] expected;
    localparam IDLE=0, SEND=1, WAIT_REPLY=2, CHECK=3;
    reg [1:0] state;
    // Fixed session per FPGA load. Start the server with empty link buffers.
    wire [31:0] tag = {serial[18:0], we, mask, 8'hd3};
    assign ready = state == CHECK && left == 0 && valid && expected == ~crc;
    assign rdata = body[95:64];
    always @(posedge clk) begin
        if (reset) begin
            request <= 0;
            serial <= 1;
            left <= 0;
            state <= IDLE;
        end else if (ready) begin
            request <= 0;
            serial <= serial + 1;
            state <= IDLE;
        end else if (left != 0) begin
            crc <= (crc >> 1) ^ ((crc[0] ^ body[96-left]) ? 32'hedb88320 : 0);
            left <= left - 1;
        end else case (state)
            IDLE: if (valid) begin
                body <= {we ? wdata : 32'b0, addr, tag};
                crc <= ~32'b0;
                left <= 96;
                state <= SEND;
            end
            SEND: begin
                request <= {~crc,body};
                state <= WAIT_REPLY;
            end
            WAIT_REPLY: if (incoming && reply[63:8] == request[63:8] && reply[7:0] == 8'h5a) begin
                body <= reply[95:0];
                crc <= ~32'b0;
                left <= 96;
                expected <= reply[127:96];
                state <= CHECK;
            end
            CHECK: state <= WAIT_REPLY; // CRC failed
        endcase
    end
endmodule

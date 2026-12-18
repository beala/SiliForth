// Optional one-page lookaside buffer. One 32-bit write per clock, since
// clocked.sv presents 256-bit parts sixteen clocks apart. Each record has
// already passed CRC. Accept the four parts in order within a record, and
// whole records in any order. Do not overwrite a complete line on repeats.
module page_buffer(
    input wire clk, clear, take,
    input wire [4:0] line, input wire [1:0] part, input wire [255:0] chunk,
    input wire [4:0] wanted, offset,
    output wire valid, output reg [31:0] data
);
    reg [31:0] ram[0:1023];
    reg [31:0] present;
    reg [255:0] shift;
    reg [9:0] target;
    reg [2:0] expected;
    reg writing;
    assign valid=present[wanted];
    always @(posedge clk) begin
        data<=ram[{wanted,offset}];
        if(clear) begin
            present<=0;
            writing<=0;
            expected<=0;
        end else if(writing) begin
            ram[target]<=shift[31:0];
            shift<=shift>>32;
            target[2:0]<=target[2:0]+1'b1;
            if(target[2:0]==7) begin
                writing<=0;
                if(target[4:3]==3) present[target[9:5]]<=1;
            end
        end else if(take && !present[line]) begin
            if(part==0 || (expected=={1'b0,part} && target[9:5]==line)) begin
                shift<=chunk;
                target<={line,part,3'b0};
                expected<={1'b0,part}+1'b1;
                writing<=1;
            end else expected<=0;
        end
    end
endmodule

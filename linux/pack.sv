// Double-buffered frame. Commit the header last. The CSI side reads the
// 16-byte records by number on its own clock, eight to a RAW8 line. The
// host discards mixed generations.
module pack(input wire clk, start, input wire [23:0] serial, input wire [63:0] command,
    output wire [4:0] victim_index,input wire [31:0] victim_data,
    input wire sclk,input wire [4:0] line, output reg [127:0] data,
    // With no victim aboard, row 15 carries one link measurement.
    input wire [47:0] diag, output wire took);
    reg probe=0;
    // Kept out of block RAM: one is too slow to read on the CSI clock.
    (* ram_style = "distributed" *) reg [127:0] frames[0:63];
    reg bank=0;
    reg [1:0] bank_seen=0;
    reg [4:0] row=0;
    reg [6:0] step=0;
    reg [95:0] body, bits;
    reg [31:0] crc;
    function automatic [31:0] nibble(input [31:0] c,input [3:0] b);
        for(integer i=0;i<4;i=i+1)
            c=(c>>1)^((c[0]^b[i])?32'hedb88320:0);
        nibble=c;
    endfunction
    assign victim_index={row[3:0],step==3};
    assign took=probe && row==15 && step==30;
    // The record asked for is on data three clocks later.
    reg [127:0] fetched;
    always @(posedge sclk) begin
        bank_seen<={bank_seen[0],bank};
        fetched<=frames[{bank_seen[1],line}];
        data<=fetched;
    end
    always @(posedge clk) begin
        if(start) begin
            step<=1;
            row<=command[31]?0:15;
            probe<=!command[31];
        end else if(step!=0) begin
            step<=step+1;
            case(step)
                3: body[63:32]<=victim_data;
                4: begin
                    body[31:0]<={serial,(probe && row==15) ? 3'b110 : 3'b101,row};
                    if(row==16) body[95:32]<=command;
                    else if(probe) body[95:32]<={16'b0,diag};
                    else body[95:64]<=victim_data;
                end
                5: begin bits<=body; crc<=~32'b0; end
                30: begin
                    frames[{!bank,row}]<={~crc,body};
                    if(row==16) begin bank<=!bank; step<=0; end
                    else begin row<=row+1; step<=1; end
                end
                default: if(step>=6) begin
                    bits<=bits>>4;
                    crc<=nibble(crc,bits[3:0]);
                end
            endcase
        end
    end
endmodule

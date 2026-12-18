// Double-buffered frame. Commit the header last. The CSI clock reads one
// 16-byte record per RAW8 line. The host discards mixed generations.
module pack(input wire clk, start, input wire [23:0] serial, input wire [63:0] command,
    output wire [4:0] victim_index,input wire [31:0] victim_data,
    input wire sclk,input wire [4:0] line, output reg [127:0] data);
    reg [127:0] frames[0:63];
    reg bank=0;
    reg [4:0] s1=0,s2=0;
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
    always @(posedge clk) begin
        s1<=line; s2<=s1;
        data<=frames[{bank,s2}];
    end
    always @(posedge clk) begin
        if(start) begin
            step<=1;
            row<=command[31]?0:16;
        end else if(step!=0) begin
            step<=step+1;
            case(step)
                3: body[63:32]<=victim_data;
                4: begin
                    body[31:0]<={serial,3'b101,row};
                    if(row==16) body[95:32]<=command;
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

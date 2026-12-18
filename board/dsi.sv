// DSI video carries pulse-width symbols on all RGB channels. Sampling
// only one lane avoids phase alignment and channel order dependencies.
module dsi(input wire clk, din, output reg strobe=0, output reg [127:0] reply=0);
    reg [2:0] rx=0;
    reg [6:0] duration=0;
    reg [5:0] count=0;
    reg [33:0] chunk=0;
    always @(posedge clk) begin
        rx <= {rx[1:0],din};
        strobe <= 0;
        if (rx[1]) begin
            if (duration!=127) duration <= duration+1;
        end else begin
            duration <= 0;
            if (rx[2]) begin
                if (duration>=32 && duration<46) count <= 34;
                else if (count!=0 && duration>=3 && duration<=13) begin
                    chunk <= {duration>=8,chunk[33:1]};
                    count <= count-1;
                    if (count==1) begin
                        reply[chunk[2:1]*32+:32] <= {duration>=8,chunk[33:3]};
                        strobe <= chunk[2:1]==3;
                    end
                end else count <= 0;
            end
        end
    end
endmodule

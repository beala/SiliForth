// 160 MHz measures 2,4,6,8 white pixels as about 5.49,10.97,16.46,21.94
// ticks. The 16/24-pixel preamble resets framing. At least 4 pixels (68 ns)
// between falling edges lets the 40 MHz domain capture each event.
module unpack(input wire fast,clk,din,output reg incoming=0,
    output reg [23:0] number,output reg [2:0] part,output reg [31:0] hint,output reg [255:0] chunk);
    reg [2:0] rx=0;
    reg [6:0] high=0, pulse=0, low=0, gap=0, space=0;
    reg toggle=0;
    always @(posedge fast) begin
        rx<={rx[1:0],din};
        if(rx[1]) begin
            low<=0;
            if(!rx[2]) gap<=low;
            if(high!=127) high<=high+1;
        end else begin
            high<=0;
            if(low!=127) low<=low+1;
            if(rx[2]) begin space<=gap; pulse<=high; toggle<=!toggle; end
        end
    end
    reg [2:0] sync=0;
    reg [6:0] sample, width, g1, g2;
    reg invert;
    reg [6:0] remaining=0;
    reg [351:0] shift;
    reg [31:0] crc;
    reg check=0;
    function automatic [1:0] decode(input [6:0] v);
        decode=v<9 ? 0 : v<14 ? 1 : v<20 ? 2 : 3;
    endfunction
    wire [3:0] symbol={decode(width),decode(g2)} ^ {4{invert}};

    function automatic [31:0] step(input [31:0] prev,input b);
        step=(prev>>1)^((prev[0]^b)?32'hedb88320:0);
    endfunction
    always @(posedge clk) begin
        sync<={sync[1:0],toggle};
        sample<=pulse; g1<=space; g2<=g1;
        width<=sample;
        check<=0;
        incoming<=0;
        if(sync[2]!=sync[1]) begin
            if(width>=39 && width<=71) begin invert<=width>54; remaining<=88; crc<=~32'b0; end
            else if(remaining!=0 && width>=3 && width<=25 && g2>=3 && g2<=25) begin
                remaining<=remaining-1;
                shift<={symbol,shift[351:4]};
                if(remaining>8) crc<=step(step(step(step(crc,symbol[0]),symbol[1]),symbol[2]),symbol[3]);
                if(remaining==1) check<=1;
            end else remaining<=0;
        end
        if(check && shift[351:320]==~crc && shift[7:3]==5'b10101) begin
            incoming<=1;
            number<=shift[31:8];
            part<=shift[2:0];
            hint<=shift[63:32];
            chunk<=shift[319:64];
        end
    end
endmodule

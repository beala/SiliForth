`timescale 1ps/1ps
// The clocked receiver's alignment, byte packing, CRC and hand-over, fed the
// seven-bit words a deserializer would give it. The serial front end itself
// is hard silicon and is not modelled.
module clocked_tb;
    parameter integer ROWS=40, WORDS=100000;
    reg clk=0, sim_clk=0;
    always #12500 clk=~clk;
    always #5003 sim_clk=~sim_clk;
    reg [6:0] sim_q=7'h7f;
    wire [31:0] rate, found, passed;
    reg [10:0] probe_at=0; wire [7:0] probe_word;
    wire incoming;
    wire [23:0] number; wire [2:0] part; wire [31:0] hint; wire [255:0] chunk;
    clocked dut(.clk(clk),.dsi_clk(1'b0),.pad(1'b0),.*);
    reg [7:0] words[0:WORDS-1];
    reg [7:0] expect_bytes[0:(ROWS-1)*136-1];
    integer got=0, parts=0, k, n;
    wire [31:0] want_tag={expect_bytes[got*136+3],expect_bytes[got*136+2],expect_bytes[got*136+1],expect_bytes[got*136]};
    wire [31:0] want_hint={expect_bytes[got*136+7],expect_bytes[got*136+6],expect_bytes[got*136+5],expect_bytes[got*136+4]};
    always @(posedge clk) if(incoming) begin
        if(number!==want_tag[31:8] || hint!==want_hint) $fatal(1,"row %0d header %h %h",got,number,hint);
        if(part!==(want_tag[2:0]==4 ? 3'd4 : parts[2:0])) $fatal(1,"row %0d part %0d",got,part);
        for(k=0;k<32;k=k+1)
            if(chunk[8*k+:8]!==expect_bytes[got*136+8+32*parts+k]) $fatal(1,"row %0d part %0d byte %0d",got,parts,k);
        parts=parts+1;
        if(want_tag[2:0]==4 || parts==4) begin parts=0; got=got+1; end
    end
    initial begin
        $readmemh("build/clocked.words",words);
        $readmemh("build/clocked.expect",expect_bytes);
        #100000;
        for(n=0;n<WORDS;n=n+1) begin
            @(negedge sim_clk) sim_q=words[n][6:0];
        end
        #3000000;
        if(got!=ROWS-1 || parts!=0) $fatal(1,"only %0d of %0d rows",got,ROWS-1);
        if(found<ROWS || passed!=ROWS-1) $fatal(1,"found %0d passed %0d",found,passed);
        $display("PASS clocked rows: %0d good, 1 damaged row rejected",got);
        $finish;
    end
endmodule

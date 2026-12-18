`timescale 1ps/1ps
// The dense receiver against a model of the wire: cells of 11.4375 ns from
// a clock unrelated to ours, with a rate error, edge jitter, unequal rise
// and fall, and a corrupted row that must be rejected.
module dense_tb;
    parameter integer ROWS=40, CELLS=1296;
    parameter real RATE=1.0, JITTER=700.0, SKEW=500.0;
    reg fast=0, clk=0, pad=1;
    always #3125 fast=~fast;
    reg [1:0] quarter=0;
    always @(posedge fast) begin quarter<=quarter+1'b1; if(quarter==1) clk<=1; if(quarter==3) clk<=0; end
    wire legacy, incoming;
    wire [23:0] number; wire [2:0] part; wire [31:0] hint; wire [255:0] chunk;
    wire [47:0] diag; reg took=0, enable=1;
    reg [95:0] extra=0;
    wire [10:0] probe_at; wire mark; reg [7:0] probe_word=0;
    dense dut(.*);
    reg [CELLS-1:0] rows[0:ROWS-1];
    reg [7:0] expect_bytes[0:ROWS*136-1];
    integer row=0, got=0, parts=0, seed=3, k;
    real t, origin;
    wire [31:0] want_tag={expect_bytes[got*136+3],expect_bytes[got*136+2],expect_bytes[got*136+1],expect_bytes[got*136]};
    wire [31:0] want_hint={expect_bytes[got*136+7],expect_bytes[got*136+6],expect_bytes[got*136+5],expect_bytes[got*136+4]};
    always @(posedge clk) if(incoming) begin
        if(number!==want_tag[31:8] || hint!==want_hint) $fatal(1,"row %0d header %h %h",got,number,hint);
        if(part!==(want_tag[2:0]==4 ? 3'd4 : parts[2:0])) $fatal(1,"row %0d part %0d",got,part);
        for(k=0;k<32;k=k+1)
            if(chunk[8*k+:8]!==expect_bytes[got*136+8+32*parts+k]) $fatal(1,"row %0d part %0d byte %0d",got,parts,k);
        parts=parts+1;
        if(want_tag[2:0]==4 || parts==4) begin
            parts=0;
            // Row 11 is corrupted on the wire and must never arrive.
            got=got==10 ? 12 : got+1;
        end
    end
    initial begin
        $readmemb("build/dense.cells",rows);
        $readmemh("build/dense.expect",expect_bytes);
        #100000;
        for(row=0;row<ROWS;row=row+1) begin
            // Each edge is late or early on its own. The cell clock does
            // not drift. $readmemb puts the first character in the top bit.
            origin=$realtime;
            for(k=CELLS-1;k>=0;k=k-1) begin
                t=origin+11437.5*RATE*(CELLS-1-k)+($random(seed)%1000)*JITTER/1000.0
                    +(rows[row][k] ? SKEW : -SKEW)+2000.0;
                if(t>$realtime) #(t-$realtime);
                pad=!(rows[row][k] ^ (row==11 && k==600));
            end
            #(11437.5);
            pad=1;
            #(2400000+($random(seed)&1023)*37);
        end
        #3000000;
        if(got!=ROWS || parts!=0) $fatal(1,"only %0d of %0d rows",got,ROWS);
        $display("PASS dense rows: %0d, rate %0.3f, jitter %0.0f ps, skew %0.0f ps",ROWS,RATE,JITTER,SKEW);
        $finish;
    end
endmodule

// The frozen Life machine on the real bus: idle without fuel, an exact
// number of generations with it, and a halt that never tears the grid.
module life_tb;
    reg clk=0,reset=1,wr=0;
    reg [5:0] slot=0;
    reg [31:0] data=0;
    wire [31:0] result;
    wire mem_valid,mem_we;
    wire [21:0] mem_addr;
    wire [31:0] mem_wdata;
    reg mem_ready=0;
    reg [31:0] mem_rdata=0;
    fabric dut(.*);
    always #1 clk=!clk;
    // Row g holds lo then hi after g generations of the soup.
    reg [31:0] soup[0:2*`SOUP_GENS+1];
    reg [31:0] seen;
    integer k;
    task write_slot(input [5:0] addr, input [31:0] value);
        begin slot=addr;data=value;wr=1;@(negedge clk);wr=0;end
    endtask
    task check(input [5:0] addr, input [31:0] value);
        begin slot=addr;#0;if(result!==value)$fatal(1,"slot %d got %h expected %h",addr,result,value);end
    endtask
    task load(input [31:0] lo, input [31:0] hi, input [31:0] fuel, input [31:0] gen);
        begin
            write_slot(18,lo);write_slot(19,hi);write_slot(20,fuel);write_slot(21,gen);
            write_slot(16,1);
        end
    endtask
    task run; begin write_slot(23,1);write_slot(15,1); end endtask
    task halt; begin write_slot(23,2);write_slot(15,1); end endtask
    initial begin
        $readmemh(`SOUP_PATH,soup);
        @(negedge clk);reset=0;
        check(13,`SIGNATURE);
        // No fuel: the machine runs and changes nothing.
        load(`GLIDER,0,0,0);run;
        repeat(500)@(negedge clk);
        check(28,`GLIDER);check(29,0);check(30,0);check(31,0);
        // Thirty-two generations carry a glider once round the 8x8 torus.
        halt;load(`GLIDER,0,32,0);run;
        repeat(32*(`LATENCY+1)+8)@(negedge clk);
        check(28,`GLIDER);check(29,0);check(30,0);check(31,32);
        repeat(500)@(negedge clk);
        check(28,`GLIDER);check(29,0);check(30,0);check(31,32);
        // Halt a free run at arbitrary clocks. The grid always belongs to
        // the generation the counter reports.
        halt;load(soup[0],soup[1],32'hffffffff,0);
        for(k=0;k<40;k=k+1) begin
            run;
            repeat(7+k*3)@(negedge clk);
            halt;
            slot=31;#0;seen=result;
            if(seen>`SOUP_GENS)$fatal(1,"ran past the table");
            check(28,soup[2*seen]);check(29,soup[2*seen+1]);
            check(30,32'hffffffff-seen);
            repeat(20)@(negedge clk);
            check(31,seen);
        end
        if(seen<20)$fatal(1,"only %0d generations",seen);
        $display("PASS Life RTL: glider lap, idle without fuel, %0d generations over 40 halts",seen);
        $finish;
    end
endmodule

// Exercise the actual bus and leave it idle while the frozen loop runs.
module register_tb;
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
    task write_slot(input [5:0] addr, input [31:0] value);
        begin slot=addr;data=value;wr=1;@(negedge clk);wr=0;end
    endtask
    task check(input [5:0] addr, input [31:0] value);
        begin slot=addr;#0;if(result!==value)$fatal(1,"slot %d got %h expected %h",addr,result,value);end
    endtask
    task step(input [31:0] value);
        begin
            write_slot(0,value);write_slot(23,0);write_slot(15,1);
            repeat(16)@(negedge clk);
            check(15,1);
        end
    endtask
    initial begin
        @(negedge clk);reset=0;
        write_slot(18,40);write_slot(19,5);write_slot(20,3);write_slot(21,9);
        write_slot(16,1);
        check(28,40);
`ifdef ACC
        step(7);check(24,12);check(29,12);
        step(-1);check(24,12);check(29,12);check(28,40);
`else
        step(0);check(28,41);step(0);check(28,42);
        write_slot(23,1);write_slot(15,1);
        repeat(100)@(negedge clk);
        write_slot(23,2);write_slot(15,1);
`ifdef CLOCK
        check(28,92);
        repeat(100)@(negedge clk);check(28,92);
`else
        check(28,43);
`endif
        check(29,5);
`endif
        check(30,3);check(31,9);
        $display("PASS register MMIO and retained state");
        $finish;
    end
endmodule

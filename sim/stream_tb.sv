// Test the MMIO protocol with a slow consumer, reset during a pending
// byte and consecutive invocations without resetting the fabric.
module stream_tb;
    reg clk=0,reset=1,wr=0;
    reg [5:0] slot=15;
    reg [31:0] data=1;
    wire [31:0] result;
    wire mem_valid,mem_we;
    wire [21:0] mem_addr;
    wire [31:0] mem_wdata;
    reg mem_ready=0;
    reg [31:0] mem_rdata=0;
    reg [7:0] expected[0:1649];
    integer run,n,cycles;
    fabric dut(.*);
    always #1 clk=!clk;
    task pulse(input [5:0] addr);
        begin slot=addr;wr=1;@(negedge clk);wr=0;slot=15;#0;end
    endtask
    task ready;
        begin
            for(cycles=0;cycles<5000 && result===0;cycles=cycles+1)@(negedge clk);
            if(result!==3)$fatal(1,"expected byte %d, status %h",n,result);
        end
    endtask
    initial begin
        $readmemh("build/mandel.hex",expected);
        @(negedge clk);reset=0;
        pulse(15);ready();
        reset=1;@(negedge clk);reset=0;
        if(result!==0)$fatal(1,"reset did not clear status");
        for(run=0;run<2;run=run+1)begin
            pulse(15);
            for(n=0;n<1650;n=n+1)begin
                ready();
                slot=12;#0;
                if(result!=={24'd0,expected[n]})$fatal(1,"byte %d got %h",n,result);
                repeat((n*13)%37) @(negedge clk);
                if(result!=={24'd0,expected[n]})$fatal(1,"output changed under stall");
                slot=15;#0;
                if(result!==3)$fatal(1,"lost valid");
                pulse(16);
                if(result!==0)$fatal(1,"ack did not clear valid");
            end
            repeat(100)@(negedge clk);
            if(result!==1)$fatal(1,"unexpected extra output or missing done");
        end
        $display("PASS full renderer: reset, two frames, 3300 acknowledged bytes");
        $finish;
    end
endmodule

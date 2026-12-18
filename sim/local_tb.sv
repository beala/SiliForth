// A frozen machine with local memory on the real slots. The RAM is loaded
// and read back through slots 36..38, and each step is compared with the
// build agent's model: registers after every step, all 512 cells at the end.
module local_tb;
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
`ifdef CPU
    // The program goes into code memory through slots 39 and 40. Coprocessor
    // memory is the output ring and the rest, and answers after a varying
    // delay, as the cache does.
    reg [31:0] codem[0:4095], outm[0:4095], datam[0:4095];
    reg [31:0] pairs[0:2*`PAIRS+1];
    reg [15:0] lfsr=16'hace1;
    integer lag=0,requests=0;
    wire [1:0] part=mem_addr[21:19]==7 ? 0 : mem_addr[21:19]==6 ? 1 : 2;
    always @(posedge clk) begin
        mem_ready<=0;
        if(mem_valid && !mem_ready) begin
            if(lag==0) begin
                mem_ready<=1;
                requests<=requests+1;
                if(mem_addr[18:12]!=0)$fatal(1,"address %h outside the test memory",mem_addr);
                if(mem_we) begin
                    if(part==0)$fatal(1,"write to code at %h",mem_addr);
                    if(part==1)outm[mem_addr[11:0]]<=mem_wdata; else datam[mem_addr[11:0]]<=mem_wdata;
                end
                mem_rdata<=part==0 ? codem[mem_addr[11:0]] : part==1 ? outm[mem_addr[11:0]] : datam[mem_addr[11:0]];
                lfsr<={lfsr[14:0],lfsr[15]^lfsr[13]^lfsr[12]^lfsr[10]};
                lag<=lfsr[7:4]==0 ? 40 : lfsr[1:0];
            end else lag<=lag-1;
        end
    end
`endif
    // First 512 cells, then the final 512, then four registers per step.
    reg [31:0] want[0:1023+4*(`STEPS+1)];
    integer k,t,n,clocks=0;
    task write_slot(input [5:0] addr, input [31:0] value);
        begin slot=addr;data=value;wr=1;@(negedge clk);wr=0;end
    endtask
    task check(input [5:0] addr, input [31:0] value);
        begin slot=addr;#0;if(result!==value)$fatal(1,"step %0d slot %0d got %h expected %h",n,addr,result,value);end
    endtask
    initial begin
        $readmemh(`TABLE_PATH,want);
`ifdef CPU
        $readmemh(`CODE_PATH,codem);
        $readmemh(`PAIRS_PATH,pairs);
        for(k=0;k<4096;k=k+1) begin outm[k]=0;datam[k]=0; end
`endif
        @(negedge clk);reset=0;
        check(13,`SIGNATURE);
        for(k=0;k<512;k=k+1) begin write_slot(36,k);write_slot(37,want[k]); end
        for(k=0;k<512;k=k+1) begin write_slot(36,k);@(negedge clk);check(38,want[k]); end
`ifdef CPU
        for(k=0;k<1024;k=k+1) begin write_slot(39,k);write_slot(40,codem[k]); end
`endif
        write_slot(18,want[1024]);write_slot(19,want[1025]);write_slot(20,want[1026]);write_slot(21,want[1027]);
        write_slot(16,1);
        for(n=1;n<=`STEPS;n=n+1) begin
            write_slot(23,0);write_slot(15,1);
            slot=15;#0;
            for(t=0;t<4000 && result!==1;t=t+1)@(negedge clk);
            clocks=clocks+t;
            if(result!==1)$fatal(1,"step %0d did not finish",n);
            for(k=0;k<4;k=k+1)check(28+k,want[1024+4*n+k]);
        end
        // The last store lands a clock after its step is reported done.
        @(negedge clk);
        for(k=0;k<512;k=k+1) begin write_slot(36,k);@(negedge clk);check(38,want[512+k]); end
`ifdef CPU
        // Every cell the model wrote, in the output ring or elsewhere.
        for(k=0;k<`PAIRS;k=k+1) begin
            if((pairs[2*k][21:19]==6 ? outm[pairs[2*k][11:0]] : datam[pairs[2*k][11:0]])!==pairs[2*k+1])
                $fatal(1,"memory cell %h",pairs[2*k]);
        end
        $display("PASS Forth CPU RTL %s: %0d instructions, %0d clocks each, %0d memory requests",
                 `PROGRAM,`STEPS,clocks/`STEPS,requests);
`else
        $display("PASS local memory RTL: %0d steps, registers each step and 512 cells",`STEPS);
`endif
        $finish;
    end
endmodule

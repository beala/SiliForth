// A frozen machine on the real slots with a memory that answers after a
// varying delay, as the cache does on hits and misses.
module machine_tb;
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
`ifndef RAMBITS
`define RAMBITS 12
`endif
    reg [31:0] ram[0:(1<<`RAMBITS)-1];
    reg [15:0] lfsr=16'hace1;
    integer lag=0,requests=0,k,r,g,t;
    always @(posedge clk) begin
        mem_ready<=0;
        if(mem_valid && !mem_ready) begin
            if(lag==0) begin
                mem_ready<=1;
                requests<=requests+1;
                if(mem_addr>>`RAMBITS)$fatal(1,"address %h outside the test memory",mem_addr);
                if(mem_we)ram[mem_addr[`RAMBITS-1:0]]<=mem_wdata;
                mem_rdata<=ram[mem_addr[`RAMBITS-1:0]];
                lfsr<={lfsr[14:0],lfsr[15]^lfsr[13]^lfsr[12]^lfsr[10]};
                lag<=lfsr[7:4]==0 ? 90 : lfsr[1:0];
            end else lag<=lag-1;
        end
    end
    task write_slot(input [5:0] addr, input [31:0] value);
        begin slot=addr;data=value;wr=1;@(negedge clk);wr=0;end
    endtask
    task check(input [5:0] addr, input [31:0] value);
        begin slot=addr;#0;if(result!==value)$fatal(1,"slot %d got %h expected %h",addr,result,value);end
    endtask
    task idle;
        begin
            slot=35;#0;
            for(t=0;t<2000 && result!==0;t=t+1)@(negedge clk);
            if(result!==0)$fatal(1,"memory window stuck");
        end
    endtask
    task put(input [21:0] index, input [31:0] value);
        begin write_slot(32,index);write_slot(33,value);idle; end
    endtask
    task expect_cell(input [21:0] index, input [31:0] value);
        begin
            write_slot(32,index);write_slot(34,1);idle;
            slot=34;#0;
            if(result!==value)$fatal(1,"cell %d got %h expected %h",index,result,value);
        end
    endtask
    task load(input [31:0] a, input [31:0] b, input [31:0] c, input [31:0] d);
        begin write_slot(18,a);write_slot(19,b);write_slot(20,c);write_slot(21,d);write_slot(16,1); end
    endtask
    task finish_step;
        begin
            slot=15;#0;
            for(t=0;t<400000 && result!==1;t=t+1)@(negedge clk);
            if(result!==1)$fatal(1,"machine did not stop, status %d",result);
        end
    endtask
`ifdef SPELL
    reg [7:0] got[0:15];
    integer count;
    task spell(input [31:0] fuel, input [31:0] gen);
        begin
            load(0,fuel,gen,0);
            write_slot(23,0);write_slot(15,1);
            count=0;
            slot=15;#0;
            while(result!==1) begin
                if(result===3) begin
                    slot=12;#0;got[count]=result[7:0];count=count+1;
                    write_slot(16,1);
                end
                @(negedge clk);slot=15;#0;
                if(result===2)$fatal(1,"limit");
            end
            check(30,gen+1);check(29,fuel);
        end
    endtask
    initial begin
        @(negedge clk);reset=0;
        check(13,`SIGNATURE);
        spell(1,7);
        if(count!=5||got[0]!="B"||got[1]!="-"||got[2]!="-"||got[3]!="D"||got[4]!=10)$fatal(1,"odd output");
        spell(0,8);
        if(count!=6||got[0]!="-"||got[1]!="-"||got[2]!="B"||got[3]!="-"||got[4]!="-"||got[5]!=10)$fatal(1,"even output");
        $display("PASS machine RTL: registers, a real branch and printing");
        $finish;
    end
`elsif BIG
    // 1024 columns: word w of row r of generation g is grid[32*`ROWS*g+32*r+w].
    reg [31:0] grid[0:32*`ROWS*(`GENS+1)-1];
    reg [31:0] page;
    initial begin
        $readmemh(`TABLE_PATH,grid);
        for(k=0;k<(1<<`RAMBITS);k=k+1)ram[k]=0;
        @(negedge clk);reset=0;
        check(13,`SIGNATURE);
        for(r=0;r<32*`ROWS;r=r+1)put(r,grid[r]);
        load(0,`GENS,0,`ROWS);
        write_slot(23,1);write_slot(15,1);
        slot=29;#0;
        for(t=0;t<4000000 && result!==0;t=t+1)@(negedge clk);
        write_slot(23,2);write_slot(15,1);finish_step;
        page=`GENS&1 ? 32768 : 0;
        check(28,page);check(29,0);check(30,`GENS);check(31,`ROWS);
        for(r=0;r<32*`ROWS;r=r+1)expect_cell(page+r,grid[32*`ROWS*`GENS+r]);
        for(r=0;r<32*`ROWS;r=r+1)expect_cell((page^32768)+r,grid[32*`ROWS*(`GENS-1)+r]);
        expect_cell(65536,page);expect_cell(65537,`GENS);expect_cell(65538,`ROWS);
        $display("PASS big Life RTL: %0d generations of 1024 x %0d, %0d memory requests",`GENS,`ROWS,requests);
        $finish;
    end
`else
    // Row r of generation g is grid[32*g+r].
    reg [31:0] grid[0:32*`GENS+31];
    reg [31:0] seen,page;
    initial begin
        $readmemh(`TABLE_PATH,grid);
        for(k=0;k<4096;k=k+1)ram[k]=0;
        @(negedge clk);reset=0;
        check(13,`SIGNATURE);
        for(r=0;r<32;r=r+1)put(r,grid[r]);
        expect_cell(31,grid[31]);
        // No fuel: the machine spins through its branch and touches nothing.
        load(0,0,0,32'h12345678);
        write_slot(23,1);write_slot(15,1);
        repeat(300)@(negedge clk);
        if(requests!=33)$fatal(1,"idle machine used memory");
        check(28,0);check(30,0);
        // Fuel written the way the guest does it: halt, load, restart.
        write_slot(23,2);write_slot(15,1);finish_step;
        load(0,6,0,32'h12345678);
        write_slot(23,1);write_slot(15,1);
        slot=29;#0;
        for(t=0;t<400000 && result!==0;t=t+1)@(negedge clk);
        repeat(40)@(negedge clk);
        check(29,0);check(30,6);check(28,0);check(31,32'h12345678);
        // The window reads the grid while the machine still runs.
        for(r=0;r<32;r=r+1)expect_cell(r,grid[32*6+r]);
        for(r=0;r<32;r=r+1)expect_cell(32+r,grid[32*5+r]);
        // Free run, halted at arbitrary clocks. A halt lands on a whole
        // generation, on the page the registers name.
        write_slot(23,2);write_slot(15,1);finish_step;
        load(0,32'hffffffff,6,0);
        for(k=0;k<6;k=k+1) begin
            write_slot(23,1);write_slot(15,1);
            repeat(900+k*1377)@(negedge clk);
            write_slot(23,2);write_slot(15,1);finish_step;
            slot=30;#0;seen=result;
            slot=28;#0;page=result;
            if(seen>`GENS)$fatal(1,"ran past the grid");
            if(page!==(seen[0] ? 32 : 0))$fatal(1,"page %d at generation %d",page,seen);
            check(29,32'hffffffff-(seen-6));
            for(r=0;r<32;r=r+1)expect_cell(page+r,grid[32*seen+r]);
            repeat(200)@(negedge clk);
            check(30,seen);
        end
        if(seen<12)$fatal(1,"only reached generation %0d",seen);
        $display("PASS Life 32 RTL: %0d generations, 6 halts, %0d memory requests",seen,requests);
        $finish;
    end
`endif
endmodule

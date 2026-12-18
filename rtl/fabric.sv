// Four feed-forward nodes. Routes 0,1 are the two inputs, 2..5
// are prior nodes. A registered product keeps each DSP path short.
// Software holds inputs stable for at least 12 clocks before reading.
// Slots 32..35 are a window onto the coprocessor's memory, 4 Mi cells of
// Pi-backed RAM that Linux never maps. Write a cell index to 32. A write
// to 33 stores that data, a write to 34 starts a read, 35 reads 1 while
// either is pending and 34 then reads the fetched cell. A frozen word
// shares the same memory port, one request at a time.
// Slots 36..38 reach the 512-cell local RAM of a frozen machine that has
// one: write an address to 36, write data to 37 to store, read 38.
module fabric(input wire clk,reset,wr,input wire [5:0] slot,
              input wire [31:0] data,output wire [31:0] result,
              output wire mem_valid,mem_we,output wire [21:0] mem_addr,
              output wire [31:0] mem_wdata,
              input wire mem_ready,input wire [31:0] mem_rdata);
    reg [31:0] x,y;
    wire [31:0] source[0:5];
    assign source[0]=x;
    assign source[1]=y;
    always @(posedge clk) begin
        if(reset) begin x<=0; y<=0; end
        else if(wr) begin
            if(slot==0)x<=data;
            if(slot==1)y<=data;
        end
    end
    for(genvar i=0;i<4;i=i+1) begin: node
        reg [8:0] cfg;
        reg [31:0] literal, a,b,product,value;
        wire [31:0] sel[0:7];
        for(genvar j=0;j<8;j=j+1) begin
            if(j<i+2) assign sel[j]=source[j];
            else assign sel[j]=0;
        end
        always @(posedge clk) begin
            if(reset) begin cfg<=0; literal<=0; end
            else if(wr) begin
                if(slot==4+i)cfg<=data[8:0];
                if(slot==8+i)literal<=data;
            end
            a<=sel[cfg[2:0]];
            b<=sel[cfg[5:3]];
            product<=a*b;
            case(cfg[8:6])
                0: value<=a;
                1: value<=a+b;
                2: value<=a-b;
                3: value<=product;
                4: value<=a&b;
                5: value<=a|b;
                6: value<=a^b;
                7: value<=literal;
            endcase
        end
        assign source[i+2]=value;
    end
    reg [21:0] w_addr;
    reg [31:0] w_data,w_read;
    reg w_valid,w_we;
    reg [1:0] owner;
    wire n_valid,n_we;
    wire [21:0] n_addr;
    wire [31:0] n_wdata;
    always @(posedge clk) begin
        if(reset) begin w_valid<=0; owner<=0; end
        else begin
            if(wr && slot==32)w_addr<=data[21:0];
            if(wr && slot==33) begin w_data<=data; w_we<=1; w_valid<=1; end
            if(wr && slot==34) begin w_we<=0; w_valid<=1; end
            if(owner==0) begin
                if(w_valid)owner<=1;
                else if(n_valid)owner<=2;
            end else if(mem_ready) begin
                owner<=0;
                if(owner==1) begin w_valid<=0; w_read<=mem_rdata; end
            end
        end
    end
    assign mem_valid=owner!=0;
    assign mem_we=owner==1 ? w_we : n_we;
    assign mem_addr=owner==1 ? w_addr : n_addr;
    assign mem_wdata=owner==1 ? w_data : n_wdata;
    // A NATIVE build adds one generated circuit for a frozen Forth word.
    // linux/freeze.py writes native_word from the graph the guest exports.
    // 0,1 and 18..23 hold arguments. Write 15 to start, read 15 for
    // busy (0), done (1) or iteration limit (2). Results are at 24..31.
    // Status 3 holds a byte at 12 until a write to 16 acknowledges it.
    // Slot 12 retains the original single-result interface.
`ifdef NATIVE
    localparam IDENTITY=32'h51465232;
    wire [31:0] signature,latency;
    wire [255:0] answers;
    wire [1:0] status;
    reg [191:0] extra;
    for(genvar k=0;k<6;k=k+1) begin: argument
        always @(posedge clk)
            if(wr && slot==18+k)extra[32*k+:32]<=data;
    end
    reg [8:0] l_addr;
    wire [31:0] l_rdata;
    // Slots 39 and 40 fill the circuit's code memory: address, then data.
    reg [9:0] c_addr;
    always @(posedge clk) begin
        if(wr && slot==36)l_addr<=data[8:0];
        if(wr && slot==39)c_addr<=data[9:0];
    end
    native_word frozen(.clk(clk),.reset(reset),.start(wr && slot==15),.take(wr && slot==16),
                       .x(x),.y(y),.extra(extra),.answers(answers),
                       .signature(signature),.latency(latency),.status(status),
                       .m_valid(n_valid),.m_we(n_we),.m_addr(n_addr),.m_wdata(n_wdata),
                       .m_ready(mem_ready && owner==2),.m_rdata(mem_rdata),
                       .l_we(wr && slot==37),.l_addr(l_addr),.l_wdata(data),.l_rdata(l_rdata),
                       .c_we(wr && slot==40),.c_addr(c_addr),.c_wdata(data));
`else
    assign n_valid=0;
    assign n_we=0;
    assign n_addr=0;
    assign n_wdata=0;
    localparam IDENTITY=32'h51465231;
    wire [31:0] signature=0,latency=0;
    wire [255:0] answers=0;
    wire [1:0] status=0;
    wire [31:0] l_rdata=0;
`endif
    assign result=slot==3 ? IDENTITY : slot==2 ? source[5] : slot==12 ? answers[31:0] :
                  slot==13 ? signature : slot==14 ? latency : slot==15 ? {30'd0,status} :
                  slot[5:3]==3 ? answers[32*slot[2:0]+:32] :
                  slot==34 ? w_read : slot==35 ? {31'd0,w_valid} : slot==38 ? l_rdata : 0;
endmodule

// Receiver for the dense display-link rows described in linux/dense.h.
//
// The lane is sampled on both edges of the 160 MHz clock. Runs of equal
// samples are measured and turned into one to eight bits each, 3.66 samples
// a bit. The bits are replayed one a clock, the inverted timing bits are
// dropped and checked, and 32-bit words go into a small memory together
// with a running CRC. A good row is then handed to the 40 MHz side, which
// presents it as the four 32-byte parts the cache already understands.
module dense(input wire fast, clk, pad,
    output wire legacy,
    // Measurements for the Pi: one {index, value} pair at a time, the next
    // after each took. 128 to 131 count sync pulses, timing bit failures,
    // complete rows and rows with a good CRC. Nothing counts before enable:
    // until the Pi's server has answered once, the screen holds whatever was
    // there before it. Built with LINK_SCOPE, 0 to 127 count runs by colour
    // and length in samples.
    // 132 to 134 are the three words of extra, and 256 to 2303 read another
    // module's capture, which starts when mark toggles: at the first sync
    // pulse after enable.
    input wire enable, input wire took, output wire [47:0] diag, input wire [95:0] extra,
    output wire [10:0] probe_at, input wire [7:0] probe_word, output reg mark=0,
    output reg incoming=0, output reg [23:0] number, output reg [2:0] part,
    output reg [31:0] hint, output reg [255:0] chunk);
    wire q0, q1;
`ifdef SIM
    reg r=0, f=0, s0=0, s1=0;
    always @(posedge fast) begin r<=pad; s0<=r; s1<=f; end
    always @(negedge fast) f<=pad;
    assign q0=s0, q1=s1;
`else
    IDDRX1F capture(.D(pad),.SCLK(fast),.RST(1'b0),.Q0(q0),.Q1(q1));
`endif
    // White is a low pad. a is the earlier sample of the pair.
    reg a=0, b=0;
    always @(posedge fast) begin a<=!q0; b<=!q1; end
    assign legacy=a;

    // Run lengths, with a lone odd sample ignored.
    reg level=0, ended=0, was=0;
    reg [5:0] run=0, length=0;
    wire [5:0] two=run>=62 ? 6'd63 : run+6'd2;
    always @(posedge fast) begin
        ended<=0;
        if(a==level && b==level) run<=two;
        else if(a==level) begin ended<=1; length<=run==63 ? 6'd63 : run+1'b1; was<=level; level<=b; run<=1; end
        else if(b==a) begin ended<=1; length<=run; was<=level; level<=a; run<=2; end
        else run<=two;
    end
    // Bits in a run. 15 is the sync pulse, 14 is anything that ends a row.
    reg [3:0] bits;
    always @* begin
        if(length<2) bits=0;
        else if(length<6) bits=1;
        else if(length<10) bits=2;
        else if(length<13) bits=3;
        else if(length<17) bits=4;
        else if(length<21) bits=5;
        else if(length<24) bits=6;
        else if(length<28) bits=7;
        else if(length<32) bits=8;
        else if(was && length>=56 && length<=60) bits=15;
        else bits=14;
    end
    // Classified a clock later, so that everything below starts from
    // flip-flops.
    reg [3:0] kind=0;
    reg [1:0] enabled=0;
    wire live=enabled[1];
    reg [5:0] measure=0;
    reg over=0, colour=0;
    always @(posedge fast) begin
        kind<=bits; measure<=length; over<=ended; colour<=was;
        enabled<={enabled[0],enable};
    end
`ifdef LINK_SCOPE
    // How long the runs really are.
    reg [15:0] histogram[0:127];
    reg [6:0] bin=0;
    reg [15:0] old=0;
    reg tally=0;
    integer n;
    initial for(n=0;n<128;n=n+1) histogram[n]=0;
    // Only runs inside a dense row count, and counting stops for good when
    // the first bin is half full, so that the shape is not lost to saturation.
    reg counting=0, frozen=0;
    always @(posedge fast) begin
        if(over && kind==15) counting<=1;
        else if(over && kind==14) counting<=0;
        tally<=over && counting && !frozen && live;
        bin<={colour,measure};
        old<=histogram[{colour,measure}];
        if(tally) begin
            histogram[bin]<=old+1'b1;
            if(old[14:0]==15'h7fff) frozen<=1;
        end
    end
`endif
    // Runs wait here while earlier ones are replayed a bit a clock.
    reg [4:0] queue[0:15];
    reg [3:0] head=0, tail=0;
    always @(posedge fast) if(over && kind!=0) begin
        queue[head]<={colour,kind};
        head<=head+1'b1;
    end
    wire [4:0] front=queue[tail];
    wire waiting=head!=tail;

    function automatic [31:0] step(input [31:0] prev,input bit_in);
        step=(prev>>1)^((prev[0]^bit_in)?32'hedb88320:0);
    endfunction
    // Replay: one bit a clock when there is one. Registered, so that the
    // framing below starts from flip-flops.
    reg [3:0] left=0;
    reg value=0, bit_valid=0, bit_now=0, sync_now=0, stop_now=0;
    always @(posedge fast) begin
        bit_valid<=0; sync_now<=0; stop_now<=0;
        if(left!=0) begin
            left<=left-1'b1;
            bit_valid<=1; bit_now<=value;
        end else if(waiting) begin
            tail<=tail+1'b1;
            value<=front[4];
            if(front[3:0]==15) sync_now<=1;
            else if(front[3:0]==14) stop_now<=1;
            else begin
                bit_valid<=1; bit_now<=front[4];
                left<=front[3:0]-1'b1;
            end
        end
    end
    reg [31:0] syncs=0, slips=0, rows=0, goods=0;
    reg done=0;
    // Framing: drop and check the timing bits, pack words, run the CRC.
    reg active=0, skip=0, last=0, bank=0, good=0, flip=0, summing=0;
    reg [2:0] seven=0;
    reg [10:0] count=0;
    reg [31:0] word=0, crc=0;
    reg [31:0] memory[0:127];
    reg store=0;
    reg [6:0] store_at=0;
    reg [31:0] store_word=0;
    reg finish=0;
    always @(posedge fast) begin
        store<=0;
        finish<=0;
        if(store) memory[store_at]<=store_word;
        if(finish) begin
            good<=store_word==~crc;
            bank<=!bank;
            flip<=!flip;
        end
        if(sync_now && live) mark<=!mark;
        if(sync_now && live) syncs<=syncs+1'b1;
        if(finish && live) rows<=rows+1'b1;
        done<=finish;
        if(done && good && live) goods<=goods+1'b1;
        if(bit_valid && active && !skip && seven==7 && bit_now==last && live) slips<=slips+1'b1;
        if(sync_now) begin
            active<=1; skip<=1; seven<=0; count<=0; crc<=~32'b0; summing<=1;
        end else if(stop_now) active<=0;
        else if(bit_valid && active) begin
            if(skip) skip<=0;
            else if(seven==7) begin
                seven<=0;
                if(bit_now==last) active<=0;
            end else begin
                seven<=seven+1'b1;
                last<=bit_now;
                word<={bit_now,word[31:1]};
                if(summing) crc<=step(crc,bit_now);
                if(count==1087) summing<=0;
                count<=count+1'b1;
                if(count[4:0]==31) begin
                    store<=1;
                    store_at<={bank,count[10:5]};
                    store_word<={bit_now,word[31:1]};
                end
                if(count==1119) begin finish<=1; active<=0; end
            end
        end
    end

    // One measurement at a time crosses to the 40 MHz side.
`ifdef LINK_SCOPE
    localparam [11:0] FIRST=0;
`else
    localparam [11:0] FIRST=128;
`endif
    reg [11:0] which=FIRST;
    reg [31:0] held=0, measured=0;
    reg ask=0, answer=0;
    reg [2:0] ask_seen=0, answer_seen=0;
    wire [31:0] counter=which[1:0]==0 ? syncs : which[1:0]==1 ? slips : which[1:0]==2 ? rows : goods;
    always @(posedge fast) begin
        ask_seen<={ask_seen[1:0],ask};
        if(ask_seen[2]!=ask_seen[1]) begin
`ifdef LINK_SCOPE
            measured<=!which[7] ? {16'b0,histogram[which[6:0]]} : counter;
`else
            measured<=counter;
`endif
            answer<=!answer;
        end
    end
    always @(posedge clk) begin
        answer_seen<={answer_seen[1:0],answer};
        if(answer_seen[2]!=answer_seen[1]) held<=measured;
        if(took) begin
            which<=which==134 ? 12'd256 : which==2303 ? FIRST : which+1'b1;
            ask<=!ask;
        end
    end
    assign probe_at=which[10:0];
    assign diag={4'b0,which,which[11:8]!=0 ? {24'b0,probe_word} : which==132 ? extra[31:0] : which==133 ? extra[63:32] : which==134 ? extra[95:64] : held};
    // The 40 MHz side. A finished bank is not written again for a row time.
    reg [2:0] seen=0;
    reg [5:0] at=0;
    reg busy=0, from=0, pace=0;
    reg [31:0] tag=0;
    wire [31:0] read=memory[{from,at}];
    always @(posedge clk) begin
        seen<={seen[1:0],flip};
        incoming<=0;
        if(seen[2]!=seen[1] && !busy) begin
            if(good) begin busy<=1; at<=0; from<=!bank; end
        end else if(busy && !pace) pace<=1;
        else if(busy) begin
            // Every other clock, so that parts are sixteen clocks apart.
            pace<=0;
            at<=at+1'b1;
            if(at==0) tag<=read;
            else if(at==1) hint<=read;
            else if(at<34) chunk<={read,chunk[255:32]};
            // After each eight words one part is complete.
            if(at>=2 && at<34 && at[2:0]==1) begin
                if(tag[7:3]==5'b10101 && (tag[2:0]==0 || at==9)) begin
                    incoming<=1;
                    number<=tag[31:8];
                    part<=tag[2:0]==0 ? {1'b0,at[4:3]-2'd1} : tag[2:0];
                end
            end
            if(at==34 || (at==10 && tag[2:0]!=0)) busy<=0;
        end
    end
endmodule

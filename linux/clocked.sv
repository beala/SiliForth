// The display link received with its own clock, on the second data lane.
//
// The lane is deserialized seven bits at a time by the 350 MHz display clock
// and handed over at a seventh of the bit rate, 100 MHz. Here the bits are
// put back in time order, a sync word after a run of zeros fixes where bytes
// begin, and the bytes that follow are packed into 32-bit words with a
// running CRC. A good row is handed to the 40 MHz side, which presents it as
// the four 32-byte parts the cache already understands. The row carries the
// same 140 bytes as a dense row (linux/dense.h), as real bytes.
module clocked(input wire clk, dsi_clk, pad,
`ifdef SIM
    input wire sim_clk, input wire [6:0] sim_q,
`endif
    // The divided clock's cycles in 2^20 of ours, over 512, with the input
    // delay chosen and whether it is settled in the top bits, then sync
    // words found and rows with a good CRC. The last two change on the other
    // clock.
    output wire [31:0] rate, output reg [31:0] found=0, output reg [31:0] passed=0,
    // For bring-up. With probe_at under 1024, one of 1,024 words as the
    // deserializer gave them. From 1024, the good rows counted at each of
    // the 32 input delays of the last sweep.
    input wire [10:0] probe_at, output reg [7:0] probe_word,
    output reg incoming=0, output reg [23:0] number, output reg [2:0] part,
    output reg [31:0] hint, output reg [255:0] chunk);
    wire sclk;
    wire [6:0] q;
    reg load=0, move=0;
`ifdef SIM
    assign sclk=sim_clk, q=sim_q;
`else
    // Lattice's start order: hold the edge clock, reset, release, run.
    reg stop=1, rst=1;
    reg [7:0] boot=0;
    always @(posedge clk) begin
        if(!boot[7]) boot<=boot+1'b1;
        if(boot==40) rst<=0;
        if(boot==80) stop<=0;
    end
    wire eclk;
    ECLKSYNCB gate(.ECLKI(dsi_clk),.STOP(stop),.ECLKO(eclk));
    CLKDIVF #(.DIV("3.5")) divide(.CLKI(eclk),.RST(rst),.ALIGNWD(1'b0),.CDIVX(sclk));
    wire late;
    DELAYF #(.DEL_MODE("USER_DEFINED"),.DEL_VALUE(0)) shift(.A(pad),.LOADN(!load),.MOVE(move),.DIRECTION(1'b0),.Z(late));
    IDDR71B lane(.D(late),.SCLK(sclk),.ECLK(eclk),.RST(rst),.ALIGNWD(1'b0),
        .Q0(q[0]),.Q1(q[1]),.Q2(q[2]),.Q3(q[3]),.Q4(q[4]),.Q5(q[5]),.Q6(q[6]));
`endif
    // The pad carries the lane inverted, and within a word the bits arrive
    // in the order Q4 Q5 Q6 Q0 Q1 Q2 Q3: measured on the board, the same on
    // two starts. In fresh and in history a higher index is a later bit.
    reg [6:0] fresh=0;
    reg [36:0] history=0;
    always @(posedge sclk) begin
        fresh<=~{q[3],q[2],q[1],q[0],q[6],q[5],q[4]};
        history<={fresh,history[36:7]};
    end
    // Eight zero bits, then the bytes a5 3c, ending at any of the seven
    // newest bits.
    wire [6:0] match;
    genvar g;
    generate for(g=0;g<7;g=g+1) begin : seek
        assign match[g]=history[30+g -: 24]==24'h3ca500;
    end endgenerate
    reg [2:0] where;
    always @* casez(match)
        7'b??????1: where=0;
        7'b?????10: where=1;
        7'b????100: where=2;
        7'b???1000: where=3;
        7'b??10000: where=4;
        7'b?100000: where=5;
        default: where=6;
    endcase
    wire [6:0] newest=history[36:30];
    // Seven bits in, a byte out in seven clocks of eight.
    reg running=0, begun=0, have=0, finish=0;
    reg [13:0] kept=0;
    reg [2:0] held=0;
    reg [7:0] byte_now=0;
    wire [13:0] joined=kept | ({7'b0,newest}<<held);
    always @(posedge sclk) begin
        have<=0;
        begun<=0;
        if(!running) begin
            if(|match) begin
                running<=1;
                begun<=1;
                kept<={7'b0,newest>>(where+3'd1)};
                held<=3'd6-where;
                found<=found+1'b1;
            end
        end else if(finish) running<=0;
        else if(held!=0) begin
            byte_now<=joined[7:0];
            have<=1;
            kept<={8'b0,joined[13:8]};
            held<=held-1'b1;
        end else begin
            kept<=joined;
            held<=7;
        end
    end
    function automatic [31:0] step8(input [31:0] prev,input [7:0] value);
        integer i;
        begin
            step8=prev;
            for(i=0;i<8;i=i+1) step8=(step8>>1)^((step8[0]^value[i])?32'hedb88320:0);
        end
    endfunction
    // Bytes to words, least significant first: tag, hint, 32 of data, CRC.
    reg collecting=0, bank=0, good=0, flip=0, store=0, done=0;
    reg [1:0] byte_at=0;
    reg [5:0] word_at=0;
    reg [31:0] word=0, crc=0, store_word=0;
    reg [6:0] store_at=0;
    reg [31:0] memory[0:127];
    always @(posedge sclk) begin
        store<=0;
        finish<=0;
        done<=finish;
        if(store) memory[store_at]<=store_word;
        if(finish) begin
            good<=store_word==~crc;
            bank<=!bank;
            flip<=!flip;
        end
        if(done && good) passed<=passed+1'b1;
        if(begun) begin
            collecting<=1; byte_at<=0; word_at<=0; crc<=~32'b0;
        end else if(have && collecting) begin
            word<={byte_now,word[31:8]};
            if(word_at!=34) crc<=step8(crc,byte_now);
            byte_at<=byte_at+1'b1;
            if(byte_at==3) begin
                store<=1;
                store_at<={bank,word_at};
                store_word<={byte_now,word[31:8]};
                word_at<=word_at+1'b1;
                if(word_at==34) begin finish<=1; collecting<=0; end
            end
        end
    end
    // How fast the divided clock runs.
    reg [9:0] beat=0;
    always @(posedge sclk) beat<=beat+1'b1;
    reg [2:0] beat_seen=0;
    reg [19:0] window=0;
    reg [31:0] beats=0;
    reg [23:0] counted=0;
    always @(posedge clk) begin
        beat_seen<={beat_seen[1:0],beat[9]};
        window<=window+1'b1;
        if(window==0) begin counted<=beats[23:0]; beats<=0; end
        else if(beat_seen[2]!=beat_seen[1]) beats<=beats+1'b1;
    end
    // Where in the bit the data is sampled. The clock reaches the
    // deserializer later than the data does, by an amount nobody specifies,
    // so the data is delayed to match: 32 settings 100 ps apart, two bit
    // times in all, are each tried for 26 ms and the rows that pass their
    // CRC counted. The middle of the longest run of settings that passed
    // more than half as many as the best one is kept. With no rows to see,
    // the sweep repeats.
    reg settled=0;
    reg [1:0] phase=0;
    reg [4:0] setting=0, choice=0, run=0, longest=0, last=0;
    reg [7:0] todo=0, tally=0, peak=0;
    reg [7:0] score[0:31];
    wire [7:0] score_now=score[setting];
    reg arrived=0;
    always @(posedge clk) begin
        load<=0;
        if(todo!=0) begin
            // One step of the delay for each pulse.
            move<=!move;
            if(move) todo<=todo-1'b1;
        end else case(phase)
        0: if(arrived && tally!=255) tally<=tally+1'b1;
           else if(window==0) begin
               score[setting]<=tally;
               if(tally>peak) peak<=tally;
               tally<=0;
               setting<=setting+1'b1;
               if(setting==31) begin phase<=1; run<=0; longest<=0; end
               else todo<=4;
           end
        1: begin
               // The longest run, by where it ends.
               if(score_now>{1'b0,peak[7:1]}) begin
                   run<=run+1'b1;
                   if(run>=longest) begin longest<=run+1'b1; last<=setting; end
               end else run<=0;
               setting<=setting+1'b1;
               if(setting==31) begin phase<=2; load<=1; end
           end
        2: if(longest==0) begin phase<=0; peak<=0; end
           else begin
               choice<=last-(longest>>1);
               todo<={1'b0,last-(longest>>1),2'b0};
               phase<=3;
               settled<=1;
           end
        default: ;
        endcase
    end
    assign rate={settled,2'b0,choice,counted};
    // Four captures of 256 words, each from just after a sync word, taken
    // at input delays 0, 800, 1600 and 2400 ps.
    reg [7:0] scope[0:1023];
    reg [9:0] grab_at=0;
    reg [2:0] chunk_at=0;
    reg grabbing=0;
    always @(posedge sclk) begin
        if(grabbing) begin
            scope[grab_at]<={1'b0,q};
            grab_at<=grab_at+1'b1;
            if(&grab_at[7:0]) begin grabbing<=0; chunk_at<=chunk_at+1'b1; end
        end else if(begun && !chunk_at[2] && phase==0 && todo==0 && setting=={chunk_at[1:0],3'b0}) begin
            grabbing<=1; grab_at<={chunk_at[1:0],8'b0};
        end
    end
    reg [7:0] scope_word;
    always @(posedge clk) begin
        scope_word<=scope[probe_at[9:0]];
        probe_word<=probe_at[10] ? score[probe_at[4:0]] : scope_word;
    end
    // The 40 MHz side. A finished bank is not written again for a row time.
    reg [2:0] seen=0;
    reg [5:0] at=0;
    reg busy=0, from=0, pace=0;
    reg [31:0] tag=0;
    wire [31:0] read=memory[{from,at}];
    always @(posedge clk) begin
        seen<={seen[1:0],flip};
        arrived<=seen[2]!=seen[1] && good;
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

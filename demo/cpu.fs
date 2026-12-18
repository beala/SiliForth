\ A Forth CPU, described in Forth. step runs one instruction. Frozen as
\ cpu it becomes a coprocessor that runs compiled words: load NAME, run NAME.
\ Programs sit in code memory, which c@ reads in one clock.
\ An instruction is one cell: opcode in the low byte, argument above it.
\ Opcode bits 7:6 say how the stack moves: 0 same, 1 push, 2 pop, 3 pop two.
\ Bit 5 points the two local read ports at the return stack. Bit 4, or a pop,
\ takes the new top from port a.
register pc
register sp
register top
register rp
: nip swap drop ;
\ acc op val n -- acc op     val replaces acc if this is opcode n
: when 2 pick = if rot drop swap else drop then ;
: code 255 and ;
: arg 8 arshift ;
: kind 6 rshift 3 and ;
\ ins -- ins x     port a: second cell, loop index, or the picked cell
: a dup 32 and if rp @ else dup code 19 = if sp @ top @ - else sp @ then then s@ ;
\ ins -- ins x     port b: third cell, loop limit, or the output count
: b dup 32 and if rp @ 1 - else dup code 143 = if 500 else sp @ 1 - then then s@ ;
\ ins -- ins flag     a counted loop goes round again
: more a 1 + swap b rot = 0= ;
\ These two expect ( ins acc op ).
: second 2 pick a nip ;
: third 2 pick b nip ;
: alu second top @ + 128 when second top @ - 129 when second top @ * 130 when second top @ and 131 when second top @ or 132 when second top @ xor 133 when ;
: alu2 second top @ < 134 when second top @ = 135 when second top @ lshift 136 when second top @ rshift 137 when second top @ arshift 138 when ;
: base dup kind 3 = if b else dup kind 2 = over 16 and or if a else top @ then then ;
\ Each of these is ( ins -- ins x ) and reads only the old state.
: newtop base over code alu alu2 top @ 0= 1 when top @ 8 lshift 3 pick arg 255 and or 9 when 2 pick arg 64 when drop ;
: newsp dup kind dup 1 = if drop 1 else dup 2 = if drop -1 else 3 = if -2 else 0 then then then sp @ + ;
: newpc pc @ 1 + over code 2 pick arg 6 when 2 pick more nip if 2 pick arg else pc @ 1 + then 39 when pc @ 8 when top @ if pc @ 1 + else 2 pick arg then 141 when drop ;
: newrp rp @ over code rp @ 1 - 113 when rp @ 1 + 142 when 2 pick more nip if rp @ else rp @ 2 - then 39 when drop ;
\ The one local store a step may make.
: stores dup kind 1 = over code -1 18 when -1 142 when -1 39 when -1 143 when drop ;
: where sp @ 1 + over code sp @ 18 when rp @ 1 + 142 when rp @ 39 when 500 143 when drop ;
: what top @ over code second 1 + 39 when third 1 + 143 when drop ;
: exec newtop swap newsp swap newpc swap newrp swap stores swap where swap what nip rot if swap s! else drop drop then rp ! pc ! sp ! top ! ;
\ Memory instructions are real branches: m@, m! and emit to the output ring.
\ One test lets every other instruction skip all three.
: slow dup code dup 5 = over 192 = or swap 143 = or ;
: mem slow if dup code 5 = if top @ m@ top ! then dup code 192 = if a top @ m! then dup code 143 = if top @ over b nip 3145728 + m! then then ;
: step pc @ c@ mem exec ;
: cpu begin step again ;
\ A short word that touches most instructions. With it loaded, freeze cpu
\ checks the circuit against step for 64 instructions of a real program.
: selftest 3 0 do i 5 + dup 900 m! 900 m@ = if 65 i + emit then loop 7 2 lshift dup 1 rshift over 1 arshift xor swap 0= or 1 2 rot over 1 pick - * + and ;
load selftest

\ Sound from Forth. The dashboard's Listen button plays a ring of samples in
\ coprocessor memory: cell 1179648 counts the samples written so far, cell
\ 1179649 is the sample rate, and sample k is cell 1212416 + (k and 32767),
\ a signed 16-bit value. Write samples first, then the count.
\
\ This is a bell by modal synthesis: a struck object rings as a sum of decaying
\ sine waves. Each of the 11 modes (Risset's bell, on A 440) is a point going
\ round a circle: x = x - e*y, then y = y + e*x, each then losing 1/2^k of
\ itself. e sets the pitch and k the decay. Local cell 2j is x and 2j+1 is y
\ for mode j, and code cell j holds e + 65536 * k.
register h
register acc
register n
register fuel
\ turn ( -- t )  the new value of local cell h: one half of one mode's step.
: turn h @ 1 rshift c@ h @ 1 xor s@ 13 arshift over 65535 and * 1 arshift h @ s@ swap h @ 1 and if + else - then dup rot 16 rshift arshift - ;
\ The x of every mode is summed into acc. The sample is that sum.
: half turn dup 8 arshift h @ 1 and if drop 0 then acc @ + acc ! h @ s! ;
: out acc @ 5 arshift n @ 32767 and 1212416 + m! n @ 1 + dup n ! 1179648 m! 0 acc ! 0 h ! fuel @ 1 - fuel ! ;
\ One sample per unit of fuel, half a mode per pass. With no fuel it idles.
: step fuel @ if half h @ 1 + dup h ! 22 = if out then then ;
: bell begin step again ;
\ strike ( -- )  hit it: every mode starts at its own loudness.
: hit1 14952172 0 s! 0 1 s! 10017955 2 s! 0 3 s! 14952172 4 s! 0 5 s! 26913909 6 s! 0 7 s! ;
: hit2 39922298 8 s! 0 9 s! 24970126 10 s! 0 11 s! 21830170 12 s! 0 13 s! 19886388 14 s! 0 15 s! ;
: hit3 19886388 16 s! 0 17 s! 14952172 18 s! 0 19 s! 19886388 20 s! 0 21 s! ;
: strike 0 fuel ! 0 h ! 0 acc ! hit1 hit2 hit3 ;
\ ring ( samples -- )  strike and let the frozen bell play that many samples.
: ring strike fuel ! ;
\ play ( samples -- )  the same in software, slower than you can listen.
: play ring begin step fuel @ 0= until ;
\ Frozen: strike 3 fuel ! freeze bell 0 fuel !   then   bell   and   32000 ring
853553 0 c! 853559 1 c! 854570 2 c! 854581 3 c!
789795 4 c! 791227 5 c! 726530 6 c! 728581 7 c!
729294 8 c! 665818 9 c! 666646 10 c!
16000 1179649 m! 1179648 m@ n ! 0 fuel ! 0 h ! 0 acc !

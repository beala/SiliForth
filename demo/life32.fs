\ Game of Life on a 32x32 wrapping grid held in coprocessor memory.
\ Cell r of the current page is row r, one bit per column. Each generation
\ is written to the other page, then the pages swap.
register page
register fuel
register gen
: nip swap drop ;
: andn swap over or xor ;
: pair over over xor rot rot and ;
: maj 2 pick 2 pick xor and rot rot and or ;
: fa 2 pick 2 pick 2 pick maj 2swap xor rot xor swap ;
: west dup 1 lshift swap 31 rshift or ;
: east dup 1 rshift swap 31 lshift or ;
\ hsum ( row -- ones twos ) counts each cell with its left and right neighbours.
: hsum dup west over east rot fa ;
: line 31 and page @ + m@ ;
\ tally ( x0 c0 s k -- four three ) from the 3x3 block count: is it 4, is it 3.
: tally rot rot pair 2 pick xor over andn 3 pick andn 2swap swap 3 pick and swap andn rot drop ;
: sweep 32 0 do i 1 - line hsum i line dup hsum i 1 + line hsum 6 pick 4 pick 3 pick fa 7 pick 5 pick 4 pick fa tally 6 pick rot and or nip nip nip nip nip nip nip i page @ 32 xor + m! loop ;
\ One generation per unit of fuel. With no fuel the machine idles.
: step fuel @ if sweep page @ 32 xor page ! fuel @ 1 - fuel ! gen @ 1 + gen ! then ;
: life begin step again ;
: .row 32 0 do dup 1 and if 35 else 46 then emit 1 rshift loop drop cr ;
: show 32 0 do i line .row loop ;
: peek fuel @ 0 fuel ! show fuel ! ;
: watch 0 do 1 fuel ! step show cr loop ;
: wipe 64 0 do 0 i m! loop 0 page ! 0 fuel ! 0 gen ! ;
\ An R-pentomino in the middle. It keeps changing for hundreds of generations.
\ freeze checks 64 passes from the state it finds, so give it fuel first:
\ 64 fuel ! freeze life 0 fuel !
wipe 196608 14 m! 98304 15 m! 65536 16 m!

\ Game of Life on an 8x8 wrapping grid, as a machine that runs by itself.
\ Row r is byte r of lo (rows 0..3) and hi (rows 4..7). Bit 0 is the left column.
\ Every cell is updated at once: the neighbour counts are bit planes.
register lo
register hi
register fuel
register gen
: andn swap over or xor ;
: pair over over xor rot rot and ;
: maj 2 pick 2 pick xor and rot rot and or ;
: fa 2 pick 2 pick 2 pick maj 2swap xor rot xor swap ;
: west dup 1 lshift -16843010 and swap 7 rshift 16843009 and or ;
: east dup 1 rshift 2139062143 and swap 7 lshift -2139062144 and or ;
\ hsum ( w -- ones twos ) counts each cell with its left and right neighbours.
: hsum dup west over east rot fa ;
: up swap 8 lshift swap 24 rshift or ;
: down swap 8 rshift swap 24 lshift or ;
: trio over over up rot rot over swap down ;
\ rule ( cells a1 b1 a0 b0 -- next ) a is this half's hsum, b the other half's.
\ A cell lives when its 3x3 block holds 3, or holds 4 and it is alive.
: rule trio fa 2swap trio fa rot rot pair 2 pick xor over andn 3 pick andn 2swap swap 3 pick and swap andn rot drop rot rot and or ;
: next lo @ hsum hi @ hsum lo @ 3 pick 2 pick 6 pick 5 pick rule hi @ 2 pick 5 pick 5 pick 8 pick rule hi ! lo ! drop drop drop drop ;
\ One generation per unit of fuel. With no fuel the machine idles.
: step fuel @ if next fuel @ 1 - fuel ! gen @ 1 + gen ! then ;
: life begin step again ;
: .row 8 0 do dup 1 and if 35 else 46 then emit 1 rshift loop cr ;
: show lo @ 4 0 do .row loop drop hi @ 4 0 do .row loop drop ;
\ A glider.
459778 lo ! 0 hi ! 0 fuel ! 0 gen !
\ peek shows a grid that belongs to one generation, even on a free run.
: peek fuel @ 0 fuel ! show fuel ! ;
\ watch ( n -- ) shows n generations one at a time. The step is for software:
\ a running machine has already used the fuel.
: watch 0 do 1 fuel ! step show cr loop ;

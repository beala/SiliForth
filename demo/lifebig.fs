\ Game of Life up to 1024x1024 in coprocessor memory. A row is 32 cells of
\ 32 columns each, so one row is exactly one cache line. Two pages of 32768
\ cells swap each generation. Rows and columns wrap.
register page
register fuel
register gen
register rows
: nip swap drop ;
: andn swap over or xor ;
: pair over over xor rot rot and ;
: maj 2 pick 2 pick xor and rot rot and or ;
: fa 2 pick 2 pick 2 pick maj 2swap xor rot xor swap ;
: tally rot rot pair 2 pick xor over andn 3 pick andn 2swap swap 3 pick and swap andn rot drop ;
\ hs ( leftbit word nextword -- ones twos ) a word with its neighbours across both edges.
: hs 31 lshift over 1 rshift or rot 2 pick 1 lshift or rot fa ;
: above dup 0= if drop rows @ then 1 - ;
: below 1 + dup rows @ = if drop 0 then ;
: at swap 5 lshift + page @ + m@ ;
: edge 31 at 31 rshift ;
\ The state while sweeping a row is ( row c0 c1 c2 left ): this column's word
\ in the rows above, here and below, and the three top bits to its left.
: start dup above 0 at over 0 at 2 pick below 0 at 3 pick above edge 4 pick edge 1 lshift or 4 pick below edge 2 lshift or ;
: fetch3 5 pick above over at swap 6 pick over at swap 7 pick below swap at ;
: rule 3 pick 1 and 7 pick 4 pick hs 5 pick 1 rshift 1 and 8 pick 5 pick hs 7 pick 2 rshift 9 pick 6 pick hs 5 pick 4 pick 3 pick fa 6 pick 5 pick 4 pick fa tally 13 pick rot and or nip nip nip nip nip nip ;
: advance 6 pick 31 rshift 6 pick 31 rshift 1 lshift or 5 pick 31 rshift 2 lshift or 7 roll drop 6 roll drop 5 roll drop 4 roll drop ;
: sweep rows @ 0 do i start 32 0 do i 1 + 31 and fetch3 rule 8 pick 5 lshift i + page @ 32768 xor + m! advance loop drop drop drop drop drop loop ;
\ The header after the two pages tells a viewer which page is current.
: publish page @ 65536 m! gen @ 65537 m! rows @ 65538 m! ;
: step fuel @ if sweep page @ 32768 xor page ! fuel @ 1 - fuel ! gen @ 1 + gen ! publish then ;
: life begin step again ;
\ soup ( seed -- ) fills the current page with noise. sync pushes every changed
\ cell out to the Pi by reading 128 KiB of cells that are never written.
: soup rows @ 32 * 0 do dup 13 lshift xor dup 17 rshift xor dup 5 lshift xor dup i page @ + m! loop drop publish ;
: sync 1024 0 do i 32 * 2097152 + m@ drop loop ;
\ A small case to check the frozen machine against: four rows of 1024.
0 page ! 0 gen ! 4 rows ! 1 soup 64 fuel !

\ Drawing on the display from Forth. The display is coprocessor memory:
\ cell 1048576 + x + 320 * y is the pixel at (x, y), and its value is the
\ colour, 65536 * red + 256 * green + blue. So a frozen machine can paint.
register x
register y
register t
register fuel
\ plot ( colour x y -- )  Multiplying by a constant would use up one of the
\ FPGA's few multipliers, so 320 * is two shifts, and so on below.
: plot dup 8 lshift swap 6 lshift + + 1048576 + m! ;
\ The Mandelbrot count from demo/mandelbrot.fs: pixel ( cr ci -- n ), n up to 32.
: sq dup * ;
: done over sq over sq + 67108864 swap < 3 pick 31 = or ;
: next-real over sq over sq - 12 arshift 6 pick + ;
: next-imag 2 pick 2 pick * 11 arshift 6 pick + ;
: advance done rot rot next-real next-imag 2swap drop drop 2swap swap 1 + swap 2swap rot ;
: pixel 0 2 pick 2 pick begin advance until drop drop rot drop swap drop ;
\ colour ( n -- colour ) black inside the set, a palette that turns with t outside.
: colour dup 32 = if drop 0 else t @ + 31 and dup 19 lshift over 11 lshift or swap 2 lshift 255 swap - or then ;
: by37 dup 5 lshift over 2 lshift + + ;
: dot x @ by37 8192 - y @ by37 4440 - pixel colour x @ y @ plot ;
\ Move on one pixel. After the last one start again with the palette turned.
: onward x @ 1 + dup 320 = if drop 0 y @ 1 + else y @ then dup 240 = if drop 0 t @ 1 + else t @ then t ! y ! x ! ;
\ One pixel per unit of fuel. With no fuel the machine idles.
: step fuel @ if dot onward fuel @ 1 - fuel ! then ;
: paint begin step again ;
\ In software: n draw paints the next n pixels.
: draw 0 do 1 fuel ! step loop ;
\ Frozen: 64 fuel ! freeze paint 0 fuel !   then   paint   and   76800 fuel !
0 x ! 0 y ! 0 t ! 0 fuel !

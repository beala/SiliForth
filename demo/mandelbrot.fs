\ Q12 coordinates. The loop carries cr ci count zr zi.
: sq dup * ;
\ Start at z=c. Test this z and reuse both squares for the next one.
: done over sq over sq + 67108864 swap < 3 pick 31 = or ;
: next-real over sq over sq - 12 arshift 6 pick + ;
: next-imag 2 pick 2 pick * 11 arshift 6 pick + ;
: advance done rot rot next-real next-imag 2swap drop drop 2swap swap 1 + swap 2swap rot ;
: pixel 0 2 pick 2 pick begin advance until drop drop rot drop swap drop ;
: shade dup 32 = if drop 35 else dup 3 < if drop 32 else dup 5 < if drop 46 else dup 9 < if drop 43 else drop 42 then then then then emit ;
: row 65 0 do i 192 * 8192 - over pixel shade loop drop cr ;
: mandel 25 0 do i 384 * 4608 - row loop ;
mandel

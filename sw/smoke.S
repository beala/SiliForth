// Read four Pi-generated words at conflicting cache indices. Revisit the
// first after eviction and test a masked store through the remote stack.
.section .text
.global _start
_start:
    li sp,0x40010000
    li t0,0x40030000
    li t1,0x10000
    li t2,4
    li t3,0
loop:
    lw t4,0(t0)
    xor t3,t3,t4
    add t0,t0,t1
    addi t2,t2,-1
    bnez t2,loop
    li t0,0x40030000
    lw t4,0(t0)
    add t3,t3,t4
    sw t3,-4(sp)
    li t1,0xab
    sb t1,-3(sp)
    fence rw,rw
    lw t2,-4(sp)
    li t0,0x40020000
    sw t2,0(t0)
    fence rw,rw
    li a0,80
    li t0,0xf0001000
    sb a0,0(t0)
halt:
    j halt

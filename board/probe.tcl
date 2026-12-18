if {[jtag cget lfe5u25f.tap -idcode] ne "0x41111043"} {shutdown error}
svf -tap lfe5u25f.tap -quiet build/top.svf
irscan lfe5u25f.tap 0x32
puts READY
flush stdout
while {[gets stdin line] >= 0} {
    if {$line eq "end"} {break}
    runtest 16
    set fields [drscan lfe5u25f.tap 32 0x[lindex $line 0] 32 0x[lindex $line 1] 32 0x[lindex $line 2] 32 0x[lindex $line 3] 8 0]
    puts "SCAN [join $fields { }]"
    flush stdout
}
shutdown

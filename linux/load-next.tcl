if {[jtag cget lfe5u25f.tap -idcode] ne "0x41111043"} {shutdown error}
svf -tap lfe5u25f.tap -quiet build/linux/current.svf
shutdown

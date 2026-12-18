"""Add suspend-to-Pi to the pinned OpenSBI tree. Safe to run twice."""
import sys
root = sys.argv[1]
p = root + '/platform/litex/vexriscv/platform.c'
s = open(p).read()
if 'quadrf-reload' in s:
    sys.exit(0)
a = '#include <sbi/sbi_hart.h>\n'
assert s.count(a) == 1
s = s.replace(a, a + '#include <sbi/sbi_console.h>\n#include <sbi/sbi_error.h>\n'
              '#include <sbi/sbi_hsm.h>\n#include <sbi/sbi_scratch.h>\n'
              '#include <sbi/sbi_ecall_interface.h>\n')
a = 'static int vex_early_init(bool cold_boot)\n{\n\treturn 0;\n}'
assert s.count(a) == 1
s = s.replace(a, r'''/*
 * Suspend to Pi RAM. Guest memory lives on the Pi, so a full FPGA reload
 * loses only hart state and the write-back cache in front of that memory.
 * Record where to resume, push every dirty cache line out by filling all
 * four ways of all 128 sets with lines from backing RAM that the guest
 * never writes, tell the Pi, then wait to be reset.
 */
extern unsigned long _qr_resume;

static int vex_hart_suspend(u32 suspend_type)
{
	volatile u32 *spare = (volatile u32 *)0x44000000;
	u32 i, sink = 0;

	if (suspend_type != SBI_HSM_SUSPEND_NON_RET_DEFAULT)
		return SBI_ENOTSUPP;
	_qr_resume = sbi_scratch_thishart_ptr()->warmboot_addr;
	for (i = 0; i < 65536 / 4; i += 16)
		sink += spare[i];
	(void)sink;
	sbi_putc(0x1e);
	sbi_putc(0x51);
	sbi_putc(0x53);
	while (1)
		;
	return 0;
}

static const struct sbi_hsm_device vex_hsm = {
	.name = "quadrf-reload",
	.hart_suspend = vex_hart_suspend,
};

static int vex_early_init(bool cold_boot)
{
	if (cold_boot)
		sbi_hsm_set_device(&vex_hsm);
	return 0;
}''')
open(p, 'w').write(s)
p = root + '/firmware/fw_base.S'
s = open(p).read()
a = '_start:\n\t/* Find preferred boot HART id */\n'
assert s.count(a) == 1
s = s.replace(a, '_start:\n\t/* A reset after suspend continues at the saved warm boot entry */\n'
              '\tlla\tt0, _qr_resume\n\tREG_L\tt1, 0(t0)\n\tbeqz\tt1, 1f\n'
              '\tREG_S\tzero, 0(t0)\n\tjr\tt1\n1:\n\t/* Find preferred boot HART id */\n')
s += '\n\t.section .data\n\t.align 3\n\t.globl _qr_resume\n_qr_resume:\n\tRISCV_PTR\t0\n'
open(p, 'w').write(s)

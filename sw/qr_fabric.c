// SPDX-License-Identifier: GPL-2.0 OR MIT
// Guest only. Expose exactly one private register page to PID 1, and let
// PID 1 suspend the machine by writing to the same device.
#include <linux/fs.h>
#include <linux/init.h>
#include <linux/mm.h>
#include <linux/io.h>
#include <linux/suspend.h>
#include <asm/sbi.h>
#include <asm/suspend.h>

static int qr_map(struct file *file, struct vm_area_struct *vma)
{
    if (vma->vm_pgoff || vma->vm_end - vma->vm_start != 4096)
        return -EINVAL;
    vma->vm_page_prot = pgprot_noncached(vma->vm_page_prot);
    return vm_iomap_memory(vma, 0xf0020000, 4096);
}
// The firmware here reports SBI 1.0, so the kernel does not offer system
// suspend by itself. Use the hart suspend call, which that version has.
// The firmware flushes memory to the Pi and waits for the FPGA to be
// reloaded. Execution continues in the kernel's resume entry.
static int qr_finish(unsigned long arg, unsigned long entry, unsigned long context)
{
    struct sbiret ret = sbi_ecall(SBI_EXT_HSM, SBI_EXT_HSM_HART_SUSPEND,
        SBI_HSM_SUSPEND_NON_RET_DEFAULT, entry, context, 0, 0, 0);
    return ret.error ? sbi_err_map_linux_errno(ret.error) : 0;
}
static int qr_enter(suspend_state_t state)
{
    return cpu_suspend(0, qr_finish);
}
static const struct platform_suspend_ops qr_suspend = {
    .valid = suspend_valid_only_mem,
    .enter = qr_enter,
};
static ssize_t qr_write(struct file *file, const char __user *data, size_t size, loff_t *pos)
{
    int rc = pm_suspend(PM_SUSPEND_MEM);
    return rc ? rc : size;
}
static const struct file_operations qr_ops = { .mmap = qr_map, .write = qr_write };
static int __init qr_init(void)
{
    suspend_set_ops(&qr_suspend);
    return register_chrdev(240, "qrfabric", &qr_ops);
}
device_initcall(qr_init);

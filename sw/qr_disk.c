// SPDX-License-Identifier: GPL-2.0 OR MIT
// Guest only. A disk that is a file on the Pi.
//
// Guest memory lives on the Pi too, so the Pi copies a block between its
// image and a page of ours by itself. One request a block crosses the link:
// block number, page, and whether to read or write. The FPGA's cache makes
// its own copies of that page agree first (see linux/cache.sv).
#include <linux/blkdev.h>
#include <linux/init.h>
#include <linux/io.h>
#include <linux/module.h>

#define QD_REG   0xf0001010
#define QD_READ  1
#define QD_WRITE 2
#define QD_SIZE  3
#define QD_BLOCK 4096

static void __iomem *qd_reg;
static struct page *qd_spare;

static u32 qd_ask(u32 op, u32 block, phys_addr_t page)
{
    unsigned long flags;
    u32 answer;

    local_irq_save(flags);
    writel(block, qd_reg);
    writel((page - 0x40000000) >> 12, qd_reg + 4);
    writel(op, qd_reg + 8);
    answer = readl(qd_reg + 8);
    // The processor's own data cache may still hold the page as it was.
    if (op == QD_READ)
        asm volatile(".word 0x500f");
    local_irq_restore(flags);
    return answer;
}
static void qd_submit_bio(struct bio *bio)
{
    u32 block = bio->bi_iter.bi_sector >> 3;
    bool write = op_is_write(bio_op(bio));
    struct bio_vec bvec;
    struct bvec_iter iter;
    u32 bad = 0;

    bio_for_each_segment(bvec, bio, iter) {
        if (bvec.bv_offset == 0 && bvec.bv_len == QD_BLOCK) {
            bad |= qd_ask(write ? QD_WRITE : QD_READ, block,
                          page_to_phys(bvec.bv_page));
        } else {
            // Part of a page: go through a whole page of our own.
            void *spare = page_address(qd_spare);
            void *data = bvec_kmap_local(&bvec);

            bad |= qd_ask(QD_READ, block, page_to_phys(qd_spare));
            if (write) {
                memcpy(spare, data, bvec.bv_len);
                bad |= qd_ask(QD_WRITE, block, page_to_phys(qd_spare));
            } else {
                memcpy(data, spare, bvec.bv_len);
            }
            kunmap_local(data);
        }
        block++;
    }
    if (bad)
        bio_io_error(bio);
    else
        bio_endio(bio);
}
static const struct block_device_operations qd_ops = {
    .owner = THIS_MODULE,
    .submit_bio = qd_submit_bio,
};
static int __init qd_init(void)
{
    struct queue_limits lim = {
        .logical_block_size = QD_BLOCK,
        .physical_block_size = QD_BLOCK,
        .features = BLK_FEAT_SYNCHRONOUS,
    };
    struct gendisk *disk;
    u32 blocks;
    int rc;

    qd_reg = ioremap(QD_REG, 16);
    qd_spare = alloc_page(GFP_KERNEL);
    if (!qd_reg || !qd_spare)
        return -ENOMEM;
    blocks = qd_ask(QD_SIZE, 0, 0x40000000);
    if (!blocks || blocks == ~0u)
        return 0;
    rc = register_blkdev(242, "qd");
    if (rc)
        return rc;
    disk = blk_alloc_disk(&lim, NUMA_NO_NODE);
    if (IS_ERR(disk))
        return PTR_ERR(disk);
    disk->major = 242;
    disk->first_minor = 0;
    disk->minors = 1;
    disk->fops = &qd_ops;
    strscpy(disk->disk_name, "qda", DISK_NAME_LEN);
    set_capacity(disk, (sector_t)blocks << 3);
    return add_disk(disk);
}
device_initcall(qd_init);

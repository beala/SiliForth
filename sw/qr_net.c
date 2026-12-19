// SPDX-License-Identifier: GPL-2.0 OR MIT
// Guest only. A network link whose other end is a tunnel device on the Pi.
//
// It rides on the disk's requests (sw/qr_disk.c): the Pi copies a packet
// from a page of ours, or the next waiting packet into one, by itself. A
// block number with its top bit set marks a request as ours. Packets are
// bare IP, with no Ethernet header and no ARP.
//
// The Pi cannot interrupt us, so we ask for waiting packets on every timer
// tick, and again after sending when the reply says more are waiting.
#include <linux/etherdevice.h>
#include <linux/if_arp.h>
#include <linux/init.h>
#include <linux/input.h>
#include <linux/io.h>
#include <linux/ip.h>
#include <linux/module.h>
#include <linux/netdevice.h>
#include <linux/proc_fs.h>
#include <linux/seq_file.h>
#include <linux/random.h>
#include <linux/timekeeping.h>
#include <linux/timer.h>

#define QN_REG     0xf0001010
#define QN_FILL    1            // the Pi writes our page
#define QN_TAKE    2            // the Pi reads our page
#define QN_ASK     3            // no page involved
#define QN_OURS    0x80000000u
#define QN_MAGIC   0x716e6574u  // the answer to QN_ASK 0
#define QN_RANDOM  1
#define QN_CLOCK   2
#define QN_WAITING 3            // is a packet waiting for us?
#define QN_OURS_IP  4           // our address, as the Pi set it up
#define QN_PI_IP    5           // the Pi's own address
#define QN_NAMES_IP 6           // the name server the Pi uses
#define QN_KEY      7           // the next key typed in the dashboard, or 0
#define QN_SYNC     0x7ffffff0u // with QN_TAKE: only send the page's lines home
// The display (sw/quad.dts), as page frames of Pi memory.
#define QN_SCREEN   ((0x45400000 - 0x40000000) >> 12)
#define QN_SCREEN_PAGES 75
#define QN_SOUND    (QN_SCREEN + 128)   // the count of samples written
#define QN_RING     (QN_SOUND + 32)     // then a ring of 32 pages of samples
#define QN_RING_PAGES 32
#define QN_MORE    0x80000000u

static void __iomem *qn_reg;
static struct page *qn_out, *qn_in;
static struct net_device *qn_dev;
static struct timer_list qn_timer;
static __be32 qn_address[3];
// Keys typed on the dashboard's Display tab, for the console on the display.
static struct input_dev *qn_keys;

static u32 qn_ask(u32 op, u32 what, struct page *page)
{
    unsigned long flags;
    u32 answer;

    local_irq_save(flags);
    writel(QN_OURS | what, qn_reg);
    writel(page ? (page_to_phys(page) - 0x40000000) >> 12 : 0, qn_reg + 4);
    writel(op, qn_reg + 8);
    answer = readl(qn_reg + 8);
    // The processor's own data cache may still hold the page as it was.
    if (op == QN_FILL)
        asm volatile(".word 0x500f");
    local_irq_restore(flags);
    return answer;
}
static void qn_receive(void)
{
    int budget = 16;
    u32 answer;

    do {
        struct sk_buff *skb;
        u32 len;

        answer = qn_ask(QN_FILL, 0, qn_in);
        len = answer & 0xffff;
        if (!len || len > 2048)
            return;
        skb = netdev_alloc_skb(qn_dev, len);
        if (!skb) {
            qn_dev->stats.rx_dropped++;
            return;
        }
        skb_put_data(skb, page_address(qn_in), len);
        skb_reset_mac_header(skb);
        skb->protocol = htons(ETH_P_IP);
        qn_dev->stats.rx_packets++;
        qn_dev->stats.rx_bytes += len;
        netif_rx(skb);
    } while ((answer & QN_MORE) && --budget);
}
// Have the FPGA's cache send one page's changed lines home to the Pi.
static void qn_home(u32 page)
{
    unsigned long flags;

    local_irq_save(flags);
    writel(QN_OURS | QN_SYNC, qn_reg);
    writel(page, qn_reg + 4);
    writel(QN_TAKE, qn_reg + 8);
    readl(qn_reg + 8);
    local_irq_restore(flags);
}
static void qn_tick(struct timer_list *t)
{
    // Asking costs one exchange. Fetching would also make the FPGA walk
    // the page and us flush our data cache, so only fetch when it pays.
    u32 waiting = qn_ask(QN_ASK, QN_WAITING, NULL), key;
    static unsigned int screen_page, ring_page;
    int budget = 16, i;

    // Someone is looking at the display in the dashboard, which shows the
    // Pi's copy. A pixel we changed can sit in the FPGA's cache for seconds,
    // so walk the display two pages a tick and have their lines sent home.
    for (i = 0; (waiting & 4) && i < 2; i++) {
        qn_home(QN_SCREEN + screen_page);
        screen_page = (screen_page + 1) % QN_SCREEN_PAGES;
    }
    // Someone is listening. Send home the count and two pages of the ring,
    // so every sample is on the Pi within a fifth of a second of its count.
    if (waiting & 8) {
        qn_home(QN_SOUND);
        for (i = 0; i < 2; i++) {
            qn_home(QN_RING + ring_page);
            ring_page = (ring_page + 1) % QN_RING_PAGES;
        }
    }

    if (waiting & 1)
        qn_receive();
    // A key is its Linux key code, with bit 8 set while it is held down.
    while ((waiting & 2) && budget-- && (key = qn_ask(QN_ASK, QN_KEY, NULL))) {
        input_report_key(qn_keys, key & 255, key >> 8 & 1);
        input_sync(qn_keys);
    }
    if (netif_running(qn_dev))
        mod_timer(&qn_timer, jiffies + 1);
}
static netdev_tx_t qn_send(struct sk_buff *skb, struct net_device *dev)
{
    u32 len = skb->len, answer;

    if (len > 2048 || skb_copy_bits(skb, 0, page_address(qn_out), len)) {
        dev->stats.tx_dropped++;
        dev_kfree_skb_any(skb);
        return NETDEV_TX_OK;
    }
    answer = qn_ask(QN_TAKE, len, qn_out);
    dev->stats.tx_packets++;
    dev->stats.tx_bytes += len;
    dev_kfree_skb_any(skb);
    if (answer & QN_MORE)
        qn_receive();
    return NETDEV_TX_OK;
}
static int qn_open(struct net_device *dev)
{
    netif_start_queue(dev);
    mod_timer(&qn_timer, jiffies + 1);
    return 0;
}
static int qn_stop(struct net_device *dev)
{
    netif_stop_queue(dev);
    del_timer_sync(&qn_timer);
    return 0;
}
static const struct net_device_ops qn_ops = {
    .ndo_open = qn_open,
    .ndo_stop = qn_stop,
    .ndo_start_xmit = qn_send,
};
static void qn_setup(struct net_device *dev)
{
    dev->netdev_ops = &qn_ops;
    dev->type = ARPHRD_NONE;
    dev->hard_header_len = 0;
    dev->addr_len = 0;
    dev->mtu = 1500;
    dev->flags = IFF_POINTOPOINT | IFF_NOARP;
    dev->tx_queue_len = 64;
}
// Read by /etc/rc to configure the interface: our address, the Pi's, and
// the name server's.
static int qn_show(struct seq_file *m, void *v)
{
    seq_printf(m, "%pI4 %pI4 %pI4\n", &qn_address[0], &qn_address[1], &qn_address[2]);
    return 0;
}
static int __init qn_init(void)
{
    u32 seed[16];
    int i, rc;

    qn_reg = ioremap(QN_REG, 16);
    if (!qn_reg)
        return -ENOMEM;
    // An older Pi side, or the simulator, answers with the disk's size.
    if (qn_ask(QN_ASK, 0, NULL) != QN_MAGIC)
        return 0;
    for (i = 0; i < 16; i++)
        seed[i] = qn_ask(QN_ASK, QN_RANDOM, NULL);
    add_bootloader_randomness(seed, sizeof seed);
    {
        struct timespec64 now = { .tv_sec = qn_ask(QN_ASK, QN_CLOCK, NULL) };

        do_settimeofday64(&now);
    }
    qn_out = alloc_page(GFP_KERNEL);
    qn_in = alloc_page(GFP_KERNEL);
    qn_dev = alloc_netdev(0, "qr0", NET_NAME_PREDICTABLE, qn_setup);
    if (!qn_out || !qn_in || !qn_dev)
        return -ENOMEM;
    timer_setup(&qn_timer, qn_tick, 0);
    rc = register_netdev(qn_dev);
    if (rc) {
        free_netdev(qn_dev);
        return rc;
    }
    qn_address[0] = (__force __be32)qn_ask(QN_ASK, QN_OURS_IP, NULL);
    qn_address[1] = (__force __be32)qn_ask(QN_ASK, QN_PI_IP, NULL);
    qn_address[2] = (__force __be32)qn_ask(QN_ASK, QN_NAMES_IP, NULL);
    proc_create_single("qr_net", 0444, NULL, qn_show);
    qn_keys = input_allocate_device();
    if (!qn_keys)
        return -ENOMEM;
    qn_keys->name = "Dashboard keyboard";
    __set_bit(EV_KEY, qn_keys->evbit);
    __set_bit(EV_REP, qn_keys->evbit);
    for (i = 1; i < 128; i++)
        __set_bit(i, qn_keys->keybit);
    return input_register_device(qn_keys);
}
device_initcall(qn_init);

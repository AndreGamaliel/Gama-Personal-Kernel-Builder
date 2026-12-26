#!/bin/bash
set -e

echo "[*] Integrating Re-Kernel..."

python3 - << 'HPY'
import os
kdir = os.environ['KERNEL_DIR']
with open(f"{kdir}/drivers/android/rekernel.h", "w") as h:
    h.write(r"""#ifndef REKERNEL_H
#define REKERNEL_H
#ifndef __GENKSYMS__
#include <linux/atomic.h>
#include <linux/init.h>
#include <linux/types.h>
#include <net/sock.h>
#include <linux/netlink.h>
#include <linux/proc_fs.h>
#include <linux/freezer.h>
#include <linux/sched/jobctl.h>

#define NETLINK_REKERNEL_MAX 26
#define NETLINK_REKERNEL_MIN 22
#define USER_PORT 100
#define PACKET_SIZE 128
#define MIN_USERAPP_UID (10000)
#define MAX_SYSTEM_UID (2000)
#define RESERVE_ORDER 17
#define WARN_AHEAD_SPACE (1 << RESERVE_ORDER)

static inline bool line_is_frozen(struct task_struct *task)
{
	return frozen(task->group_leader) || freezing(task->group_leader);
}

int rekernel_send_netlink_message(char *msg, uint16_t len);
int start_rekernel_server(void);

#define send_netlink_message rekernel_send_netlink_message

#ifdef REKERNEL_IMPLEMENTATION
static struct sock *rekernel_netlink;
extern struct net init_net;
static int netlink_unit = NETLINK_REKERNEL_MIN;
static atomic_t rekernel_init_state = ATOMIC_INIT(0); /* 0=uninit, 1=initing, 2=ready */

int rekernel_send_netlink_message(char *msg, uint16_t len)
{
	struct sk_buff *skbuffer;
	struct nlmsghdr *nlhdr;
	struct sock *nl = READ_ONCE(rekernel_netlink);

	if (!nl)
		return -1;
	skbuffer = nlmsg_new(len, GFP_ATOMIC);
	if (!skbuffer) {
		printk("netlink alloc failure.\n");
		return -1;
	}
	nlhdr = nlmsg_put(skbuffer, 0, 0, netlink_unit, len, 0);
	if (!nlhdr) {
		printk("nlmsg_put failure.\n");
		nlmsg_free(skbuffer);
		return -1;
	}
	memcpy(nlmsg_data(nlhdr), msg, len);
	return netlink_unicast(nl, skbuffer, USER_PORT, MSG_DONTWAIT);
}

static void netlink_rcv_msg(struct sk_buff *skbuffer) {}
static struct netlink_kernel_cfg rekernel_cfg = { .input = netlink_rcv_msg };

static int rekernel_unit_show(struct seq_file *m, void *v)
{
	seq_printf(m, "%d\n", netlink_unit);
	return 0;
}

static int rekernel_unit_open(struct inode *inode, struct file *file)
{
	return single_open(file, rekernel_unit_show, NULL);
}

static const struct proc_ops rekernel_unit_fops = {
	.proc_open = rekernel_unit_open,
	.proc_read = seq_read,
	.proc_lseek = seq_lseek,
	.proc_release = single_release,
};

static struct proc_dir_entry *rekernel_dir, *rekernel_unit_entry;

int start_rekernel_server(void)
{
	struct sock *nl = NULL;
	int unit;

	if (likely(atomic_read_acquire(&rekernel_init_state) == 2))
		return 0;
	if (atomic_cmpxchg(&rekernel_init_state, 0, 1) != 0)
		return atomic_read_acquire(&rekernel_init_state) == 2 ? 0 : -1;

	for (unit = NETLINK_REKERNEL_MIN; unit < NETLINK_REKERNEL_MAX; unit++) {
		nl = (struct sock *)netlink_kernel_create(&init_net, unit, &rekernel_cfg);
		if (nl != NULL) {
			netlink_unit = unit;
			break;
		}
	}
	if (nl == NULL) {
		printk("Failed to create Re:Kernel server!\n");
		atomic_set_release(&rekernel_init_state, 0);
		return -1;
	}
	WRITE_ONCE(rekernel_netlink, nl);
	printk("Created Re:Kernel server! NETLINK UNIT: %d\n", netlink_unit);
	rekernel_dir = proc_mkdir("rekernel", NULL);
	if (!rekernel_dir) {
		printk("create /proc/rekernel failed!\n");
	} else {
		char buff[32];
		snprintf(buff, sizeof(buff), "%d", netlink_unit);
		rekernel_unit_entry = proc_create(buff, 0644, rekernel_dir, &rekernel_unit_fops);
		if (!rekernel_unit_entry)
			printk("create rekernel unit failed!\n");
	}
	atomic_set_release(&rekernel_init_state, 2);
	return 0;
}
#endif /* REKERNEL_IMPLEMENTATION */
#endif /* __GENKSYMS__ */
#endif
""")
print("[+] rekernel.h written (shared single netlink socket + atomic init guard)")
HPY

python3 << 'RKPY'
import sys, os

KERNEL_DIR = os.environ['KERNEL_DIR']
anchors_missing = False

bc_path = f"{KERNEL_DIR}/drivers/android/binder.c"
with open(bc_path) as f:
    bc = f.read()

if '#include "rekernel.h"' not in bc:
    bc = bc.replace('#include "binder_trace.h"', '#include "binder_trace.h"\n#define REKERNEL_IMPLEMENTATION\n#include "rekernel.h"')
    print("[+] binder.c: header + implementation injected")

reply_hook = '\n\t\t/* rekernel reply hook */\n\t\tif (start_rekernel_server() == 0) {\n\t\t\tif (target_proc && target_proc->tsk && proc->tsk\n\t\t\t\t&& (task_uid(target_proc->tsk).val <= MAX_SYSTEM_UID)\n\t\t\t\t&& (proc->pid != target_proc->pid)\n\t\t\t\t&& line_is_frozen(target_proc->tsk)) {\n\t\t\t\tchar binder_kmsg[PACKET_SIZE];\n\t\t\t\tsnprintf(binder_kmsg, sizeof(binder_kmsg), "type=Binder,bindertype=reply,oneway=0,from_pid=%d,from=%d,target_pid=%d,target=%d;", proc->pid, task_uid(proc->tsk).val, target_proc->pid, task_uid(target_proc->tsk).val);\n\t\t\t\tsend_netlink_message(binder_kmsg, strlen(binder_kmsg));\n\t\t\t}\n\t\t}'

txn_hook = '\n\t\t/* rekernel txn hook */\n\t\tif (start_rekernel_server() == 0) {\n\t\t\tif (target_proc && target_proc->tsk && proc->tsk\n\t\t\t\t&& (task_uid(target_proc->tsk).val > MIN_USERAPP_UID)\n\t\t\t\t&& (proc->pid != target_proc->pid)\n\t\t\t\t&& line_is_frozen(target_proc->tsk)) {\n\t\t\t\tchar binder_kmsg[PACKET_SIZE];\n\t\t\t\tsnprintf(binder_kmsg, sizeof(binder_kmsg), "type=Binder,bindertype=transaction,oneway=%d,from_pid=%d,from=%d,target_pid=%d,target=%d;", tr->flags & TF_ONE_WAY, proc->pid, task_uid(proc->tsk).val, target_proc->pid, task_uid(target_proc->tsk).val);\n\t\t\t\tsend_netlink_message(binder_kmsg, strlen(binder_kmsg));\n\t\t\t}\n\t\t}'

if 'rekernel reply hook' not in bc:
    anchor = '\t\tbinder_inner_proc_unlock(target_thread->proc);\n\t\ttrace_android_vh_binder_reply(target_proc, proc, thread, tr);\n\t} else {'
    if anchor in bc:
        bc = bc.replace(anchor, '\t\tbinder_inner_proc_unlock(target_thread->proc);' + reply_hook + '\n\t\ttrace_android_vh_binder_reply(target_proc, proc, thread, tr);\n\t} else {')
        print("[+] binder.c: reply hook injected")
    else:
        print("[-] binder.c: reply anchor NOT FOUND", file=sys.stderr)
        anchors_missing = True

if 'rekernel txn hook' not in bc:
    anchor = '\t\tif (security_binder_transaction(proc->cred,'
    if anchor in bc:
        bc = bc.replace(anchor, txn_hook + '\n\t\tif (security_binder_transaction(proc->cred,')
        print("[+] binder.c: txn hook injected")
    else:
        print("[-] binder.c: txn anchor NOT FOUND", file=sys.stderr)
        anchors_missing = True

with open(bc_path, 'w') as f:
    f.write(bc)

sc_path = f"{KERNEL_DIR}/kernel/signal.c"
with open(sc_path) as f:
    sc = f.read()

if '#include "../drivers/android/rekernel.h"' not in sc:
    sc = sc.replace('#include <linux/freezer.h>', '#include <linux/freezer.h>\n#include "../drivers/android/rekernel.h"')
    print("[+] signal.c: header injected")

sig_hook = '\n\t/* rekernel signal hook */\n\tif (start_rekernel_server() == 0) {\n\t\tif (line_is_frozen(current) && (sig == SIGKILL || sig == SIGTERM || sig == SIGABRT || sig == SIGQUIT)) {\n\t\t\tchar binder_kmsg[PACKET_SIZE];\n\t\t\tsnprintf(binder_kmsg, sizeof(binder_kmsg), "type=Signal,signal=%d,killer_pid=%d,killer=%d,dst_pid=%d,dst=%d;", sig, task_tgid_nr(p), task_uid(p).val, task_tgid_nr(current), task_uid(current).val);\n\t\t\tsend_netlink_message(binder_kmsg, strlen(binder_kmsg));\n\t\t}\n\t}'

if 'rekernel signal hook' not in sc:
    anchor = '\tint ret = -ESRCH;\n\ttrace_android_vh_do_send_sig_info(sig, current, p);\n\tif (lock_task_sighand'
    if anchor in sc:
        sc = sc.replace(anchor, '\tint ret = -ESRCH;' + sig_hook + '\n\ttrace_android_vh_do_send_sig_info(sig, current, p);\n\tif (lock_task_sighand')
        print("[+] signal.c: signal hook injected")
    else:
        print("[-] signal.c: anchor NOT FOUND", file=sys.stderr)
        anchors_missing = True

with open(sc_path, 'w') as f:
    f.write(sc)

if anchors_missing:
    print("[-] Re-Kernel patching FAILED: one or more anchors not found", file=sys.stderr)
    sys.exit(1)

print("[+] Re-Kernel patching done!")
RKPY

echo "[+] Re-Kernel integration done!"

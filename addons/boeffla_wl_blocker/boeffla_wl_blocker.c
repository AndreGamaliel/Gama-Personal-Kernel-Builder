// SPDX-License-Identifier: GPL-2.0
/*
 * Boeffla generic wakelock blocker driver (GKI 6.6 KMI-safe edition)
 *
 * Original author: Lord Boeffla (andip71) — v1.1.0
 * Adapted for Linux 6.6 GKI with zero struct wakeup_source ABI changes
 * and RCU/spinlock-safe string matching.
 *
 * Sysfs interface:
 *   /sys/class/misc/boeffla_wakelock_blocker/wakelock_blocker
 *   /sys/class/misc/boeffla_wakelock_blocker/wakelock_blocker_default
 *   /sys/class/misc/boeffla_wakelock_blocker/version
 *   /sys/class/misc/boeffla_wakelock_blocker/debug
 */

#include <linux/module.h>
#include <linux/kobject.h>
#include <linux/sysfs.h>
#include <linux/device.h>
#include <linux/miscdevice.h>
#include <linux/printk.h>
#include <linux/spinlock.h>
#include <linux/string.h>
#include <linux/slab.h>
#include "boeffla_wl_blocker.h"

static DEFINE_SPINLOCK(wl_blocker_lock);

static char list_wl[LENGTH_LIST_WL] = {0};
static char list_wl_default[LENGTH_LIST_WL_DEFAULT] = LIST_WL_DEFAULT;
static char list_wl_search[LENGTH_LIST_WL_SEARCH] = {0};
static bool wl_blocker_active;
static bool wl_blocker_debug;

static void build_search_string(char *list1, char *list2)
{
	char tmp[LENGTH_LIST_WL_SEARCH];
	size_t pos = 0;

	tmp[0] = '\0';

	if (list1 && list1[0] != '\0')
		pos += scnprintf(tmp + pos, sizeof(tmp) - pos, ";%s;", list1);

	if (list2 && list2[0] != '\0') {
		if (pos == 0)
			pos += scnprintf(tmp + pos, sizeof(tmp) - pos, ";%s;", list2);
		else
			pos += scnprintf(tmp + pos, sizeof(tmp) - pos, "%s;", list2);
	}

	strscpy(list_wl_search, tmp, sizeof(list_wl_search));
	wl_blocker_active = (list_wl_search[0] != '\0');
}

bool boeffla_wl_is_blocked(const char *name)
{
	unsigned long flags;
	char needle[128];
	bool blocked = false;

	if (!READ_ONCE(wl_blocker_active) || !name || name[0] == '\0')
		return false;

	scnprintf(needle, sizeof(needle), ";%s;", name);

	spin_lock_irqsave(&wl_blocker_lock, flags);
	if (wl_blocker_active && strstr(list_wl_search, needle))
		blocked = true;
	spin_unlock_irqrestore(&wl_blocker_lock, flags);

	if (blocked && READ_ONCE(wl_blocker_debug))
		pr_info("boeffla_wl_blocker: blocked wakelock '%s'\n", name);

	return blocked;
}

static ssize_t wakelock_blocker_show(struct device *dev,
				     struct device_attribute *attr, char *buf)
{
	unsigned long flags;
	ssize_t ret;

	spin_lock_irqsave(&wl_blocker_lock, flags);
	ret = sysfs_emit(buf, "%s\n", list_wl);
	spin_unlock_irqrestore(&wl_blocker_lock, flags);
	return ret;
}

static ssize_t wakelock_blocker_store(struct device *dev,
				      struct device_attribute *attr,
				      const char *buf, size_t n)
{
	unsigned long flags;
	size_t len;

	if (n >= LENGTH_LIST_WL)
		return -EINVAL;

	spin_lock_irqsave(&wl_blocker_lock, flags);
	strscpy(list_wl, buf, sizeof(list_wl));
	len = strlen(list_wl);
	while (len > 0 && (list_wl[len - 1] == '\n' || list_wl[len - 1] == '\r'))
		list_wl[--len] = '\0';
	build_search_string(list_wl_default, list_wl);
	spin_unlock_irqrestore(&wl_blocker_lock, flags);

	return n;
}

static ssize_t wakelock_blocker_default_show(struct device *dev,
					     struct device_attribute *attr,
					     char *buf)
{
	unsigned long flags;
	ssize_t ret;

	spin_lock_irqsave(&wl_blocker_lock, flags);
	ret = sysfs_emit(buf, "%s\n", list_wl_default);
	spin_unlock_irqrestore(&wl_blocker_lock, flags);
	return ret;
}

static ssize_t wakelock_blocker_default_store(struct device *dev,
					      struct device_attribute *attr,
					      const char *buf, size_t n)
{
	unsigned long flags;
	size_t len;

	if (n >= LENGTH_LIST_WL_DEFAULT)
		return -EINVAL;

	spin_lock_irqsave(&wl_blocker_lock, flags);
	strscpy(list_wl_default, buf, sizeof(list_wl_default));
	len = strlen(list_wl_default);
	while (len > 0 &&
	       (list_wl_default[len - 1] == '\n' || list_wl_default[len - 1] == '\r'))
		list_wl_default[--len] = '\0';
	build_search_string(list_wl_default, list_wl);
	spin_unlock_irqrestore(&wl_blocker_lock, flags);

	return n;
}

static ssize_t version_show(struct device *dev,
			    struct device_attribute *attr, char *buf)
{
	return sysfs_emit(buf, "%s\n", BOEFFLA_WL_BLOCKER_VERSION);
}

static ssize_t debug_show(struct device *dev,
			  struct device_attribute *attr, char *buf)
{
	return sysfs_emit(buf, "%u\n", READ_ONCE(wl_blocker_debug) ? 1 : 0);
}

static ssize_t debug_store(struct device *dev,
			   struct device_attribute *attr,
			   const char *buf, size_t n)
{
	unsigned int val;

	if (kstrtouint(buf, 10, &val))
		return -EINVAL;

	WRITE_ONCE(wl_blocker_debug, val != 0);
	return n;
}

static DEVICE_ATTR_RW(wakelock_blocker);
static DEVICE_ATTR_RW(wakelock_blocker_default);
static DEVICE_ATTR_RO(version);
static DEVICE_ATTR_RW(debug);

static struct attribute *boeffla_wl_blocker_attributes[] = {
	&dev_attr_wakelock_blocker.attr,
	&dev_attr_wakelock_blocker_default.attr,
	&dev_attr_version.attr,
	&dev_attr_debug.attr,
	NULL
};

static const struct attribute_group boeffla_wl_blocker_group = {
	.attrs = boeffla_wl_blocker_attributes,
};

static struct miscdevice boeffla_wl_blocker_device = {
	.minor = MISC_DYNAMIC_MINOR,
	.name = "boeffla_wakelock_blocker",
};

static int __init boeffla_wl_blocker_init(void)
{
	unsigned long flags;
	int ret;

	ret = misc_register(&boeffla_wl_blocker_device);
	if (ret) {
		pr_err("boeffla_wl_blocker: misc_register failed (%d)\n", ret);
		return ret;
	}

	ret = sysfs_create_group(&boeffla_wl_blocker_device.this_device->kobj,
				 &boeffla_wl_blocker_group);
	if (ret) {
		pr_err("boeffla_wl_blocker: sysfs_create_group failed (%d)\n", ret);
		misc_deregister(&boeffla_wl_blocker_device);
		return ret;
	}

	spin_lock_irqsave(&wl_blocker_lock, flags);
	build_search_string(list_wl_default, list_wl);
	spin_unlock_irqrestore(&wl_blocker_lock, flags);

	pr_info("boeffla_wl_blocker: v%s initialized\n", BOEFFLA_WL_BLOCKER_VERSION);
	return 0;
}

static void __exit boeffla_wl_blocker_exit(void)
{
	sysfs_remove_group(&boeffla_wl_blocker_device.this_device->kobj,
			   &boeffla_wl_blocker_group);
	misc_deregister(&boeffla_wl_blocker_device);
}

module_init(boeffla_wl_blocker_init);
module_exit(boeffla_wl_blocker_exit);

MODULE_AUTHOR("Lord Boeffla (andip71)");
MODULE_DESCRIPTION("Boeffla generic wakelock blocker driver (GKI 6.6)");
MODULE_LICENSE("GPL");

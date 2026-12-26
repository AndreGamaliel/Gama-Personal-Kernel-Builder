// SPDX-License-Identifier: GPL-2.0
/*
 * gki_bypass_chg.c — GKI KMI-safe Hardware Bypass Charging bridge
 *
 * Designed for POCO F7 / Redmi Turbo 4 Pro (onyx, SM8735) across HyperOS 3,
 * HyperOS 4, and AOSP, and tailored for direct compatibility with TCCM V9
 * (libtccm-daemon.so) as well as generic bypass charging apps/scripts.
 *
 * Exposed sysfs nodes (created only if vendor modules did not already create them):
 *   - /sys/class/qcom-battery/bypass_charging_enable  (TCCM V9 primary bypass node)
 *   - /sys/class/power_supply/battery/night_charging  (TCCM V9 fallback bypass node)
 *   - /sys/class/power_supply/battery/bypass_charging (universal node)
 *
 * Values: "1" = enable hardware bypass (power system from USB, halt battery charge),
 *         "0" = restore normal fast charging.
 *
 * Hardware backend priority (zero VFS / zero SELinux AVC denials):
 *   1. Xiaomi Surge MCA platform device "soc:mca_charge_interface" -> charge_enable
 *      ("gki_bypass buck 0\n" for bypass ON -> strategy_buckchg_enable(0),
 *       "gki_bypass buck 1\n" for bypass OFF -> strategy_buckchg_enable(1)).
 *   2. Non-MCA vendor fallback on "battery" power_supply device:
 *      "input_suspend" ("1"/"0") or "charging_enabled" ("0"/"1").
 *   3. Standard GKI power_supply API fallback:
 *      POWER_SUPPLY_PROP_CHARGE_CONTROL_LIMIT (max on bypass, 0 on restore).
 */

#define pr_fmt(fmt) "gki_bypass_chg: " fmt

#include <linux/atomic.h>
#include <linux/device.h>
#include <linux/device/class.h>
#include <linux/init.h>
#include <linux/kernfs.h>
#include <linux/kobject.h>
#include <linux/kstrtox.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/notifier.h>
#include <linux/platform_device.h>
#include <linux/power_supply.h>
#include <linux/string.h>
#include <linux/sysfs.h>
#include <linux/workqueue.h>

#include "gki_bypass_chg.h"

static DEFINE_MUTEX(bypass_lock);
static bool bypass_enabled;

static const struct class *attached_qcom_cls;
static bool qcom_attr_created;
static bool psy_night_created;
static bool psy_bypass_created;

static struct delayed_work psy_attach_work;
static int psy_attach_retries;

/* Invoke a device's sysfs attribute ->store() directly in kernel memory (no VFS/SELinux denial). */
static int call_dev_sysfs_store(struct device *dev, const char *attr_name, const char *val)
{
	struct kernfs_node *kn;
	const struct sysfs_ops *ops;
	struct attribute *attr;
	ssize_t ret;

	if (!dev || !dev->kobj.sd || !dev->kobj.ktype)
		return -ENODEV;

	ops = dev->kobj.ktype->sysfs_ops;
	if (!ops || !ops->store)
		return -EOPNOTSUPP;

	kn = kernfs_find_and_get(dev->kobj.sd, attr_name);
	if (!kn)
		return -ENOENT;

	attr = kn->priv;
	if (!attr) {
		kernfs_put(kn);
		return -EINVAL;
	}

	ret = ops->store(&dev->kobj, attr, val, strlen(val));
	kernfs_put(kn);
	return ret < 0 ? (int)ret : 0;
}

static bool dev_has_sysfs_attr(struct device *dev, const char *attr_name)
{
	struct kernfs_node *kn;

	if (!dev || !dev->kobj.sd)
		return false;
	kn = kernfs_find_and_get(dev->kobj.sd, attr_name);
	if (!kn)
		return false;
	kernfs_put(kn);
	return true;
}

/* Drive the underlying hardware charger to enable or disable bypass charging. */
static int gki_bypass_apply_hw(bool enable)
{
	struct device *mca_dev;
	struct power_supply *psy;
	union power_supply_propval val;
	int ret;

	/* 1. Primary: Xiaomi Surge MCA true hardware bypass (buck charge_enable) */
	mca_dev = bus_find_device_by_name(&platform_bus_type, NULL, "soc:mca_charge_interface");
	if (mca_dev) {
		const char *cmd = enable ? "gki_bypass buck 0\n" : "gki_bypass buck 1\n";

		ret = call_dev_sysfs_store(mca_dev, "charge_enable", cmd);
		put_device(mca_dev);
		if (!ret) {
			pr_info("bypass %s via soc:mca_charge_interface/charge_enable\n",
				enable ? "ON" : "OFF");
			return 0;
		}
		pr_warn("mca_charge_interface store failed (%d), trying fallbacks\n", ret);
	}

	/* 2. Fallback: generic AOSP / QCOM battery power_supply attributes */
	psy = power_supply_get_by_name("battery");
	if (psy) {
		if (dev_has_sysfs_attr(&psy->dev, "input_suspend")) {
			ret = call_dev_sysfs_store(&psy->dev, "input_suspend",
						   enable ? "1\n" : "0\n");
			power_supply_put(psy);
			if (!ret) {
				pr_info("bypass %s via battery/input_suspend\n",
					enable ? "ON" : "OFF");
				return 0;
			}
			return ret;
		}
		if (dev_has_sysfs_attr(&psy->dev, "charging_enabled")) {
			ret = call_dev_sysfs_store(&psy->dev, "charging_enabled",
						   enable ? "0\n" : "1\n");
			power_supply_put(psy);
			if (!ret) {
				pr_info("bypass %s via battery/charging_enabled\n",
					enable ? "ON" : "OFF");
				return 0;
			}
			return ret;
		}

		/* 3. Standard GKI power_supply CHARGE_CONTROL_LIMIT fallback */
		if (enable) {
			ret = power_supply_get_property(psy,
							POWER_SUPPLY_PROP_CHARGE_CONTROL_LIMIT_MAX,
							&val);
			if (ret || val.intval <= 0)
				val.intval = 16;
		} else {
			val.intval = 0;
		}
		ret = power_supply_set_property(psy,
						POWER_SUPPLY_PROP_CHARGE_CONTROL_LIMIT,
						&val);
		power_supply_put(psy);
		if (!ret) {
			pr_info("bypass %s via CHARGE_CONTROL_LIMIT=%d\n",
				enable ? "ON" : "OFF", val.intval);
			return 0;
		}
	}

	return -ENODEV;
}

static ssize_t gki_bypass_set_common(const char *buf, size_t count)
{
	bool want;
	int ret;

	ret = kstrtobool(buf, &want);
	if (ret)
		return ret;

	mutex_lock(&bypass_lock);
	if (want == bypass_enabled) {
		mutex_unlock(&bypass_lock);
		return count;
	}

	ret = gki_bypass_apply_hw(want);
	if (!ret)
		bypass_enabled = want;
	mutex_unlock(&bypass_lock);

	return ret ? ret : count;
}

static ssize_t gki_bypass_show_common(char *buf)
{
	bool cur;

	mutex_lock(&bypass_lock);
	cur = bypass_enabled;
	mutex_unlock(&bypass_lock);

	return sysfs_emit(buf, "%d\n", cur ? 1 : 0);
}

/* ── /sys/class/qcom-battery/bypass_charging_enable (TCCM V9 primary) ────── */
static ssize_t bypass_charging_enable_show(const struct class *cls,
					   const struct class_attribute *attr,
					   char *buf)
{
	return gki_bypass_show_common(buf);
}

static ssize_t bypass_charging_enable_store(const struct class *cls,
					    const struct class_attribute *attr,
					    const char *buf, size_t count)
{
	return gki_bypass_set_common(buf, count);
}

static struct class_attribute class_attr_bypass_charging_enable =
	__ATTR(bypass_charging_enable, 0664,
	       bypass_charging_enable_show, bypass_charging_enable_store);

void gki_bypass_on_class_register(const struct class *cls)
{
	int ret;

	if (!cls || !cls->name || strcmp(cls->name, "qcom-battery") != 0)
		return;

	ret = class_create_file(cls, &class_attr_bypass_charging_enable);
	if (ret == 0) {
		attached_qcom_cls = cls;
		qcom_attr_created = true;
		pr_info("exposed /sys/class/qcom-battery/bypass_charging_enable\n");
	} else if (ret == -EEXIST) {
		pr_info("vendor already provides qcom-battery/bypass_charging_enable\n");
	} else {
		pr_warn("failed to attach qcom-battery/bypass_charging_enable (%d)\n", ret);
	}
}

void gki_bypass_on_class_unregister(const struct class *cls)
{
	if (!cls || cls != attached_qcom_cls || !qcom_attr_created)
		return;

	class_remove_file(cls, &class_attr_bypass_charging_enable);
	attached_qcom_cls = NULL;
	qcom_attr_created = false;
}

/* ── /sys/class/power_supply/battery/{night_charging,bypass_charging} ────── */
static ssize_t night_charging_show(struct device *dev,
				   struct device_attribute *attr, char *buf)
{
	return gki_bypass_show_common(buf);
}

static ssize_t night_charging_store(struct device *dev,
				    struct device_attribute *attr,
				    const char *buf, size_t count)
{
	return gki_bypass_set_common(buf, count);
}

static struct device_attribute dev_attr_night_charging =
	__ATTR(night_charging, 0664, night_charging_show, night_charging_store);

static ssize_t bypass_charging_show(struct device *dev,
				    struct device_attribute *attr, char *buf)
{
	return gki_bypass_show_common(buf);
}

static ssize_t bypass_charging_store(struct device *dev,
				     struct device_attribute *attr,
				     const char *buf, size_t count)
{
	return gki_bypass_set_common(buf, count);
}

static struct device_attribute dev_attr_bypass_charging =
	__ATTR(bypass_charging, 0664, bypass_charging_show, bypass_charging_store);

static void gki_bypass_try_attach_battery(void)
{
	struct power_supply *psy;
	int ret;

	if (psy_night_created && psy_bypass_created)
		return;

	psy = power_supply_get_by_name("battery");
	if (!psy)
		return;

	if (!psy_night_created) {
		if (dev_has_sysfs_attr(&psy->dev, "night_charging")) {
			psy_night_created = true;
		} else {
			ret = sysfs_create_file(&psy->dev.kobj, &dev_attr_night_charging.attr);
			if (ret == 0 || ret == -EEXIST) {
				psy_night_created = true;
				if (ret == 0)
					pr_info("exposed /sys/class/power_supply/battery/night_charging\n");
			}
		}
	}

	if (!psy_bypass_created) {
		if (dev_has_sysfs_attr(&psy->dev, "bypass_charging")) {
			psy_bypass_created = true;
		} else {
			ret = sysfs_create_file(&psy->dev.kobj, &dev_attr_bypass_charging.attr);
			if (ret == 0 || ret == -EEXIST) {
				psy_bypass_created = true;
				if (ret == 0)
					pr_info("exposed /sys/class/power_supply/battery/bypass_charging\n");
			}
		}
	}

	power_supply_put(psy);
}

static void psy_attach_work_fn(struct work_struct *work)
{
	gki_bypass_try_attach_battery();
	if ((!psy_night_created || !psy_bypass_created) && psy_attach_retries++ < 30)
		schedule_delayed_work(&psy_attach_work, msecs_to_jiffies(2000));
}

static int gki_bypass_psy_nb_cb(struct notifier_block *nb, unsigned long event, void *v)
{
	if (!psy_night_created || !psy_bypass_created)
		schedule_delayed_work(&psy_attach_work, 0);
	return NOTIFY_OK;
}

static struct notifier_block gki_bypass_psy_nb = {
	.notifier_call = gki_bypass_psy_nb_cb,
};

static int __init gki_bypass_chg_init(void)
{
	INIT_DELAYED_WORK(&psy_attach_work, psy_attach_work_fn);
	power_supply_reg_notifier(&gki_bypass_psy_nb);
	schedule_delayed_work(&psy_attach_work, msecs_to_jiffies(2000));
	pr_info("initialized (TCCM V9 & Xiaomi Surge MCA compatible)\n");
	return 0;
}
late_initcall(gki_bypass_chg_init);

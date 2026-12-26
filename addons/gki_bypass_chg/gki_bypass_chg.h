/* SPDX-License-Identifier: GPL-2.0 */
#ifndef _GKI_BYPASS_CHG_H
#define _GKI_BYPASS_CHG_H

#include <linux/device/class.h>

#ifdef CONFIG_GKI_BYPASS_CHARGING
void gki_bypass_on_class_register(const struct class *cls);
void gki_bypass_on_class_unregister(const struct class *cls);
#else
static inline void gki_bypass_on_class_register(const struct class *cls) {}
static inline void gki_bypass_on_class_unregister(const struct class *cls) {}
#endif

#endif /* _GKI_BYPASS_CHG_H */

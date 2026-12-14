/* SPDX-License-Identifier: GPL-2.0 */
/*
 * Boeffla generic wakelock blocker driver (GKI 6.6 KMI-safe edition)
 * Based on Boeffla Wakelock Blocker v1.1.0 by Lord Boeffla (andip71)
 */

#ifndef _BOEFFLA_WL_BLOCKER_H
#define _BOEFFLA_WL_BLOCKER_H

#include <linux/types.h>

#define BOEFFLA_WL_BLOCKER_VERSION "1.1.0"

/* Default list of wakelocks to block (empty by default so user controls it) */
#define LIST_WL_DEFAULT ""

#define LENGTH_LIST_WL          1024
#define LENGTH_LIST_WL_DEFAULT  256
#define LENGTH_LIST_WL_SEARCH   (LENGTH_LIST_WL + LENGTH_LIST_WL_DEFAULT + 5)

#ifdef CONFIG_BOEFFLA_WL_BLOCKER
bool boeffla_wl_is_blocked(const char *name);
#else
static inline bool boeffla_wl_is_blocked(const char *name)
{
	return false;
}
#endif

#endif /* _BOEFFLA_WL_BLOCKER_H */

# SPDX-License-Identifier: GPL-2.0
obj-$(CONFIG_TCP_CONG_BRUTAL) += tcp_brutal.o
tcp_brutal-y := brutal_cc.o brutal_sockopt.o brutal_rules.o

ccflags-y += -std=gnu99

# Auto-detect BBRv3 / Linux 7.4+ tso_segs hook signature in kernel headers
TCP_H := $(srctree)/include/net/tcp.h
ifneq ($(shell grep -Eq '\(\*tso_segs\)\(struct sock \*sk, [a-z0-9_ ]+ mss_now\)' $(TCP_H) 2>/dev/null && echo y),)
ccflags-y += -DBRUTAL_HAVE_TSO_SEGS
endif

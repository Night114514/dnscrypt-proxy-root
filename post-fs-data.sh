#!/system/bin/sh
# SPDX-FileCopyrightText: 2026 Night114514
# SPDX-License-Identifier: AGPL-3.0-or-later
MODDIR=${0%/*}

# iptables redirection is intentionally NOT applied here. Applying DNAT rules before
# dnscrypt-proxy is listening creates a DNS blackhole during early boot. service.sh
# applies the rules via start_service -> apply_iptables once the service is ready.

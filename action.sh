#!/system/bin/sh
# SPDX-FileCopyrightText: 2026 Night114514
# SPDX-License-Identifier: AGPL-3.0-or-later
MODDIR=${0%/*}

# In module managers without WebUI, the action button toggles the service.
if sh "$MODDIR/scripts/dnscrypt-control.sh" status 2>/dev/null | grep -q '"running":true'; then
  echo "Stopping dnscrypt-proxy..."
  sh "$MODDIR/scripts/dnscrypt-control.sh" stop
else
  echo "Starting dnscrypt-proxy, this can take a minute..."
  sh "$MODDIR/scripts/dnscrypt-control.sh" start
fi

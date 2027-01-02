#!/system/bin/sh
# SPDX-FileCopyrightText: 2026 Night114514
# SPDX-License-Identifier: AGPL-3.0-or-later
set -u

SCRIPT_DIR=${0%/*}
MODDIR=$(cd "$SCRIPT_DIR/.." 2>/dev/null && pwd)
. "$MODDIR/scripts/common.sh"

ACTION="${1:-status}"
IMPORT_TRANSACTION_FILE="$RUN_DIR/config-import.transaction"
IMPORT_BACKUP_DIR="$RUN_DIR/config-generation-backup"
CONTROL_LOCK_ACQUIRED=0
ACTIVE_RESOLVERS_STATE="$RUN_DIR/active-resolvers.state"

# Backend resource budgets (decoded bytes); keep transport policy separate.
CONFIG_MAX_BYTES=65536
SUBSCRIPTION_MAX_ENABLED=32
SUBSCRIPTION_DOWNLOAD_MAX_BYTES=33554432
SUBSCRIPTION_TOTAL_MAX_BYTES=33554432
SUBSCRIPTION_GENERATED_MAX_BYTES=33554432
SUBSCRIPTION_FINAL_MAX_BYTES=33554432

# blocked-names.txt holds the user's own rules and the rules generated from
# subscriptions, which stand between these markers.
SUBSCRIPTION_BEGIN='## BEGIN dnscrypt-proxy-root managed subscriptions'
SUBSCRIPTION_END='## END dnscrypt-proxy-root managed subscriptions'

# awk: sets "generated" for each line of that part. Older releases wrote it
# without markers, from its header to the end of the file.
AWK_GENERATED_LINES='
  FNR == 1 { managed = legacy = 0 }
  $0 == begin { managed = 1 }
  !managed && /^## Auto-generated from subscriptions on / { legacy = 1 }
  { generated = managed || legacy || $0 == end }
  $0 == end { managed = 0 }
'

# awk: a JSON string. Needs LC_ALL=C.
AWK_JSON_STRING='
  function quoted(text,   i, c, out) {
    gsub(/[^ -~]/, "?", text)
    out = "\""
    for (i = 1; i <= length(text); i++) {
      c = substr(text, i, 1)
      out = out (c == "\\" || c == "\"" ? "\\" : "") c
    }
    return out "\""
  }
'

# Tag the clock source so a disappearing uptime source cannot mix clock epochs.
# Linux/Android uptime is independent of wall-clock adjustments (10 ms on most
# kernels). Keep realtime only as a fallback, clamped by dns_test below.
_now_ms() {
  if _ts=$(awk '
    NR == 1 {
      if ($1 !~ /^[0-9]+([.][0-9]+)?$/) exit 1
      split($1, part, ".")
      if (length(part[1]) > 10) exit 1
      printf "%.0f\n", part[1] * 1000 + substr(part[2] "000", 1, 3)
      exit
    }
    END { if (NR == 0) exit 1 }
  ' "$PROC_ROOT/uptime" 2>/dev/null); then
    printf 'uptime:%s\n' "$_ts"
    return 0
  fi
  _ts=$(date +%s%N 2>/dev/null)
  case "$_ts" in
    *[!0-9]*|"")
      _ts=$(date +%s 2>/dev/null)
      case "$_ts" in *[!0-9]*|"") printf 'unavailable:0\n'; return ;; esac
      [ "${#_ts}" -le 10 ] || { printf 'unavailable:0\n'; return; }
      printf 'realtime:%s\n' "$((_ts * 1000))"
      ;;
    *)
      [ "${#_ts}" -le 19 ] || { printf 'unavailable:0\n'; return; }
      printf '%s\n' "$_ts" | awk '{ printf "realtime:%.0f\n", int($0 / 1000000) }'
      ;;
  esac
}

shell_quote_json() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\r//g' | tr '\n' ' '
}

# The same for the output of a command, with "|" between its lines. JSON allows
# no control characters, and nslookup aligns its output with tabs.
output_quote_json() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' '|' | tr '[:cntrl:]' ' '
}

# Keep only the 5 most recent config backups so they cannot grow unbounded.
prune_config_backups() {
  # Both glob families must be passed to a single ls invocation. Iterating over
  # an expanded glob first would sort one file at a time and never prune any.
  ls -1t "$CONFIG_FILE".*.bak "$CONFIG_FILE".bak.* 2>/dev/null \
    | tail -n +6 \
    | while IFS= read -r _old; do
        [ -n "$_old" ] && rm -f "$_old"
      done
}

secure_config_temp_identity() {
  stat -c '%d:%i' "$1" 2>/dev/null
}

secure_config_temp_valid() {
  _secure_path="$1"
  _secure_identity="$2"
  _secure_mode="$3"
  config_dir_is_trusted || return 1
  [ -f "$_secure_path" ] && [ ! -L "$_secure_path" ] || return 1
  _trusted_uid=$(config_control_uid) || return 1
  case "$_secure_mode" in
    600) _secure_expected_identity="$_trusted_uid:0:600" ;;
    400) _secure_expected_identity="$DNSCRYPT_UID:0:400" ;;
    *) return 1 ;;
  esac
  [ "$(stat -c '%u:%g:%a' "$_secure_path" 2>/dev/null)" = \
    "$_secure_expected_identity" ] || return 1
  [ "$(secure_config_temp_identity "$_secure_path")" = "$_secure_identity" ] || return 1
}

create_secure_config_temp() {
  _secure_prefix="$1"
  case "$_secure_prefix" in ""|*[!A-Za-z0-9._-]*) return 1 ;; esac
  config_dir_is_trusted || return 1
  if has_cmd mktemp; then
    _secure_created=$(mktemp "$CONFIG_DIR/$_secure_prefix.XXXXXX" 2>/dev/null) || return 1
  else
    _secure_created=$(busybox_cmd mktemp "$CONFIG_DIR/$_secure_prefix.XXXXXX" 2>/dev/null) \
      || return 1
  fi
  case "$_secure_created" in "$CONFIG_DIR/$_secure_prefix."*) ;;
    *) return 1 ;;
  esac
  if [ ! -f "$_secure_created" ] || [ -L "$_secure_created" ]; then
    rm -f "$_secure_created"
    return 1
  fi
  _secure_created_identity=$(secure_config_temp_identity "$_secure_created" 2>/dev/null) || {
    rm -f "$_secure_created"
    return 1
  }
  if ! secure_config_temp_valid "$_secure_created" "$_secure_created_identity" 600; then
    rm -f "$_secure_created"
    return 1
  fi
  printf '%s\n' "$_secure_created"
}

prepare_secure_config_temp_for_proxy() {
  _secure_path="$1"
  _secure_identity="$2"
  secure_config_temp_valid "$_secure_path" "$_secure_identity" 600 || return 1
  _proxy_config_mode=$(managed_config_mode) || return 1
  if [ "$_proxy_config_mode" = 400 ]; then
    chown "$DNSCRYPT_UID:0" "$_secure_path" 2>/dev/null || return 1
    chmod 0400 "$_secure_path" 2>/dev/null || return 1
  fi
  secure_config_temp_valid "$_secure_path" "$_secure_identity" "$_proxy_config_mode"
}

prepare_managed_input_for_proxy() {
  _managed_input="$1"
  config_dir_is_trusted || return 1
  [ -f "$_managed_input" ] && [ ! -L "$_managed_input" ] || return 1
  _trusted_uid=$(config_control_uid) || return 1
  [ "$(stat -c %u "$_managed_input" 2>/dev/null)" = "$_trusted_uid" ] || return 1
  _proxy_config_mode=$(managed_config_mode) || return 1
  if [ "$_proxy_config_mode" = 400 ]; then
    chown "$DNSCRYPT_UID:0" "$_managed_input" 2>/dev/null || return 1
    chmod 0400 "$_managed_input" 2>/dev/null || return 1
  else
    chown "$_trusted_uid:0" "$_managed_input" 2>/dev/null || return 1
    chmod 0600 "$_managed_input" 2>/dev/null || return 1
  fi
  _managed_expected_identity=$(managed_config_expected_identity) || return 1
  [ "$(stat -c '%u:%g:%a' "$_managed_input" 2>/dev/null)" = \
    "$_managed_expected_identity" ]
}

prepare_control_only_input() {
  _control_input="$1"
  config_dir_is_trusted || return 1
  [ -f "$_control_input" ] && [ ! -L "$_control_input" ] || return 1
  _trusted_uid=$(config_control_uid) || return 1
  chown "$_trusted_uid:0" "$_control_input" 2>/dev/null || return 1
  chmod 0600 "$_control_input" 2>/dev/null || return 1
  control_only_config_input_is_trusted "$_control_input"
}

acquire_action_control_lock() {
  [ "$CONTROL_LOCK_ACQUIRED" -eq 1 ] && return 0
  if [ "${DNSCRYPT_CONTROL_LOCK_HELD:-0}" = "1" ]; then
    inherited_control_lock_valid
    _action_lock_status=$?
  else
    acquire_control_lock
    _action_lock_status=$?
  fi
  [ "$_action_lock_status" -eq 0 ] || return "$_action_lock_status"
  CONTROL_LOCK_ACQUIRED=1
}

manager_name() {
  if [ "${APATCH:-}" = "true" ] || [ -d /data/adb/ap ]; then
    echo "APatch"
  elif [ "${KSU:-}" = "true" ] || [ -d /data/adb/ksu ]; then
    echo "KernelSU"
  elif [ -d /data/adb/magisk ]; then
    echo "Magisk"
  else
    echo "Unknown"
  fi
}

ensure_binary() {
  _ensured_binary_version=$(binary_version_bounded "$DNSCRYPT_BIN" 2>/dev/null || true)
  if ! runtime_binary_at_is_trusted "$DNSCRYPT_BIN" \
    || [ -z "$_ensured_binary_version" ]; then
    # start_service already owns the control lock. Pass that exact inherited
    # descriptor into the updater so its short commit phase cannot deadlock on
    # the parent shell while recovering a binary missing after installation.
    DNSCRYPT_CONTROL_LOCK_HELD=1 \
      sh "$MODDIR/scripts/update-dnscrypt.sh" install 8>&8 >> "$UPDATE_LOG" 2>&1 || return 1
  fi
  runtime_binary_at_is_trusted "$DNSCRYPT_BIN" \
    && binary_version_bounded "$DNSCRYPT_BIN" >/dev/null 2>&1
}

enforce_dnscrypt_user() {
  _user_config="$1"
  if [ "$(grep -c "^[[:space:]]*user_name[[:space:]]*=[[:space:]]*['\"]${DNSCRYPT_UID}['\"][[:space:]]*$" \
      "$_user_config" 2>/dev/null || echo 0)" = "1" ] \
      && [ "$(grep -c '^[[:space:]]*user_name[[:space:]]*=' "$_user_config" 2>/dev/null || echo 0)" = "1" ]; then
    return 0
  fi
  if [ "$_user_config" = "$CONFIG_FILE" ]; then
    config_file_is_trusted || return 1
    _user_tmp=$(create_secure_config_temp '.dnscrypt-proxy.toml.user') || return 1
    _user_tmp_identity=$(secure_config_temp_identity "$_user_tmp") || {
      rm -f "$_user_tmp"
      return 1
    }
    if ! awk -v line="user_name = '$DNSCRYPT_UID'" '
        BEGIN { print line }
        $0 !~ /^[[:space:]]*user_name[[:space:]]*=/ { print }
      ' "$_user_config" > "$_user_tmp" \
      || ! secure_config_temp_valid "$_user_tmp" "$_user_tmp_identity" 600 \
      || ! prepare_secure_config_temp_for_proxy "$_user_tmp" "$_user_tmp_identity" \
      || ! secure_config_temp_valid "$_user_tmp" "$_user_tmp_identity" "$(managed_config_mode)" \
      || ! mv -f "$_user_tmp" "$_user_config"; then
      rm -f "$_user_tmp"
      return 1
    fi
    return 0
  fi
  _user_tmp="${_user_config}.user.$$"
  awk -v line="user_name = '$DNSCRYPT_UID'" '
    BEGIN { print line }
    $0 !~ /^[[:space:]]*user_name[[:space:]]*=/ { print }
  ' "$_user_config" > "$_user_tmp" && mv -f "$_user_tmp" "$_user_config"
  _user_status=$?
  rm -f "$_user_tmp"
  return "$_user_status"
}

ensure_config() {
  if [ -e "$IMPORT_TRANSACTION_FILE" ] || [ -L "$IMPORT_TRANSACTION_FILE" ]; then
    acquire_action_control_lock
    _recovery_lock_status=$?
    case "$_recovery_lock_status" in
      0) ;;
      2)
        echo "Another dnscrypt-proxy control operation is recovering configuration."
        return 2
        ;;
      *)
        echo "Failed to lock interrupted configuration recovery."
        return 1
        ;;
    esac
    recover_import_generation || {
      echo "An interrupted configuration import could not be recovered safely."
      return 1
    }
  fi
  ensure_runtime_tree || return 1
  if [ -e "$CONFIG_FILE" ] || [ -L "$CONFIG_FILE" ]; then
    config_file_is_trusted || return 1
  else
    config_dir_is_trusted || return 1
  fi
  if [ ! -f "$CONFIG_FILE" ]; then
    _ensure_config_tmp=$(create_secure_config_temp '.dnscrypt-proxy.toml.default') || return 1
    _ensure_config_identity=$(secure_config_temp_identity "$_ensure_config_tmp") || {
      rm -f "$_ensure_config_tmp"
      return 1
    }
    # The installed module template is the sole default source of truth.
    if ! module_runtime_templates_are_trusted \
      || ! cat "$MODULE_CONFIG_DIR/dnscrypt-proxy.toml" > "$_ensure_config_tmp" \
      || ! enforce_dnscrypt_user "$_ensure_config_tmp" \
      || ! config_module_listener_is_safe "$_ensure_config_tmp" \
      || ! config_root_open_paths_are_safe "$_ensure_config_tmp" \
      || ! config_runtime_user_is_safe "$_ensure_config_tmp"; then
      rm -f "$_ensure_config_tmp"
      return 1
    fi
    if ! secure_config_temp_valid "$_ensure_config_tmp" "$_ensure_config_identity" 600 \
      || ! prepare_secure_config_temp_for_proxy "$_ensure_config_tmp" "$_ensure_config_identity" \
      || ! secure_config_temp_valid "$_ensure_config_tmp" "$_ensure_config_identity" "$(managed_config_mode)" \
      || ! mv -f "$_ensure_config_tmp" "$CONFIG_FILE"; then
      rm -f "$_ensure_config_tmp"
      return 1
    fi
  fi
  enforce_dnscrypt_user "$CONFIG_FILE" || return 1
  config_file_is_trusted || return 1
  config_root_open_paths_are_safe "$CONFIG_FILE" || return 1
  config_runtime_user_is_safe "$CONFIG_FILE" || return 1
  for f in allowed-names.txt blocked-names.txt allowed-ips.txt blocked-ips.txt; do
    _managed_list="$CONFIG_DIR/$f"
    if [ -e "$_managed_list" ] || [ -L "$_managed_list" ]; then
      managed_config_input_is_trusted "$_managed_list" || return 1
      continue
    fi
    _managed_list_tmp=$(create_secure_config_temp '.dnscrypt-managed-list') || return 1
    _managed_list_identity=$(secure_config_temp_identity "$_managed_list_tmp") || {
      rm -f "$_managed_list_tmp"
      return 1
    }
    if ! prepare_secure_config_temp_for_proxy "$_managed_list_tmp" "$_managed_list_identity" \
      || ! mv -f "$_managed_list_tmp" "$_managed_list"; then
      rm -f "$_managed_list_tmp"
      return 1
    fi
  done
  _managed_subscriptions="$CONFIG_DIR/subscriptions.json"
  if [ -e "$_managed_subscriptions" ] || [ -L "$_managed_subscriptions" ]; then
    control_only_config_input_is_trusted "$_managed_subscriptions" || return 1
  fi
  runtime_config_inputs_are_trusted
}

boot_marker_state() {
  _boot_marker_file="$1"
  if [ ! -e "$_boot_marker_file" ] && [ ! -L "$_boot_marker_file" ]; then
    printf '%s\n' absent
    return 0
  fi
  [ -f "$_boot_marker_file" ] && [ ! -L "$_boot_marker_file" ] || {
    printf '%s\n' invalid
    return 0
  }
  [ "$(wc -l < "$_boot_marker_file" 2>/dev/null | tr -d ' ')" = 1 ] || {
    printf '%s\n' invalid
    return 0
  }
  _boot_marker_value=$(sed -n '1p' "$_boot_marker_file" 2>/dev/null)
  case "$_boot_marker_value" in ""|*[!A-Za-z0-9-]*) printf '%s\n' invalid; return 0 ;; esac
  _boot_marker_bytes=$(wc -c < "$_boot_marker_file" 2>/dev/null | tr -d ' ')
  [ "$_boot_marker_bytes" = "$((${#_boot_marker_value} + 1))" ] || {
    printf '%s\n' invalid
    return 0
  }
  _boot_marker_current=$(cat "$PROC_SYS_ROOT/kernel/random/boot_id" 2>/dev/null || true)
  [ -n "$_boot_marker_current" ] || {
    printf '%s\n' invalid
    return 0
  }
  if [ "$_boot_marker_value" = "$_boot_marker_current" ]; then
    printf '%s\n' valid
  else
    # Netfilter state is per-boot. A well-formed marker for an older boot no
    # longer proves ownership of any same-named chain in the current kernel.
    rm -f "$_boot_marker_file" 2>/dev/null || {
      printf '%s\n' invalid
      return 0
    }
    printf '%s\n' absent
  fi
}

write_boot_marker() {
  _boot_marker_target="$1"
  _boot_marker_current=$(cat "$PROC_SYS_ROOT/kernel/random/boot_id" 2>/dev/null || true)
  case "$_boot_marker_current" in ""|*[!A-Za-z0-9-]*) return 1 ;; esac
  _boot_marker_tmp="$_boot_marker_target.$$.tmp"
  printf '%s\n' "$_boot_marker_current" > "$_boot_marker_tmp" || {
    rm -f "$_boot_marker_tmp"
    return 1
  }
  chmod 0600 "$_boot_marker_tmp" 2>/dev/null || {
    rm -f "$_boot_marker_tmp"
    return 1
  }
  chown 0:0 "$_boot_marker_tmp" 2>/dev/null || true
  mv -f "$_boot_marker_tmp" "$_boot_marker_target" || {
    rm -f "$_boot_marker_tmp"
    return 1
  }
}

# The firewall marker binds this boot to a random token that is also embedded in
# both managed chains.  A boot ID alone is insufficient: an external firewall
# can delete a chain and later create an unrelated chain with the same name.
firewall_marker_state() {
  if [ ! -e "$FIREWALL_OWNERSHIP_FILE" ] && [ ! -L "$FIREWALL_OWNERSHIP_FILE" ]; then
    printf '%s\n' absent
    return 0
  fi
  [ -f "$FIREWALL_OWNERSHIP_FILE" ] && [ ! -L "$FIREWALL_OWNERSHIP_FILE" ] || {
    printf '%s\n' invalid
    return 0
  }
  [ "$(wc -l < "$FIREWALL_OWNERSHIP_FILE" 2>/dev/null | tr -d ' ')" = 1 ] || {
    printf '%s\n' invalid
    return 0
  }
  _firewall_marker_value=$(sed -n '1p' "$FIREWALL_OWNERSHIP_FILE" 2>/dev/null)
  _firewall_marker_boot=${_firewall_marker_value%%:*}
  _firewall_marker_token=${_firewall_marker_value#*:}
  case "$_firewall_marker_boot" in ""|*[!A-Za-z0-9-]*) printf '%s\n' invalid; return 0 ;; esac
  case "$_firewall_marker_token" in
    *[!A-Za-z0-9]*) printf '%s\n' invalid; return 0 ;;
    ??????) ;;
    *) printf '%s\n' invalid; return 0 ;;
  esac
  [ "$_firewall_marker_value" = "$_firewall_marker_boot:$_firewall_marker_token" ] || {
    printf '%s\n' invalid
    return 0
  }
  _firewall_marker_bytes=$(wc -c < "$FIREWALL_OWNERSHIP_FILE" 2>/dev/null | tr -d ' ')
  [ "$_firewall_marker_bytes" = "$((${#_firewall_marker_value} + 1))" ] || {
    printf '%s\n' invalid
    return 0
  }
  _firewall_marker_current=$(cat "$PROC_SYS_ROOT/kernel/random/boot_id" 2>/dev/null || true)
  [ -n "$_firewall_marker_current" ] || {
    printf '%s\n' invalid
    return 0
  }
  if [ "$_firewall_marker_boot" = "$_firewall_marker_current" ]; then
    printf '%s\n' valid
  else
    rm -f "$FIREWALL_OWNERSHIP_FILE" 2>/dev/null || {
      printf '%s\n' invalid
      return 0
    }
    printf '%s\n' absent
  fi
}

load_firewall_token() {
  [ "$(firewall_marker_state)" = valid ] || return 1
  _firewall_marker_value=$(sed -n '1p' "$FIREWALL_OWNERSHIP_FILE" 2>/dev/null) || return 1
  FIREWALL_TOKEN=${_firewall_marker_value#*:}
  case "$FIREWALL_TOKEN" in
    *[!A-Za-z0-9]*) return 1 ;;
    ??????) ;;
    *) return 1 ;;
  esac
}

generate_firewall_token() {
  if has_cmd mktemp; then
    _firewall_token_path=$(mktemp "$STATE_DIR/.firewall-token.XXXXXX" 2>/dev/null) || return 1
  else
    _firewall_token_path=$(busybox_cmd mktemp "$STATE_DIR/.firewall-token.XXXXXX" 2>/dev/null) \
      || return 1
  fi
  case "$_firewall_token_path" in "$STATE_DIR/.firewall-token."*) ;;
    *) rm -f "$_firewall_token_path"; return 1 ;;
  esac
  _firewall_token=${_firewall_token_path##*.}
  rm -f "$_firewall_token_path" || return 1
  case "$_firewall_token" in
    *[!A-Za-z0-9]*) return 1 ;;
    ??????) ;;
    *) return 1 ;;
  esac
  printf '%s\n' "$_firewall_token"
}

write_firewall_marker() {
  _firewall_write_token="$1"
  case "$_firewall_write_token" in
    *[!A-Za-z0-9]*) return 1 ;;
    ??????) ;;
    *) return 1 ;;
  esac
  _firewall_write_boot=$(cat "$PROC_SYS_ROOT/kernel/random/boot_id" 2>/dev/null || true)
  case "$_firewall_write_boot" in ""|*[!A-Za-z0-9-]*) return 1 ;; esac
  _firewall_write_tmp="$FIREWALL_OWNERSHIP_FILE.$$.tmp"
  printf '%s:%s\n' "$_firewall_write_boot" "$_firewall_write_token" > "$_firewall_write_tmp" || {
    rm -f "$_firewall_write_tmp"
    return 1
  }
  chmod 0600 "$_firewall_write_tmp" 2>/dev/null || {
    rm -f "$_firewall_write_tmp"
    return 1
  }
  chown 0:0 "$_firewall_write_tmp" 2>/dev/null || true
  mv -f "$_firewall_write_tmp" "$FIREWALL_OWNERSHIP_FILE" || {
    rm -f "$_firewall_write_tmp"
    return 1
  }
  [ "$(firewall_marker_state)" = valid ]
}

# Android's netd changes the same tables and holds the xtables lock while it does.
# Wait for the lock; without -w iptables gives up at once with status 4. Android 7
# only knows -w without a limit and answers "-w 5" with a usage error, status 2.
run_iptables() {
  _iptables_tool="$1"
  shift
  command "$_iptables_tool" -w 5 "$@"
  _iptables_status=$?
  [ "$_iptables_status" -eq 2 ] || return "$_iptables_status"
  command "$_iptables_tool" -w "$@"
}
# Defined only for tools that exist, so has_cmd keeps working.
if has_cmd iptables; then iptables() { run_iptables iptables "$@"; }; fi
if has_cmd ip6tables; then ip6tables() { run_iptables ip6tables "$@"; }; fi

# Prints which module chains exist: none, both, one or unknown. iptables answers 1
# for a missing chain; any other failure says nothing about the rules.
firewall_chains_state() {
  iptables -t nat -S DNSCRYPT_PROXY >/dev/null 2>&1
  _chains_v4=$?
  ip6tables -t filter -S DNSCRYPT_PROXY6 >/dev/null 2>&1
  _chains_v6=$?
  case "$_chains_v4:$_chains_v6" in
    0:0) echo both ;;
    1:1) echo none ;;
    0:1|1:0) echo one ;;
    *) echo unknown ;;
  esac
}

firewall_legacy_shape_exact() {
  has_cmd iptables && has_cmd ip6tables || return 1
  iptables -t nat -S DNSCRYPT_PROXY 2>/dev/null | awk -v uid="$DNSCRYPT_UID" '
    $1 == "-A" && $2 == "DNSCRYPT_PROXY" {
      count++
      if (count == 1 && $0 != "-A DNSCRYPT_PROXY -m owner --uid-owner " uid " -j RETURN") bad=1
      if (count == 2 && $0 != "-A DNSCRYPT_PROXY -d 127.0.0.0/8 -j RETURN") bad=1
      if (count == 3 && $0 !~ /^-A DNSCRYPT_PROXY -p udp( -m udp)? --dport 53 -j DNAT --to-destination 127[.]0[.]0[.]1:5354$/) bad=1
      if (count == 4 && $0 !~ /^-A DNSCRYPT_PROXY -p tcp( -m tcp)? --dport 53 -j DNAT --to-destination 127[.]0[.]0[.]1:5354$/) bad=1
    }
    END { exit !(count == 4 && !bad) }
  ' || return 1
  ip6tables -t filter -S DNSCRYPT_PROXY6 2>/dev/null | awk -v uid="$DNSCRYPT_UID" '
    $1 == "-A" && $2 == "DNSCRYPT_PROXY6" {
      count++
      if (count == 1 && $0 != "-A DNSCRYPT_PROXY6 -m owner --uid-owner " uid " -j RETURN") bad=1
      if (count == 2 && $0 !~ /^-A DNSCRYPT_PROXY6 -p udp( -m udp)? --dport 53 -j REJECT( --reject-with [A-Za-z0-9_-]+)?$/) bad=1
      if (count == 3 && $0 !~ /^-A DNSCRYPT_PROXY6 -p tcp( -m tcp)? --dport 53 -j REJECT( --reject-with [A-Za-z0-9_-]+)?$/) bad=1
    }
    END { exit !(count == 3 && !bad) }
  ' || return 1
  iptables -t nat -S OUTPUT 2>/dev/null | awk '
    $1 == "-A" && $2 == "OUTPUT" {
      output_count++
      if (output_count == 1 && $0 !~ /^-A OUTPUT -p tcp( -m tcp)? --dport 53 -j DNSCRYPT_PROXY$/) bad=1
      if (output_count == 2 && $0 !~ /^-A OUTPUT -p udp( -m udp)? --dport 53 -j DNSCRYPT_PROXY$/) bad=1
      if ($0 ~ /-j DNSCRYPT_PROXY$/) jump_count++
    }
    END { exit !(output_count >= 2 && jump_count == 2 && !bad) }
  ' || return 1
  ip6tables -t filter -S OUTPUT 2>/dev/null | awk '
    $1 == "-A" && $2 == "OUTPUT" {
      output_count++
      if (output_count == 1 && $0 != "-A OUTPUT -j DNSCRYPT_PROXY6") bad=1
      if ($0 ~ /-j DNSCRYPT_PROXY6$/) jump_count++
    }
    END { exit !(output_count >= 1 && jump_count == 1 && !bad) }
  ' || return 1
  _legacy_v4_rules=$(iptables -t nat -S DNSCRYPT_PROXY 2>/dev/null \
    | awk '$1 == "-A" && $2 == "DNSCRYPT_PROXY" { count++ } END { print count + 0 }')
  _legacy_v6_rules=$(ip6tables -t filter -S DNSCRYPT_PROXY6 2>/dev/null \
    | awk '$1 == "-A" && $2 == "DNSCRYPT_PROXY6" { count++ } END { print count + 0 }')
  [ "$_legacy_v4_rules" = 4 ] && [ "$_legacy_v6_rules" = 3 ] \
    && iptables -t nat -C OUTPUT -p udp --dport 53 -j DNSCRYPT_PROXY >/dev/null 2>&1 \
    && iptables -t nat -C OUTPUT -p tcp --dport 53 -j DNSCRYPT_PROXY >/dev/null 2>&1 \
    && iptables -t nat -C DNSCRYPT_PROXY -m owner --uid-owner "$DNSCRYPT_UID" -j RETURN >/dev/null 2>&1 \
    && iptables -t nat -C DNSCRYPT_PROXY -d 127.0.0.0/8 -j RETURN >/dev/null 2>&1 \
    && iptables -t nat -C DNSCRYPT_PROXY -p udp --dport 53 -j DNAT --to-destination 127.0.0.1:5354 >/dev/null 2>&1 \
    && iptables -t nat -C DNSCRYPT_PROXY -p tcp --dport 53 -j DNAT --to-destination 127.0.0.1:5354 >/dev/null 2>&1 \
    && ip6tables -t filter -C OUTPUT -j DNSCRYPT_PROXY6 >/dev/null 2>&1 \
    && ip6tables -t filter -C DNSCRYPT_PROXY6 -m owner --uid-owner "$DNSCRYPT_UID" -j RETURN >/dev/null 2>&1 \
    && ip6tables -t filter -C DNSCRYPT_PROXY6 -p udp --dport 53 -j REJECT >/dev/null 2>&1 \
    && ip6tables -t filter -C DNSCRYPT_PROXY6 -p tcp --dport 53 -j REJECT >/dev/null 2>&1
}

firewall_owned_chains_exact() {
  _owned_token="$1"
  case "$_owned_token" in
    *[!A-Za-z0-9]*) return 1 ;;
    ??????) ;;
    *) return 1 ;;
  esac
  has_cmd iptables && has_cmd ip6tables || return 1
  iptables -t nat -S DNSCRYPT_PROXY 2>/dev/null | awk \
    -v uid="$DNSCRYPT_UID" -v token="dnscrypt-proxy-root:$_owned_token" '
      $1 == "-A" && $2 == "DNSCRYPT_PROXY" {
        count++
        if (count == 1 \
          && $0 != "-A DNSCRYPT_PROXY -m owner --uid-owner " uid " -m comment --comment " token " -j RETURN" \
          && $0 != "-A DNSCRYPT_PROXY -m owner --uid-owner " uid " -m comment --comment \"" token "\" -j RETURN") bad=1
        if (count == 2 && $0 != "-A DNSCRYPT_PROXY -d 127.0.0.0/8 -j RETURN") bad=1
        if (count == 3 && $0 !~ /^-A DNSCRYPT_PROXY -p udp( -m udp)? --dport 53 -j DNAT --to-destination 127[.]0[.]0[.]1:5354$/) bad=1
        if (count == 4 && $0 !~ /^-A DNSCRYPT_PROXY -p tcp( -m tcp)? --dport 53 -j DNAT --to-destination 127[.]0[.]0[.]1:5354$/) bad=1
      }
      END { exit !(count == 4 && !bad) }
    ' || return 1
  ip6tables -t filter -S DNSCRYPT_PROXY6 2>/dev/null | awk \
    -v uid="$DNSCRYPT_UID" -v token="dnscrypt-proxy-root:$_owned_token" '
      $1 == "-A" && $2 == "DNSCRYPT_PROXY6" {
        count++
        if (count == 1 \
          && $0 != "-A DNSCRYPT_PROXY6 -m owner --uid-owner " uid " -m comment --comment " token " -j RETURN" \
          && $0 != "-A DNSCRYPT_PROXY6 -m owner --uid-owner " uid " -m comment --comment \"" token "\" -j RETURN") bad=1
        if (count == 2 && $0 !~ /^-A DNSCRYPT_PROXY6 -p udp( -m udp)? --dport 53 -j REJECT( --reject-with [A-Za-z0-9_-]+)?$/) bad=1
        if (count == 3 && $0 !~ /^-A DNSCRYPT_PROXY6 -p tcp( -m tcp)? --dport 53 -j REJECT( --reject-with [A-Za-z0-9_-]+)?$/) bad=1
      }
      END { exit !(count == 3 && !bad) }
    '
}

firewall_owned_policy_exact() {
  _owned_policy_token="$1"
  firewall_owned_chains_exact "$_owned_policy_token" || return 1
  iptables -t nat -S OUTPUT 2>/dev/null | awk '
    $1 == "-A" && $2 == "OUTPUT" {
      output_count++
      if (output_count == 1 && $0 !~ /^-A OUTPUT -p tcp( -m tcp)? --dport 53 -j DNSCRYPT_PROXY$/) bad=1
      if (output_count == 2 && $0 !~ /^-A OUTPUT -p udp( -m udp)? --dport 53 -j DNSCRYPT_PROXY$/) bad=1
      if ($0 ~ /-j DNSCRYPT_PROXY$/) jump_count++
    }
    END { exit !(output_count >= 2 && jump_count == 2 && !bad) }
  ' || return 1
  ip6tables -t filter -S OUTPUT 2>/dev/null | awk '
    $1 == "-A" && $2 == "OUTPUT" {
      output_count++
      if (output_count == 1 && $0 != "-A OUTPUT -j DNSCRYPT_PROXY6") bad=1
      if ($0 ~ /-j DNSCRYPT_PROXY6$/) jump_count++
    }
    END { exit !(output_count >= 1 && jump_count == 1 && !bad) }
  '
}

remove_exact_legacy_firewall() {
  firewall_legacy_shape_exact || return 1
  while iptables -t nat -D OUTPUT -p udp --dport 53 -j DNSCRYPT_PROXY >/dev/null 2>&1; do :; done
  while iptables -t nat -D OUTPUT -p tcp --dport 53 -j DNSCRYPT_PROXY >/dev/null 2>&1; do :; done
  while ip6tables -t filter -D OUTPUT -j DNSCRYPT_PROXY6 >/dev/null 2>&1; do :; done
  iptables -t nat -F DNSCRYPT_PROXY >/dev/null 2>&1 \
    && iptables -t nat -X DNSCRYPT_PROXY >/dev/null 2>&1 \
    && ip6tables -t filter -F DNSCRYPT_PROXY6 >/dev/null 2>&1 \
    && ip6tables -t filter -X DNSCRYPT_PROXY6 >/dev/null 2>&1 \
    && [ "$(firewall_chains_state)" = none ]
}

prepare_firewall_ownership() {
  _firewall_marker_state=$(firewall_marker_state)
  case "$_firewall_marker_state" in
    valid)
      load_firewall_token || return 1
      case "$(firewall_chains_state)" in
        none)
          # A complete external firewall reset removed both token-bound chains.
          # Clear the now-stale generation and acquire new chains exclusively.
          rm -f "$FIREWALL_OWNERSHIP_FILE" || return 1
          ;;
        both)
          firewall_owned_chains_exact "$FIREWALL_TOKEN"
          return
          ;;
        # A partial or unreadable generation is ambiguous. Never flush it.
        *) return 1 ;;
      esac
      ;;
    invalid) return 1 ;;
  esac
  if [ "$(firewall_chains_state)" != none ]; then
    # v0.9.0 created these chains before a token-bound ownership marker existed.
    # Exact shape alone is not provenance: adoption additionally requires the
    # one-boot installer marker derived from a trusted old module version.
    [ "$(boot_marker_state "$LEGACY_FIREWALL_ADOPTION_FILE")" = valid ] \
      && remove_exact_legacy_firewall || return 1
  fi
  rm -f "$LEGACY_FIREWALL_ADOPTION_FILE"

  FIREWALL_TOKEN=$(generate_firewall_token) || return 1
  _firewall_created_v4=0
  _firewall_created_v6=0
  iptables -t nat -N DNSCRYPT_PROXY >/dev/null 2>&1 || return 1
  _firewall_created_v4=1
  if ! ip6tables -t filter -N DNSCRYPT_PROXY6 >/dev/null 2>&1; then
    iptables -t nat -X DNSCRYPT_PROXY >/dev/null 2>&1 || true
    return 1
  fi
  _firewall_created_v6=1
  if ! iptables -t nat -A DNSCRYPT_PROXY -m owner --uid-owner "$DNSCRYPT_UID" \
      -m comment --comment "dnscrypt-proxy-root:$FIREWALL_TOKEN" -j RETURN >/dev/null 2>&1 \
    || ! iptables -t nat -A DNSCRYPT_PROXY -d 127.0.0.0/8 -j RETURN >/dev/null 2>&1 \
    || ! iptables -t nat -A DNSCRYPT_PROXY -p udp --dport 53 -j DNAT \
      --to-destination 127.0.0.1:5354 >/dev/null 2>&1 \
    || ! iptables -t nat -A DNSCRYPT_PROXY -p tcp --dport 53 -j DNAT \
      --to-destination 127.0.0.1:5354 >/dev/null 2>&1 \
    || ! ip6tables -t filter -A DNSCRYPT_PROXY6 -m owner --uid-owner "$DNSCRYPT_UID" \
      -m comment --comment "dnscrypt-proxy-root:$FIREWALL_TOKEN" -j RETURN >/dev/null 2>&1 \
    || ! ip6tables -t filter -A DNSCRYPT_PROXY6 -p udp --dport 53 -j REJECT >/dev/null 2>&1 \
    || ! ip6tables -t filter -A DNSCRYPT_PROXY6 -p tcp --dport 53 -j REJECT >/dev/null 2>&1 \
    || ! firewall_owned_chains_exact "$FIREWALL_TOKEN" \
    || ! write_firewall_marker "$FIREWALL_TOKEN"; then
    [ "$_firewall_created_v4" -eq 0 ] || iptables -t nat -F DNSCRYPT_PROXY >/dev/null 2>&1 || true
    [ "$_firewall_created_v4" -eq 0 ] || iptables -t nat -X DNSCRYPT_PROXY >/dev/null 2>&1 || true
    [ "$_firewall_created_v6" -eq 0 ] || ip6tables -t filter -F DNSCRYPT_PROXY6 >/dev/null 2>&1 || true
    [ "$_firewall_created_v6" -eq 0 ] || ip6tables -t filter -X DNSCRYPT_PROXY6 >/dev/null 2>&1 || true
    rm -f "$FIREWALL_OWNERSHIP_FILE"
    return 1
  fi
}

apply_iptables() {
  PORT="5354"
  CHAIN="DNSCRYPT_PROXY"
  IP6_CHAIN="DNSCRYPT_PROXY6"
  if ! has_cmd iptables || ! has_cmd ip6tables; then
    log_msg "$CONTROL_LOG" "iptables/ip6tables is unavailable; refusing to claim DNS leak protection."
    return 1
  fi
  shutdown_requested && {
    log_msg "$CONTROL_LOG" "Module shutdown is pending; refusing to install DNS redirection."
    return 1
  }
  if ! prepare_firewall_ownership; then
    log_msg "$CONTROL_LOG" "A same-name firewall chain or ownership marker is ambiguous; preserving it and refusing strict policy."
    return 1
  fi
  load_firewall_token || return 1
  firewall_owned_chains_exact "$FIREWALL_TOKEN" || {
    log_msg "$CONTROL_LOG" "The token-bound firewall generation changed before attachment; strict policy was refused."
    return 1
  }
  while iptables -t nat -D OUTPUT -p udp --dport 53 -j "$CHAIN" >/dev/null 2>&1; do :; done
  while iptables -t nat -D OUTPUT -p tcp --dport 53 -j "$CHAIN" >/dev/null 2>&1; do :; done
  shutdown_requested && {
    remove_iptables >/dev/null 2>&1 || true
    return 1
  }
  iptables -t nat -I OUTPUT 1 -p udp --dport 53 -j "$CHAIN" >/dev/null 2>&1 \
    && iptables -t nat -I OUTPUT 1 -p tcp --dport 53 -j "$CHAIN" >/dev/null 2>&1 || {
      log_msg "$CONTROL_LOG" "Unable to attach the IPv4 DNS chain."
      remove_iptables >/dev/null 2>&1 || true
      return 1
    }

  # dnscrypt-proxy only listens on IPv4 (127.0.0.1:5354). Block IPv6 plaintext
  # DNS through the token-bound module chain. Never delete indistinguishable
  # direct REJECT rules belonging to a VPN, firewall, or another root module.
  while ip6tables -t filter -D OUTPUT -j "$IP6_CHAIN" >/dev/null 2>&1; do :; done
  shutdown_requested && {
    remove_iptables >/dev/null 2>&1 || true
    return 1
  }
  ip6tables -t filter -I OUTPUT 1 -j "$IP6_CHAIN" >/dev/null 2>&1 || {
    log_msg "$CONTROL_LOG" "Unable to attach the IPv6 DNS chain."
    remove_iptables >/dev/null 2>&1 || true
    return 1
  }

  if ! firewall_owned_policy_exact "$FIREWALL_TOKEN"; then
    log_msg "$CONTROL_LOG" "The installed token-bound firewall policy failed exact shape verification."
    remove_iptables >/dev/null 2>&1 || true
    return 1
  fi

  log_msg "$CONTROL_LOG" "Applied IPv4 DNS redirection to 127.0.0.1:$PORT (IPv6 plaintext DNS blocked)."
}

firewall_rules_present() {
  has_cmd iptables && has_cmd ip6tables || return 1
  [ "$(firewall_marker_state)" = valid ] \
    && load_firewall_token \
    && firewall_owned_policy_exact "$FIREWALL_TOKEN"
}

# Do the module's rules still send DNS to dnscrypt-proxy? Also true if iptables
# cannot tell.
dns_is_redirected() {
  [ "$(firewall_marker_state)" = valid ] || return 1
  _redirect_rules=$(iptables -t nat -S OUTPUT 2>/dev/null) || return 0
  case "$_redirect_rules" in *" -j DNSCRYPT_PROXY"*) return 0 ;; esac
  return 1
}

firewall_rules_absent() {
  _absent_marker_state=$(firewall_marker_state)
  case "$_absent_marker_state" in
    valid|invalid) return 1 ;;
  esac
  _legacy_marker_state=$(boot_marker_state "$LEGACY_IPV6_REBOOT_FILE")
  case "$_legacy_marker_state" in
    valid|invalid) return 1 ;;
  esac
  _adoption_marker_state=$(boot_marker_state "$LEGACY_FIREWALL_ADOPTION_FILE")
  case "$_adoption_marker_state" in
    valid)
      [ "$(firewall_chains_state)" = none ] || return 1
      rm -f "$LEGACY_FIREWALL_ADOPTION_FILE" || return 1
      ;;
    invalid) return 1 ;;
  esac
  return 0
}

remove_iptables() {
  CHAIN="DNSCRYPT_PROXY"
  IP6_CHAIN="DNSCRYPT_PROXY6"
  _remove_status=0
  _remove_owned=0
  _remove_marker_state=$(firewall_marker_state)
  case "$_remove_marker_state" in
    valid)
      if ! load_firewall_token; then
        _remove_status=1
      else
        _remove_chains=$(firewall_chains_state)
        case "$_remove_chains" in
          none)
            rm -f "$FIREWALL_OWNERSHIP_FILE" "$FIREWALL_REMOVAL_FILE" || _remove_status=1
            ;;
          one|both)
            # Ownership was proven before a removal started, so a removal that
            # was cut short may continue with whatever chains it left.
            if [ "$(cat "$FIREWALL_REMOVAL_FILE" 2>/dev/null)" = "$FIREWALL_TOKEN" ]; then
              _remove_owned=1
            elif [ "$_remove_chains" = both ] \
              && firewall_owned_chains_exact "$FIREWALL_TOKEN"; then
              printf '%s\n' "$FIREWALL_TOKEN" > "$FIREWALL_REMOVAL_FILE" || true
              _remove_owned=1
            else
              # A marker never authorizes deletion of a partial or token-mismatched
              # chain generation. Preserve it for explicit administrator recovery.
              _remove_status=1
            fi
            ;;
          # iptables could not tell. Keep the marker so a later attempt can clean up.
          *) _remove_status=1 ;;
        esac
      fi
      ;;
    invalid) _remove_status=1 ;;
    absent)
      _remove_adoption_state=$(boot_marker_state "$LEGACY_FIREWALL_ADOPTION_FILE")
      if [ "$_remove_adoption_state" = valid ]; then
        if firewall_legacy_shape_exact && remove_exact_legacy_firewall; then
          rm -f "$LEGACY_FIREWALL_ADOPTION_FILE" || _remove_status=1
        elif [ "$(firewall_chains_state)" = none ]; then
          rm -f "$LEGACY_FIREWALL_ADOPTION_FILE"
        else
          _remove_status=1
        fi
      elif [ "$_remove_adoption_state" = invalid ]; then
        _remove_status=1
      fi
      ;;
  esac
  if [ "$_remove_owned" -eq 1 ]; then
    while iptables -t nat -D OUTPUT -p udp --dport 53 -j "$CHAIN" >/dev/null 2>&1; do :; done
    while iptables -t nat -D OUTPUT -p tcp --dport 53 -j "$CHAIN" >/dev/null 2>&1; do :; done
    iptables -t nat -F "$CHAIN" >/dev/null 2>&1 || true
    iptables -t nat -X "$CHAIN" >/dev/null 2>&1 || true
    while ip6tables -t filter -D OUTPUT -j "$IP6_CHAIN" >/dev/null 2>&1; do :; done
    ip6tables -t filter -F "$IP6_CHAIN" >/dev/null 2>&1 || true
    ip6tables -t filter -X "$IP6_CHAIN" >/dev/null 2>&1 || true
    if [ "$(firewall_chains_state)" = none ]; then
      rm -f "$FIREWALL_OWNERSHIP_FILE" "$FIREWALL_REMOVAL_FILE"
    else
      _remove_status=1
    fi
  fi
  _legacy_direct_state=$(boot_marker_state "$LEGACY_IPV6_REBOOT_FILE")
  case "$_legacy_direct_state" in
    valid)
      # v0.6.0 through v0.8.0 used generic direct REJECT rules. Even a trusted
      # old version cannot prove which identical duplicate belongs to another VPN
      # or firewall, so preserve every rule and require the module-manager
      # reboot that naturally resets per-boot netfilter state.
      log_msg "$CONTROL_LOG" \
        "Legacy direct IPv6 DNS rules were preserved because their individual ownership is indistinguishable; reboot is required."
      _remove_status=1
      ;;
    invalid) _remove_status=1 ;;
  esac
  if [ "$_remove_status" -eq 0 ]; then
    log_msg "$CONTROL_LOG" "Removed DNS redirection rules."
  else
    log_msg "$CONTROL_LOG" "DNS redirection rules could not be removed completely."
  fi
  return "$_remove_status"
}

# Prints how many DNS packets strict has redirected (IPv4) and rejected (IPv6).
# Fails if a rule cannot be read.
strict_dns_packets() {
  iptables -t nat -L DNSCRYPT_PROXY -n -v -x 2>/dev/null \
    | awk '$3 == "DNAT" { n += $1; seen = 1 } END { print n + 0; exit !seen }' \
    && ip6tables -t filter -L DNSCRYPT_PROXY6 -n -v -x 2>/dev/null \
      | awk '$3 == "REJECT" { n += $1; seen = 1 } END { print n + 0; exit !seen }'
}

# strict rejects IPv6 DNS, because dnscrypt-proxy only listens on IPv4. If a
# network has no IPv4 DNS server, apps can then resolve nothing, although every
# part of this module works. Prints "blocked" in that case, otherwise "ok", and
# nothing if the firewall cannot be read.
check_ipv6_dns() {
  if [ "$(get_dns_mode 2>/dev/null)" != strict ] || ! load_firewall_token; then
    rm -f "$IPV6_DNS_STATE_FILE"
    echo ok
    return 0
  fi
  _ipv6_dns_packets=$(strict_dns_packets) || return 1
  # shellcheck disable=SC2046,SC2086
  set -- $_ipv6_dns_packets $(cat "$IPV6_DNS_STATE_FILE" 2>/dev/null)
  _ipv6_dns_v4=$1
  _ipv6_dns_v6=$2
  # New rules count from zero, so numbers about earlier rules mean nothing.
  { [ "$#" -eq 6 ] && [ "$3" = "$FIREWALL_TOKEN" ]; } || set -- "$1" "$2" "" 0 0 ok
  _ipv6_dns_state=ok
  if [ "$6" = blocked ] || { [ "$1" = "$4" ] && [ "$2" != "$5" ]; }; then
    # Only IPv6 DNS since the last check. It may come from one app with its own
    # server, so let Android resolve a name and see which rule that hits. The name
    # is new, because Android caches answers. The full path matters: the ping of
    # a static BusyBox may not ask Android's resolver.
    bounded_diagnostic_command 8 "${DNSCRYPT_SYSTEM_PING:-/system/bin/ping}" -c 1 -W 1 \
      "dns-check-$$-$(date +%s).invalid" >/dev/null 2>&1
    _ipv6_dns_packets=$(strict_dns_packets) || return 1
    # shellcheck disable=SC2086
    set -- $_ipv6_dns_packets
    if [ "$1" = "$_ipv6_dns_v4" ] && [ "$2" != "$_ipv6_dns_v6" ]; then
      _ipv6_dns_state=blocked
    fi
  fi
  _ipv6_dns_tmp="$IPV6_DNS_STATE_FILE.$$.tmp"
  printf '%s\n' "$FIREWALL_TOKEN $1 $2 $_ipv6_dns_state" > "$_ipv6_dns_tmp" \
    && mv -f "$_ipv6_dns_tmp" "$IPV6_DNS_STATE_FILE" || return 1
  echo "$_ipv6_dns_state"
}

ipv6_dns_is_blocked() {
  load_firewall_token || return 1
  case "$(cat "$IPV6_DNS_STATE_FILE" 2>/dev/null)" in
    "$FIREWALL_TOKEN "*" blocked") return 0 ;;
    *) return 1 ;;
  esac
}

strict_policy_present() {
  firewall_rules_present || return 1
  [ -f "$PRIVATE_DNS_STATE_FILE" ] || return 1
  private_dns_state_valid "$PRIVATE_DNS_STATE_FILE" || return 1
  [ "$(settings get global private_dns_mode 2>/dev/null)" = "off" ]
}

upstream_only_policy_present() {
  firewall_rules_absent && [ ! -e "$PRIVATE_DNS_STATE_FILE" ] && [ ! -L "$PRIVATE_DNS_STATE_FILE" ]
}

reconcile_running_policy() {
  _policy_mode="$1"
  is_dnscrypt_ready || return 1
  case "$_policy_mode" in
    strict)
      save_and_disable_private_dns || return 1
      if apply_iptables >/dev/null 2>&1 && firewall_rules_present; then
        return 0
      fi
      remove_iptables >/dev/null 2>&1 || true
      restore_private_dns >/dev/null 2>&1 || true
      return 1
      ;;
    upstream_only)
      restore_private_dns || return 1
      remove_iptables >/dev/null 2>&1 || return 1
      firewall_rules_absent
      ;;
    *) return 1 ;;
  esac
}

rollback_running_policy() {
  _rollback_mode="$1"
  reconcile_running_policy "$_rollback_mode" || return 1
  is_dnscrypt_ready || return 1
  case "$_rollback_mode" in
    strict) strict_policy_present ;;
    upstream_only) upstream_only_policy_present ;;
    *) return 1 ;;
  esac
}

apply_selected_policy() {
  _selected_mode=$(get_dns_mode 2>/dev/null) || {
    echo "The DNS integration mode state is invalid; no policy was changed."
    return 1
  }
  if [ "$_selected_mode" = "upstream_only" ] && ! is_dnscrypt_running; then
    restore_private_dns || return 1
    remove_iptables >/dev/null 2>&1 || return 1
    firewall_rules_absent
    return $?
  fi
  reconcile_running_policy "$_selected_mode"
}

set_dns_mode() {
  _target_mode="${2:-}"
  case "$_target_mode" in
    strict|upstream_only) ;;
    *) echo "Unknown DNS integration mode. Use: strict|upstream_only"; return 1 ;;
  esac
  _current_mode=$(get_dns_mode 2>/dev/null) || {
    echo "The existing DNS integration mode state is invalid; repair or remove it first."
    return 1
  }

  if ! is_dnscrypt_running; then
    _cleanup_ok=1
    remove_iptables >/dev/null 2>&1 || _cleanup_ok=0
    restore_private_dns >/dev/null 2>&1 || _cleanup_ok=0
    firewall_rules_absent || _cleanup_ok=0
    [ "$_cleanup_ok" -eq 1 ] || {
      echo "Unable to clean stale DNS policy before changing mode."
      return 1
    }
    write_dns_mode "$_target_mode" || {
      echo "Failed to persist the DNS integration mode."
      return 1
    }
    echo "DNS integration mode set to $_target_mode; the daemon remains stopped."
    return 0
  fi

  is_dnscrypt_ready || {
    echo "The running daemon is not locally ready; its DNS mode was not changed."
    return 1
  }
  if [ "$_target_mode" = "$_current_mode" ]; then
    reconcile_running_policy "$_target_mode" || {
      echo "Failed to reconcile the selected DNS policy; policy_fault requires repair."
      return 3
    }
    echo "DNS integration mode $_target_mode was refreshed."
    return 0
  fi

  if ! reconcile_running_policy "$_target_mode"; then
    if rollback_running_policy "$_current_mode" >/dev/null 2>&1; then
      echo "DNS mode transition failed; the previous policy was restored."
      return 1
    fi
    log_msg "$SERVICE_LOG" "DNS mode transition failed and rollback_failed; authoritative mode remains $_current_mode with policy_fault."
    echo "DNS mode transition failed; rollback_failed and policy_fault requires repair."
    return 3
  fi
  if ! write_dns_mode "$_target_mode"; then
    if rollback_running_policy "$_current_mode" >/dev/null 2>&1; then
      echo "DNS mode transition was rolled back because its state could not be committed."
      return 1
    fi
    log_msg "$SERVICE_LOG" "DNS mode state commit failed and rollback_failed; authoritative mode remains $_current_mode with policy_fault."
    echo "DNS mode state commit failed; rollback_failed and policy_fault requires repair."
    return 3
  fi
  echo "DNS integration mode changed from $_current_mode to $_target_mode without restarting dnscrypt-proxy."
}

classify_start_failure_since() {
  _failure_marker="$1"
  _failure_source_log="${2:-$SERVICE_LOG}"
  _failure_log="$RUN_DIR/start-failure-log.$$.tmp"
  sed -n "/$_failure_marker/,\$p" "$_failure_source_log" 2>/dev/null > "$_failure_log" || true
  if grep -Eq 'Missing cache file for source' "$_failure_log" 2>/dev/null; then
    # In upstream 2.1.18 this exact message means the TOML source table omitted
    # its cache_file key; it is a configuration error, not an offline cache miss.
    _classified_failure=config_error
  elif grep -Eq 'Unable to retrieve source \[|cache file \[.*\] not present and no valid URL' \
    "$_failure_log" 2>/dev/null; then
    _classified_failure=source_cache_unavailable
  elif grep -Eq \
    'Unable to load the configuration file|Unsupported key in configuration file|(^|[^A-Za-z])toml([^A-Za-z]|$)' \
    "$_failure_log" 2>/dev/null; then
    _classified_failure=config_error
  else
    _classified_failure=process_exit
  fi
  rm -f "$_failure_log"
  printf '%s\n' "$_classified_failure"
}

config_module_listener_is_safe() {
  # Accept one single-line root assignment. The firewall, readiness and probes
  # share DEFAULT_LISTEN. The existing root-path parser also rejects ambiguous
  # TOML, including quoted root keys and multiline strings, before daemon use.
  awk -v wanted="$DEFAULT_LISTEN" '
    BEGIN { root=1; count=0; bad=0; sq=sprintf("%c",39); dq=sprintf("%c",34) }
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*\[/ { root=0 }
    /^[[:space:]]*listen_addresses[[:space:]]*=/ {
      count++
      if (!root) bad=1
      value=$0
      sub(/^[^=]*=[[:space:]]*/, "", value)
      sub(/[[:space:]]*#.*/, "", value)
      sub(/[[:space:]]*$/, "", value)
      if (value !~ /^\[[[:space:]]*.*[[:space:]]*\]$/) { bad=1; next }
      sub(/^\[[[:space:]]*/, "", value)
      sub(/[[:space:]]*\]$/, "", value)
      sub(/,[[:space:]]*$/, "", value)
      sub(/[[:space:]]*$/, "", value)
      if (value != sq wanted sq && value != dq wanted dq) bad=1
    }
    END { exit (bad || count!=1) ? 1 : 0 }
  ' "$1"
}

# Prints the errors dnscrypt-proxy wrote to a log since a marker, at most three.
logged_errors_since() {
  awk -v marker="$1" '
    index($0, marker) { found = 1; next }
    found && count < 3 && match($0, /\[(FATAL|CRITICAL|ERROR)\] /) {
      print substr($0, RSTART + RLENGTH, 300)
      count++
    }
  ' "$2" 2>/dev/null
}

# The reason of the last failed check, as a line below the message of a command.
print_config_check_reason() {
  [ -z "$CONFIG_CHECK_REASON" ] || printf '%s\n' "$CONFIG_CHECK_REASON"
}

validate_dnscrypt_config() {
  _validate_config_path="$1"
  _validate_log_path="$2"
  _validate_marker_prefix="$3"
  _validate_list_source="${4:-$CONFIG_DIR}"
  case "$_validate_marker_prefix" in ""|*[!A-Za-z0-9_-]*) return 1 ;; esac
  CONFIG_CHECK_FAILURE=none
  CONFIG_CHECK_REASON=
  if ! config_module_listener_is_safe "$_validate_config_path"; then
    CONFIG_CHECK_FAILURE=listener_contract_invalid
    CONFIG_CHECK_REASON="Module configuration requires exactly one listener: $DEFAULT_LISTEN."
    log_msg "$_validate_log_path" "$CONFIG_CHECK_REASON"
    return 1
  fi
  _validate_marker="$_validate_marker_prefix=$$-$(date +%s 2>/dev/null || echo 0)"
  log_msg "$_validate_log_path" "$_validate_marker"
  run_bounded_config_check "$_validate_config_path" "$_validate_log_path" \
    "$DNSCRYPT_BIN" "$_validate_list_source"
  _validate_status=$?
  case "$_validate_status" in
    0) return 0 ;;
    124)
      CONFIG_CHECK_FAILURE=source_cache_unavailable
      log_msg "$_validate_log_path" \
        "Configuration/source check exceeded its ${_bounded_check_limit}-second hard limit."
      ;;
    125)
      CONFIG_CHECK_FAILURE=shutdown_cancelled
      log_msg "$_validate_log_path" "Configuration/source check was cancelled by module shutdown."
      ;;
    126)
      CONFIG_CHECK_FAILURE=runtime_path_unavailable
      log_msg "$_validate_log_path" \
        "The UID3003-traversable runtime tree is unavailable or unsafe."
      ;;
    *)
      CONFIG_CHECK_FAILURE=$(classify_start_failure_since "$_validate_marker" "$_validate_log_path")
      CONFIG_CHECK_REASON=$(logged_errors_since "$_validate_marker" "$_validate_log_path")
      ;;
  esac
  return 1
}

MODULE_BINARY_WAS_PROMOTED=0
MODULE_BINARY_PREVIOUS_VERSION=
MODULE_BINARY_PROMOTED_VERSION=

recover_prestart_binary_backup() {
  if [ ! -e "$RUNTIME_MODULE_BINARY_BACKUP" ] \
    && [ ! -L "$RUNTIME_MODULE_BINARY_BACKUP" ]; then
    return 0
  fi
  acquire_runtime_tree_lock || return $?
  _backup_recovery_status=1
  if runtime_tree_is_trusted \
    && [ "$(runtime_operation_state 2>/dev/null)" = none ] \
    && ! shutdown_requested \
    && ! is_dnscrypt_running \
    && runtime_module_binary_backup_is_owned; then
    _backup_previous_version=$(binary_version_bounded \
      "$RUNTIME_MODULE_BINARY_BACKUP" 2>/dev/null || true)
    _backup_current_version=$(binary_version_bounded "$RUNTIME_BIN" 2>/dev/null || true)
    if [ -n "$_backup_previous_version" ] && [ -n "$_backup_current_version" ]; then
      if [ "$_backup_previous_version" = "$_backup_current_version" ]; then
        # The process stopped after making the rollback copy but before the
        # atomic replacement. The canonical executable never changed.
        cleanup_runtime_module_binary_backup \
          && _backup_recovery_status=0
      else
        # The process stopped after the atomic replacement but before startup
        # reached a terminal success/failure. Preserve the rollback copy and
        # resume that exact transaction: this invocation will either finalize
        # it after local readiness or restore it on any later start failure.
        MODULE_BINARY_WAS_PROMOTED=1
        MODULE_BINARY_PREVIOUS_VERSION=$_backup_previous_version
        MODULE_BINARY_PROMOTED_VERSION=$_backup_current_version
        _backup_recovery_status=0
      fi
    elif [ -n "$_backup_previous_version" ] \
      && mv -f "$RUNTIME_MODULE_BINARY_BACKUP" "$RUNTIME_BIN" \
      && runtime_binary_at_is_trusted "$RUNTIME_BIN" \
      && [ "$(binary_version_bounded "$RUNTIME_BIN" 2>/dev/null || true)" = \
        "$_backup_previous_version" ]; then
      # The canonical name was lost or corrupted before publication completed.
      _backup_recovery_status=0
    fi
  fi
  exec 6>&-
  [ "$_backup_recovery_status" -eq 0 ] || return 1
  refresh_installed_version_marker >/dev/null 2>&1 || true
  if [ "$MODULE_BINARY_WAS_PROMOTED" -eq 1 ]; then
    log_msg "$SERVICE_LOG" \
      "Recovered an interrupted pre-start binary promotion; rollback remains armed until startup is healthy."
  fi
}

rollback_reconciled_module_binary() {
  [ "$MODULE_BINARY_WAS_PROMOTED" -eq 1 ] || return 0
  is_dnscrypt_running && return 1
  acquire_runtime_tree_lock || return $?
  _reconcile_rollback_status=1
  if runtime_tree_is_trusted \
    && [ "$(runtime_operation_state 2>/dev/null)" = none ] \
    && ! is_dnscrypt_running; then
    if [ -n "$MODULE_BINARY_PREVIOUS_VERSION" ]; then
      if runtime_module_binary_backup_is_owned \
        && mv -f "$RUNTIME_MODULE_BINARY_BACKUP" "$RUNTIME_BIN" \
        && runtime_binary_at_is_trusted "$RUNTIME_BIN" \
        && [ "$(binary_version_bounded "$RUNTIME_BIN" 2>/dev/null || true)" = \
          "$MODULE_BINARY_PREVIOUS_VERSION" ]; then
        _reconcile_rollback_status=0
      fi
    elif runtime_binary_at_is_trusted "$RUNTIME_BIN" \
      && [ "$(binary_version_bounded "$RUNTIME_BIN" 2>/dev/null || true)" = \
        "$MODULE_BINARY_PROMOTED_VERSION" ] \
      && rm -f "$RUNTIME_BIN"; then
      _reconcile_rollback_status=0
    fi
  fi
  exec 6>&-
  [ "$_reconcile_rollback_status" -eq 0 ] || return 1
  MODULE_BINARY_WAS_PROMOTED=0
  refresh_installed_version_marker >/dev/null 2>&1 || true
  log_msg "$SERVICE_LOG" \
    "Rolled back the pre-start module binary promotion after startup failed."
}

finalize_reconciled_module_binary() {
  [ "$MODULE_BINARY_WAS_PROMOTED" -eq 1 ] || return 0
  acquire_runtime_tree_lock || return $?
  _reconcile_finalize_status=1
  if runtime_tree_is_trusted \
    && [ "$(runtime_operation_state 2>/dev/null)" = none ] \
    && runtime_binary_at_is_trusted "$RUNTIME_BIN" \
    && [ "$(binary_version_bounded "$RUNTIME_BIN" 2>/dev/null || true)" = \
      "$MODULE_BINARY_PROMOTED_VERSION" ] \
    && cleanup_runtime_module_binary_backup; then
    _reconcile_finalize_status=0
  fi
  exec 6>&-
  [ "$_reconcile_finalize_status" -eq 0 ] || return 1
  MODULE_BINARY_WAS_PROMOTED=0
  refresh_installed_version_marker >/dev/null 2>&1 || true
}

rollback_reconciled_module_binary_after_failure() {
  [ "$MODULE_BINARY_WAS_PROMOTED" -eq 1 ] || return 0
  if rollback_reconciled_module_binary; then
    return 0
  fi
  write_start_failure state_record_failed >/dev/null 2>&1 || true
  log_msg "$SERVICE_LOG" \
    "Startup failed after module binary promotion and rollback_failed; protected runtime repair is required."
  return 1
}

# A module upgrade can stage a verified upstream executable below /data/adb
# while an older executable remains in the persistent /data/local runtime tree.
# Reconcile only while start_service owns the control lock and no exact daemon
# is running.  Version decisions come exclusively from bounded `-version`
# probes of protected executables; installed-version is bookkeeping, never an
# authority.  Equal/older module copies cannot silently downgrade the runtime.
reconcile_module_runtime_binary() {
  MODULE_BINARY_WAS_PROMOTED=0
  MODULE_BINARY_PREVIOUS_VERSION=
  MODULE_BINARY_PROMOTED_VERSION=
  [ "$RUNTIME_ROOT" != "$MODDIR" ] || return 0
  recover_prestart_binary_backup || return 1
  [ "$MODULE_BINARY_WAS_PROMOTED" -eq 0 ] || return 0
  _module_binary="$MODULE_BIN_DIR/dnscrypt-proxy"
  if [ ! -e "$_module_binary" ] && [ ! -L "$_module_binary" ]; then
    refresh_installed_version_marker >/dev/null 2>&1 || true
    return 0
  fi

  _runtime_version=$(binary_version_bounded "$RUNTIME_BIN" 2>/dev/null || true)
  if [ ! -d "$MODULE_BIN_DIR" ] || [ -L "$MODULE_BIN_DIR" ] \
    || [ "$(stat -c '%u:%g:%a' "$MODULE_BIN_DIR" 2>/dev/null)" != "0:0:755" ] \
    || [ ! -f "$_module_binary" ] || [ -L "$_module_binary" ] \
    || [ "$(stat -c '%u:%g:%a' "$_module_binary" 2>/dev/null)" != "0:0:755" ]; then
    if [ -n "$_runtime_version" ]; then
      log_msg "$SERVICE_LOG" \
        "Ignored an unsafe module-local dnscrypt-proxy candidate; protected runtime $_runtime_version was kept."
      refresh_installed_version_marker >/dev/null 2>&1 || true
      return 0
    fi
    return 1
  fi
  _module_version=$(binary_version_bounded "$_module_binary" 2>/dev/null || true)
  if [ -z "$_module_version" ]; then
    if [ -n "$_runtime_version" ]; then
      log_msg "$SERVICE_LOG" \
        "Ignored a module-local dnscrypt-proxy candidate with an invalid or timed-out version probe; protected runtime $_runtime_version was kept."
      refresh_installed_version_marker >/dev/null 2>&1 || true
      return 0
    fi
    return 1
  fi
  if [ -n "$_runtime_version" ]; then
    _module_comparison=$(compare_semver "$_module_version" "$_runtime_version") || return 1
    if [ "$_module_comparison" -le 0 ]; then
      refresh_installed_version_marker >/dev/null 2>&1 || true
      return 0
    fi
  fi
  shutdown_requested && return 1
  is_dnscrypt_running && return 1
  cleanup_runtime_module_binary_stage || return 1
  if ! copy_runtime_template \
      "$_module_binary" "$RUNTIME_MODULE_BINARY_STAGE" 0755 0:0 \
    || ! runtime_module_binary_stage_is_owned \
    || ! files_equal_exact "$_module_binary" "$RUNTIME_MODULE_BINARY_STAGE"; then
    cleanup_runtime_module_binary_stage >/dev/null 2>&1 || true
    return 1
  fi
  _staged_version=$(binary_version_bounded "$RUNTIME_MODULE_BINARY_STAGE" 2>/dev/null || true)
  if [ "$_staged_version" != "$_module_version" ]; then
    cleanup_runtime_module_binary_stage >/dev/null 2>&1 || true
    return 1
  fi

  run_bounded_config_check \
    "$CONFIG_FILE" "$SERVICE_LOG" "$RUNTIME_MODULE_BINARY_STAGE"
  _module_check_status=$?
  if [ "$_module_check_status" -ne 0 ]; then
    cleanup_runtime_module_binary_stage >/dev/null 2>&1 || true
    if [ -n "$_runtime_version" ]; then
      log_msg "$SERVICE_LOG" \
        "Module-local dnscrypt-proxy $_module_version failed bounded configuration/source validation (status $_module_check_status); protected runtime $_runtime_version was kept."
      refresh_installed_version_marker >/dev/null 2>&1 || true
      return 0
    fi
    return 1
  fi

  acquire_runtime_tree_lock || {
    _module_lock_status=$?
    cleanup_runtime_module_binary_stage >/dev/null 2>&1 || true
    return "$_module_lock_status"
  }
  _module_commit_status=1
  _module_replaced=0
  _module_backup_ready=0
  if runtime_tree_is_trusted \
    && [ "$(runtime_operation_state 2>/dev/null)" = none ] \
    && ! shutdown_requested \
    && ! is_dnscrypt_running \
    && cleanup_runtime_module_binary_backup; then
    if [ -n "$_runtime_version" ]; then
      if copy_runtime_template \
          "$RUNTIME_BIN" "$RUNTIME_MODULE_BINARY_BACKUP" 0755 0:0 \
        && runtime_module_binary_backup_is_owned \
        && [ "$(binary_version_bounded "$RUNTIME_MODULE_BINARY_BACKUP" 2>/dev/null || true)" = \
          "$_runtime_version" ]; then
        _module_backup_ready=1
      fi
    else
      _module_backup_ready=1
    fi
  fi
  if [ "$_module_backup_ready" -eq 1 ] \
    && runtime_module_binary_stage_is_owned \
    && [ -f "$_module_binary" ] && [ ! -L "$_module_binary" ] \
    && [ "$(stat -c '%u:%g:%a' "$_module_binary" 2>/dev/null)" = "0:0:755" ] \
    && files_equal_exact "$_module_binary" "$RUNTIME_MODULE_BINARY_STAGE" \
    && ! shutdown_requested \
    && ! is_dnscrypt_running \
    && mv -f "$RUNTIME_MODULE_BINARY_STAGE" "$RUNTIME_BIN"; then
    _module_replaced=1
    if runtime_binary_at_is_trusted "$RUNTIME_BIN" \
      && [ "$(binary_version_bounded "$RUNTIME_BIN" 2>/dev/null || true)" = \
        "$_module_version" ]; then
      _module_commit_status=0
    fi
  fi
  if [ "$_module_commit_status" -ne 0 ] && [ "$_module_replaced" -eq 1 ]; then
    if [ -n "$_runtime_version" ] \
      && runtime_module_binary_backup_is_owned \
      && mv -f "$RUNTIME_MODULE_BINARY_BACKUP" "$RUNTIME_BIN" \
      && [ "$(binary_version_bounded "$RUNTIME_BIN" 2>/dev/null || true)" = \
        "$_runtime_version" ]; then
      _module_replaced=0
    elif [ -z "$_runtime_version" ] \
      && runtime_binary_at_is_trusted "$RUNTIME_BIN" \
      && rm -f "$RUNTIME_BIN"; then
      _module_replaced=0
    fi
  fi
  exec 6>&-
  if [ "$_module_commit_status" -ne 0 ]; then
    cleanup_runtime_module_binary_stage >/dev/null 2>&1 || true
    [ "$_module_replaced" -ne 0 ] \
      || cleanup_runtime_module_binary_backup >/dev/null 2>&1 || true
    return 1
  fi
  MODULE_BINARY_WAS_PROMOTED=1
  MODULE_BINARY_PREVIOUS_VERSION=$_runtime_version
  MODULE_BINARY_PROMOTED_VERSION=$_module_version
  refresh_installed_version_marker >/dev/null 2>&1 || true
  log_msg "$SERVICE_LOG" \
    "Promoted verified module-local dnscrypt-proxy $_module_version into the persistent runtime before startup."
  return 0
}

# Start dnscrypt-proxy with its final numeric identity instead of allowing a
# root process to parse configuration before upstream's -child re-exec. The
# canonical TOML stays root-only, while publish_runtime_active_snapshot creates
# an owner-readable execution copy for only the final UID3003 process.
# It removes user_name only from this disposable execution copy. The handshake
# PID is accepted only after the complete argv and effective UID are verified.
launch_dnscrypt_runtime_uid() {
  LAUNCHED_DNSCRYPT_PID=
  LAUNCHED_DNSCRYPT_SU_PID=
  has_cmd su || return 1
  _launch_pid_file=$RUNTIME_DAEMON_PID_FILE
  if [ "$RUNTIME_ROOT" = "$MODDIR" ]; then
    # Installer-stage commands never launch the daemon.  The repository's
    # shell harness intentionally exercises lifecycle logic without creating a
    # production /data/local tree; keep that explicit test-only path isolated.
    [ "${DNSCRYPT_RUNTIME_TEST_MODE:-0}" = 1 ] || return 1
    config_file_is_trusted || return 1
    _launch_pid_file="$RUN_DIR/.dnscrypt-test-launch.pid"
    : > "$_launch_pid_file" || return 1
    chmod 0600 "$_launch_pid_file" 2>/dev/null || return 1
  else
    runtime_active_snapshot_at_is_trusted "$RUNTIME_ACTIVE_DIR" || return 1
    [ -f "$_launch_pid_file" ] && [ ! -L "$_launch_pid_file" ] \
      && [ "$(stat -c '%u:%g:%a' "$_launch_pid_file" 2>/dev/null)" = \
        "$DNSCRYPT_UID:0:600" ] || return 1
    : > "$_launch_pid_file" || return 1
    chown "$DNSCRYPT_UID:0" "$_launch_pid_file" 2>/dev/null || return 1
    chmod 0600 "$_launch_pid_file" 2>/dev/null || return 1
    [ "$(stat -c '%u:%g:%a' "$_launch_pid_file" 2>/dev/null)" = \
      "$DNSCRYPT_UID:0:600" ] || return 1
  fi
  _launch_command="printf '%s\\n' \"\$\$\" > '$_launch_pid_file'; exec '$RUNTIME_BIN' -config '$RUNTIME_CONFIG_FILE'"
  su "$DNSCRYPT_UID" -c "$_launch_command" 6>&- 8>&- 9>&- \
    >> "$SERVICE_LOG" 2>&1 &
  LAUNCHED_DNSCRYPT_SU_PID=$!
  _launch_wait=0
  while [ "$_launch_wait" -lt 6 ]; do
    _launch_pid=$(sed -n '1p' "$_launch_pid_file" 2>/dev/null || true)
    case "$_launch_pid" in
      ""|*[!0-9]*) ;;
      *)
        if is_dnscrypt_pid "$_launch_pid" \
          && [ "$(dnscrypt_process_uid "$_launch_pid" 2>/dev/null)" = "$DNSCRYPT_UID" ]; then
          LAUNCHED_DNSCRYPT_PID=$_launch_pid
          return 0
        fi
        ;;
    esac
    kill -0 "$LAUNCHED_DNSCRYPT_SU_PID" >/dev/null 2>&1 || break
    sleep 1
    _launch_wait=$((_launch_wait + 1))
  done
  kill "$LAUNCHED_DNSCRYPT_SU_PID" >/dev/null 2>&1 || true
  wait "$LAUNCHED_DNSCRYPT_SU_PID" >/dev/null 2>&1 || true
  _launch_pid=$(sed -n '1p' "$_launch_pid_file" 2>/dev/null || true)
  case "$_launch_pid" in
    ""|*[!0-9]*) ;;
    *) is_dnscrypt_pid "$_launch_pid" && terminate_dnscrypt_process >/dev/null 2>&1 || true ;;
  esac
  return 1
}

start_service() {
  if shutdown_requested; then
    echo "The module is disabled, being removed, or shutting down; service start was refused."
    return 1
  fi
  _start_mode=$(get_dns_mode 2>/dev/null) || {
    write_start_failure mode_state_invalid >/dev/null 2>&1 || true
    echo "The DNS integration mode state is invalid; service start was refused."
    return 1
  }
  ensure_config || {
    write_start_failure config_error >/dev/null 2>&1 || true
    echo "Failed to prepare the dnscrypt-proxy configuration."
    return 1
  }
  if ! ensure_runtime_tree; then
    if ! is_dnscrypt_running; then
      remove_iptables >/dev/null 2>&1 || true
      restore_private_dns >/dev/null 2>&1 || true
    fi
    write_start_failure runtime_path_unavailable >/dev/null 2>&1 || true
    echo "The UID3003-traversable runtime tree is unavailable or unsafe; service start was refused."
    return 1
  fi
  clear_start_failure
  shutdown_requested && {
    echo "Module shutdown began while preparing the service; start was cancelled."
    return 1
  }
  if is_dnscrypt_running; then
    if is_dnscrypt_ready; then
      rm -f "$STARTUP_STATE_FILE" "$USER_STOPPED_FILE"
      _resolver_count_ready=0
      prepare_ready_resolver_count && _resolver_count_ready=1
      if reconcile_running_policy "$_start_mode"; then
        if [ "$_resolver_count_ready" -ne 1 ]; then
          write_start_failure state_record_failed >/dev/null 2>&1 || true
          echo "dnscrypt-proxy is locally ready, but its current-generation resolver count requires repair."
          return 1
        fi
        echo "dnscrypt-proxy is already running; $_start_mode policy refreshed."
        return 0
      fi
      write_start_failure policy_install_failed >/dev/null 2>&1 || true
      log_msg "$SERVICE_LOG" "The locally ready daemon was preserved after $_start_mode policy reconciliation failed."
      echo "dnscrypt-proxy is locally ready, but $_start_mode policy could not be reconciled."
      return 1
    fi
    if dnscrypt_is_starting; then
      rm -f "$USER_STOPPED_FILE"
      echo "dnscrypt-proxy is still within its bounded startup grace period."
      return 0
    fi
    log_msg "$SERVICE_LOG" "Existing dnscrypt-proxy instance failed local process, UID, or listener readiness; restarting it."
    if ! terminate_dnscrypt_process || ! remove_iptables >/dev/null 2>&1; then
      restore_private_dns >/dev/null 2>&1 || true
      write_start_failure cleanup_failed >/dev/null 2>&1 || true
      echo "The unhealthy dnscrypt-proxy instance could not be cleaned up safely."
      return 1
    fi
  fi
  # Keep the system fail-open while dnscrypt-proxy performs its upstream
  # NetProbe. Stale redirection would blackhole DNS before the local TCP and UDP
  # listeners exist.
  clear_active_resolver_count || true
  if ! remove_iptables >/dev/null 2>&1 || ! restore_private_dns >/dev/null 2>&1; then
    write_start_failure cleanup_failed >/dev/null 2>&1 || true
    echo "Failed to clear stale DNS policy before startup."
    return 1
  fi
  if ! reconcile_module_runtime_binary; then
    write_start_failure binary_unavailable >/dev/null 2>&1 || true
    echo "Failed to reconcile the verified module binary with the protected runtime."
    return 1
  fi
  if ! ensure_binary; then
    write_start_failure binary_unavailable >/dev/null 2>&1 || true
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "dnscrypt-proxy binary recovery failed and rollback_failed; protected runtime repair is required."
      return 3
    fi
    echo "dnscrypt-proxy binary is missing and automatic download failed."
    return 1
  fi
  if shutdown_requested; then
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "Module shutdown began and the promoted binary rollback_failed; protected runtime repair is required."
      return 3
    fi
    echo "Module shutdown began while preparing the daemon; start was cancelled."
    return 1
  fi
  # Clear the intentional-stop marker so the watchdog treats future outages as faults.
  rm -f "$USER_STOPPED_FILE"
  # A real 2.1.18 -check performs the same source/cache loading as cold start,
  # while skipping NetProbe and listener creation. Doing it while fail-open
  # prevents a bound-but-not-yet-usable socket from being mistaken for ready and
  # gives offline cache/config failures an accurate, bounded classification.
  if ! validate_dnscrypt_config "$CONFIG_FILE" "$SERVICE_LOG" dnscrypt-source-preflight; then
    _start_failure=$CONFIG_CHECK_FAILURE
    write_start_failure "$_start_failure" >/dev/null 2>&1 || true
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "dnscrypt-proxy source/config preflight failed and the promoted binary rollback_failed; protected runtime repair is required."
      return 3
    fi
    echo "dnscrypt-proxy source/config preflight failed ($_start_failure); firewall rules were not installed."
    return 1
  fi
  if ! publish_runtime_active_snapshot; then
    write_start_failure runtime_path_unavailable >/dev/null 2>&1 || true
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "Publishing the daemon snapshot failed and the promoted binary rollback_failed; protected runtime repair is required."
      return 3
    fi
    echo "Failed to publish the protected daemon configuration snapshot; service start was refused."
    return 1
  fi
  shutdown_requested && {
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "Module shutdown began and the promoted binary rollback_failed; protected runtime repair is required."
      return 3
    fi
    echo "Module shutdown began after configuration validation; start was cancelled."
    return 1
  }
  cd "$RUNTIME_CONFIG_DIR" || {
    write_start_failure config_error >/dev/null 2>&1 || true
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "The runtime directory became unavailable and the promoted binary rollback_failed; protected runtime repair is required."
      return 3
    fi
    return 1
  }
  # Close control/updater/runtime lock descriptors in the unprivileged launcher
  # so the long-running daemon cannot keep a parent's advisory lock alive.
  _start_log_marker="dnscrypt-start-attempt=$$-$(date +%s 2>/dev/null || echo 0)"
  log_msg "$SERVICE_LOG" "$_start_log_marker"
  _resolver_log_origin=$(active_resolver_log_origin 2>/dev/null || true)
  if ! launch_dnscrypt_runtime_uid; then
    _start_failure=$(classify_start_failure_since "$_start_log_marker")
    [ "$_start_failure" != none ] || _start_failure=process_exit
    write_start_failure "$_start_failure" >/dev/null 2>&1 || true
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "dnscrypt-proxy launch failed and the promoted binary rollback_failed; protected runtime repair is required."
      return 3
    fi
    echo "dnscrypt-proxy could not be launched as UID $DNSCRYPT_UID ($_start_failure)."
    return 1
  fi
  _started_pid=$LAUNCHED_DNSCRYPT_PID
  _started_resolver_generation=$(active_resolver_generation "$_started_pid" 2>/dev/null || true)
  _pid_tmp="$PID_FILE.$$.tmp"
  printf '%s\n' "$_started_pid" > "$_pid_tmp" && mv -f "$_pid_tmp" "$PID_FILE" || {
    rm -f "$_pid_tmp"
    terminate_dnscrypt_process >/dev/null 2>&1 || true
    write_start_failure state_record_failed >/dev/null 2>&1 || true
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "The PID record failed and the promoted binary rollback_failed; protected runtime repair is required."
      return 3
    fi
    echo "Failed to record the dnscrypt-proxy PID."
    return 1
  }
  if ! mark_dnscrypt_starting "$_started_pid"; then
    terminate_dnscrypt_process >/dev/null 2>&1 || true
    write_start_failure state_record_failed >/dev/null 2>&1 || true
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "The startup-state record failed and the promoted binary rollback_failed; protected runtime repair is required."
      return 3
    fi
    echo "Failed to record the bounded startup state."
    return 1
  fi
  _startup_grace=$(dnscrypt_startup_grace_seconds)
  _ready_try=0
  while [ "$_ready_try" -lt "$_startup_grace" ]; do
    shutdown_requested && break
    if is_dnscrypt_ready; then
      break
    fi
    kill -0 "$_started_pid" >/dev/null 2>&1 || break
    sleep 1
    _ready_try=$((_ready_try + 1))
  done
  _actual_pid=$(dnscrypt_pid 2>/dev/null || true)
  if shutdown_requested || ! is_dnscrypt_ready; then
    _start_process_alive=0
    kill -0 "$_started_pid" >/dev/null 2>&1 && _start_process_alive=1
    log_msg "$SERVICE_LOG" "dnscrypt-proxy did not expose both loopback listeners under UID $DNSCRYPT_UID within ${_startup_grace}s."
    terminate_dnscrypt_process
    remove_iptables >/dev/null 2>&1 || true
    restore_private_dns >/dev/null 2>&1 || true
    rm -f "$STARTUP_STATE_FILE"
    if shutdown_requested; then
      write_start_failure shutdown_cancelled >/dev/null 2>&1 || true
      echo "dnscrypt-proxy startup was cancelled by module shutdown; firewall rules were not installed."
    elif [ "$_start_process_alive" -eq 0 ]; then
      _start_failure=$(classify_start_failure_since "$_start_log_marker")
      write_start_failure "$_start_failure" >/dev/null 2>&1 || true
      echo "dnscrypt-proxy exited before listener readiness ($_start_failure); firewall rules were not installed."
    else
      write_start_failure listener_timeout >/dev/null 2>&1 || true
      echo "dnscrypt-proxy listener readiness timed out; firewall rules were not installed."
    fi
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "The failed startup could not restore the previous runtime binary; rollback_failed requires repair."
      return 3
    fi
    return 1
  fi
  rm -f "$STARTUP_STATE_FILE"
  # Resolver startup state belongs to the locally ready generation, even if
  # policy reconciliation subsequently preserves it with a nonzero result.
  _resolver_count_ready=0
  prepare_ready_resolver_count "$_started_resolver_generation" "$_resolver_log_origin" \
    && _resolver_count_ready=1
  if ! reconcile_running_policy "$_start_mode"; then
    write_start_failure policy_install_failed >/dev/null 2>&1 || true
    log_msg "$SERVICE_LOG" "$_start_mode policy installation failed; the locally ready daemon was preserved without global redirection."
    if ! finalize_reconciled_module_binary; then
      write_start_failure state_record_failed >/dev/null 2>&1 || true
      log_msg "$SERVICE_LOG" \
        "The locally ready daemon was preserved, but promoted-binary finalization failed."
      echo "dnscrypt-proxy is locally ready without global redirection, but promoted-binary finalization requires repair."
      return 3
    fi
    echo "dnscrypt-proxy is locally ready, but $_start_mode policy could not be installed."
    return 1
  fi
  clear_start_failure
  if shutdown_requested; then
    terminate_dnscrypt_process >/dev/null 2>&1 || true
    remove_iptables >/dev/null 2>&1 || true
    restore_private_dns >/dev/null 2>&1 || true
    if ! rollback_reconciled_module_binary_after_failure; then
      echo "Module shutdown began and the promoted binary rollback_failed; protected runtime repair is required."
      return 3
    fi
    echo "Module shutdown began while installing DNS redirection; start was cancelled."
    return 1
  fi
  if ! finalize_reconciled_module_binary; then
    write_start_failure state_record_failed >/dev/null 2>&1 || true
    log_msg "$SERVICE_LOG" \
      "dnscrypt-proxy became healthy, but promoted-binary finalization failed."
    echo "dnscrypt-proxy is healthy, but promoted-binary finalization requires repair."
    return 3
  fi
  if [ "$_resolver_count_ready" -ne 1 ]; then
    write_start_failure state_record_failed >/dev/null 2>&1 || true
    echo "dnscrypt-proxy is locally ready, but its current-generation resolver count requires repair."
    return 1
  fi
  log_msg "$SERVICE_LOG" "dnscrypt-proxy started with PID $_actual_pid under UID $DNSCRYPT_UID in $_start_mode mode."
  echo "dnscrypt-proxy started in $_start_mode mode."
  return 0
}

terminate_dnscrypt_process() {
  clear_active_resolver_count || true
  _terminate_count=0
  while [ "$_terminate_count" -lt 16 ]; do
    pid=$(dnscrypt_pid 2>/dev/null || true)
    [ -n "$pid" ] || break
    kill "$pid" >/dev/null 2>&1 || true
    _terminate_wait=0
    while is_dnscrypt_pid "$pid" && [ "$_terminate_wait" -lt 3 ]; do
      sleep 1
      _terminate_wait=$((_terminate_wait + 1))
    done
    # Revalidate argv[0] immediately before SIGKILL. A PID can be recycled
    # during the graceful wait and must never target an unrelated process.
    is_dnscrypt_pid "$pid" && kill -9 "$pid" >/dev/null 2>&1 || true
    rm -f "$PID_FILE"
    _terminate_count=$((_terminate_count + 1))
  done
  rm -f "$PID_FILE"
  ! is_dnscrypt_running
}

stop_service() {
  # Without the daemon the redirect rules would cut off DNS, so they go first. If
  # iptables cannot remove them right now, keep both and let the caller try again.
  _stop_cleanup_status=0
  remove_iptables >/dev/null 2>&1 || _stop_cleanup_status=1
  if [ "$_stop_cleanup_status" -ne 0 ] && dns_is_redirected; then
    log_msg "$SERVICE_LOG" "dnscrypt-proxy was not stopped because the firewall is unavailable."
    echo "The firewall is busy, so dnscrypt-proxy keeps running. Try again in a moment."
    return 1
  fi
  # Mark this as an intentional stop so the service watchdog does not treat it as a
  # crash. start_service removes the marker again.
  : > "$USER_STOPPED_FILE"
  rm -f "$STARTUP_STATE_FILE"
  clear_start_failure
  terminate_dnscrypt_process || _stop_cleanup_status=1
  firewall_rules_absent || _stop_cleanup_status=1
  if ! restore_private_dns; then
    log_msg "$SERVICE_LOG" "Failed to restore the saved Android Private DNS settings."
    echo "dnscrypt-proxy stopped, but Android Private DNS could not be restored."
    return 1
  fi
  if [ "$_stop_cleanup_status" -ne 0 ]; then
    log_msg "$SERVICE_LOG" "dnscrypt-proxy stop left incomplete process or firewall cleanup."
    echo "dnscrypt-proxy stop cleanup was incomplete."
    return 1
  fi
  log_msg "$SERVICE_LOG" "dnscrypt-proxy stopped."
  echo "dnscrypt-proxy stopped."
}

# Emergency lifecycle cleanup intentionally bypasses the ordinary control lock,
# but is available only after a disable/remove/shutdown marker exists. The
# marker makes concurrent starts and firewall commits fail closed; repeated
# cleanup closes the small race with an operation that passed its pre-check just
# before the marker appeared.
shutdown_stop_service() {
  if ! shutdown_requested; then
    echo "shutdown-stop requires a module disable/remove/shutdown marker."
    return 1
  fi
  : > "$USER_STOPPED_FILE"
  rm -f "$STARTUP_STATE_FILE"
  clear_start_failure
  _shutdown_try=0
  while [ "$_shutdown_try" -lt 3 ]; do
    _shutdown_ok=1
    terminate_dnscrypt_process || _shutdown_ok=0
    remove_iptables >/dev/null 2>&1 || _shutdown_ok=0
    restore_private_dns >/dev/null 2>&1 || _shutdown_ok=0
    if [ "$_shutdown_ok" -eq 1 ] \
      && ! is_dnscrypt_running \
      && firewall_rules_absent; then
      log_msg "$SERVICE_LOG" "dnscrypt-proxy lifecycle shutdown cleanup completed."
      echo "dnscrypt-proxy lifecycle shutdown cleanup completed."
      return 0
    fi
    sleep 1
    _shutdown_try=$((_shutdown_try + 1))
  done
  log_msg "$SERVICE_LOG" "dnscrypt-proxy lifecycle shutdown cleanup is incomplete and must be retried."
  echo "dnscrypt-proxy lifecycle shutdown cleanup is incomplete."
  return 1
}

restart_service() {
  stop_service >/dev/null 2>&1 || return 1
  start_service
}

service_state() {
  _state_mode=$(get_dns_mode 2>/dev/null) || {
    echo "config_fault"
    return 1
  }
  if shutdown_requested; then
    echo "shutdown"
    return 1
  fi
  if ! is_dnscrypt_running; then
    _start_failure=$(get_start_failure 2>/dev/null || echo invalid)
    case "$_start_failure" in
      none) echo "stopped" ;;
      invalid) echo "start_state_invalid" ;;
      *) echo "start_$_start_failure" ;;
    esac
    return 1
  fi
  if ! is_dnscrypt_ready; then
    if dnscrypt_is_starting; then
      echo "starting"
    else
      echo "local_fault"
    fi
    return 1
  fi
  case "$_state_mode" in
    strict)
      strict_policy_present || { echo "policy_fault"; return 1; }
      ipv6_dns_is_blocked && { echo "ipv6_dns_blocked"; return 1; }
      ;;
    upstream_only) upstream_only_policy_present || { echo "policy_fault"; return 1; } ;;
  esac
  if [ "$(upstream_probe_state)" = "offline" ]; then
    echo "degraded"
  else
    echo "healthy"
  fi
}

protection_health() {
  _health_state=$(service_state 2>/dev/null || true)
  [ "$_health_state" = "healthy" ] || [ "$_health_state" = "degraded" ]
}

dnscrypt_resolve_output_has_ipv4_answer() {
  _resolve_answer_file="$1"
  [ -f "$_resolve_answer_file" ] && [ ! -L "$_resolve_answer_file" ] || return 1
  grep -Eq \
    '^IPv4 addresses: [0-9]{1,3}(\.[0-9]{1,3}){3}(, [0-9]{1,3}(\.[0-9]{1,3}){3})*$' \
    "$_resolve_answer_file" 2>/dev/null
}

probe_upstream() {
  ensure_config || return 1
  ensure_runtime_tree || return 1
  is_dnscrypt_ready || return 1
  _probe_output="$RUN_DIR/upstream-probe.$$.out"
  _probe_state=offline
  local_dns_query dns.google 8 > "$_probe_output" 2>&1
  _probe_status=$?
  # dnscrypt-proxy 2.1.18 can return zero after later query failures. Require
  # an explicit IPv4 answer for the requested probe name instead of treating
  # process exit status as proof of upstream DNS availability.
  if [ "$_probe_status" -eq 0 ] \
    && dnscrypt_resolve_output_has_ipv4_answer "$_probe_output"; then
    _probe_state=online
  fi
  _probe_tmp="$UPSTREAM_STATUS_FILE.$$.tmp"
  {
    printf 'state=%s\n' "$_probe_state"
    printf 'time=%s\n' "$(now_iso)"
  } > "$_probe_tmp" && chmod 0600 "$_probe_tmp" 2>/dev/null \
    && mv -f "$_probe_tmp" "$UPSTREAM_STATUS_FILE"
  _probe_write_status=$?
  rm -f "$_probe_output" "$_probe_tmp"
  [ "$_probe_write_status" -eq 0 ] || return 1
  [ "$_probe_state" = "online" ]
}

upstream_probe_state() {
  _upstream_state=$(sed -n 's/^state=//p' "$UPSTREAM_STATUS_FILE" 2>/dev/null | head -n 1)
  case "$_upstream_state" in
    online|offline) printf '%s\n' "$_upstream_state" ;;
    *) printf '%s\n' unknown ;;
  esac
}

config_apply_state() {
  runtime_config_inputs_are_trusted || { printf '%s\n' unavailable; return 1; }
  is_dnscrypt_running || { printf '%s\n' pending; return 0; }
  if [ "$RUNTIME_ROOT" = "$MODDIR" ]; then
    printf '%s\n' applied
    return 0
  fi
  runtime_active_snapshot_at_is_trusted "$RUNTIME_ACTIVE_DIR" \
    || { printf '%s\n' unavailable; return 1; }
  _apply_compare_config="$RUN_DIR/config-apply-state.$$.toml"
  rm -f "$_apply_compare_config"
  if ! write_config_without_runtime_user "$CONFIG_FILE" "$_apply_compare_config"; then
    rm -f "$_apply_compare_config"
    printf '%s\n' unavailable
    return 1
  fi
  _apply_matches=1
  files_equal_exact "$_apply_compare_config" "$RUNTIME_CONFIG_FILE" \
    || _apply_matches=0
  rm -f "$_apply_compare_config"
  for _apply_name in allowed-names.txt blocked-names.txt allowed-ips.txt blocked-ips.txt
  do
    files_equal_exact "$CONFIG_DIR/$_apply_name" "$RUNTIME_ACTIVE_DIR/$_apply_name" \
      || _apply_matches=0
  done
  if [ "$_apply_matches" -eq 1 ]; then
    printf '%s\n' applied
  else
    printf '%s\n' pending
  fi
}

print_status() {
  running="false"
  pid=""
  pid=$(dnscrypt_pid 2>/dev/null || true)
  [ -n "$pid" ] && running="true"
  dns_mode=$(get_dns_mode 2>/dev/null || echo invalid)
  state=$(service_state 2>/dev/null || true)
  [ -n "$state" ] || state="unknown"
  healthy="false"
  { [ "$state" = "healthy" ] || [ "$state" = "degraded" ]; } && healthy="true"
  uid=""
  listener="false"
  local_dns="false"
  firewall="absent"
  if [ -n "$pid" ]; then
    uid=$(dnscrypt_process_uid "$pid")
    dnscrypt_listener_ready "$pid" >/dev/null 2>&1 && listener="true"
    dnscrypt_local_handler_ready "$pid" >/dev/null 2>&1 && local_dns="true"
  fi
  case "$dns_mode" in
    strict) firewall_rules_present >/dev/null 2>&1 && firewall="strict" || firewall="fault" ;;
    upstream_only) firewall_rules_absent >/dev/null 2>&1 || firewall="residue" ;;
    *) firewall="unknown" ;;
  esac
  upstream=$(upstream_probe_state)
  start_failure=$(get_start_failure 2>/dev/null || echo invalid)
  config_apply=$(config_apply_state 2>/dev/null || true)
  [ -n "$config_apply" ] || config_apply=unavailable
  version=$(installed_version)
  module_version=$(module_prop_version || true)
  manager=$(manager_name)
  update_state="unknown"
  update_msg=""
  update_time=""
  if [ -f "$UPDATE_STATUS_FILE" ]; then
    update_state=$(sed -n 's/^state=//p' "$UPDATE_STATUS_FILE" | head -n 1)
    update_msg=$(sed -n 's/^message=//p' "$UPDATE_STATUS_FILE" | head -n 1)
    update_time=$(sed -n 's/^time=//p' "$UPDATE_STATUS_FILE" | head -n 1)
  fi
  printf '{"running":%s,"healthy":%s,"pid":"%s","uid":"%s","listener":%s,"local_dns":%s,"dns_mode":"%s","service_state":"%s","start_failure":"%s","firewall":"%s","upstream":"%s","config_apply_state":"%s","version":"%s","module_version":"%s","manager":"%s","config":"%s","update_state":"%s","update_message":"%s","update_time":"%s"}\n' \
    "$running" "$healthy" "$(shell_quote_json "$pid")" "$(shell_quote_json "$uid")" "$listener" "$local_dns" \
    "$(shell_quote_json "$dns_mode")" "$(shell_quote_json "$state")" "$(shell_quote_json "$start_failure")" "$(shell_quote_json "$firewall")" "$(shell_quote_json "$upstream")" \
    "$(shell_quote_json "$config_apply")" "$(shell_quote_json "$version")" "$module_version" "$(shell_quote_json "$manager")" "$(shell_quote_json "$CONFIG_FILE")" \
    "$(shell_quote_json "$update_state")" "$(shell_quote_json "$update_msg")" "$(shell_quote_json "$update_time")"
}

# Decode the payload of a save or import action into a file. "-" stands for stdin,
# because an argument holds at most 128 KiB. Nothing on stdin is an error, so that a
# lost payload does not clear a list.
decode_payload() {
  if [ "$1" = - ]; then
    base64_decode > "$2" 2>/dev/null && [ -s "$2" ]
  else
    printf '%s' "$1" | base64_decode > "$2" 2>/dev/null
  fi
}

save_config_b64() {
  payload="${2:-}"
  [ -n "$payload" ] || {
    echo "Missing base64 payload."
    return 1
  }
  ensure_config || {
    echo "The live configuration inputs are unsafe; no changes were made."
    return 1
  }
  tmp="$RUN_DIR/dnscrypt-proxy.toml.$$.new"
  decode_payload "$payload" "$tmp" || {
    echo "Failed to decode base64 config."
    rm -f "$tmp"
    return 1
  }
  [ -s "$tmp" ] || {
    echo "Decoded configuration is empty."
    rm -f "$tmp"
    return 1
  }
  _save_decoded_size=$(wc -c < "$tmp") || { rm -f "$tmp"; return 1; }
  if [ "$_save_decoded_size" -gt "$CONFIG_MAX_BYTES" ]; then
    rm -f "$tmp"
    echo "Decoded configuration exceeds the $CONFIG_MAX_BYTES byte size limit."
    return 1
  fi
  enforce_dnscrypt_user "$tmp" || {
    echo "Failed to enforce the dedicated dnscrypt-proxy user."
    rm -f "$tmp"
    return 1
  }
  _save_stage=$(create_secure_config_temp '.dnscrypt-proxy.toml.save') || {
    rm -f "$tmp"
    echo "Failed to create a secure configuration staging file."
    return 1
  }
  _save_stage_identity=$(secure_config_temp_identity "$_save_stage") || {
    rm -f "$tmp" "$_save_stage"
    return 1
  }
  if ! cat "$tmp" > "$_save_stage" \
    || ! secure_config_temp_valid "$_save_stage" "$_save_stage_identity" 600 \
    || ! prepare_secure_config_temp_for_proxy "$_save_stage" "$_save_stage_identity"; then
    rm -f "$tmp" "$_save_stage"
    echo "Failed to protect the staged configuration."
    return 1
  fi
  rm -f "$tmp"
  if ! ensure_binary; then
    echo "dnscrypt-proxy is unavailable; the new configuration was not installed."
    rm -f "$_save_stage"
    return 1
  fi
  if ! validate_dnscrypt_config "$_save_stage" "$CONTROL_LOG" dnscrypt-save-check; then
    echo "dnscrypt-proxy rejected the new configuration ($CONFIG_CHECK_FAILURE). Original file was kept."
    print_config_check_reason
    rm -f "$_save_stage"
    return 1
  fi
  secure_config_temp_valid "$_save_stage" "$_save_stage_identity" "$(managed_config_mode)" || {
    rm -f "$_save_stage"
    echo "The staged configuration was replaced during validation."
    return 1
  }
  backup=$(create_secure_config_temp 'dnscrypt-proxy.toml.bak.save') || {
    rm -f "$_save_stage"
    echo "Failed to create a secure configuration backup."
    return 1
  }
  _save_backup_identity=$(secure_config_temp_identity "$backup") || {
    rm -f "$_save_stage" "$backup"
    return 1
  }
  if ! cat "$CONFIG_FILE" > "$backup" \
    || ! secure_config_temp_valid "$backup" "$_save_backup_identity" 600; then
    echo "Failed to back up the current configuration."
    rm -f "$_save_stage" "$backup"
    return 1
  fi
  prune_config_backups
  if ! secure_config_temp_valid "$_save_stage" "$_save_stage_identity" "$(managed_config_mode)" \
    || ! mv -f "$_save_stage" "$CONFIG_FILE"; then
    echo "Failed to install the new configuration."
    rm -f "$_save_stage"
    return 1
  fi
  config_file_is_trusted || return 1
  log_msg "$CONTROL_LOG" "Configuration saved; backup: $backup"
  echo "Configuration saved. Backup: $backup"
}

# Resolve data-log paths from the root-only canonical TOML. The daemon's main
# log is intentionally left on inherited stderr and captured in service.log.
toml_section_log_path() {
  _section="$1"
  _file=$(sed -n "/^[[:space:]]*\[$_section\][[:space:]]*$/,/^[[:space:]]*\[/p" "$CONFIG_FILE" 2>/dev/null \
    | sed -n "s/^[[:space:]]*file[[:space:]]*=[[:space:]]*['\"]\([^'\"]*\)['\"].*/\1/p" \
    | head -n 1)
  [ -n "$_file" ] || return 1
  case "$_file" in
    ../data/[A-Za-z0-9_.-]*)
      _log_basename=${_file#../data/}
      case "$_log_basename" in ""|.|..|*/*|*[!A-Za-z0-9_.-]*) return 1 ;; esac
      printf '%s/%s' "$RUNTIME_DATA_DIR" "$_log_basename"
      ;;
    *) return 1 ;;
  esac
}

query_log_path() {
  toml_section_log_path query_log
}

nx_log_path() {
  toml_section_log_path nx_log
}

proxy_log_path() {
  _file=$(sed -n "1,/^[[:space:]]*\[/ { s/^[[:space:]]*log_file[[:space:]]*=[[:space:]]*['\"]\([^'\"]*\)['\"].*/\1/p; }" \
    "$CONFIG_FILE" 2>/dev/null | head -n 1)
  if [ -z "$_file" ]; then
    printf '%s' "$SERVICE_LOG"
  else
    return 1
  fi
}

log_file_is_safe_for_read() {
  _safe_log_path="$1"
  case "$_safe_log_path" in
    "$RUNTIME_DATA_DIR"/*)
      _safe_log_basename=${_safe_log_path#"$RUNTIME_DATA_DIR"/}
      case "$_safe_log_basename" in ""|.|..|*/*|*[!A-Za-z0-9_.-]*) return 1 ;; esac
      ;;
    "$LOG_DIR"/*)
      _safe_log_basename=${_safe_log_path#"$LOG_DIR"/}
      case "$_safe_log_basename" in ""|.|..|*/*|*[!A-Za-z0-9_.-]*) return 1 ;; esac
      ;;
    *) return 1 ;;
  esac
  [ -f "$_safe_log_path" ] && [ ! -L "$_safe_log_path" ] || return 1
  _safe_log_size=$(stat -c %s "$_safe_log_path" 2>/dev/null) || return 1
  case "$_safe_log_size" in ""|*[!0-9]*) return 1 ;; esac
  [ "$_safe_log_size" -le 16777216 ]
}

# Dynamic query/NX logs live in a directory owned by UID3003 so lumberjack and
# the atomic source-cache writer can rename files. Root must never reopen those
# pathnames directly after an lstat check: the owner could swap an entry in the
# gap. Read a bounded snapshot through the module's existing su implementation
# after dropping to the daemon UID; a raced symlink to a root-only object then
# fails in the unprivileged process instead of becoming a privileged read.
snapshot_dnscrypt_data_log() {
  _snapshot_source="$1"
  case "$_snapshot_source" in
    "$RUNTIME_DATA_DIR"/*)
      _snapshot_basename=${_snapshot_source#"$RUNTIME_DATA_DIR"/}
      case "$_snapshot_basename" in
        ""|.|..|*/*|*[!A-Za-z0-9_.-]*) return 1 ;;
      esac
      ;;
    *) return 1 ;;
  esac
  if has_cmd mktemp; then
    _snapshot_file=$(mktemp "$TMP_BASE/.dnscrypt-log-snapshot.XXXXXX" 2>/dev/null) || return 1
  else
    _snapshot_file=$(busybox_cmd mktemp "$TMP_BASE/.dnscrypt-log-snapshot.XXXXXX" 2>/dev/null) \
      || return 1
  fi
  case "$_snapshot_file" in "$TMP_BASE/.dnscrypt-log-snapshot."*) ;;
    *) rm -f "$_snapshot_file"; return 1 ;;
  esac
  _snapshot_control_uid=$(config_control_uid) || {
    rm -f "$_snapshot_file"
    return 1
  }
  if ! chmod 0600 "$_snapshot_file" 2>/dev/null \
    || [ ! -f "$_snapshot_file" ] || [ -L "$_snapshot_file" ] \
    || [ "$(stat -c '%u:%g:%a' "$_snapshot_file" 2>/dev/null)" != \
      "$_snapshot_control_uid:0:600" ]; then
    rm -f "$_snapshot_file"
    return 1
  fi
  if [ ! -e "$_snapshot_source" ] && [ ! -L "$_snapshot_source" ]; then
    printf '%s\n' "$_snapshot_file"
    return 0
  fi
  log_file_is_safe_for_read "$_snapshot_source" || {
    rm -f "$_snapshot_file"
    return 1
  }
  _snapshot_command="tail -c 16777216 '$_snapshot_source'"
  if has_cmd timeout; then
    timeout 8 su "$DNSCRYPT_UID" -c "$_snapshot_command" > "$_snapshot_file" 2>/dev/null
  else
    busybox_cmd timeout 8 su "$DNSCRYPT_UID" -c "$_snapshot_command" \
      > "$_snapshot_file" 2>/dev/null
  fi
  _snapshot_status=$?
  if [ "$_snapshot_status" -ne 0 ] \
    || [ ! -f "$_snapshot_file" ] || [ -L "$_snapshot_file" ] \
    || [ "$(stat -c '%u:%g:%a' "$_snapshot_file" 2>/dev/null)" != \
      "$_snapshot_control_uid:0:600" ]; then
    rm -f "$_snapshot_file"
    return 1
  fi
  _snapshot_size=$(stat -c %s "$_snapshot_file" 2>/dev/null) || {
    rm -f "$_snapshot_file"
    return 1
  }
  case "$_snapshot_size" in ""|*[!0-9]*) rm -f "$_snapshot_file"; return 1 ;; esac
  if [ "$_snapshot_size" -gt 16777216 ]; then
    rm -f "$_snapshot_file"
    return 1
  fi
  printf '%s\n' "$_snapshot_file"
}

# dnscrypt-proxy's own -resolve client understands the configured nonstandard
# listen port. Android Toybox/BusyBox nslookup does not reliably support -port.
# The inner command runs as UID3003: both the executable and its ancestry must
# be root-owned, non-writable by group/others, and readable/traversable by that
# UID. Validate the original and resolved ancestry; retain the original name
# because Android timeout is commonly a symlink whose basename selects Toybox.
query_executable_is_trusted() {
  _query_executable=$1
  case "$_query_executable" in
    /*) ;;
    *) return 1 ;;
  esac
  case "$_query_executable" in
    *[!A-Za-z0-9_./-]*|*/../*|*/./*|*//*|/data/adb/*) return 1 ;;
  esac
  [ -f "$_query_executable" ] && [ -x "$_query_executable" ] || return 1
  _query_resolved=$(readlink -f "$_query_executable" 2>/dev/null) || return 1
  case "$_query_resolved" in /*) ;; *) return 1 ;; esac
  case "$_query_resolved" in /data/adb/*) return 1 ;; esac
  case "$(stat -c '%u:%a' "$_query_resolved" 2>/dev/null)" in
    0:[1357][0145]5) ;;
    *) return 1 ;;
  esac
  for _query_ancestor in "${_query_executable%/*}" "${_query_resolved%/*}"; do
    [ -n "$_query_ancestor" ] || _query_ancestor=/
    while :; do
      _query_directory=$(readlink -f "$_query_ancestor" 2>/dev/null) || return 1
      [ -d "$_query_directory" ] || return 1
      case "$(stat -c '%u:%a' "$_query_directory" 2>/dev/null)" in
        0:[1357][0145][15]) ;;
        *) return 1 ;;
      esac
      [ "$_query_ancestor" != / ] || break
      _query_ancestor=${_query_ancestor%/*}
      [ -n "$_query_ancestor" ] || _query_ancestor=/
    done
  done
}

local_dns_query() {
  _query_name="$1"
  _query_limit="${2:-12}"
  case "$_query_name" in
    ""|.*|*..|*..*|*[!A-Za-z0-9.-]*) return 64 ;;
  esac
  [ "${#_query_name}" -le 253 ] || return 64
  case "$_query_limit" in ""|*[!0-9]*|0) return 64 ;; esac
  [ "$_query_limit" -le 30 ] || return 64

  if [ ! -x "$DNSCRYPT_BIN" ]; then
    if has_cmd dig; then
      dig @127.0.0.1 -p 5354 "$_query_name" +short +time=5 +tries=1
      return $?
    fi
    return 127
  fi
  ensure_runtime_tree || return 126
  runtime_binary_at_is_trusted "$RUNTIME_BIN" || return 126
  has_cmd su || return 126
  _query_snapshot="$RUNTIME_ROOT/.config-check.$$"
  prepare_config_check_snapshot "$CONFIG_FILE" "$_query_snapshot" || return 126
  _query_runtime_config="$_query_snapshot/dnscrypt-proxy.toml"
  _query_outer_limit=$((_query_limit + 3))
  _query_status=127

  _query_timeout=
  if [ -x /system/bin/timeout ]; then
    _query_timeout=/system/bin/timeout
  elif has_cmd timeout; then
    _query_timeout=$(command -v timeout 2>/dev/null || true)
  fi
  if [ -n "$_query_timeout" ]; then
    if ! query_executable_is_trusted "$_query_timeout"; then
      cleanup_config_check_snapshot "$_query_snapshot" >/dev/null 2>&1 || true
      return 126
    fi
    _query_command="exec '$_query_timeout' '$_query_limit' '$RUNTIME_BIN' -config '$_query_runtime_config' -resolve '$_query_name'"
    "$_query_timeout" "$_query_outer_limit" su "$DNSCRYPT_UID" -c "$_query_command"
    _query_status=$?
  else
    if has_cmd busybox; then
      _query_busybox=$(command -v busybox 2>/dev/null || true)
    elif [ -x /data/adb/magisk/busybox ]; then
      _query_busybox=/data/adb/magisk/busybox
    elif [ -x /data/adb/ksu/bin/busybox ]; then
      _query_busybox=/data/adb/ksu/bin/busybox
    elif [ -x /data/adb/ap/bin/busybox ]; then
      _query_busybox=/data/adb/ap/bin/busybox
    else
      _query_busybox=
    fi
    if ! query_executable_is_trusted "$_query_busybox"; then
      cleanup_config_check_snapshot "$_query_snapshot" >/dev/null 2>&1 || true
      return 126
    fi
    _query_command="exec '$_query_busybox' timeout '$_query_limit' '$RUNTIME_BIN' -config '$_query_runtime_config' -resolve '$_query_name'"
    "$_query_busybox" timeout "$_query_outer_limit" \
      su "$DNSCRYPT_UID" -c "$_query_command"
    _query_status=$?
  fi
  if ! cleanup_config_check_snapshot "$_query_snapshot"; then
    return 126
  fi
  return "$_query_status"
}

# Keep interactive diagnostics from pinning the WebUI or control process when
# Android's resolver, the named DNS destination, or the network is unresponsive.
# Prefer a standalone timeout implementation and fall back to the root
# manager's BusyBox applet, matching the portability contract used elsewhere.
bounded_diagnostic_command() {
  _diagnostic_limit="${1:-}"
  shift || return 64
  case "$_diagnostic_limit" in ""|*[!0-9]*|0) return 64 ;; esac
  [ "$_diagnostic_limit" -le 30 ] || return 64
  [ "$#" -gt 0 ] || return 64
  if has_cmd timeout; then
    timeout "$_diagnostic_limit" "$@"
  else
    busybox_cmd timeout "$_diagnostic_limit" "$@"
  fi
}

# dnscrypt-proxy probes every selected upstream while starting and logs the
# actual protocol RTT. Return the latest recorded value for one resolver.
resolver_latency_from_log() {
  _resolver_name="$1"
  _proxy_log=$(proxy_log_path)
  for _latency_log in "$_proxy_log" "$SERVICE_LOG"; do
    log_file_is_safe_for_read "$_latency_log" || continue
    _resolver_latency=$(awk -v resolver="$_resolver_name" '
      index($0, "[" resolver "] OK (") && match($0, /rtt: [0-9][0-9]*ms/) {
        value = substr($0, RSTART, RLENGTH)
        sub(/^rtt: /, "", value)
        sub(/ms$/, "", value)
        latest = value
      }
      END { if (latest != "") print latest }
    ' "$_latency_log" 2>/dev/null)
    case "$_resolver_latency" in
      ""|*[!0-9]*) ;;
      *) printf '%s' "$_resolver_latency"; return 0 ;;
    esac
  done
  return 1
}

# The count belongs to a boot/PID/kernel-start-time tuple, never just a PID or
# a historical log line. All helpers use subshells to isolate lifecycle globals.
active_resolver_generation() (
  _count_pid=$1
  is_dnscrypt_pid "$_count_pid" || return 1
  [ "$(dnscrypt_process_uid "$_count_pid")" = "$DNSCRYPT_UID" ] || return 1
  _count_boot=$(cat "$PROC_SYS_ROOT/kernel/random/boot_id" 2>/dev/null) || return 1
  case "$_count_boot" in ""|*[!A-Za-z0-9-]*) return 1 ;; esac
  [ "${#_count_boot}" -le 64 ] || return 1
  _count_ticks=$(awk '
    { sub(/^.*\) /, ""); if (NF>=20 && $1!="Z" && $20 ~ /^[0-9]+$/) print $20 }
  ' "$PROC_ROOT/$_count_pid/stat" 2>/dev/null) || return 1
  case "$_count_ticks" in ""|*[!0-9]*) return 1 ;; esac
  [ "${#_count_ticks}" -le 20 ] && [ "${#_count_pid}" -le 10 ] || return 1
  is_dnscrypt_pid "$_count_pid" || return 1
  printf '%s %s %s\n' "$_count_boot" "$_count_pid" "$_count_ticks"
)

active_resolver_paths_trusted() (
  _count_uid=$(config_control_uid) || return 1
  for _count_dir in "$MODDIR" "$RUN_DIR"; do
    [ -d "$_count_dir" ] && [ ! -L "$_count_dir" ] || return 1
    [ "$(stat -c %u "$_count_dir" 2>/dev/null)" = "$_count_uid" ] || return 1
    case "$(stat -c %a "$_count_dir" 2>/dev/null)" in
      [0-7][0145][0145]) ;;
      *) return 1 ;;
    esac
  done
  if [ -e "$ACTIVE_RESOLVERS_STATE" ] || [ -L "$ACTIVE_RESOLVERS_STATE" ]; then
    [ -f "$ACTIVE_RESOLVERS_STATE" ] && [ ! -L "$ACTIVE_RESOLVERS_STATE" ] \
      && [ "$(stat -c '%u:%g:%a' "$ACTIVE_RESOLVERS_STATE" 2>/dev/null)" = \
        "$_count_uid:0:600" ] || return 1
  fi
)

clear_active_resolver_count() {
  active_resolver_paths_trusted || return 1
  rm -f "$ACTIVE_RESOLVERS_STATE"
}

active_resolver_log_origin() (
  _count_uid=$(config_control_uid) || return 1
  [ -d "$MODDIR" ] && [ ! -L "$MODDIR" ] || return 1
  [ -d "$LOG_DIR" ] && [ ! -L "$LOG_DIR" ] || return 1
  [ -f "$SERVICE_LOG" ] && [ ! -L "$SERVICE_LOG" ] || return 1
  for _count_path in "$MODDIR" "$LOG_DIR" "$SERVICE_LOG"; do
    [ "$(stat -c %u "$_count_path" 2>/dev/null)" = "$_count_uid" ] || return 1
    case "$(stat -c %a "$_count_path" 2>/dev/null)" in
      [0-7][0145][0145]) ;;
      *) return 1 ;;
    esac
  done
  stat -c '%d:%i:%s' "$SERVICE_LOG"
)

# Called under the lifecycle lock after local readiness, before policy work.
# The launch-origin receipt allows an explicit start to repair a missing state
# without guessing which historical summary belongs to the running daemon.
prepare_ready_resolver_count() (
  _count_selected=$(protocol_selected_resolvers) || return 1
  [ -z "$_count_selected" ] || return 0
  active_resolver_paths_trusted || return 1
  shutdown_requested && return 1
  _count_generation=$(active_resolver_generation "$(dnscrypt_pid)") || return 1
  if [ "$#" -eq 2 ]; then
    [ "$1" = "$_count_generation" ] || return 1
    _count_origin=$2
    _count_log_identity=$(active_resolver_log_origin) || return 1
    [ -n "$_count_origin" ] && [ "${_count_origin%:*}" = "${_count_log_identity%:*}" ] || return 1
    log_msg "$SERVICE_LOG" "dnscrypt-resolver-origin=v1 $_count_generation $_count_origin" || return 1
  else
    auto_selected_live_resolver_count >/dev/null && return 0
    _count_log_identity=$(active_resolver_log_origin) || return 1
    _count_origin=$(bounded_diagnostic_command 8 awk -v generation="$_count_generation" '
      { sub(/^\[[^]]*\] /, "") }
      NF==5 && $1=="dnscrypt-resolver-origin=v1" && $2 " " $3 " " $4==generation \
        && $5 ~ /^[0-9]+:[0-9]+:[0-9]+$/ { print $5; exit }
    ' "$SERVICE_LOG") || return 1
    [ -n "$_count_origin" ] || return 1
    _count_after=$(active_resolver_log_origin) || return 1
    [ "${_count_log_identity%:*}" = "${_count_after%:*}" ] || return 1
  fi
  publish_active_resolver_count "$_count_generation" "$_count_origin" >/dev/null
)

publish_active_resolver_count() (
  _count_generation=$1
  _count_origin=$2
  active_resolver_paths_trusted || return 1
  [ -n "$_count_generation" ] && [ -n "$_count_origin" ] || return 1
  _count_pid=$(printf '%s\n' "$_count_generation" | awk '{print $2}')
  [ "$(active_resolver_generation "$_count_pid")" = "$_count_generation" ] || return 1
  _count_current_origin=$(active_resolver_log_origin) || return 1
  [ "${_count_origin%:*}" = "${_count_current_origin%:*}" ] || return 1
  _count_offset=${_count_origin##*:}
  case "$_count_offset" in ""|*[!0-9]*) return 1 ;; esac
  [ "${_count_current_origin##*:}" -ge "$_count_offset" ] || return 1
  # Seek to this launch, not EOF. Stop at its startup summary, so arbitrary
  # later appends cannot move that summary outside a byte window. Timeout
  # bounds missing-summary reads; no old generations are scanned as fallback.
  _count_value=$(bounded_diagnostic_command 8 tail -c "+$((_count_offset + 1))" "$SERVICE_LOG" 2>/dev/null | awk '
    match($0, /live servers: [0-9][0-9]*/) {
      value=substr($0,RSTART,RLENGTH); sub(/^live servers: /,"",value)
      print value; exit
    }
  ')
  if [ -z "$_count_value" ]; then
    # Upstream starts accepting local queries before its resolver refresh.
    # Keep the trusted launch origin until a later root control read can
    # complete the count under the same lifecycle lock and generation.
    [ "${3:-0}" = 0 ] || return 1
    _count_value="pending $_count_origin"
  else
    case "$_count_value" in *[!0-9]*) return 1 ;; esac
    [ "${#_count_value}" -le 9 ] || return 1
  fi
  _count_current_origin=$(active_resolver_log_origin) || return 1
  [ "${_count_origin%:*}" = "${_count_current_origin%:*}" ] || return 1
  shutdown_requested && return 1
  [ ! -e "$USER_STOPPED_FILE" ] && [ ! -e "$STARTUP_STATE_FILE" ] || return 1
  [ "$(active_resolver_generation "$_count_pid")" = "$_count_generation" ] || return 1
  umask 077
  _count_tmp=$(mktemp "$RUN_DIR/.active-resolvers.XXXXXX") || return 1
  case "$_count_tmp" in "$RUN_DIR/.active-resolvers."*) ;; *) return 1 ;; esac
  _count_suffix=${_count_tmp#"$RUN_DIR/.active-resolvers."}
  case "$_count_suffix" in ""|*[!A-Za-z0-9]*) return 1 ;; esac
  trap 'rm -f "$_count_tmp"' 0
  trap 'exit 1' HUP INT TERM
  [ -f "$_count_tmp" ] && [ ! -L "$_count_tmp" ] || return 1
  chmod 0600 "$_count_tmp" && chown "$(config_control_uid):0" "$_count_tmp" || return 1
  [ -f "$_count_tmp" ] && [ ! -L "$_count_tmp" ] \
    && [ "$(stat -c '%u:%g:%a' "$_count_tmp")" = "$(config_control_uid):0:600" ] || return 1
  printf 'v1 %s %s\n' "$_count_generation" "$_count_value" > "$_count_tmp" || return 1
  active_resolver_paths_trusted || return 1
  shutdown_requested && return 1
  [ ! -e "$USER_STOPPED_FILE" ] && [ ! -e "$STARTUP_STATE_FILE" ] || return 1
  [ "$(active_resolver_generation "$_count_pid")" = "$_count_generation" ] || return 1
  mv -f "$_count_tmp" "$ACTIVE_RESOLVERS_STATE" || return 1
  case "$_count_value" in pending*) ;; *) printf '%s\n' "$_count_value" ;; esac
)

auto_selected_live_resolver_count() (
  active_resolver_paths_trusted || return 1
  shutdown_requested && return 1
  [ ! -e "$USER_STOPPED_FILE" ] && [ ! -e "$STARTUP_STATE_FILE" ] || return 1
  [ -f "$ACTIVE_RESOLVERS_STATE" ] || return 1
  _count_bytes=$(stat -c %s "$ACTIVE_RESOLVERS_STATE") || return 1
  case "$_count_bytes" in ""|*[!0-9]*) return 1 ;; esac
  [ "$_count_bytes" -le 256 ] || return 1
  _count_record=$(cat "$ACTIVE_RESOLVERS_STATE") || return 1
  # Canonical, newline-terminated single record; never source runtime state.
  [ "$_count_bytes" -eq "$((${#_count_record} + 1))" ] || return 1
  printf '%s\n' "$_count_record" | grep -Eq '^v1 [A-Za-z0-9-]+ [0-9]+ [0-9]+ ((0|[1-9][0-9]{0,8})|pending [0-9]+:[0-9]+:[0-9]+)$' || return 1
  set -f
  set -- $_count_record
  case "$#" in
    5) [ "$_count_record" = "$1 $2 $3 $4 $5" ] || return 1 ;;
    6) [ "$_count_record" = "$1 $2 $3 $4 $5 $6" ] || return 1 ;;
    *) return 1 ;;
  esac
  [ "$(active_resolver_generation "$3")" = "$2 $3 $4" ] || return 1
  if [ "$5" = pending ]; then
    # Never let a status request for generation A overwrite generation B.
    acquire_action_control_lock >/dev/null 2>&1 || return 1
    active_resolver_paths_trusted || return 1
    [ "$(cat "$ACTIVE_RESOLVERS_STATE")" = "$_count_record" ] || return 1
    publish_active_resolver_count "$2 $3 $4" "$6" 1
  else
    printf '%s\n' "$5"
  fi
)

show_logs() {
  lines="${2:-160}"
  case "$lines" in ""|*[!0-9]*) lines=160 ;; esac
  [ "${#lines}" -le 4 ] || lines=160
  [ "$lines" -ge 1 ] && [ "$lines" -le 2000 ] || lines=160
  ensure_config || {
    echo "The live configuration inputs are unsafe; logs were not read."
    return 1
  }
  echo "===== service.log ====="
  tail -n "$lines" "$SERVICE_LOG" 2>/dev/null || true
  echo "===== update.log ====="
  tail -n "$lines" "$UPDATE_LOG" 2>/dev/null || true
  echo "===== control.log ====="
  tail -n "$lines" "$CONTROL_LOG" 2>/dev/null || true
}

dns_test() {
  _domain="${2:-}"
  [ -z "$_domain" ] && { echo '{"error":"Missing domain argument"}'; return 1; }
  # Reject anything that is not a valid domain to prevent command injection.
  case "$_domain" in
    *[!a-zA-Z0-9.\-]*) echo '{"error":"invalid domain"}'; return 1 ;;
  esac
  ensure_config || { echo '{"error":"unsafe configuration inputs"}'; return 1; }
  PORT="5354"
  # Test the dnscrypt-proxy path once and use that same bounded query for both
  # the displayed result and latency. A second lookup would double network
  # delay and could produce a result that disagrees with the first one.
  _start=$(_now_ms)
  _query_ok=0
  _result=$(local_dns_query "$_domain" 8 2>&1) && _query_ok=1
  _end=$(_now_ms)
  if [ "$_query_ok" -eq 1 ]; then
    _latency=0
    if [ "${_start%%:*}" = "${_end%%:*}" ]; then
      _latency=$(( ${_end#*:} - ${_start#*:} ))
      [ "$_latency" -ge 0 ] || _latency=0
    fi
  else
    _latency=-1
    _result="Local DNS query failed or timed out"
  fi
  # Query a named destination for comparison. In strict mode Android OUTPUT
  # policy redirects this packet too, so it is explicitly not a bypass test.
  _comparison_scope=direct_destination
  [ "$(get_dns_mode 2>/dev/null || echo invalid)" != strict ] \
    || _comparison_scope=policy_affected
  if has_cmd nslookup; then
    _direct=$(bounded_diagnostic_command 8 nslookup "$_domain" 9.9.9.9 2>&1) \
      || _direct="Destination DNS query failed or timed out"
  elif has_cmd dig; then
    _direct=$(bounded_diagnostic_command 8 dig @9.9.9.9 "$_domain" \
      +short +time=5 +tries=1 2>&1) \
      || _direct="Destination DNS query failed or timed out"
  else
    _direct="N/A"
  fi
  _result_escaped=$(output_quote_json "$_result")
  _direct_escaped=$(output_quote_json "$_direct")
  printf '{"domain":"%s","result":"%s","direct":"%s","comparison_scope":"%s","latency_ms":%d,"server":"127.0.0.1:%d"}\n' \
    "$_domain" "$_result_escaped" "$_direct_escaped" "$_comparison_scope" "$_latency" "$PORT"
}

list_resolvers() {
  # Parse current server_names from config
  ensure_config || {
    echo "The live configuration inputs are unsafe."
    return 1
  }
  _current=$(grep '^server_names' "$CONFIG_FILE" 2>/dev/null | sed "s/.*\[//;s/\].*//;s/'//g;s/\"//g;s/,/ /g" | tr -s ' ')
  echo "$_current"
}

set_resolvers() {
  # $2 = comma-separated list of resolver names
  _resolvers="${2:-}"
  [ -z "$_resolvers" ] && { echo "Missing resolver list."; return 1; }
  # Normalize whitespace around commas, then reject missing or unsafe elements.
  _resolvers=$(printf '%s' "$_resolvers" \
    | sed 's/^[[:space:]]*//;s/[[:space:]]*$//;s/[[:space:]]*,[[:space:]]*/,/g')
  case "$_resolvers" in
    ""|,*|*,|*,,*|*[!a-zA-Z0-9._,-]*) echo "Invalid resolver list."; return 1 ;;
  esac
  _old_ifs="$IFS"
  IFS=','
  for _name in $_resolvers; do
    case "$_name" in
      ""|*[!a-zA-Z0-9._-]*) IFS="$_old_ifs"; echo "Invalid resolver name: $_name"; return 1 ;;
    esac
  done
  IFS="$_old_ifs"
  ensure_config || {
    echo "The live configuration inputs are unsafe; resolver selection was not changed."
    return 1
  }
  # Format as TOML array
  _toml_list=$(printf '%s' "$_resolvers" | sed "s/,/', '/g")
  _toml_line="server_names = ['${_toml_list}']"
  _resolver_stage=$(create_secure_config_temp '.dnscrypt-proxy.toml.resolvers') || {
    echo "Failed to create a secure resolver staging file."
    return 1
  }
  _resolver_stage_identity=$(secure_config_temp_identity "$_resolver_stage") || {
    rm -f "$_resolver_stage"
    return 1
  }
  # Replace in config using awk to avoid sed special-character issues.
  if grep -q '^server_names' "$CONFIG_FILE" 2>/dev/null; then
    awk -v line="$_toml_line" '/^server_names/ {print line; next} {print}' \
      "$CONFIG_FILE" > "$_resolver_stage"
  else
    awk -v line="$_toml_line" 'NR==1 {print; print line; next} {print}' \
      "$CONFIG_FILE" > "$_resolver_stage"
  fi
  _resolver_rewrite_status=$?
  if [ "$_resolver_rewrite_status" -ne 0 ] \
    || ! secure_config_temp_valid "$_resolver_stage" "$_resolver_stage_identity" 600 \
    || ! prepare_secure_config_temp_for_proxy "$_resolver_stage" "$_resolver_stage_identity"; then
    rm -f "$_resolver_stage"
    echo "Failed to prepare the resolver list safely."
    return 1
  fi
  if ! ensure_binary; then
    rm -f "$_resolver_stage"
    echo "dnscrypt-proxy is unavailable; the resolver list was not installed."
    return 1
  fi
  if ! validate_dnscrypt_config "$_resolver_stage" "$CONTROL_LOG" dnscrypt-resolver-check; then
    rm -f "$_resolver_stage"
    echo "dnscrypt-proxy rejected the resolver list ($CONFIG_CHECK_FAILURE); original file was kept."
    print_config_check_reason
    return 1
  fi
  if ! secure_config_temp_valid "$_resolver_stage" "$_resolver_stage_identity" "$(managed_config_mode)" \
    || ! mv -f "$_resolver_stage" "$CONFIG_FILE"; then
    rm -f "$_resolver_stage"
    echo "Failed to install the resolver list safely."
    return 1
  fi
  log_msg "$CONTROL_LOG" "Resolvers updated: $_resolvers"
  echo "Resolvers updated: $_resolvers"
}

ping_resolver() {
  # Report dnscrypt-proxy's real upstream probe RTT, not a cached local query.
  _resolver="${2:-}"
  [ -z "$_resolver" ] && { echo '{"name":"","latency_ms":-1,"error":"Missing resolver name"}'; return 1; }
  case "$_resolver" in
    *[!a-zA-Z0-9._-]*) echo '{"name":"","latency_ms":-1,"error":"invalid resolver name"}'; return 1 ;;
  esac
  ensure_config || { echo '{"name":"","latency_ms":-1,"error":"unsafe configuration inputs"}'; return 1; }
  _latency=$(resolver_latency_from_log "$_resolver" 2>/dev/null || true)
  if [ -n "$_latency" ]; then
    printf '{"name":"%s","latency_ms":%d}\n' "$_resolver" "$_latency"
  else
    printf '{"name":"%s","latency_ms":-1,"error":"upstream latency unavailable"}\n' "$_resolver"
  fi
}

ping_all_resolvers() {
  # Ping all currently selected resolvers and return JSON array
  ensure_config || { echo '[]'; return 1; }
  _resolvers=$(grep '^server_names' "$CONFIG_FILE" 2>/dev/null | sed "s/.*\[//;s/\].*//;s/'//g;s/\"//g;s/,/ /g" | tr -s ' ')
  printf '['
  _first=1
  for _r in $_resolvers; do
    [ -z "$_r" ] && continue
    _latency=$(resolver_latency_from_log "$_r" 2>/dev/null || true)
    [ "$_first" -eq 0 ] && printf ','
    if [ -n "$_latency" ]; then
      printf '{"name":"%s","latency_ms":%d}' "$_r" "$_latency"
    else
      printf '{"name":"%s","latency_ms":-1,"error":"upstream latency unavailable"}' "$_r"
    fi
    _first=0
  done
  printf ']\n'
}

# Read the root server_names string array for protocol-status only. Whitespace,
# comments and line breaks do not determine whether selection is automatic.
# Resolver identifiers follow set-resolvers syntax; unsupported/malformed
# values fail closed rather than being mistaken for an empty automatic list.
protocol_selected_resolvers() {
  awk '
    BEGIN { sq=sprintf("%c",39); dq=sprintf("%c",34); state="start" }
    !found {
      if ($0 ~ /^[ \t]*\[/) exit
      line=$0
      key="^[ \t]*(server_names|" dq "server_names" dq "|" sq "server_names" sq ")[ \t]*="
      if (line !~ key) next
      sub(key, "", line)
      found=1
    }
    found {
      if (line_set) line=$0
      line_set=1
      for (i=1; i<=length(line); i++) {
        c=substr(line,i,1)
        if (state=="string") {
          if (c==quote) {
            if (name=="") { bad=1; exit }
            names=names name "\n"; state="comma"
          } else if (c ~ /[A-Za-z0-9._-]/) name=name c
          else { bad=1; exit }
          continue
        }
        if (c=="#") break
        if (c ~ /[ \t\r]/) continue
        if (state=="start" && c=="[") state="value"
        else if (state=="value" && (c==sq || c==dq)) {
          quote=c; name=""; state="string"
        } else if ((state=="value" || state=="comma") && c=="]") state="done"
        else if (state=="comma" && c==",") state="value"
        else { bad=1; exit }
      }
      if (state=="string") { bad=1; exit }
      if (state=="done") exit
    }
    END {
      if (bad || (found && state!="done")) exit 1
      printf "%s", names
    }
  ' "$CONFIG_FILE"
}

protocol_status() {
  # Return JSON with current protocol configuration and connection quality
  ensure_config || { echo '{"error":"unsafe configuration inputs"}'; return 1; }
  _dnscrypt=$(grep '^dnscrypt_servers' "$CONFIG_FILE" 2>/dev/null | grep -c 'true')
  _doh=$(grep '^doh_servers' "$CONFIG_FILE" 2>/dev/null | grep -c 'true')
  _odoh=$(grep '^odoh_servers' "$CONFIG_FILE" 2>/dev/null | grep -c 'true')
  _anon="false"
  if grep -q '^\[anonymized_dns\]' "$CONFIG_FILE" 2>/dev/null || grep -q '^routes' "$CONFIG_FILE" 2>/dev/null; then
    _anon="true"
  fi
  _running="false"
  is_dnscrypt_running && _running="true"
  # Check connectivity by resolving a test domain
  _quality="disconnected"
  if [ "$_running" = "true" ]; then
    _protocol_probe="$RUN_DIR/protocol-probe.$$.out"
    rm -f "$_protocol_probe"
    if (umask 077; : > "$_protocol_probe") \
      && local_dns_query dns.google 8 > "$_protocol_probe" 2>&1 \
      && dnscrypt_resolve_output_has_ipv4_answer "$_protocol_probe"; then
      _quality="good"
    else
      _quality="degraded"
    fi
    rm -f "$_protocol_probe"
  fi
  # Count explicit selections by their successful startup probes. An empty
  # server_names list means dnscrypt-proxy auto-selects the eligible pool, so
  # there are no names to enumerate; use its latest startup live-server count.
  _active_resolvers=0
  if ! _selected_resolvers=$(protocol_selected_resolvers); then
    _active_resolvers=0
  elif [ -n "$_selected_resolvers" ]; then
    for _selected in $_selected_resolvers; do
      resolver_latency_from_log "$_selected" >/dev/null 2>&1 \
        && _active_resolvers=$((_active_resolvers + 1))
    done
  else
    _auto_live_resolvers=$(auto_selected_live_resolver_count 2>/dev/null || true)
    case "$_auto_live_resolvers" in
      ""|*[!0-9]*) ;;
      *) _active_resolvers=$_auto_live_resolvers ;;
    esac
  fi
  printf '{"dnscrypt":%s,"doh":%s,"odoh":%s,"anonymized":%s,"running":%s,"quality":"%s","active_resolvers":%d}\n' \
    "$([ $_dnscrypt -gt 0 ] && echo true || echo false)" \
    "$([ $_doh -gt 0 ] && echo true || echo false)" \
    "$([ $_odoh -gt 0 ] && echo true || echo false)" \
    "$_anon" "$_running" "$_quality" "$_active_resolvers"
}

rewrite_quick_mode_toml() {
  _rewrite_input="$1"
  _rewrite_output="$2"
  _rewrite_mode="$3"
  awk -v mode="$_rewrite_mode" '
    function trim(s) { sub(/^[ \t\r\n]+/, "", s); sub(/[ \t\r\n]+$/, "", s); return s }
    function code_without_comment(s,    i,c,out,in_sq,in_dq,esc) {
      out=""; in_sq=0; in_dq=0; esc=0; had_comment=0
      for (i=1; i<=length(s); i++) {
        c=substr(s,i,1)
        if (in_dq) {
          out=out c
          if (esc) esc=0
          else if (c=="\\") esc=1
          else if (c==dq) in_dq=0
          continue
        }
        if (in_sq) { out=out c; if (c==sq) in_sq=0; continue }
        if (c=="#") { had_comment=1; break }
        out=out c
        if (c==dq) in_dq=1
        else if (c==sq) in_sq=1
      }
      if (in_sq || in_dq) bad=1
      return out
    }
    function is_header(s,    t,i,c,depth,in_sq,in_dq,esc) {
      t=trim(s)
      if (substr(t,1,1)!="[") return 0
      depth=0; in_sq=0; in_dq=0; esc=0
      for (i=1; i<=length(t); i++) {
        c=substr(t,i,1)
        if (in_dq) {
          if (esc) esc=0
          else if (c=="\\") esc=1
          else if (c==dq) in_dq=0
          continue
        }
        if (in_sq) { if (c==sq) in_sq=0; continue }
        if (c==dq) { in_dq=1; continue }
        if (c==sq) { in_sq=1; continue }
        if (c=="[") depth++
        else if (c=="]") { depth--; if (depth<0) { bad=1; return 0 } }
        else if (depth==0 && c !~ /[ \t]/) { bad=1; return 0 }
      }
      if (in_sq || in_dq || depth!=0) { bad=1; return 0 }
      return 1
    }
    function valid_string_array(s,    t,i,n,c,q,esc,seen,expect_value) {
      t=trim(s); n=length(t)
      if (n<2 || substr(t,1,1)!="[" || substr(t,n,1)!="]") return 0
      i=2; seen=0; expect_value=1
      while (i<n) {
        c=substr(t,i,1)
        if (c ~ /[ \t]/) { i++; continue }
        if (expect_value) {
          if (c==",") return 0
          if (c!=sq && c!=dq) return 0
          q=c; i++; esc=0
          while (i<n) {
            c=substr(t,i,1)
            if (q==dq && esc) { esc=0; i++; continue }
            if (q==dq && c=="\\") { esc=1; i++; continue }
            if (c==q) break
            i++
          }
          if (i>=n || substr(t,i,1)!=q) return 0
          seen=1; expect_value=0; i++; continue
        }
        if (c!=",") return 0
        expect_value=1; i++
      }
      return seen || trim(substr(t,2,n-2))==""
    }
    BEGIN {
      sq=sprintf("%c",39); dq=sprintf("%c",34); root=1; in_anon=0; bad=0; anon_count=0
      if (mode=="fastest") {
        repl["server_names"]="server_names = [" sq "cloudflare" sq ", " sq "google" sq ", " sq "nextdns" sq ", " sq "cloudflare-ipv6" sq "]"
        repl["dnscrypt_servers"]="dnscrypt_servers = true"; repl["doh_servers"]="doh_servers = true"; repl["odoh_servers"]="odoh_servers = false"
        repl["require_dnssec"]="require_dnssec = false"; repl["require_nolog"]="require_nolog = false"; repl["require_nofilter"]="require_nofilter = true"
      } else if (mode=="privacy") {
        repl["server_names"]="server_names = []"
        repl["dnscrypt_servers"]="dnscrypt_servers = true"; repl["doh_servers"]="doh_servers = false"; repl["odoh_servers"]="odoh_servers = false"
        repl["require_dnssec"]="require_dnssec = true"; repl["require_nolog"]="require_nolog = true"; repl["require_nofilter"]="require_nofilter = false"
      } else if (mode=="family") {
        repl["server_names"]="server_names = [" sq "cloudflare-family" sq ", " sq "adguard-dns-family" sq ", " sq "cleanbrowsing-family" sq "]"
        repl["dnscrypt_servers"]="dnscrypt_servers = true"; repl["doh_servers"]="doh_servers = true"; repl["odoh_servers"]="odoh_servers = false"
        repl["require_dnssec"]="require_dnssec = true"; repl["require_nolog"]="require_nolog = true"; repl["require_nofilter"]="require_nofilter = false"
      } else bad=1
    }
    {
      raw=$0
      if (index(raw,"\"\"\"") || index(raw,sq sq sq)) bad=1
      code=code_without_comment(raw); t=trim(code); header=is_header(code)
      if (in_anon) {
        if (!header) next
        in_anon=0
      }
      if (header) {
        root=0
        if (t=="[anonymized_dns]") { anon_count++; in_anon=1; next }
      }
      key=""
      if (root) {
        if (code ~ /^[ \t]*server_names[ \t]*=/) key="server_names"
        else if (code ~ /^[ \t]*dnscrypt_servers[ \t]*=/) key="dnscrypt_servers"
        else if (code ~ /^[ \t]*doh_servers[ \t]*=/) key="doh_servers"
        else if (code ~ /^[ \t]*odoh_servers[ \t]*=/) key="odoh_servers"
        else if (code ~ /^[ \t]*require_dnssec[ \t]*=/) key="require_dnssec"
        else if (code ~ /^[ \t]*require_nolog[ \t]*=/) key="require_nolog"
        else if (code ~ /^[ \t]*require_nofilter[ \t]*=/) key="require_nofilter"
      }
      if (key!="") {
        count[key]++
        rhs=code; sub(/^[^=]*=[ \t]*/,"",rhs); rhs=trim(rhs)
        if (had_comment) bad=1
        if (key=="server_names") { if (!valid_string_array(rhs)) bad=1 }
        else if (rhs!="true" && rhs!="false") bad=1
        match(raw,/^[ \t]*/); indent=substr(raw,1,RLENGTH)
        print indent repl[key]
        next
      }
      print raw
    }
    END {
      required[1]="server_names"; required[2]="dnscrypt_servers"; required[3]="doh_servers"; required[4]="odoh_servers"
      required[5]="require_dnssec"; required[6]="require_nolog"; required[7]="require_nofilter"
      for (i=1;i<=7;i++) if (count[required[i]]!=1) bad=1
      if (anon_count>1) bad=1
      if (bad) exit 42
      if (mode=="privacy") {
        print "[anonymized_dns]"
        print "  skip_incompatible = true"
        print "  routes = ["
        print "    { server_name = " sq "*" sq ", via = [" sq "anon-cs-fr" sq ", " sq "anon-cs-de" sq ", " sq "anon-tiarap" sq ", " sq "anon-kama" sq "] }"
        print "  ]"
      }
    }
  ' "$_rewrite_input" > "$_rewrite_output"
}

quick_mode() {
  _mode="${2:-}"
  case "$_mode" in
    fastest|privacy|family) ;;
    *) echo "Unknown mode: $_mode. Use: fastest|privacy|family"; return 1 ;;
  esac
  if [ -e "$CONFIG_FILE" ] || [ -L "$CONFIG_FILE" ]; then
    runtime_config_inputs_are_trusted
  else
    ensure_config
  fi || {
    echo "The live configuration ownership or permissions are unsafe; original file was kept."
    return 1
  }
  # Keep validation and atomic rename in the live TOML directory. Upstream
  # resolves relative source/cache paths from the config file's directory. The
  # root-only directory trust check and O_EXCL mktemp files
  # prevent UID 3003 from replacing a root staging/backup/restore inode.
  config_dir_is_trusted || {
    echo "The configuration directory ownership or permissions are unsafe; original file was kept."
    return 1
  }
  _quick_stage=$(create_secure_config_temp '.dnscrypt-proxy.toml.quick-stage') || {
    echo "Failed to create a secure same-directory staging file."
    return 1
  }
  _quick_stage_identity=$(secure_config_temp_identity "$_quick_stage") || {
    rm -f "$_quick_stage"
    return 1
  }
  _quick_backup=$(create_secure_config_temp 'dnscrypt-proxy.toml.bak.quick') || {
    rm -f "$_quick_stage"
    echo "Failed to create a secure configuration backup."
    return 1
  }
  _quick_backup_identity=$(secure_config_temp_identity "$_quick_backup") || {
    rm -f "$_quick_stage" "$_quick_backup"
    return 1
  }
  if ! cat "$CONFIG_FILE" > "$_quick_backup" \
    || ! secure_config_temp_valid "$_quick_backup" "$_quick_backup_identity" 600; then
    rm -f "$_quick_stage" "$_quick_backup"
    echo "Failed to back up the current configuration."
    return 1
  fi
  if ! rewrite_quick_mode_toml "$CONFIG_FILE" "$_quick_stage" "$_mode" \
    || ! secure_config_temp_valid "$_quick_stage" "$_quick_stage_identity" 600; then
    rm -f "$_quick_stage" "$_quick_backup"
    echo "The TOML uses missing, duplicate, multiline, or ambiguous preset-owned fields; original file was kept."
    return 1
  fi
  if ! prepare_secure_config_temp_for_proxy "$_quick_stage" "$_quick_stage_identity"; then
    rm -f "$_quick_stage" "$_quick_backup"
    echo "The staged preset did not retain its protected inode and permissions; original file was kept."
    return 1
  fi
  if ! ensure_binary; then
    rm -f "$_quick_stage" "$_quick_backup"
    echo "dnscrypt-proxy is unavailable; the staged preset was not installed."
    return 1
  fi
  if ! validate_dnscrypt_config "$_quick_stage" "$CONTROL_LOG" dnscrypt-quick-check; then
    rm -f "$_quick_stage" "$_quick_backup"
    echo "dnscrypt-proxy rejected the staged preset ($CONFIG_CHECK_FAILURE); original file was kept."
    print_config_check_reason
    return 1
  fi
  if ! secure_config_temp_valid "$_quick_stage" "$_quick_stage_identity" "$(managed_config_mode)"; then
    rm -f "$_quick_stage" "$_quick_backup"
    echo "The staged preset was replaced during validation; original file was kept."
    return 1
  fi
  _quick_was_running=0
  is_dnscrypt_running && _quick_was_running=1
  if ! secure_config_temp_valid "$_quick_stage" "$_quick_stage_identity" "$(managed_config_mode)" \
    || ! mv -f "$_quick_stage" "$CONFIG_FILE"; then
    rm -f "$_quick_stage" "$_quick_backup"
    echo "Failed to atomically install the staged preset; original file was kept."
    return 1
  fi
  prune_config_backups
  if [ "$_quick_was_running" -eq 1 ] && ! restart_service >/dev/null 2>&1; then
    _quick_rollback_ok=0
    _quick_restore=$(create_secure_config_temp '.dnscrypt-proxy.toml.quick-restore' 2>/dev/null || true)
    if [ -n "$_quick_restore" ]; then
      _quick_restore_identity=$(secure_config_temp_identity "$_quick_restore" 2>/dev/null || true)
      if [ -n "$_quick_restore_identity" ] \
        && secure_config_temp_valid "$_quick_backup" "$_quick_backup_identity" 600 \
        && cat "$_quick_backup" > "$_quick_restore" \
        && secure_config_temp_valid "$_quick_restore" "$_quick_restore_identity" 600 \
        && prepare_secure_config_temp_for_proxy "$_quick_restore" "$_quick_restore_identity" \
        && secure_config_temp_valid "$_quick_restore" "$_quick_restore_identity" "$(managed_config_mode)" \
        && mv -f "$_quick_restore" "$CONFIG_FILE"; then
        if start_service >/dev/null 2>&1; then
          _quick_rollback_ok=1
        fi
      fi
    fi
    rm -f "$_quick_restore"
    if [ "$_quick_rollback_ok" -eq 1 ]; then
      echo "The preset restart failed; the previous TOML was restored."
      return 1
    fi
    log_msg "$CONTROL_LOG" "Preset restart failed and rollback_failed; configuration recovery is required."
    echo "The preset restart failed; rollback_failed and configuration recovery is required."
    return 3
  fi
  case "$_mode" in
    fastest) echo "Applied mode: fastest (curated low-latency / non-filtering-oriented candidates)" ;;
    privacy) echo "Applied mode: privacy (DNSCrypt metadata filtering: advertised no-logging and DNSSEC properties; incompatible resolvers skipped)" ;;
    family) echo "Applied mode: family (curated family-filtering resolvers)" ;;
  esac
}

get_current_mode() {
  # Detect the resolver preset. This is deliberately distinct from the
  # strict/upstream_only Android integration mode returned by get-dns-mode.
  ensure_config || {
    echo "The live configuration inputs are unsafe."
    return 1
  }
  # Recognize only the canonical output of the preset writer. Unrelated
  # settings are preserved by that writer; a partial match is still custom.
  # Ignore indentation and empty lines, but preserve whitespace within strings.
  _mode_current=$(awk 'NF { sub(/^[ \t]+/, ""); sub(/[ \t\r]+$/, ""); print }' "$CONFIG_FILE") || return 1
  for _mode_candidate in fastest privacy family; do
    _mode_rewritten=$(rewrite_quick_mode_toml "$CONFIG_FILE" /proc/self/fd/1 "$_mode_candidate") || continue
    _mode_rewritten=$(printf '%s\n' "$_mode_rewritten" | awk 'NF { sub(/^[ \t]+/, ""); sub(/[ \t\r]+$/, ""); print }') || return 1
    if [ "$_mode_current" = "$_mode_rewritten" ]; then
      echo "$_mode_candidate"
      return 0
    fi
  done
  echo "custom"
}

export_config() {
  # Export one complete canonical generation. Version 2 is deliberately a
  # compact, fixed-order schema so the BusyBox-only importer can validate every
  # key and type before extracting any value.
  ensure_config || {
    echo "The live configuration inputs are unsafe; nothing was exported."
    return 1
  }
  _config_b64=$(base64_encode_file "$CONFIG_FILE") || { echo "No working base64 encoder is available."; return 1; }
  _blocked_names_b64=$(base64_encode_file "$CONFIG_DIR/blocked-names.txt") || return 1
  _allowed_names_b64=$(base64_encode_file "$CONFIG_DIR/allowed-names.txt") || return 1
  _blocked_ips_b64=$(base64_encode_file "$CONFIG_DIR/blocked-ips.txt") || return 1
  _allowed_ips_b64=$(base64_encode_file "$CONFIG_DIR/allowed-ips.txt") || return 1
  _subs_b64=""
  if [ -f "$CONFIG_DIR/subscriptions.json" ]; then
    _subs_b64=$(base64_encode_file "$CONFIG_DIR/subscriptions.json") || return 1
  fi
  # Not printf: it is no builtin in Android's shell, so a large list does not fit
  # into its arguments.
  echo "{\"version\":2,\"config\":\"$_config_b64\",\"blocked_names\":\"$_blocked_names_b64\",\"allowed_names\":\"$_allowed_names_b64\",\"blocked_ips\":\"$_blocked_ips_b64\",\"allowed_ips\":\"$_allowed_ips_b64\",\"subscriptions\":\"$_subs_b64\"}"
}

import_backup_at_is_trusted() {
  _generation_backup="$1"
  case "$_generation_backup" in
    "$IMPORT_BACKUP_DIR"|"$RUN_DIR/.config-generation-backup.$$") ;;
    *) return 1 ;;
  esac
  [ -d "$_generation_backup" ] && [ ! -L "$_generation_backup" ] || return 1
  _generation_control_uid=$(config_control_uid) || return 1
  [ "$(stat -c '%u:%g:%a' "$_generation_backup" 2>/dev/null)" = \
    "$_generation_control_uid:0:700" ] || return 1
  for _generation_name in \
    dnscrypt-proxy.toml blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt
  do
    [ -f "$_generation_backup/$_generation_name" ] \
      && [ ! -L "$_generation_backup/$_generation_name" ] \
      && [ "$(stat -c '%u:%g:%a' "$_generation_backup/$_generation_name" 2>/dev/null)" = \
        "$_generation_control_uid:0:600" ] || return 1
  done
  if [ -f "$_generation_backup/subscriptions.json" ] \
    && [ ! -L "$_generation_backup/subscriptions.json" ]; then
    [ ! -e "$_generation_backup/subscriptions.absent" ] \
      && [ ! -L "$_generation_backup/subscriptions.absent" ] \
      && [ "$(stat -c '%u:%g:%a' "$_generation_backup/subscriptions.json" 2>/dev/null)" = \
        "$_generation_control_uid:0:600" ]
    return $?
  fi
  [ -f "$_generation_backup/subscriptions.absent" ] \
    && [ ! -L "$_generation_backup/subscriptions.absent" ] \
    && [ "$(stat -c '%u:%g:%a' "$_generation_backup/subscriptions.absent" 2>/dev/null)" = \
      "$_generation_control_uid:0:600" ]
}

import_transaction_marker_is_trusted() {
  [ -f "$IMPORT_TRANSACTION_FILE" ] && [ ! -L "$IMPORT_TRANSACTION_FILE" ] || return 1
  _transaction_control_uid=$(config_control_uid) || return 1
  [ "$(stat -c '%u:%g:%a' "$IMPORT_TRANSACTION_FILE" 2>/dev/null)" = \
    "$_transaction_control_uid:0:600" ] \
    && [ "$(cat "$IMPORT_TRANSACTION_FILE" 2>/dev/null)" = \
      'backup=config-generation-backup' ]
}

create_import_generation_backup() {
  _backup_stage="$RUN_DIR/.config-generation-backup.$$"
  _backup_control_uid=$(config_control_uid) || return 1
  if [ -e "$_backup_stage" ] || [ -L "$_backup_stage" ]; then
    import_backup_at_is_trusted "$_backup_stage" || return 1
    chmod 0700 "$_backup_stage" 2>/dev/null || return 1
    rm -rf "$_backup_stage" || return 1
  fi
  if [ -e "$IMPORT_BACKUP_DIR" ] || [ -L "$IMPORT_BACKUP_DIR" ]; then
    import_backup_at_is_trusted "$IMPORT_BACKUP_DIR" || return 1
    chmod 0700 "$IMPORT_BACKUP_DIR" 2>/dev/null || return 1
    rm -rf "$IMPORT_BACKUP_DIR" || return 1
  fi
  mkdir "$_backup_stage" \
    && chown "$_backup_control_uid:0" "$_backup_stage" 2>/dev/null \
    && chmod 0700 "$_backup_stage" || return 1
  for _backup_name in \
    dnscrypt-proxy.toml blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt
  do
    if ! cp "$CONFIG_DIR/$_backup_name" "$_backup_stage/$_backup_name" \
      || ! chown "$_backup_control_uid:0" "$_backup_stage/$_backup_name" 2>/dev/null \
      || ! chmod 0600 "$_backup_stage/$_backup_name"; then
      rm -rf "$_backup_stage"
      return 1
    fi
  done
  if [ -f "$CONFIG_DIR/subscriptions.json" ]; then
    if ! cp "$CONFIG_DIR/subscriptions.json" "$_backup_stage/subscriptions.json" \
      || ! chown "$_backup_control_uid:0" "$_backup_stage/subscriptions.json" 2>/dev/null \
      || ! chmod 0600 "$_backup_stage/subscriptions.json"; then
      rm -rf "$_backup_stage"
      return 1
    fi
  else
    : > "$_backup_stage/subscriptions.absent" \
      && chown "$_backup_control_uid:0" "$_backup_stage/subscriptions.absent" 2>/dev/null \
      && chmod 0600 "$_backup_stage/subscriptions.absent" || {
        rm -rf "$_backup_stage"
        return 1
      }
  fi
  import_backup_at_is_trusted "$_backup_stage" \
    && mv "$_backup_stage" "$IMPORT_BACKUP_DIR" \
    && import_backup_at_is_trusted "$IMPORT_BACKUP_DIR" || {
      [ ! -e "$_backup_stage" ] || rm -rf "$_backup_stage"
      return 1
    }
  _transaction_tmp="$IMPORT_TRANSACTION_FILE.$$.tmp"
  rm -f "$_transaction_tmp"
  printf '%s\n' 'backup=config-generation-backup' > "$_transaction_tmp" \
    && chown "$_backup_control_uid:0" "$_transaction_tmp" 2>/dev/null \
    && chmod 0600 "$_transaction_tmp" \
    && mv -f "$_transaction_tmp" "$IMPORT_TRANSACTION_FILE" \
    && import_transaction_marker_is_trusted
}

restore_import_generation_file() {
  _restore_name="$1"
  _restore_kind="$2"
  _restore_stage=$(create_secure_config_temp ".import-restore.$_restore_name") || return 1
  _restore_identity=$(secure_config_temp_identity "$_restore_stage") || {
    rm -f "$_restore_stage"
    return 1
  }
  if ! cat "$IMPORT_BACKUP_DIR/$_restore_name" > "$_restore_stage" \
    || ! secure_config_temp_valid "$_restore_stage" "$_restore_identity" 600; then
    rm -f "$_restore_stage"
    return 1
  fi
  case "$_restore_kind" in
    config) prepare_secure_config_temp_for_proxy "$_restore_stage" "$_restore_identity" ;;
    managed) prepare_managed_input_for_proxy "$_restore_stage" ;;
    control) prepare_control_only_input "$_restore_stage" ;;
    *) rm -f "$_restore_stage"; return 1 ;;
  esac || {
    rm -f "$_restore_stage"
    return 1
  }
  mv -f "$_restore_stage" "$CONFIG_DIR/$_restore_name" || {
    rm -f "$_restore_stage"
    return 1
  }
}

recover_import_generation() {
  if [ ! -e "$IMPORT_TRANSACTION_FILE" ] && [ ! -L "$IMPORT_TRANSACTION_FILE" ]; then
    return 0
  fi
  import_transaction_marker_is_trusted \
    && import_backup_at_is_trusted "$IMPORT_BACKUP_DIR" || return 1
  restore_import_generation_file dnscrypt-proxy.toml config || return 1
  for _restore_name in blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt
  do
    restore_import_generation_file "$_restore_name" managed || return 1
  done
  if [ -f "$IMPORT_BACKUP_DIR/subscriptions.json" ]; then
    restore_import_generation_file subscriptions.json control || return 1
  else
    if [ -e "$CONFIG_DIR/subscriptions.json" ] || [ -L "$CONFIG_DIR/subscriptions.json" ]; then
      control_only_config_input_is_trusted "$CONFIG_DIR/subscriptions.json" || return 1
      rm -f "$CONFIG_DIR/subscriptions.json" || return 1
    fi
  fi
  rm -f "$IMPORT_TRANSACTION_FILE" \
    && [ ! -e "$IMPORT_TRANSACTION_FILE" ] \
    && [ ! -L "$IMPORT_TRANSACTION_FILE" ] || return 1
  log_msg "$CONTROL_LOG" \
    "Recovered the complete canonical configuration generation after an interrupted import."
}

enable_import_recovery_traps() {
  trap 'recover_import_generation >/dev/null 2>&1 || true' 0
  trap 'recover_import_generation >/dev/null 2>&1 || true; exit 129' HUP
  trap 'recover_import_generation >/dev/null 2>&1 || true; exit 130' INT
  trap 'recover_import_generation >/dev/null 2>&1 || true; exit 143' TERM
}

disable_import_recovery_traps() {
  trap - 0 HUP INT TERM
}

import_config_b64() {
  # Decode and validate every field before publishing any canonical input. The
  # exact v1 form remains import-compatible; v2 is the current export schema.
  _data_b64="${2:-}"
  [ -n "$_data_b64" ] || { echo "Missing import data."; return 1; }
  ensure_config || {
    echo "The live configuration inputs are unsafe; import was refused."
    return 1
  }
  _import_dir="$RUN_DIR/import.$$"
  if [ -e "$_import_dir" ] || [ -L "$_import_dir" ]; then
    echo "The import workspace already exists; import was refused."
    return 1
  fi
  _import_control_uid=$(config_control_uid) || return 1
  mkdir "$_import_dir" \
    && chown "$_import_control_uid:0" "$_import_dir" 2>/dev/null \
    && chmod 0700 "$_import_dir" || {
      rm -rf "$_import_dir"
      echo "Failed to create a private import workspace."
      return 1
    }
  if ! decode_payload "$_data_b64" "$_import_dir/import.json" \
    || [ ! -s "$_import_dir/import.json" ]; then
    rm -rf "$_import_dir"
    echo "Failed to decode import data."
    return 1
  fi
  _import_schema_regex='^\{"version":(1|2),"config":"[A-Za-z0-9+/]*={0,2}","blocked_names":"[A-Za-z0-9+/]*={0,2}","allowed_names":"[A-Za-z0-9+/]*={0,2}","blocked_ips":"[A-Za-z0-9+/]*={0,2}","allowed_ips":"[A-Za-z0-9+/]*={0,2}","subscriptions":"[A-Za-z0-9+/]*={0,2}"\}$'
  if [ "$(awk 'END { print NR }' "$_import_dir/import.json" 2>/dev/null)" != 1 ] \
    || ! grep -Eq "$_import_schema_regex" "$_import_dir/import.json" 2>/dev/null; then
    rm -rf "$_import_dir"
    echo "Import schema is invalid; expected the exact version 1 or version 2 generation object."
    return 1
  fi

  for _import_field_spec in \
    config:dnscrypt-proxy.toml:$CONFIG_MAX_BYTES \
    blocked_names:blocked-names.txt:10485760 \
    allowed_names:allowed-names.txt:10485760 \
    blocked_ips:blocked-ips.txt:10485760 \
    allowed_ips:allowed-ips.txt:10485760 \
    subscriptions:subscriptions.json:1048576
  do
    _import_field=${_import_field_spec%%:*}
    _import_file_and_limit=${_import_field_spec#*:}
    _import_name=${_import_file_and_limit%%:*}
    _import_limit=${_import_file_and_limit#*:}
    # Not sed: on Android it needs hours to copy a large field out of the line.
    if ! awk -F'"' -v key="$_import_field" \
        '{ for (i = 4; i < NF; i += 4) if ($i == key) print $(i + 2) }' \
        "$_import_dir/import.json" > "$_import_dir/field.b64" \
      || ! base64_decode < "$_import_dir/field.b64" > "$_import_dir/$_import_name" 2>/dev/null; then
      rm -rf "$_import_dir"
      echo "Failed to decode import field: $_import_field"
      return 1
    fi
    _import_size=$(wc -c < "$_import_dir/$_import_name" 2>/dev/null | tr -d ' ')
    case "$_import_size" in
      ""|*[!0-9]*) rm -rf "$_import_dir"; echo "Unable to validate import field size: $_import_field"; return 1 ;;
    esac
    if [ "$_import_size" -gt "$_import_limit" ]; then
      rm -rf "$_import_dir"
      echo "Import field exceeds its safety limit: $_import_field"
      return 1
    fi
  done
  [ -s "$_import_dir/dnscrypt-proxy.toml" ] || {
    rm -rf "$_import_dir"
    echo "Imported configuration is empty."
    return 1
  }
  if [ -s "$_import_dir/subscriptions.json" ] \
    && ! subscriptions_json_is_valid "$_import_dir/subscriptions.json"; then
    rm -rf "$_import_dir"
    echo "Imported subscriptions do not match the strict URL/enabled schema."
    return 1
  fi
  enforce_dnscrypt_user "$_import_dir/dnscrypt-proxy.toml" || {
    rm -rf "$_import_dir"
    echo "Failed to enforce the dedicated dnscrypt-proxy user."
    return 1
  }
  _import_config_stage=$(create_secure_config_temp '.dnscrypt-proxy.toml.import') || {
    rm -rf "$_import_dir"
    echo "Failed to create a secure import staging file."
    return 1
  }
  _import_stage_identity=$(secure_config_temp_identity "$_import_config_stage") || {
    rm -f "$_import_config_stage"
    rm -rf "$_import_dir"
    return 1
  }
  if ! cat "$_import_dir/dnscrypt-proxy.toml" > "$_import_config_stage" \
    || ! secure_config_temp_valid "$_import_config_stage" "$_import_stage_identity" 600 \
    || ! prepare_secure_config_temp_for_proxy "$_import_config_stage" "$_import_stage_identity"; then
    rm -f "$_import_config_stage"
    rm -rf "$_import_dir"
    echo "Failed to protect the imported configuration."
    return 1
  fi
  for _import_name in blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt
  do
    prepare_managed_input_for_proxy "$_import_dir/$_import_name" || {
      rm -f "$_import_config_stage"
      rm -rf "$_import_dir"
      echo "Failed to protect imported list: $_import_name"
      return 1
    }
  done
  if [ -s "$_import_dir/subscriptions.json" ]; then
    prepare_control_only_input "$_import_dir/subscriptions.json" || {
      rm -f "$_import_config_stage"
      rm -rf "$_import_dir"
      echo "Failed to protect imported subscriptions."
      return 1
    }
  fi
  if ! ensure_binary; then
    rm -f "$_import_config_stage"
    rm -rf "$_import_dir"
    echo "dnscrypt-proxy is unavailable; the imported generation was not installed."
    return 1
  fi
  if ! validate_dnscrypt_config "$_import_config_stage" "$CONTROL_LOG" \
      dnscrypt-import-check "$_import_dir"; then
    rm -f "$_import_config_stage"
    rm -rf "$_import_dir"
    echo "dnscrypt-proxy rejected the imported generation ($CONFIG_CHECK_FAILURE)."
    print_config_check_reason
    return 1
  fi
  secure_config_temp_valid "$_import_config_stage" "$_import_stage_identity" \
    "$(managed_config_mode)" || {
      rm -f "$_import_config_stage"
      rm -rf "$_import_dir"
      echo "The imported configuration was replaced during validation."
      return 1
    }
  for _import_name in blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt
  do
    _import_expected_identity=$(managed_config_expected_identity) || return 1
    [ -f "$_import_dir/$_import_name" ] \
      && [ ! -L "$_import_dir/$_import_name" ] \
      && [ "$(stat -c '%u:%g:%a' "$_import_dir/$_import_name" 2>/dev/null)" = \
        "$_import_expected_identity" ] || {
          rm -f "$_import_config_stage"
          rm -rf "$_import_dir"
          echo "An imported list was replaced during validation."
          return 1
        }
  done

  create_import_generation_backup || {
    rm -f "$_import_config_stage"
    rm -rf "$_import_dir"
    echo "Failed to preserve the complete previous configuration generation."
    return 1
  }
  enable_import_recovery_traps
  _import_commit_failure=
  if ! mv -f "$_import_config_stage" "$CONFIG_FILE"; then
    _import_commit_failure=dnscrypt-proxy.toml
  fi
  if [ -z "$_import_commit_failure" ]; then
    for _import_name in blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt
    do
      if ! mv -f "$_import_dir/$_import_name" "$CONFIG_DIR/$_import_name"; then
        _import_commit_failure=$_import_name
        break
      fi
    done
  fi
  if [ -z "$_import_commit_failure" ]; then
    if [ -s "$_import_dir/subscriptions.json" ]; then
      mv -f "$_import_dir/subscriptions.json" "$CONFIG_DIR/subscriptions.json" \
        || _import_commit_failure=subscriptions.json
    elif [ -e "$CONFIG_DIR/subscriptions.json" ] \
      || [ -L "$CONFIG_DIR/subscriptions.json" ]; then
      control_only_config_input_is_trusted "$CONFIG_DIR/subscriptions.json" \
        && rm -f "$CONFIG_DIR/subscriptions.json" \
        || _import_commit_failure=subscriptions.json
    fi
  fi
  if [ -n "$_import_commit_failure" ]; then
    if recover_import_generation; then
      disable_import_recovery_traps
      rm -rf "$_import_dir"
      echo "Import failed at $_import_commit_failure; the complete previous generation was restored."
      return 1
    fi
    disable_import_recovery_traps
    rm -rf "$_import_dir"
    echo "Import failed at $_import_commit_failure and rollback_failed; recovery is required."
    return 3
  fi
  if ! rm -f "$IMPORT_TRANSACTION_FILE" \
    || [ -e "$IMPORT_TRANSACTION_FILE" ] || [ -L "$IMPORT_TRANSACTION_FILE" ]; then
    if recover_import_generation; then
      disable_import_recovery_traps
      rm -rf "$_import_dir"
      echo "Import commit could not be finalized; the complete previous generation was restored."
      return 1
    fi
    disable_import_recovery_traps
    rm -rf "$_import_dir"
    echo "Import finalization failed and rollback_failed; recovery is required."
    return 3
  fi
  disable_import_recovery_traps
  rm -rf "$_import_dir"
  log_msg "$CONTROL_LOG" \
    "Imported one complete canonical generation; previous generation saved at $IMPORT_BACKUP_DIR."
  echo "Configuration generation imported. Changes are pending application; previous generation saved at $IMPORT_BACKUP_DIR"
}

get_subscriptions() {
  # Return subscription list JSON
  ensure_config || { echo '[]'; return 1; }
  if [ -f "$CONFIG_DIR/subscriptions.json" ]; then
    cat "$CONFIG_DIR/subscriptions.json"
  else
    echo '[]'
  fi
}

subscriptions_json_to_pairs() {
  # Parse the deliberately small subscription schema without jq or a host
  # language. Objects must contain exactly one HTTPS url string and one boolean
  # enabled field; either field order and ordinary JSON whitespace are allowed.
  # URL escapes are intentionally rejected because the downloader accepts only
  # the literal safe-character set below.
  [ "$#" -eq 1 ] || return 1
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  LC_ALL=C awk '
    function skip_ws( c) {
      while (position <= json_length) {
        c = substr(json, position, 1)
        if (c != " " && c != "\t" && c != "\r" && c != "\n") break
        position++
      }
    }
    function take(token, token_length) {
      token_length = length(token)
      if (substr(json, position, token_length) != token) return 0
      position += token_length
      return 1
    }
    function parse_url(start, character, value) {
      if (!take("\"")) return 0
      start = position
      while (position <= json_length) {
        character = substr(json, position, 1)
        if (character == "\"") break
        if (character == "\\" || character == "\t" \
            || character == "\r" || character == "\n") return 0
        position++
      }
      if (position > json_length) return 0
      value = substr(json, start, position - start)
      position++
      if (value !~ /^https:\/\/[A-Za-z0-9:\/._?=&%~+#@,-]+$/) return 0
      object_url = value
      return 1
    }
    function parse_enabled() {
      if (take("true")) object_enabled = "true"
      else if (take("false")) object_enabled = "false"
      else return 0
      return 1
    }
    function parse_pair() {
      skip_ws()
      if (take("\"url\"")) {
        if (seen_url) return 0
        seen_url = 1
        skip_ws()
        if (!take(":")) return 0
        skip_ws()
        return parse_url()
      }
      if (take("\"enabled\"")) {
        if (seen_enabled) return 0
        seen_enabled = 1
        skip_ws()
        if (!take(":")) return 0
        skip_ws()
        return parse_enabled()
      }
      return 0
    }
    function parse_object() {
      if (!take("{")) return 0
      seen_url = 0
      seen_enabled = 0
      object_url = ""
      object_enabled = ""
      skip_ws()
      if (!parse_pair()) return 0
      skip_ws()
      if (!take(",")) return 0
      skip_ws()
      if (!parse_pair()) return 0
      skip_ws()
      if (!take("}")) return 0
      if (!seen_url || !seen_enabled) return 0
      pairs[++pair_count] = object_url "|" object_enabled
      return 1
    }
    { json = json $0 "\n" }
    END {
      json_length = length(json)
      position = 1
      skip_ws()
      if (!take("[")) exit 1
      skip_ws()
      if (take("]")) {
        skip_ws()
        if (position <= json_length) exit 1
        exit 0
      }
      while (1) {
        if (!parse_object()) exit 1
        skip_ws()
        if (take("]")) break
        if (!take(",")) exit 1
        skip_ws()
      }
      skip_ws()
      if (position <= json_length) exit 1
      for (pair_index = 1; pair_index <= pair_count; pair_index++) {
        print pairs[pair_index]
      }
    }
  ' "$1"
}

subscriptions_json_is_valid() {
  subscriptions_json_to_pairs "$1" >/dev/null 2>&1
}

save_subscriptions_b64() {
  # Save subscriptions from base64 input
  [ "$#" -eq 2 ] || { echo "Missing or unexpected subscription data."; return 1; }
  _data_b64="${2:-}"
  [ -z "$_data_b64" ] && { echo "Missing data."; return 1; }
  ensure_config || {
    echo "The live configuration inputs are unsafe; subscriptions were not changed."
    return 1
  }
  _tmp_subscriptions="$RUN_DIR/subscriptions.$$.json"
  if ! decode_payload "$_data_b64" "$_tmp_subscriptions"; then
    rm -f "$_tmp_subscriptions"
    echo "Failed to decode subscriptions."
    return 1
  fi
  _subscriptions_size=$(wc -c < "$_tmp_subscriptions" 2>/dev/null | tr -d ' ')
  case "$_subscriptions_size" in
    ""|*[!0-9]*) rm -f "$_tmp_subscriptions"; echo "Unable to validate subscription size."; return 1 ;;
  esac
  if [ "$_subscriptions_size" -gt 1048576 ]; then
    rm -f "$_tmp_subscriptions"
    echo "Subscriptions exceed the 1 MiB safety limit."
    return 1
  fi
  if ! subscriptions_json_is_valid "$_tmp_subscriptions"; then
    rm -f "$_tmp_subscriptions"
    echo "Subscriptions must be a strict JSON array of HTTPS url/enabled objects."
    return 1
  fi
  if ! prepare_control_only_input "$_tmp_subscriptions" \
    || ! mv -f "$_tmp_subscriptions" "$CONFIG_DIR/subscriptions.json"; then
    rm -f "$_tmp_subscriptions"
    echo "Failed to save subscriptions."
    return 1
  fi
  echo "Subscriptions saved."
}

list_target_for_kind() {
  case "$1" in
    blocked-names|own-blocked-names) printf '%s\n' "$CONFIG_DIR/blocked-names.txt" ;;
    allowed-names) printf '%s\n' "$CONFIG_DIR/allowed-names.txt" ;;
    blocked-ips) printf '%s\n' "$CONFIG_DIR/blocked-ips.txt" ;;
    allowed-ips) printf '%s\n' "$CONFIG_DIR/allowed-ips.txt" ;;
    *) return 1 ;;
  esac
}

# Prints a part of each file, for example: blocklist_parts part=own FILE
# part=generated FILE. Blank lines at the end of the own rules are left out.
blocklist_parts() {
  LC_ALL=C awk -v begin="$SUBSCRIPTION_BEGIN" -v end="$SUBSCRIPTION_END" "$AWK_GENERATED_LINES"'
    FNR == 1 || generated { blank = "" }
    generated != (part == "generated") { next }
    !generated && /^[ \t\r]*$/ { blank = blank $0 "\n"; next }
    { print (generated && own ? "\n" : blank) $0; blank = ""; own = !generated }
  ' "$@"
}

# One JSON object: own rules per list, and rules per subscription since the last
# update. "rules" is null for a subscription that is not in the blocklist yet, and
# "removed" counts the ones that are still in it after they were deleted.
list_summary() {
  ensure_config || { echo '{"error":"unsafe_configuration"}'; return 1; }
  {
    [ ! -f "$CONFIG_DIR/subscriptions.json" ] \
      || subscriptions_json_to_pairs "$CONFIG_DIR/subscriptions.json" 2>/dev/null \
      || echo invalid
  } | LC_ALL=C awk -v begin="$SUBSCRIPTION_BEGIN" -v end="$SUBSCRIPTION_END" \
    "$AWK_JSON_STRING$AWK_GENERATED_LINES"'
    list == "subscriptions" {
      if (!match($0, /\|(true|false)$/)) { invalid = 1; next }
      url[++count] = substr($0, 1, RSTART - 1)
      enabled[count] = substr($0, RSTART + 1)
      configured[url[count]] = 1
      next
    }
    generated && /^## Auto-generated from subscriptions on [0-9-]+$/ { updated = $NF; next }
    generated && /^# subscription-[0-9]+: / { source = $3; rules[source] += 0; next }
    /^[ \t\r]*(#|$)/ { next }
    generated { if (source != "") rules[source]++; next }
    { own[list]++ }
    END {
      kinds = split("blocked-names allowed-names blocked-ips allowed-ips", kind, " ")
      for (i = 1; i <= kinds; i++) {
        lists = lists (i > 1 ? "," : "") quoted(kind[i]) ":" own[kind[i]] + 0
      }
      for (i = 1; i <= count; i++) {
        subscriptions = subscriptions (i > 1 ? "," : "") "{\"url\":" quoted(url[i]) \
          ",\"enabled\":" enabled[i] ",\"rules\":" (url[i] in rules ? rules[url[i]] : "null") "}"
      }
      for (source in rules) if (!(source in configured)) removed++
      print "{\"own\":{" lists "},\"updated\":" quoted(updated) ",\"subscriptions\":" \
        (invalid ? "null" : "[" subscriptions "]") ",\"removed\":" removed + 0 "}"
    }
  ' list=subscriptions - list=blocked-names "$CONFIG_DIR/blocked-names.txt" \
    list=allowed-names "$CONFIG_DIR/allowed-names.txt" \
    list=blocked-ips "$CONFIG_DIR/blocked-ips.txt" \
    list=allowed-ips "$CONFIG_DIR/allowed-ips.txt"
}

get_list() {
  [ "$#" -eq 2 ] || { echo "Missing or unexpected list argument."; return 1; }
  _get_list_target=$(list_target_for_kind "${2:-}") || {
    echo "Unknown list type."
    return 1
  }
  ensure_config || {
    echo "The canonical configuration inputs are unsafe; the list was not read."
    return 1
  }
  managed_config_input_is_trusted "$_get_list_target" || {
    echo "The requested canonical list is unsafe."
    return 1
  }
  if [ "$2" = own-blocked-names ]; then
    blocklist_parts part=own "$_get_list_target"
  else
    cat "$_get_list_target"
  fi
}

save_list_b64() {
  [ "$#" -ge 3 ] || {
    echo "Missing list payload."
    return 1
  }
  [ "$#" -le 4 ] || {
    echo "Unexpected list arguments."
    return 1
  }
  _list_kind="${2:-}"
  _list_payload="${3:-}"
  _list_commit_mode="${4:-save}"
  case "$_list_commit_mode" in
    save|apply) ;;
    *) echo "Unknown list commit mode."; return 1 ;;
  esac
  _list_target=$(list_target_for_kind "$_list_kind") || {
    echo "Unknown list type."
    return 1
  }
  ensure_config || return 1
  _list_was_running=0
  is_dnscrypt_running && _list_was_running=1
  if [ "$_list_commit_mode" = apply ] && [ "$_list_was_running" -eq 1 ]; then
    _list_generation_state=$(config_apply_state 2>/dev/null || true)
    if [ "$_list_generation_state" != applied ]; then
      echo "List apply was refused because the canonical generation already has pending or unavailable changes; restart or restore it first."
      return 1
    fi
  fi
  _list_tmp="$RUN_DIR/list.$$.new"
  if ! decode_payload "$_list_payload" "$_list_tmp"; then
    rm -f "$_list_tmp"
    echo "Failed to decode list data."
    return 1
  fi
  _list_size=$(wc -c < "$_list_tmp" 2>/dev/null || echo 0)
  case "$_list_size" in
    ""|*[!0-9]*) rm -f "$_list_tmp"; echo "Unable to validate list size."; return 1 ;;
  esac
  if [ "$_list_size" -gt 10485760 ]; then
    rm -f "$_list_tmp"
    echo "List exceeds the 10 MiB safety limit."
    return 1
  fi
  if [ "$_list_kind" = own-blocked-names ]; then
    _list_own="$RUN_DIR/list.$$.own"
    if ! mv -f "$_list_tmp" "$_list_own" \
      || ! managed_config_input_is_trusted "$_list_target" \
      || ! blocklist_parts part=own "$_list_own" part=generated "$_list_target" > "$_list_tmp" \
      || ! subscription_file_within_limit "$_list_tmp" "$SUBSCRIPTION_FINAL_MAX_BYTES"; then
      rm -f "$_list_own" "$_list_tmp"
      echo "Failed to join the own rules with the subscriptions; the list was not changed."
      return 1
    fi
    rm -f "$_list_own"
  fi
  prepare_managed_input_for_proxy "$_list_tmp" || {
    rm -f "$_list_tmp"
    echo "Failed to set list permissions."
    return 1
  }
  _list_backup=
  if [ "$_list_commit_mode" = apply ] && [ "$_list_was_running" -eq 1 ]; then
    _list_backup=$(create_secure_config_temp ".list-backup.$_list_kind") || {
      rm -f "$_list_tmp"
      echo "Failed to preserve the current working list."
      return 1
    }
    _list_backup_identity=$(secure_config_temp_identity "$_list_backup") || {
      rm -f "$_list_tmp" "$_list_backup"
      return 1
    }
    if ! cat "$_list_target" > "$_list_backup" \
      || ! secure_config_temp_valid "$_list_backup" "$_list_backup_identity" 600 \
      || ! prepare_managed_input_for_proxy "$_list_backup"; then
      rm -f "$_list_tmp" "$_list_backup"
      echo "Failed to protect the current working list backup."
      return 1
    fi
  fi
  mv -f "$_list_tmp" "$_list_target" || {
    rm -f "$_list_tmp"
    [ -z "$_list_backup" ] || rm -f "$_list_backup"
    echo "Failed to install the list."
    return 1
  }
  if [ "$_list_commit_mode" = apply ] && [ "$_list_was_running" -eq 1 ]; then
    if restart_service >> "$CONTROL_LOG" 2>&1; then
      rm -f "$_list_backup"
      log_msg "$CONTROL_LOG" "Saved and applied $_list_kind list ($_list_size bytes)."
      echo "List saved and applied by a successful service restart."
      return 0
    fi
    _list_rollback_ok=0
    _list_restore_installed=0
    if [ -n "$_list_backup" ] \
      && mv -f "$_list_backup" "$_list_target"; then
      _list_restore_installed=1
      if start_service >> "$CONTROL_LOG" 2>&1; then
        _list_rollback_ok=1
      fi
    fi
    if [ "$_list_rollback_ok" -eq 1 ]; then
      log_msg "$CONTROL_LOG" \
        "Rejected $_list_kind list application; previous working list was restored."
      echo "List application failed; the previous working list was restored."
      return 1
    fi
    if [ "$_list_restore_installed" -eq 0 ] \
      && secure_config_temp_valid "$_list_backup" "$_list_backup_identity" \
        "$(managed_config_mode)"; then
      log_msg "$CONTROL_LOG" \
        "Rejected $_list_kind list application and rollback_failed; working list backup preserved at $_list_backup."
      echo "List application failed and rollback_failed; working list backup preserved at $_list_backup."
    elif [ "$_list_restore_installed" -eq 1 ]; then
      log_msg "$CONTROL_LOG" \
        "Rejected $_list_kind list application; previous canonical list was restored, but service restart rollback_failed."
      echo "List application failed; the previous canonical list was restored, but service restart rollback_failed."
    else
      log_msg "$CONTROL_LOG" \
        "Rejected $_list_kind list application and rollback_failed; recovery is required."
      echo "List application failed and rollback_failed; recovery is required."
    fi
    return 3
  fi
  log_msg "$CONTROL_LOG" "Saved $_list_kind list ($_list_size bytes)."
  if [ "$_list_commit_mode" = apply ]; then
    echo "List saved; the service is stopped, so changes will apply on the next start."
  else
    echo "List saved; changes are pending application."
  fi
}

cleanup_subscription_transaction() {
  rm -f "$_pairs_file" "$_download_file" "$_counts_file" "$_generated_file" \
    "$_user_file" "$_final_file"
}

# Convert one downloaded list to dnscrypt-proxy name rules on stdout. Hosts files,
# Adblock/AdGuard domain rules, plain domains and dnscrypt-proxy's own exact and
# wildcard rules are accepted. dnscrypt-proxy silently never matches a line in any
# other syntax, so such lines are counted instead of being passed through.
# $2 receives "<rules> <duplicates> <unsupported lines>".
#
# The list is read twice: the first pass collects Adblock exceptions. They only
# cancel rules for the same domain or its subdomains, because dnscrypt-proxy
# cannot exempt a subdomain from a blocked parent inside the blocklist.
normalize_subscription_list() {
  LC_ALL=C awk -v counts="$2" '
    function domain(name) {
      sub(/\.$/, "", name)
      if (length(name) > 253 || name !~ /^[a-z0-9_-]+(\.[a-z0-9_-]+)+$/ \
          || name !~ /\.[a-z0-9-]*[a-z][a-z0-9-]*$/) return ""
      return name
    }
    # "||name^" is a domain or a whole TLD. Sets the global "modifiers".
    function adblock_domain(rule,   at) {
      modifiers = ""
      at = index(rule, "$")
      if (at) { modifiers = substr(rule, at + 1); rule = substr(rule, 1, at - 1) }
      sub(/^\|\|/, "", rule)
      sub(/\^?\|?$/, "", rule)
      return rule ~ /^[a-z][a-z0-9-]+$/ ? rule : domain(rule)
    }
    # Is there an exception for the name or a parent of it? An important rule
    # yields to important exceptions only.
    function exempted(name, important,   at) {
      while (exceptions) {
        if ((name in allowed) && allowed[name] >= important) return 1
        at = index(name, ".")
        if (!at) return 0
        name = substr(name, at + 1)
      }
      return 0
    }
    function emit(rule, important) {
      if (rule in seen) { duplicates++; return }
      if (exempted(rule, important)) return
      seen[rule] = 1
      print rule
      rules++
    }
    {
      line = tolower($0)
      if (FNR == 1) sub(/^[^ -~]+/, "", line) # UTF-8 byte order mark
      gsub(/^[ \t]+|[ \t\r]+$/, "", line)
      if (line == "" || line ~ /^[#!]/ || line ~ /^\[.*\]$/) next
    }
    pass == 1 {
      if (line ~ /^@@\|\|/) {
        name = adblock_domain(substr(line, 3))
        if (name != "" && (modifiers == "" || modifiers == "important")) {
          if (!allowed[name]) allowed[name] = (modifiers == "important")
          exceptions = 1
        }
      } else if (line ~ /^\|\|.*\$badfilter$/) {
        name = adblock_domain(line)
        if (name != "" && modifiers == "badfilter") disabled[name] = 1
      }
      next
    }
    line ~ /^@@/ {
      name = adblock_domain(substr(line, 3))
      if (!(name in allowed)) unsupported++
      next
    }
    line ~ /^\|\|/ {
      name = adblock_domain(line)
      if (modifiers == "" && (name in disabled)) next
      if (name != "" && (modifiers == "" || modifiers == "important")) emit(name, modifiers == "important")
      else if (modifiers != "badfilter") unsupported++
      next
    }
    {
      sub(/[ \t]+#.*$/, "", line)
      fields = split(line, field, /[ \t]+/)
      if (fields > 1) {
        found = 0
        if (field[1] ~ /^(0\.0\.0\.0|127\.0\.0\.1|0|::|::0|::1|0:0:0:0:0:0:0:[01])$/) {
          for (i = 2; i <= fields; i++) {
            name = domain(field[i])
            if (name != "" && name != "localhost.localdomain") { emit(name); found = 1 }
          }
        }
        if (!found) unsupported++
        next
      }
      # "*.name" and ".name" are the same suffix rule as "name".
      name = line
      sub(/^\*?\./, "", name)
      if (domain(name) != "") emit(domain(name))
      else if (line ~ /^=/ && domain(substr(line, 2)) != "") emit(line)
      else if (line ~ /[*?[]/ && line ~ /[a-z0-9][a-z0-9]/ \
          && line ~ /^([a-z0-9_.*?-]|\[\^?[a-z0-9_-]+\])+$/) emit(line)
      else unsupported++
    }
    END {
      # The blocklist cannot release a name while it blocks a parent of it.
      for (name in allowed) {
        while (at = index(name, ".")) {
          name = substr(name, at + 1)
          if (name in seen) { unsupported++; break }
        }
      }
      print rules + 0, duplicates + 0, unsupported + 0 > counts
    }
  ' pass=1 "$1" pass=2 "$1"
}

subscription_file_within_limit() {
  _subs_size=$(wc -c < "$1") || return 1
  case "$_subs_size" in ""|*[!0-9]*) return 1 ;; esac
  [ "$_subs_size" -le "$2" ]
}

apply_subscriptions() {
  # Download all enabled subscription lists and merge into blocked-names.txt
  ensure_config || {
    echo "The live configuration inputs are unsafe; subscriptions were not applied."
    return 1
  }
  [ ! -f "$CONFIG_DIR/subscriptions.json" ] && { echo "No subscriptions configured."; return 0; }
  _subs_file="$CONFIG_DIR/subscriptions.json"
  _merged="$CONFIG_DIR/blocked-names.txt"
  _pairs_file="$RUN_DIR/subscription-pairs.$$"
  _download_file="$RUN_DIR/subscription-download.$$"
  _counts_file="$RUN_DIR/subscription-counts.$$"
  _generated_file="$RUN_DIR/subscription-generated.$$"
  _user_file="$RUN_DIR/subscription-user.$$"
  _final_file="$RUN_DIR/subscription-final.$$"
  _subs_was_running=0
  is_dnscrypt_running && _subs_was_running=1
  _subs_backup=$(create_secure_config_temp '.subscription-backup') || return 1
  _subs_backup_identity=$(secure_config_temp_identity "$_subs_backup") || {
    rm -f "$_subs_backup"
    return 1
  }
  if ! managed_config_input_is_trusted "$_merged" \
    || ! cat "$_merged" > "$_subs_backup" \
    || ! prepare_secure_config_temp_for_proxy "$_subs_backup" "$_subs_backup_identity"; then
    rm -f "$_subs_backup"
    return 1
  fi
  if ! subscriptions_json_to_pairs "$_subs_file" > "$_pairs_file"; then
    rm -f "$_subs_backup"
    rm -f "$_pairs_file" "$_download_file" "$_generated_file" \
      "$_user_file" "$_final_file"
    echo "Subscriptions do not match the strict URL/enabled schema."
    return 1
  fi
  _subs_enabled=$(awk -F '|' '$2=="true" { n++ } END { print n+0 }' "$_pairs_file")
  if [ "$_subs_enabled" -gt "$SUBSCRIPTION_MAX_ENABLED" ]; then
    cleanup_subscription_transaction
    rm -f "$_subs_backup"
    echo "Enabled subscription count exceeds the $SUBSCRIPTION_MAX_ENABLED limit; previous blocklist kept."
    return 1
  fi
  if ! printf '%s\n' "$SUBSCRIPTION_BEGIN" > "$_generated_file" \
    || ! printf '## Auto-generated from subscriptions on %s\n' "$(date +%Y-%m-%d)" >> "$_generated_file"; then
    cleanup_subscription_transaction
    rm -f "$_subs_backup"
    return 1
  fi
  _i=0
  _subs_total=0
  _subs_summary=
  _download_failed=0
  _download_reason="the download metadata could not be processed"
  while IFS='|' read -r _url _en; do
    [ "$_en" = "true" ] || continue
    [ -n "$_url" ] || continue
    case "$_url" in
      https://*) ;;
      *) _download_reason="subscription URLs must use HTTPS"; _download_failed=1; break ;;
    esac
    # Only allow URLs built from safe characters. The URL is quoted as well, so
    # it cannot become a downloader option or shell expression.
    case "$_url" in
      *[!a-zA-Z0-9:/._?=\&%~+#@,-]*) _download_reason="a subscription URL contains unsafe characters"; _download_failed=1; break ;;
    esac
    _i=$((_i + 1))
    if ! download_file "$_url" "$_download_file" || [ ! -s "$_download_file" ]; then
      _download_reason="subscription $_i could not be downloaded"
      _download_failed=1
      break
    fi
    _download_size=$(wc -c < "$_download_file" 2>/dev/null || echo 0)
    case "$_download_size" in
      ""|*[!0-9]*) _download_failed=1; break ;;
    esac
    _subs_total=$((_subs_total + _download_size))
    if [ "$_download_size" -gt "$SUBSCRIPTION_DOWNLOAD_MAX_BYTES" ] \
      || [ "$_subs_total" -gt "$SUBSCRIPTION_TOTAL_MAX_BYTES" ]; then
      _download_reason="subscription $_i exceeds the individual or cumulative download size limit"
      _download_failed=1
      break
    fi
    _subs_rules=0
    if ! printf '# subscription-%d: %s\n' "$_i" "$_url" >> "$_generated_file" \
      || ! normalize_subscription_list "$_download_file" "$_counts_file" >> "$_generated_file" \
      || ! read -r _subs_rules _subs_duplicates _subs_unsupported < "$_counts_file"; then
      _download_reason="subscription $_i could not be converted"
      _download_failed=1
      break
    fi
    if [ "$_subs_rules" -eq 0 ]; then
      _download_reason="subscription $_i has no usable rules (expected a hosts, Adblock domain or plain domain list)"
      _download_failed=1
      break
    fi
    if ! subscription_file_within_limit "$_generated_file" "$SUBSCRIPTION_GENERATED_MAX_BYTES"; then
      _download_reason="the converted subscriptions exceed the size limit"
      _download_failed=1
      break
    fi
    _subs_summary="${_subs_summary}Subscription $_i: $_subs_rules rules, $_subs_duplicates duplicates, $_subs_unsupported unsupported lines skipped.
"
  done < "$_pairs_file"
  rm -f "$_pairs_file" "$_download_file" "$_counts_file"

  if [ "$_download_failed" -ne 0 ]; then
    rm -f "$_subs_backup"
    rm -f "$_generated_file" "$_user_file" "$_final_file"
    log_msg "$CONTROL_LOG" "Subscriptions not applied: $_download_reason."
    echo "Failed to apply subscriptions; the previous blocklist was kept. Reason: $_download_reason."
    return 1
  fi
  if ! printf '%s\n' "$SUBSCRIPTION_END" >> "$_generated_file" \
    || ! subscription_file_within_limit "$_generated_file" "$SUBSCRIPTION_GENERATED_MAX_BYTES"; then
    cleanup_subscription_transaction
    rm -f "$_subs_backup"
    echo "Generated subscriptions exceed the size limit or could not be written; previous blocklist kept."
    return 1
  fi

  blocklist_parts part=own "$_subs_backup" 2>/dev/null > "$_user_file" || {
    cleanup_subscription_transaction
    rm -f "$_subs_backup"
    return 1
  }
  # Stage beside the canonical list so rename cannot become a cross-device copy.
  _final_file=$(create_secure_config_temp '.subscription-final') || {
    cleanup_subscription_transaction
    rm -f "$_subs_backup"
    return 1
  }
  _subs_final_identity=$(secure_config_temp_identity "$_final_file") || {
    cleanup_subscription_transaction
    rm -f "$_subs_backup"
    return 1
  }
  if ! (cat "$_user_file" && { [ ! -s "$_user_file" ] || printf '\n'; } \
        && cat "$_generated_file") > "$_final_file" \
    || ! subscription_file_within_limit "$_final_file" "$SUBSCRIPTION_FINAL_MAX_BYTES" \
    || ! prepare_secure_config_temp_for_proxy "$_final_file" "$_subs_final_identity" \
    || ! secure_config_temp_valid "$_final_file" "$_subs_final_identity" "$(managed_config_mode)" \
    || ! mv -f "$_final_file" "$_merged"; then
    rm -f "$_generated_file" "$_user_file" "$_final_file"
    rm -f "$_subs_backup"
    echo "Merged subscription blocklist exceeds the size limit or could not be installed."
    return 1
  fi
  rm -f "$_generated_file" "$_user_file"
  _count=$(awk '$0 !~ /^[[:space:]]*($|#)/ { count++ } END { print count + 0 }' "$_merged" 2>/dev/null)
  _count=${_count:-0}
  if [ "$_subs_was_running" -eq 1 ]; then
    if ! restart_service >> "$CONTROL_LOG" 2>&1; then
      log_msg "$CONTROL_LOG" "Subscriptions not applied: the service did not restart with the new blocklist."
      if secure_config_temp_valid "$_subs_backup" "$_subs_backup_identity" "$(managed_config_mode)" \
        && mv -f "$_subs_backup" "$_merged"; then
        if start_service >> "$CONTROL_LOG" 2>&1; then
          echo "Subscription application failed; previous blocklist and service restored."
          return 1
        fi
        log_msg "$CONTROL_LOG" "Subscription rollback_failed: previous canonical blocklist was restored; service recovery required."
        echo "Subscription rollback_failed: previous canonical blocklist was restored; service recovery required."
        return 3
      fi
      # Preserve an uninstalled trusted backup for manual recovery.
      log_msg "$CONTROL_LOG" "Subscription rollback_failed; recovery required. Backup: $_subs_backup"
      echo "Subscription rollback_failed; recovery required. Previous list backup: $_subs_backup"
      return 3
    fi
  fi
  rm -f "$_subs_backup"
  log_msg "$CONTROL_LOG" "Subscriptions applied: $_count active entries in blocked-names.txt"
  printf '%s' "$_subs_summary"
  echo "Subscriptions applied. Total entries: $_count"
}

# Prints the statistics of the query-log rows on stdin.
# $1: all or today. $2: the current day. $3: on, or why there are no rows.
# Official TSV fields: timestamp, client_ip, query_name, query_type,
# return_code, duration, server, relay. A query is blocked only when the
# return-code field is exactly REJECT or DROP.
summarize_query_log() {
  LC_ALL=C awk -F '\t' -v range="$1" -v day="$2" -v logging="$3" "$AWK_JSON_STRING"'
    function top(counts,   n, name, best, list) {
      for (n = 0; n < 5; n++) {
        best = ""
        for (name in counts) {
          if (best == "" || counts[name] > counts[best] \
              || (counts[name] == counts[best] && name < best)) best = name
        }
        if (best == "") break
        list = list (n ? "," : "") "{\"domain\":" quoted(best) ",\"count\":" counts[best] "}"
        delete counts[best]
      }
      return "[" list "]"
    }
    # Health checks and dnscrypt-proxy -resolve, which the module runs every
    # minute, are logged too. They come from this address and are not traffic.
    function own_check(name, time,   seconds) {
      if (name == "use-application-dns.net") return 1
      seconds = substr(time, 13, 2) * 3600 + substr(time, 16, 2) * 60 + substr(time, 19, 2)
      if (name == "resolver.dnscrypt.info") {
        resolving = 1
        began = seconds
        return 1
      }
      if (!resolving) return 0
      if ((seconds - began + 86400) % 86400 > 10) return resolving = 0
      return name == "dns.google" || name ~ /\.(in-addr|ip6)\.arpa$/ \
        || name == "nonexistent-zone.dnscrypt-test" || name == "dnssec-failed.org"
    }
    NF < 5 { next }
    $2 == "127.0.0.1" && own_check($3, $1) { next }
    range == "today" && substr($1, 2, 10) != day { next }
    {
      if (!total++) since = substr($1, 2, 19)
      if (!queries[$3]++) unique++
      hour = substr($1, 13, 2)
      hourly[hour]++
    }
    $5 == "REJECT" || $5 == "DROP" {
      blocked++
      refused[$3]++
      hourly_blocked[hour]++
    }
    END {
      for (i = 0; i < 24 && total; i++) {
        hour = sprintf("%02d", i)
        timeline = timeline (i ? "," : "") "{\"hour\":\"" hour "\",\"queries\":" hourly[hour] + 0 \
          ",\"blocked\":" hourly_blocked[hour] + 0 "}"
      }
      print "{\"range\":\"" range "\",\"day\":\"" day "\",\"logging\":\"" logging \
        "\",\"since\":" quoted(since) ",\"totalQueries\":" total + 0 \
        ",\"blockedCount\":" blocked + 0 \
        ",\"blockRate\":" sprintf("%.1f", total ? blocked * 100 / total : 0) \
        ",\"uniqueDomains\":" unique + 0 ",\"topDomains\":" top(queries) \
        ",\"topBlocked\":" top(refused) ",\"timeline\":[" timeline "]}"
    }
  '
}

# The full query logs that dnscrypt-proxy put aside, decompressed. It starts a new
# file at 10 MB, so they can hold the larger part of today. $1: query log.
# $2: only those put aside on this day.
archived_query_logs() {
  _archive_extension=
  case "${1##*/}" in *.*) _archive_extension=.${1##*.} ;; esac
  for _archive in "${1%"$_archive_extension"}-${2:-}"*T*"$_archive_extension"*; do
    case "$_archive" in
      # Until the compression ends, only the uncompressed file is complete.
      *.gz) [ ! -e "${_archive%.gz}" ] || continue ;;
    esac
    _archive_copy=$(snapshot_dnscrypt_data_log "$_archive" 2>/dev/null) || continue
    case "$_archive" in
      *.gz)
        if has_cmd gzip; then
          bounded_diagnostic_command 8 gzip -dc "$_archive_copy"
        else
          busybox_cmd gzip -dc "$_archive_copy"
        fi 2>/dev/null | tail -c 16777216
        ;;
      *) cat "$_archive_copy" ;;
    esac
    rm -f "$_archive_copy"
  done
}

query_stats() {
  _stats_range=${2:-all}
  _stats_today=$(date +%Y-%m-%d)
  case "$_stats_range" in
    all) _stats_day= ;;
    today) _stats_day=$_stats_today ;;
    *) echo '{"error":"invalid_range"}'; return 1 ;;
  esac
  ensure_config || { echo '{"error":"unsafe_configuration"}'; return 1; }
  if ! grep -q '^[[:space:]]*\[query_log\][[:space:]]*$' "$CONFIG_FILE" 2>/dev/null; then
    summarize_query_log "$_stats_range" "$_stats_today" off < /dev/null
    return
  fi
  _query_format=$(sed -n '/^[[:space:]]*\[query_log\][[:space:]]*$/,/^[[:space:]]*\[/p' "$CONFIG_FILE" 2>/dev/null \
    | sed -n "s/^[[:space:]]*format[[:space:]]*=[[:space:]]*['\"]\([^'\"]*\)['\"].*/\1/p" \
    | head -n 1)
  QUERY_LOG=$(query_log_path 2>/dev/null)
  if [ -z "$QUERY_LOG" ] || [ "${_query_format:-tsv}" != tsv ]; then
    log_msg "$CONTROL_LOG" "query-stats needs a TSV query log in ../data; configured format is ${_query_format:-tsv}."
    summarize_query_log "$_stats_range" "$_stats_today" unsupported < /dev/null
    return
  fi
  _query_snapshot=$(snapshot_dnscrypt_data_log "$QUERY_LOG" 2>/dev/null) || {
    echo '{"error":"unsafe_query_log"}'
    return 1
  }
  { archived_query_logs "$QUERY_LOG" "$_stats_day"; cat "$_query_snapshot"; } \
    | summarize_query_log "$_stats_range" "$_stats_today" on
  _stats_status=$?
  rm -f "$_query_snapshot"
  return "$_stats_status"
}

# Generate a random DNS label made only of [a-z0-9-] characters.
random_label() {
  _r=""
  if [ -r /dev/urandom ]; then
    _r=$(LC_ALL=C tr -dc 'a-z0-9' < /dev/urandom 2>/dev/null | dd bs=1 count=12 2>/dev/null)
  fi
  if [ -z "$_r" ]; then
    _r=$(printf '%s%s' "$$" "$(date +%s 2>/dev/null || echo 0)" | tr -dc 'a-z0-9')
  fi
  printf 'leaktest-%s' "$_r"
}

# Trigger a resolution over the system DNS path (subject to iptables redirection)
# so it mimics an ordinary app query rather than talking to dnscrypt directly.
resolve_via_system() {
  if has_cmd nslookup; then
    bounded_diagnostic_command 8 nslookup "$1" >/dev/null 2>&1 || true
  elif has_cmd ping; then
    bounded_diagnostic_command 8 ping -c 1 -W 2 "$1" >/dev/null 2>&1 || true
  elif has_cmd getent; then
    bounded_diagnostic_command 8 getent hosts "$1" >/dev/null 2>&1 || true
  fi
  return 0
}

leak_test() {
  _leak_mode=$(get_dns_mode 2>/dev/null) || {
    echo '{"status":"error","reason":"invalid_dns_mode"}'
    return 0
  }
  if [ "$_leak_mode" = "upstream_only" ]; then
    echo '{"status":"not_applicable","reason":"upstream_only_has_no_global_dns_capture"}'
    return 0
  fi
  ensure_config || {
    echo '{"status":"error","reason":"unsafe_configuration"}'
    return 0
  }
  # Query log must be enabled for the comparison to work.
  if ! grep -q '^[[:space:]]*\[query_log\]' "$CONFIG_FILE" 2>/dev/null; then
    echo '{"status":"error","reason":"query_log_disabled"}'
    return 0
  fi
  _qlog=$(query_log_path 2>/dev/null || true)
  [ -n "$_qlog" ] || {
    echo '{"status":"error","reason":"query_log_path_missing"}'
    return 0
  }
  if { [ -e "$_qlog" ] || [ -L "$_qlog" ]; } && ! log_file_is_safe_for_read "$_qlog"; then
    echo '{"status":"error","reason":"unsafe_query_log"}'
    return 0
  fi
  # nx.log captures NXDOMAIN responses; random subdomains resolve to NXDOMAIN, so
  # searching both logs avoids a false "leaking" verdict.
  _nxlog=""
  if grep -q '^[[:space:]]*\[nx_log\][[:space:]]*$' "$CONFIG_FILE" 2>/dev/null; then
    _nxlog=$(nx_log_path 2>/dev/null || true)
    if [ -n "$_nxlog" ] && { [ -e "$_nxlog" ] || [ -L "$_nxlog" ]; } \
      && ! log_file_is_safe_for_read "$_nxlog"; then
      echo '{"status":"error","reason":"unsafe_nx_log"}'
      return 0
    fi
  fi

  _domains=""
  _i=0
  while [ "$_i" -lt 4 ]; do
    _label=$(random_label)
    case "$_label" in
      *[!a-z0-9-]*) continue ;;
    esac
    _domain="${_label}.example.com"
    _domains="$_domains $_domain"
    resolve_via_system "$_domain"
    _i=$((_i + 1))
  done

  # Give dnscrypt-proxy a moment to flush the query log.
  sleep 2

  _qlog_snapshot=$(snapshot_dnscrypt_data_log "$_qlog" 2>/dev/null) || {
    echo '{"status":"error","reason":"unsafe_query_log"}'
    return 0
  }
  _nxlog_snapshot=""
  if [ -n "$_nxlog" ]; then
    _nxlog_snapshot=$(snapshot_dnscrypt_data_log "$_nxlog" 2>/dev/null) || {
      rm -f "$_qlog_snapshot"
      echo '{"status":"error","reason":"unsafe_nx_log"}'
      return 0
    }
  fi

  _matched=0
  _json_domains=""
  _first=1
  for _d in $_domains; do
    _hit=0
    if grep -qF "$_d" "$_qlog_snapshot" 2>/dev/null; then
      _hit=1
    elif [ -n "$_nxlog_snapshot" ] && grep -qF "$_d" "$_nxlog_snapshot" 2>/dev/null; then
      _hit=1
    fi
    [ "$_hit" -eq 1 ] && _matched=$((_matched + 1))
    [ $_first -eq 0 ] && _json_domains="$_json_domains,"
    _json_domains="$_json_domains\"$_d\""
    _first=0
  done
  rm -f "$_qlog_snapshot"
  [ -z "$_nxlog_snapshot" ] || rm -f "$_nxlog_snapshot"

  if [ "$_matched" -eq 4 ]; then
    _status="protected"
  elif [ "$_matched" -eq 0 ]; then
    _status="leaking"
  else
    _status="partial"
  fi
  printf '{"status":"%s","tested":4,"matched":%d,"domains":[%s]}\n' \
    "$_status" "$_matched" "$_json_domains"
}

if [ -e "$IMPORT_TRANSACTION_FILE" ] || [ -L "$IMPORT_TRANSACTION_FILE" ]; then
  acquire_action_control_lock
  _recovery_lock_status=$?
  case "$_recovery_lock_status" in
    0) ;;
    2)
      echo "Another dnscrypt-proxy control operation is recovering configuration."
      exit 2
      ;;
    *)
      echo "Failed to lock interrupted configuration recovery."
      exit 1
      ;;
  esac
  if ! recover_import_generation; then
    echo "An interrupted configuration import could not be recovered safely."
    exit 1
  fi
  # The updater deliberately takes the control lock only for its short commit
  # phase. Do not retain this recovery-only lock across its network/check phase.
  case "$ACTION" in
    update|check-update|auto-update)
      exec 8>&-
      CONTROL_LOCK_ACQUIRED=0
      ;;
  esac
fi

case "$ACTION" in
  start|stop|restart|apply-iptables|remove-iptables|set-dns-mode|get-config|save-config-b64|set-resolvers|quick-mode|import-config-b64|save-list-b64|save-subscriptions-b64|apply-subscriptions)
    acquire_action_control_lock
    _control_lock_status=$?
    case "$_control_lock_status" in
      0) ;;
      2)
        echo "Another dnscrypt-proxy control operation is running."
        exit 2
        ;;
      *)
        if [ "${DNSCRYPT_CONTROL_LOCK_HELD:-0}" = "1" ]; then
          echo "The inherited dnscrypt-proxy control lock is invalid."
        else
          echo "Failed to acquire the dnscrypt-proxy control lock."
        fi
        exit 1
        ;;
    esac
    ;;
esac

case "$ACTION" in
  start) start_service ;;
  stop) stop_service ;;
  shutdown-stop) shutdown_stop_service ;;
  restart) restart_service ;;
  status) print_status ;;
  health) protection_health ;;
  apply-iptables) apply_selected_policy ;;
  remove-iptables) remove_iptables ;;
  get-dns-mode) get_dns_mode ;;
  set-dns-mode) set_dns_mode "$@" ;;
  service-state) service_state ;;
  probe-upstream) probe_upstream ;;
  check-ipv6-dns) check_ipv6_dns ;;
  update) sh "$MODDIR/scripts/update-dnscrypt.sh" force ;;
  check-update) sh "$MODDIR/scripts/update-dnscrypt.sh" check ;;
  auto-update) sh "$MODDIR/scripts/update-dnscrypt.sh" auto ;;
  get-config)
    ensure_config || {
      echo "The live configuration inputs are unsafe."
      exit 1
    }
    cat "$CONFIG_FILE"
    ;;
  save-config-b64) save_config_b64 "$@" ;;
  logs) show_logs "$@" ;;
  query-stats) query_stats "$@" ;;
  dns-test) dns_test "$@" ;;
  leak-test) leak_test ;;
  list-resolvers) list_resolvers ;;
  set-resolvers) set_resolvers "$@" ;;
  ping-resolver) ping_resolver "$@" ;;
  ping-all) ping_all_resolvers ;;
  protocol-status) protocol_status ;;
  quick-mode) quick_mode "$@" ;;
  get-mode) get_current_mode ;;
  export-config) export_config ;;
  import-config-b64) import_config_b64 "$@" ;;
  get-subscriptions) get_subscriptions ;;
  list-summary) list_summary ;;
  get-list) get_list "$@" ;;
  save-list-b64) save_list_b64 "$@" ;;
  save-subscriptions-b64) save_subscriptions_b64 "$@" ;;
  apply-subscriptions) apply_subscriptions ;;
  *)
    echo "Usage: $0 {start|stop|shutdown-stop|restart|status|health|service-state|probe-upstream|check-ipv6-dns|apply-iptables|remove-iptables|get-dns-mode|set-dns-mode|update|check-update|auto-update|get-config|save-config-b64|list-summary|get-list|save-list-b64|logs|query-stats|dns-test|leak-test|list-resolvers|set-resolvers|ping-resolver|ping-all|protocol-status|quick-mode|get-mode|export-config|import-config-b64|get-subscriptions|save-subscriptions-b64|apply-subscriptions}"
    exit 1
    ;;
esac

#!/bin/sh
# SPDX-FileCopyrightText: 2026 Night114514
# SPDX-License-Identifier: AGPL-3.0-or-later
set -u

TEST_DIR=$(CDPATH='' cd "${0%/*}" 2>/dev/null && pwd)
ROOT_DIR=$(CDPATH='' cd "$TEST_DIR/.." 2>/dev/null && pwd)
MOCK_SOURCE_DIR="$TEST_DIR/mocks"
HOST_PATH=$PATH

find_host_tool() {
  tool_name=$1
  old_ifs=$IFS
  IFS=:
  for tool_dir in $HOST_PATH; do
    [ -n "$tool_dir" ] || tool_dir=.
    if [ -f "$tool_dir/$tool_name" ] && [ -x "$tool_dir/$tool_name" ]; then
      printf '%s\n' "$tool_dir/$tool_name"
      IFS=$old_ifs
      return 0
    fi
    # Git for Windows resolves commands through PATHEXT, while POSIX test -f
    # still needs the physical .exe suffix. Keeping this fallback here makes
    # the same fixture runnable locally without changing Linux CI behavior.
    if [ -f "$tool_dir/$tool_name.exe" ] && [ -x "$tool_dir/$tool_name.exe" ]; then
      printf '%s\n' "$tool_dir/$tool_name.exe"
      IFS=$old_ifs
      return 0
    fi
  done
  IFS=$old_ifs
  return 1
}

HOST_SH=$(find_host_tool sh 2>/dev/null || true)
HOST_DASH=$(find_host_tool dash 2>/dev/null || true)
HOST_MKSH=$(find_host_tool mksh 2>/dev/null || true)
HOST_BUSYBOX=$(find_host_tool busybox 2>/dev/null || true)
HOST_ENV=$(find_host_tool env 2>/dev/null || true)
HOST_BASE64=$(find_host_tool base64 2>/dev/null || true)
HOST_CP=$(find_host_tool cp 2>/dev/null || true)
HOST_MV=$(find_host_tool mv 2>/dev/null || true)
HOST_NODE=$(find_host_tool node 2>/dev/null || true)
HOST_TOUCH=$(find_host_tool touch 2>/dev/null || true)
HOST_TR=$(find_host_tool tr 2>/dev/null || true)
HOST_READLINK=$(find_host_tool readlink 2>/dev/null || true)
HOST_SLEEP=$(find_host_tool sleep 2>/dev/null || true)
HOST_CMP=$(find_host_tool cmp 2>/dev/null || true)
HOST_MKTEMP=$(find_host_tool mktemp 2>/dev/null || true)
HOST_KILL=$(find_host_tool kill 2>/dev/null || true)
HOST_STAT=$(find_host_tool stat 2>/dev/null || true)
HOST_CHMOD=$(find_host_tool chmod 2>/dev/null || true)
HOST_FLOCK=$(find_host_tool flock 2>/dev/null || true)
TEST_SHELL_KIND=${TEST_SHELL_KIND:-sh}

for required_tool in "$HOST_ENV" "$HOST_BASE64" "$HOST_CP" "$HOST_MV" "$HOST_NODE" "$HOST_TOUCH" "$HOST_TR" "$HOST_READLINK" "$HOST_SLEEP" "$HOST_CMP" "$HOST_MKTEMP" "$HOST_KILL" "$HOST_STAT" "$HOST_CHMOD" "$HOST_FLOCK"; do
  [ -n "$required_tool" ] || {
    echo "A required host test tool is missing." >&2
    exit 2
  }
done

case "$TEST_SHELL_KIND" in
  sh)
    [ -n "$HOST_SH" ] || { echo "sh is required" >&2; exit 2; }
    ;;
  dash)
    [ -n "$HOST_DASH" ] || { echo "dash is required" >&2; exit 2; }
    ;;
  mksh)
    [ -n "$HOST_MKSH" ] || { echo "mksh is required" >&2; exit 2; }
    ;;
  busybox-ash)
    [ -n "$HOST_BUSYBOX" ] || { echo "busybox is required" >&2; exit 2; }
    ;;
  *)
    echo "Unknown TEST_SHELL_KIND: $TEST_SHELL_KIND" >&2
    exit 2
    ;;
esac

PASS_COUNT=0
FAIL_COUNT=0
CURRENT_CASE_DIR=

fail() {
  printf '    %s\n' "$*" >&2
  return 1
}

assert_eq() {
  ASSERT_EXPECTED=$1
  ASSERT_ACTUAL=$2
  ASSERT_MESSAGE=$3
  [ "$ASSERT_EXPECTED" = "$ASSERT_ACTUAL" ] ||
    fail "$ASSERT_MESSAGE (expected '$ASSERT_EXPECTED', got '$ASSERT_ACTUAL')"
}

assert_contains() {
  ASSERT_TEXT=$1
  ASSERT_NEEDLE=$2
  ASSERT_MESSAGE=$3
  case "$ASSERT_TEXT" in
    *"$ASSERT_NEEDLE"*) return 0 ;;
    *) fail "$ASSERT_MESSAGE (missing '$ASSERT_NEEDLE')" ;;
  esac
}

assert_file_contains() {
  grep -F "$2" "$1" >/dev/null 2>&1 || fail "$3 (missing '$2' in '$1')"
}

assert_file_not_contains() {
  if grep -F "$2" "$1" >/dev/null 2>&1; then
    fail "$3 (unexpected '$2' in '$1')"
  fi
}

assert_file_not_exact_line() {
  if grep -Fx "$2" "$1" >/dev/null 2>&1; then
    fail "$3 (unexpected exact line '$2' in '$1')"
  fi
}

assert_file_empty() {
  [ -f "$1" ] || return 1
  [ ! -s "$1" ] || fail "$2 ('$1' is not empty)"
}

assert_not_exists() {
  if [ -e "$1" ] || [ -L "$1" ]; then
    fail "$2"
  fi
}

link_host_tool() {
  link_name=$1
  link_source=$(find_host_tool "$link_name" 2>/dev/null || true)
  [ -n "$link_source" ] || return 1
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$link_source" > "$TOOL_BIN/$link_name"
  chmod 0755 "$TOOL_BIN/$link_name"
}

install_mock() {
  source_name=$1
  target_name=$2
  sed 's/\r$//' "$MOCK_SOURCE_DIR/$source_name" > "$TOOL_BIN/$target_name"
  chmod 0755 "$TOOL_BIN/$target_name"
}

# Shortens every wait to 100 ms. It must not return at once: the scripts count
# their attempts, so an instant sleep turns a limit of several seconds into a few
# milliseconds and fails whenever a process starts slowly.
install_short_sleep() {
  printf '#!/bin/sh\nexec "%s" 0.1\n' "$HOST_SLEEP" > "$TOOL_BIN/sleep"
  chmod 0755 "$TOOL_BIN/sleep"
}

setup_fixture() {
  unset MOCK_DAEMON_LIVE_COUNT
  PROTOCOL_COUNT_DAEMON=0
  unset MOCK_QUERY_BAD_PATH MOCK_QUERY_BAD_ATTR MOCK_QUERY_UPTIME_AFTER MOCK_QUERY_CLOCK_AFTER
  unset MOCK_QUERY_CLOCK_FILE MOCK_TIMEOUT_DISCOVERY ASH_STANDALONE
  unset MOCK_QUERY_SECONDS_ONLY
  unset MOCK_DAEMON_REJECT_BLOCKED_ON_START
  unset DNSCRYPT_CONFIG_CHECK_TIMEOUT_SECONDS DNSCRYPT_CONFIG_CHECK_KILL_COMMAND
  unset DNSCRYPT_RUNTIME_ROOT DNSCRYPT_RUNTIME_TEST_MODE
  CURRENT_CASE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/dnscrypt-control-test.XXXXXX") || return 1
  MODULE_DIR="$CURRENT_CASE_DIR/module"
  TOOL_BIN="$CURRENT_CASE_DIR/bin"
  MOCK_QUERY_TOOL_ROOT=$TOOL_BIN
  export MOCK_QUERY_TOOL_ROOT
  MOCK_CALL_LOG="$CURRENT_CASE_DIR/calls.log"
  MOCK_FIREWALL_STATE="$CURRENT_CASE_DIR/firewall-state"
  MOCK_SUBSCRIPTION_PAYLOAD="$CURRENT_CASE_DIR/subscription-payload.txt"
  MOCK_NX_LOG=
  MOCK_NSLOOKUP_STATUS=0
  MOCK_DOWNLOAD_MODE=success
  MOCK_MV_MODE=success
  MOCK_INSTALL_TARGET=
  MOCK_MV_FAIL_MATCH_COUNT=0
  MOCK_MV_MATCH_COUNT_FILE="$CURRENT_CASE_DIR/mv-match-count"
  MOCK_FLOCK_FAILURES=0
  MOCK_FLOCK_STATE="$CURRENT_CASE_DIR/flock-state"
  MOCK_MANAGED_FIREWALL_POLICY=absent
  MOCK_FOREIGN_IPV6_REJECTS=absent
  MOCK_XTABLES_LOCK=free
  MOCK_PRIVATE_DNS_MODE=opportunistic
  MOCK_PRIVATE_DNS_SPECIFIER=null
  MOCK_PRIVATE_DNS_MODE_FILE="$CURRENT_CASE_DIR/private-dns-mode"
  MOCK_PRIVATE_DNS_SPECIFIER_FILE="$CURRENT_CASE_DIR/private-dns-specifier"
  MOCK_SETTINGS_FAIL_MODE_PUT=0
  MOCK_SETTINGS_FAIL_MODE_PUT_VALUE=
  MOCK_DAEMON_REJECT_FAMILY_ON_START=0
  MOCK_DAEMON_PROBE_MODE=success
  MOCK_DAEMON_REQUIRE_CHECK_CONFIG_DIR=0
  MOCK_DAEMON_REQUIRE_SU=0
  MOCK_DAEMON_REQUIRE_IMPORTED_ALLOWED=
  MOCK_DAEMON_REJECT_ALLOWED_ON_START=
  MOCK_DAEMON_REPLACE_CHECK_STAGE_TARGET=
  MOCK_DAEMON_START_MODE=success
  MOCK_LOCAL_HANDLER_MODE=success
  MOCK_STAT_UNTRUSTED_PATH=
  MOCK_STAT_UNTRUSTED_UID=3003
  MOCK_MKTEMP_MODE=normal
  MOCK_MKTEMP_SYMLINK_TARGET=
  MOCK_KILL_MODE=normal
  MOCK_FIREWALL_STATEFUL=0
  MOCK_MANAGED_FIREWALL_POLICY_FILE="$CURRENT_CASE_DIR/managed-firewall-policy"
  MOCK_RUNTIME_SOURCE_ROOT="$MODULE_DIR"
  MOCK_RUNTIME_PARENT=
  MOCK_RUNTIME_ROOT="$MODULE_DIR"
  MOCK_RUNTIME_PARENT_UID=0
  MOCK_RUNTIME_PARENT_GID=0
  MOCK_RUNTIME_PARENT_MODE=755
  MOCK_CHMOD_STATE="$CURRENT_CASE_DIR/chmod.state"
  MOCK_CHOWN_STATE="$CURRENT_CASE_DIR/chown.state"
  MOCK_CHMOD_SHUTDOWN_PATH=
  DNSCRYPT_RUNTIME_TEST_MODE=1
  DNSCRYPT_PROC_ROOT="$CURRENT_CASE_DIR/proc"
  DNSCRYPT_PROC_SYS_ROOT="$CURRENT_CASE_DIR/proc-sys"
  DNSCRYPT_SERVICE_D_DIR="$CURRENT_CASE_DIR/service.d"
  BUSYBOX_PRELUDE="$MODULE_DIR/scripts/busybox-prelude.sh"
  BUSYBOX_CONTROL_SCRIPT="$MODULE_DIR/scripts/dnscrypt-control-busybox.sh"

  mkdir -p "$MODULE_DIR/scripts" "$MODULE_DIR/bin" "$MODULE_DIR/config" \
    "$MODULE_DIR/data" \
    "$MODULE_DIR/state" "$MODULE_DIR/run" "$MODULE_DIR/logs" "$MODULE_DIR/tmp" \
    "$DNSCRYPT_PROC_ROOT" \
    "$DNSCRYPT_PROC_SYS_ROOT/kernel/random" \
    "$DNSCRYPT_PROC_SYS_ROOT/net/ipv4/conf/all" \
    "$TOOL_BIN" "$MOCK_FIREWALL_STATE"
  printf '%s\n' 'fixture-boot-id' > "$DNSCRYPT_PROC_SYS_ROOT/kernel/random/boot_id"
  printf '%s\n' '0' > "$DNSCRYPT_PROC_SYS_ROOT/net/ipv4/conf/all/route_localnet"
  sed 's/\r$//' "$ROOT_DIR/scripts/common.sh" > "$MODULE_DIR/scripts/common.sh"
  sed 's/\r$//' "$ROOT_DIR/scripts/dnscrypt-control.sh" > "$MODULE_DIR/scripts/dnscrypt-control.sh"
  sed 's/\r$//' "$ROOT_DIR/scripts/watchdog.sh" > "$MODULE_DIR/scripts/watchdog.sh"
  sed 's/\r$//' "$ROOT_DIR/scripts/private-dns-guard.sh" > "$MODULE_DIR/scripts/private-dns-guard.sh"
  sed 's/\r$//' "$ROOT_DIR/config/dnscrypt-proxy.toml" > "$MODULE_DIR/config/dnscrypt-proxy.toml"
  chmod 0700 "$MODULE_DIR/config"
  chmod 0700 "$MODULE_DIR/data"
  chmod 0700 "$MODULE_DIR/state"
  chmod 0700 "$MODULE_DIR/run" "$MODULE_DIR/logs" "$MODULE_DIR/tmp"
  chmod 0600 "$MODULE_DIR/config/dnscrypt-proxy.toml"
  sed 's/\r$//' "$MOCK_SOURCE_DIR/busybox-ash-prelude" > "$BUSYBOX_PRELUDE"
  cp "$BUSYBOX_PRELUDE" "$BUSYBOX_CONTROL_SCRIPT"
  sed '1d; s/\r$//' "$ROOT_DIR/scripts/dnscrypt-control.sh" >> "$BUSYBOX_CONTROL_SCRIPT"
  : > "$MOCK_CALL_LOG"
  : > "$MOCK_SUBSCRIPTION_PAYLOAD"
  : > "$MOCK_CHMOD_STATE"
  : > "$MOCK_CHOWN_STATE"
  printf '%s\n' "$MOCK_PRIVATE_DNS_MODE" > "$MOCK_PRIVATE_DNS_MODE_FILE"
  printf '%s\n' "$MOCK_PRIVATE_DNS_SPECIFIER" > "$MOCK_PRIVATE_DNS_SPECIFIER_FILE"
  printf '%s\n' "$MOCK_MANAGED_FIREWALL_POLICY" > "$MOCK_MANAGED_FIREWALL_POLICY_FILE"
  for list_file in allowed-names.txt blocked-names.txt allowed-ips.txt blocked-ips.txt; do
    : > "$MODULE_DIR/config/$list_file"
    chmod 0600 "$MODULE_DIR/config/$list_file"
  done

  for fixture_tool in printf awk cat chgrp chmod cmp cp date dd grep head ln ls mkdir rm sed sh sort stat tail tr uniq wc; do
    link_host_tool "$fixture_tool" || return 1
  done
  install_mock mv mv
  install_mock mktemp mktemp
  install_mock kill kill
  install_mock dnscrypt-control-stat stat
  install_mock dnscrypt-control-chmod chmod
  install_mock dnscrypt-control-chown chown
  install_short_sleep
  install_mock dnscrypt-control-busybox busybox-mock
  cp "$TOOL_BIN/busybox-mock" "$TOOL_BIN/busybox"
  install_mock dnscrypt-control-nslookup nslookup
  install_mock dnscrypt-control-firewall iptables
  install_mock dnscrypt-control-firewall ip6tables
  install_mock dnscrypt-control-readlink readlink
  install_mock dnscrypt-control-settings settings
  install_mock dnscrypt-control-sysctl sysctl
  install_mock dnscrypt-control-su su

  MOCK_HOST_BASE64=$HOST_BASE64
  MOCK_HOST_CP=$HOST_CP
  MOCK_REAL_MV=$HOST_MV
  MOCK_HOST_READLINK=$HOST_READLINK
  MOCK_HOST_SLEEP=$HOST_SLEEP
  MOCK_HOST_MKTEMP=$HOST_MKTEMP
  MOCK_HOST_KILL=$HOST_KILL
  MOCK_HOST_STAT=$HOST_STAT
  MOCK_HOST_CHMOD=$HOST_CHMOD
  MOCK_HOST_SH=$HOST_SH
  DNSCRYPT_RUNTIME_ROOT=$MODULE_DIR
  export MOCK_HOST_BASE64 MOCK_HOST_CP MOCK_CALL_LOG MOCK_FIREWALL_STATE
  export MOCK_SUBSCRIPTION_PAYLOAD MOCK_NX_LOG MOCK_NSLOOKUP_STATUS MOCK_DOWNLOAD_MODE
  export MOCK_REAL_MV MOCK_MV_MODE MOCK_INSTALL_TARGET
  export MOCK_MV_FAIL_MATCH_COUNT MOCK_MV_MATCH_COUNT_FILE
  export MOCK_HOST_READLINK MOCK_HOST_MKTEMP MOCK_MKTEMP_MODE MOCK_MKTEMP_SYMLINK_TARGET
  export MOCK_HOST_KILL MOCK_KILL_MODE
  export MOCK_HOST_STAT MOCK_HOST_CHMOD MOCK_STAT_UNTRUSTED_PATH MOCK_STAT_UNTRUSTED_UID
  export MOCK_HOST_SLEEP MOCK_HOST_SH MODULE_DIR
  export MOCK_FLOCK_FAILURES MOCK_FLOCK_STATE
  export MOCK_MANAGED_FIREWALL_POLICY MOCK_FOREIGN_IPV6_REJECTS MOCK_FIREWALL_STATEFUL
  export MOCK_MANAGED_FIREWALL_POLICY_FILE MOCK_XTABLES_LOCK
  export MOCK_PRIVATE_DNS_MODE MOCK_PRIVATE_DNS_SPECIFIER MOCK_SETTINGS_FAIL_MODE_PUT
  export MOCK_SETTINGS_FAIL_MODE_PUT_VALUE
  export MOCK_PRIVATE_DNS_MODE_FILE MOCK_PRIVATE_DNS_SPECIFIER_FILE
  export MOCK_DAEMON_REJECT_FAMILY_ON_START MOCK_DAEMON_PROBE_MODE
  export MOCK_DAEMON_REQUIRE_CHECK_CONFIG_DIR MOCK_DAEMON_REQUIRE_SU
  export MOCK_DAEMON_REQUIRE_IMPORTED_ALLOWED MOCK_DAEMON_REJECT_ALLOWED_ON_START
  export MOCK_DAEMON_REPLACE_CHECK_STAGE_TARGET
  export MOCK_DAEMON_START_MODE
  export MOCK_LOCAL_HANDLER_MODE
  export MOCK_RUNTIME_SOURCE_ROOT MOCK_RUNTIME_PARENT MOCK_RUNTIME_ROOT
  export MOCK_RUNTIME_PARENT_UID MOCK_RUNTIME_PARENT_GID MOCK_RUNTIME_PARENT_MODE
  export MOCK_CHMOD_STATE MOCK_CHOWN_STATE MOCK_CHMOD_SHUTDOWN_PATH
  export DNSCRYPT_RUNTIME_ROOT DNSCRYPT_RUNTIME_TEST_MODE
  export DNSCRYPT_PROC_ROOT DNSCRYPT_PROC_SYS_ROOT DNSCRYPT_SERVICE_D_DIR
}

cleanup_fixture() {
  [ -n "$CURRENT_CASE_DIR" ] || return 0
  if [ "${PROTOCOL_COUNT_DAEMON:-0}" = 1 ]; then
    run_control stop >/dev/null 2>&1 || true
  fi
  chmod -R u+rwX "$CURRENT_CASE_DIR" >/dev/null 2>&1 || true
  rm -rf "$CURRENT_CASE_DIR"
  CURRENT_CASE_DIR=
}

trap 'cleanup_fixture' 0 HUP INT TERM

run_control() {
  case "$TEST_SHELL_KIND" in
    sh)
      "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_SH" \
        "$MODULE_DIR/scripts/dnscrypt-control.sh" "$@"
      ;;
    dash)
      "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_DASH" \
        "$MODULE_DIR/scripts/dnscrypt-control.sh" "$@"
      ;;
    mksh)
      "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_MKSH" \
        "$MODULE_DIR/scripts/dnscrypt-control.sh" "$@"
      ;;
    busybox-ash)
      "$HOST_ENV" PATH="$TOOL_BIN" MOCK_COMMAND_DIR="$TOOL_BIN" \
        "$HOST_BUSYBOX" ash "$BUSYBOX_CONTROL_SCRIPT" "$@"
      ;;
  esac
}

host_b64_file() {
  "$HOST_BASE64" "$1" | "$HOST_TR" -d '\r\n'
}

host_b64_text() {
  printf '%s' "$1" | "$HOST_BASE64" | "$HOST_TR" -d '\r\n'
}

backup_count() {
  count=0
  for backup_path in \
    "$MODULE_DIR/config/dnscrypt-proxy.toml".*.bak \
    "$MODULE_DIR/config/dnscrypt-proxy.toml".bak.*
  do
    [ -f "$backup_path" ] || continue
    count=$((count + 1))
  done
  printf '%s\n' "$count"
}

test_backup_pruning_combines_both_name_families() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  config_file="$MODULE_DIR/config/dnscrypt-proxy.toml"
  backup_1="$config_file.20260101010101.bak"
  backup_2="$config_file.bak.20260101010102"
  backup_3="$config_file.20260101010103.bak"
  backup_4="$config_file.bak.20260101010104"
  backup_5="$config_file.20260101010105.bak"
  backup_6="$config_file.bak.20260101010106"
  backup_7="$config_file.20260101010107.bak"

  printf 'one\n' > "$backup_1"
  printf 'two\n' > "$backup_2"
  printf 'three\n' > "$backup_3"
  printf 'four\n' > "$backup_4"
  printf 'five\n' > "$backup_5"
  printf 'six\n' > "$backup_6"
  printf 'seven\n' > "$backup_7"
  "$HOST_TOUCH" -t 202601010101.01 "$backup_1"
  "$HOST_TOUCH" -t 202601010101.02 "$backup_2"
  "$HOST_TOUCH" -t 202601010101.03 "$backup_3"
  "$HOST_TOUCH" -t 202601010101.04 "$backup_4"
  "$HOST_TOUCH" -t 202601010101.05 "$backup_5"
  "$HOST_TOUCH" -t 202601010101.06 "$backup_6"
  "$HOST_TOUCH" -t 202601010101.07 "$backup_7"

  payload=$(host_b64_file "$config_file") || return 1
  output=$(run_control save-config-b64 "$payload" 2>&1)
  status=$?
  assert_eq 0 "$status" "saving a valid config failed: $output" || return 1
  assert_eq 5 "$(backup_count)" "backup pruning did not keep exactly five files" || return 1
  [ ! -e "$backup_1" ] || return 1
  [ ! -e "$backup_2" ] || return 1
  [ ! -e "$backup_3" ] || return 1
  [ -e "$backup_7" ] || return 1
}

test_resolver_whitespace_and_empty_elements() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  output=$(run_control set-resolvers '  cloudflare  ,   quad9-dnscrypt-ip4-filter-pri  ' 2>&1)
  status=$?
  assert_eq 0 "$status" "resolver whitespace normalization failed: $output" || return 1
  assert_file_contains "$MODULE_DIR/config/dnscrypt-proxy.toml" \
    "server_names = ['cloudflare', 'quad9-dnscrypt-ip4-filter-pri']" \
    "normalized resolver list was not written" || return 1

  before=$(cat "$MODULE_DIR/config/dnscrypt-proxy.toml")
  for invalid_list in ',cloudflare' 'cloudflare,' 'cloudflare,,quad9' 'cloudflare, bad resolver'; do
    output=$(run_control set-resolvers "$invalid_list" 2>&1)
    status=$?
    [ "$status" -ne 0 ] || fail "invalid resolver list was accepted: $invalid_list" || return 1
  done
  after=$(cat "$MODULE_DIR/config/dnscrypt-proxy.toml")
  assert_eq "$before" "$after" "invalid resolver input changed the configuration"
}

test_busybox_base64_fallback_and_empty_import() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  subscriptions_b64=$(host_b64_text '[]') || return 1
  output=$(run_control save-subscriptions-b64 "$subscriptions_b64" 2>&1)
  status=$?
  assert_eq 0 "$status" "BusyBox base64 subscription decode failed: $output" || return 1
  assert_eq '[]' "$(cat "$MODULE_DIR/config/subscriptions.json")" \
    "decoded subscriptions were not saved" || return 1

  printf 'old-blocked\n' > "$MODULE_DIR/config/blocked-names.txt"
  printf 'old-allowed\n' > "$MODULE_DIR/config/allowed-names.txt"
  printf '192.0.2.1\n' > "$MODULE_DIR/config/blocked-ips.txt"
  printf '192.0.2.2\n' > "$MODULE_DIR/config/allowed-ips.txt"
  printf '[{"enabled":true}]\n' > "$MODULE_DIR/config/subscriptions.json"
  import_config="$CURRENT_CASE_DIR/import.toml"
  import_json="$CURRENT_CASE_DIR/import.json"
  printf '%s\n' "server_names = ['cloudflare']" 'listen_addresses = ['"'"'127.0.0.1:5354'"'"']' > "$import_config"
  config_b64=$(host_b64_file "$import_config") || return 1
  printf '{"version":1,"config":"%s","blocked_names":"","allowed_names":"","blocked_ips":"","allowed_ips":"","subscriptions":""}\n' \
    "$config_b64" > "$import_json"
  import_b64=$(host_b64_file "$import_json") || return 1

  output=$(run_control import-config-b64 "$import_b64" 2>&1)
  status=$?
  assert_eq 0 "$status" "BusyBox base64 config import failed: $output" || return 1
  assert_file_empty "$MODULE_DIR/config/blocked-names.txt" "blocked names were not cleared" || return 1
  assert_file_empty "$MODULE_DIR/config/allowed-names.txt" "allowed names were not cleared" || return 1
  assert_file_empty "$MODULE_DIR/config/blocked-ips.txt" "blocked IPs were not cleared" || return 1
  assert_file_empty "$MODULE_DIR/config/allowed-ips.txt" "allowed IPs were not cleared" || return 1
  [ ! -e "$MODULE_DIR/config/subscriptions.json" ] ||
    fail "empty imported subscriptions should remove the live subscription file" || return 1

  output=$(run_control export-config 2>&1)
  status=$?
  assert_eq 0 "$status" "BusyBox base64 config export failed: $output" || return 1
  assert_contains "$output" '"config":"' "export did not contain an encoded config" || return 1
  assert_contains "$output" '"subscriptions":""' "absent subscriptions were not exported as empty" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'busybox base64 -d' \
    "decode did not exercise the BusyBox fallback" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'busybox base64 ' \
    "encode did not exercise the BusyBox fallback"
}

test_large_lists_can_be_saved_exported_and_imported() {
  # An argument holds at most 128 KiB, also that of printf, which is no builtin in
  # Android's shell.
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  large_list="$CURRENT_CASE_DIR/large-list.txt"
  backup="$CURRENT_CASE_DIR/backup.json"
  awk 'BEGIN { for (i = 0; i < 20000; i++) printf "host%d.ads.example\n", i }' > "$large_list"
  output=$(host_b64_file "$large_list" | run_control save-list-b64 blocked-names - 2>&1)
  status=$?
  assert_eq 0 "$status" "a large list was not saved: $output" || return 1
  cmp -s "$large_list" "$MODULE_DIR/config/blocked-names.txt" \
    || fail "a large list was changed while saving it" || return 1

  run_control export-config > "$backup" 2> "$CURRENT_CASE_DIR/export.log"
  status=$?
  assert_eq 0 "$status" \
    "a large list was not exported: $(head -c 300 "$CURRENT_CASE_DIR/export.log")" || return 1
  printf 'other.example\n' > "$MODULE_DIR/config/blocked-names.txt"
  output=$(host_b64_file "$backup" | run_control import-config-b64 - 2>&1)
  status=$?
  assert_eq 0 "$status" "a backup with a large list was not imported: $output" || return 1
  cmp -s "$large_list" "$MODULE_DIR/config/blocked-names.txt" \
    || fail "the backup did not bring back the large list" || return 1

  # Nothing on stdin means that the payload was lost, not that the list is empty.
  for payload_action in save-list-b64 save-config-b64 import-config-b64 save-subscriptions-b64; do
    set -- "$payload_action" -
    [ "$payload_action" != save-list-b64 ] || set -- save-list-b64 blocked-names -
    output=$(run_control "$@" 2>&1 < /dev/null)
    status=$?
    [ "$status" -ne 0 ] || fail "$payload_action accepted a lost payload" || return 1
  done
  cmp -s "$large_list" "$MODULE_DIR/config/blocked-names.txt" \
    || fail "a lost payload changed the large list"
}

test_save_list_b64_is_exact_atomic_and_fail_closed() {
  target="$MODULE_DIR/config/allowed-names.txt"
  printf 'old-value\n' > "$target"

  payload_file="$CURRENT_CASE_DIR/list-payload.txt"
  printf 'one.example\ntwo.example\n' > "$payload_file"
  payload=$(host_b64_file "$payload_file") || return 1
  output=$(run_control save-list-b64 allowed-names "$payload" 2>&1)
  status=$?
  assert_eq 0 "$status" "valid list payload was rejected: $output" || return 1
  assert_eq "$(cat "$payload_file")" "$(cat "$target")" \
    "valid list payload was not installed exactly" || return 1

  output=$(run_control save-list-b64 allowed-names '' 2>&1)
  status=$?
  assert_eq 0 "$status" "an explicit empty list was rejected: $output" || return 1
  assert_file_empty "$target" "an explicit empty list did not clear the target" || return 1

  printf 'preserve-after-decode-error\n' > "$target"
  output=$(run_control save-list-b64 allowed-names '@@@not-base64@@@' 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "malformed base64 was reported as success" || return 1
  assert_eq 'preserve-after-decode-error' "$(cat "$target")" \
    "malformed base64 changed the live list" || return 1

  printf 'preserve-after-install-error\n' > "$target"
  MOCK_MV_MODE=fail
  MOCK_INSTALL_TARGET=$target
  output=$(run_control save-list-b64 allowed-names "$payload" 2>&1)
  status=$?
  MOCK_MV_MODE=success
  MOCK_INSTALL_TARGET=
  [ "$status" -ne 0 ] || fail "failed atomic install was reported as success" || return 1
  assert_contains "$output" 'Failed to install the list.' \
    "failed atomic install did not report its error" || return 1
  assert_eq 'preserve-after-install-error' "$(cat "$target")" \
    "failed atomic install changed the live list" || return 1

  for leftover in "$MODULE_DIR/run/list."*.new; do
    [ ! -e "$leftover" ] || fail "temporary list file was left behind: $leftover" || return 1
  done
}

test_get_list_reads_only_the_canonical_validated_target() {
  printf 'canonical.example\n# exact bytes\n' > "$MODULE_DIR/config/allowed-names.txt"

  output=$(run_control get-list allowed-names 2>&1)
  status=$?
  assert_eq 0 "$status" "get-list rejected a valid canonical list: $output" || return 1
  assert_eq "$(cat "$MODULE_DIR/config/allowed-names.txt")" "$output" \
    "get-list did not return the canonical list bytes" || return 1

  output=$(run_control get-list ../../allowed-names 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "get-list accepted an unknown/path-like kind" || return 1
  assert_contains "$output" 'Unknown list type.' \
    "get-list did not report a rejected kind"
}

test_subscription_schema_is_strict_and_multiline_portable() {
  target="$MODULE_DIR/config/subscriptions.json"
  printf '%s\n' '[{"url":"https://old.example/list","enabled":true}]' > "$target"
  chmod 0600 "$target"
  baseline="$CURRENT_CASE_DIR/subscriptions-baseline.json"
  cp "$target" "$baseline"

  invalid_index=0
  for invalid_payload in \
    '[not json]' \
    '[{"url":"https://lists.example/one.txt","enabled":"true"}]' \
    '[{"url":"http://lists.example/one.txt","enabled":true}]' \
    '[{"url":"https://lists.example/one.txt","enabled":true,"extra":1}]' \
    '[{"url":"https://lists.example/one.txt","url":"https://lists.example/two.txt"}]'
  do
    invalid_index=$((invalid_index + 1))
    invalid_file="$CURRENT_CASE_DIR/subscriptions-invalid-$invalid_index.json"
    printf '%s\n' "$invalid_payload" > "$invalid_file"
    invalid_b64=$(host_b64_file "$invalid_file") || return 1
    output=$(run_control save-subscriptions-b64 "$invalid_b64" 2>&1)
    status=$?
    [ "$status" -ne 0 ] \
      || fail "invalid subscription schema was accepted: $invalid_payload" || return 1
    assert_contains "$output" 'strict JSON array' \
      "invalid subscription schema did not report a strict-schema error" || return 1
    cmp -s "$baseline" "$target" \
      || fail "invalid subscription schema changed the canonical file" || return 1
  done

  pretty_file="$CURRENT_CASE_DIR/subscriptions-pretty.json"
  printf '%s\n' \
    '[' \
    '  {' \
    '    "enabled": true,' \
    '    "url": "https://lists.example/one.txt?format=domains&v=2"' \
    '  },' \
    '  {' \
    '    "url": "https://lists.example/two.txt",' \
    '    "enabled": false' \
    '  }' \
    ']' > "$pretty_file"
  pretty_b64=$(host_b64_file "$pretty_file") || return 1
  output=$(run_control save-subscriptions-b64 "$pretty_b64" 2>&1)
  status=$?
  assert_eq 0 "$status" "valid multiline subscriptions were rejected: $output" || return 1
  cmp -s "$pretty_file" "$target" \
    || fail "valid multiline subscriptions were not preserved exactly" || return 1

  printf '%s\n' 'downloaded.example' > "$MOCK_SUBSCRIPTION_PAYLOAD"
  output=$(run_control apply-subscriptions 2>&1)
  status=$?
  assert_eq 0 "$status" "multiline subscriptions were not portable to the apply parser: $output" || return 1
  assert_file_contains "$MOCK_CALL_LOG" \
    'busybox wget ' \
    "enabled multiline subscription was not downloaded" || return 1
  assert_file_contains "$MODULE_DIR/config/blocked-names.txt" 'downloaded.example' \
    "enabled multiline subscription was not merged"
}

test_import_schema_generation_validation_and_failure_rollback() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"

  old_dir="$CURRENT_CASE_DIR/old-generation"
  new_dir="$CURRENT_CASE_DIR/new-generation"
  mkdir -p "$old_dir" "$new_dir"
  cp "$MODULE_DIR/config/dnscrypt-proxy.toml" "$old_dir/dnscrypt-proxy.toml"
  printf 'old-blocked.example\n' > "$MODULE_DIR/config/blocked-names.txt"
  printf 'old-allowed.example\n' > "$MODULE_DIR/config/allowed-names.txt"
  printf '192.0.2.10\n' > "$MODULE_DIR/config/blocked-ips.txt"
  printf '192.0.2.11\n' > "$MODULE_DIR/config/allowed-ips.txt"
  printf '[{"url":"https://old.example/list","enabled":true}]\n' \
    > "$MODULE_DIR/config/subscriptions.json"
  chmod 0600 "$MODULE_DIR/config/subscriptions.json"
  for generation_name in blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt subscriptions.json; do
    cp "$MODULE_DIR/config/$generation_name" "$old_dir/$generation_name"
  done

  printf '%s\n' \
    "user_name = '3003'" \
    "server_names = ['quad9-dnscrypt-ip4-filter-pri']" \
    "listen_addresses = ['127.0.0.1:5354']" > "$new_dir/dnscrypt-proxy.toml"
  printf 'new-blocked.example\n' > "$new_dir/blocked-names.txt"
  printf 'new-allowed.example\n' > "$new_dir/allowed-names.txt"
  printf '198.51.100.10\n' > "$new_dir/blocked-ips.txt"
  printf '198.51.100.11\n' > "$new_dir/allowed-ips.txt"
  printf '%s\n' \
    '[' \
    '  {' \
    '    "enabled": false,' \
    '    "url": "https://new.example/list"' \
    '  }' \
    ']' > "$new_dir/subscriptions.json"

  config_b64=$(host_b64_file "$new_dir/dnscrypt-proxy.toml") || return 1
  blocked_names_b64=$(host_b64_file "$new_dir/blocked-names.txt") || return 1
  allowed_names_b64=$(host_b64_file "$new_dir/allowed-names.txt") || return 1
  blocked_ips_b64=$(host_b64_file "$new_dir/blocked-ips.txt") || return 1
  allowed_ips_b64=$(host_b64_file "$new_dir/allowed-ips.txt") || return 1
  subscriptions_b64=$(host_b64_file "$new_dir/subscriptions.json") || return 1
  valid_manifest="$CURRENT_CASE_DIR/import-v2.json"
  printf '{"version":2,"config":"%s","blocked_names":"%s","allowed_names":"%s","blocked_ips":"%s","allowed_ips":"%s","subscriptions":"%s"}\n' \
    "$config_b64" "$blocked_names_b64" "$allowed_names_b64" \
    "$blocked_ips_b64" "$allowed_ips_b64" "$subscriptions_b64" > "$valid_manifest"

  malformed_manifest="$CURRENT_CASE_DIR/import-invalid.json"
  sed 's/"version":2/"version":"2"/' "$valid_manifest" > "$malformed_manifest"
  malformed_b64=$(host_b64_file "$malformed_manifest") || return 1
  output=$(run_control import-config-b64 "$malformed_b64" 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "a mistyped import schema version was accepted" || return 1
  assert_contains "$output" 'schema' "invalid import schema was not identified" || return 1
  for generation_name in dnscrypt-proxy.toml blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt subscriptions.json; do
    cmp -s "$old_dir/$generation_name" "$MODULE_DIR/config/$generation_name" \
      || fail "invalid schema changed $generation_name" || return 1
  done

  invalid_subscriptions="$CURRENT_CASE_DIR/import-invalid-subscriptions.json"
  printf '%s\n' '[not json]' > "$invalid_subscriptions"
  invalid_subscriptions_b64=$(host_b64_file "$invalid_subscriptions") || return 1
  malformed_manifest="$CURRENT_CASE_DIR/import-invalid-subscriptions-manifest.json"
  printf '{"version":2,"config":"%s","blocked_names":"%s","allowed_names":"%s","blocked_ips":"%s","allowed_ips":"%s","subscriptions":"%s"}\n' \
    "$config_b64" "$blocked_names_b64" "$allowed_names_b64" \
    "$blocked_ips_b64" "$allowed_ips_b64" "$invalid_subscriptions_b64" > "$malformed_manifest"
  malformed_b64=$(host_b64_file "$malformed_manifest") || return 1
  output=$(run_control import-config-b64 "$malformed_b64" 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "malformed decoded subscriptions were imported" || return 1
  assert_contains "$output" 'strict URL/enabled schema' \
    "malformed decoded subscriptions did not report their schema error" || return 1
  for generation_name in dnscrypt-proxy.toml blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt subscriptions.json; do
    cmp -s "$old_dir/$generation_name" "$MODULE_DIR/config/$generation_name" \
      || fail "invalid decoded subscriptions changed $generation_name" || return 1
  done

  import_b64=$(host_b64_file "$valid_manifest") || return 1
  MOCK_DAEMON_REQUIRE_IMPORTED_ALLOWED=new-allowed.example
  export MOCK_DAEMON_REQUIRE_IMPORTED_ALLOWED
  output=$(run_control import-config-b64 "$import_b64" 2>&1)
  status=$?
  assert_eq 0 "$status" "complete staged generation validation failed: $output" || return 1
  for generation_name in dnscrypt-proxy.toml blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt subscriptions.json; do
    cmp -s "$new_dir/$generation_name" "$MODULE_DIR/config/$generation_name" \
      || fail "successful import did not install $generation_name exactly" || return 1
    [ -f "$MODULE_DIR/run/config-generation-backup/$generation_name" ] \
      || fail "full previous generation omitted $generation_name" || return 1
  done

  for failed_commit_name in \
    dnscrypt-proxy.toml blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt subscriptions.json
  do
    for generation_name in dnscrypt-proxy.toml blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt subscriptions.json; do
      cp "$old_dir/$generation_name" "$MODULE_DIR/config/$generation_name"
    done
    chmod 0600 "$MODULE_DIR/config/"*.txt "$MODULE_DIR/config/dnscrypt-proxy.toml" \
      "$MODULE_DIR/config/subscriptions.json"
    MOCK_MV_MODE=fail_nth
    MOCK_INSTALL_TARGET="$MODULE_DIR/config/$failed_commit_name"
    MOCK_MV_FAIL_MATCH_COUNT=1
    : > "$MOCK_MV_MATCH_COUNT_FILE"
    export MOCK_MV_MODE MOCK_INSTALL_TARGET MOCK_MV_FAIL_MATCH_COUNT
    output=$(run_control import-config-b64 "$import_b64" 2>&1)
    status=$?
    MOCK_MV_MODE=success
    MOCK_INSTALL_TARGET=
    export MOCK_MV_MODE MOCK_INSTALL_TARGET
    [ "$status" -ne 0 ] \
      || fail "failure at $failed_commit_name was reported as a successful import" || return 1
    assert_contains "$output" "Import failed at $failed_commit_name" \
      "failed generation install did not identify $failed_commit_name: $output" || return 1
    assert_contains "$output" 'complete previous generation was restored' \
      "failed generation install did not report full rollback: $output" || return 1
    for generation_name in dnscrypt-proxy.toml blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt subscriptions.json; do
      cmp -s "$old_dir/$generation_name" "$MODULE_DIR/config/$generation_name" \
        || fail "failure at $failed_commit_name did not restore $generation_name exactly" || return 1
    done
    assert_not_exists "$MODULE_DIR/run/config-import.transaction" \
      "failure at $failed_commit_name left the transaction marker behind" || return 1
  done

  output=$(run_control import-config-b64 "$import_b64" 2>&1)
  status=$?
  assert_eq 0 "$status" "failed to prepare an interrupted-import recovery fixture: $output" || return 1
  printf '%s\n' 'backup=config-generation-backup' \
    > "$MODULE_DIR/run/config-import.transaction"
  chmod 0600 "$MODULE_DIR/run/config-import.transaction"
  printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state"
  MOCK_DAEMON_REQUIRE_IMPORTED_ALLOWED=
  export MOCK_DAEMON_REQUIRE_IMPORTED_ALLOWED
  output=$(run_control status 2>&1)
  status=$?
  assert_eq 0 "$status" "the next control action did not recover an interrupted import: $output" || return 1
  for generation_name in dnscrypt-proxy.toml blocked-names.txt allowed-names.txt blocked-ips.txt allowed-ips.txt subscriptions.json; do
    cmp -s "$old_dir/$generation_name" "$MODULE_DIR/config/$generation_name" \
      || fail "next-control recovery did not restore $generation_name exactly" || return 1
  done
  assert_not_exists "$MODULE_DIR/run/config-import.transaction" \
    "next-control recovery left the transaction marker behind" || return 1
  output=$(run_control start 2>&1)
  status=$?
  assert_eq 0 "$status" "the restored generation did not start: $output" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "the restored generation did not become ready" || return 1
  run_control stop >/dev/null 2>&1
}

test_save_list_apply_restarts_and_rolls_back_as_one_operation() {
  prepare_runtime_tree_fixture || return 1
  printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state"
  printf 'working.example\n' > "$MODULE_DIR/config/allowed-names.txt"
  run_control start >/dev/null 2>&1 || return 1

  applied_payload_file="$CURRENT_CASE_DIR/applied-list.txt"
  printf 'applied.example\n' > "$applied_payload_file"
  applied_payload=$(host_b64_file "$applied_payload_file") || return 1
  output=$(run_control save-list-b64 allowed-names "$applied_payload" apply 2>&1)
  status=$?
  assert_eq 0 "$status" "save-and-apply rejected a valid list: $output" || return 1
  assert_contains "$output" 'saved and applied' "save-and-apply result was ambiguous" || return 1
  cmp -s "$applied_payload_file" "$DNSCRYPT_RUNTIME_ROOT/config/allowed-names.txt" \
    || fail "save-and-apply did not update the canonical list" || return 1
  cmp -s "$applied_payload_file" "$DNSCRYPT_RUNTIME_ROOT/active/allowed-names.txt" \
    || fail "save-and-apply did not update the running snapshot" || return 1
  output=$(run_control status 2>&1)
  assert_contains "$output" '"config_apply_state":"applied"' \
    "status did not expose the applied generation" || return 1

  rejected_payload_file="$CURRENT_CASE_DIR/rejected-list.txt"
  printf 'rejected.example\n' > "$rejected_payload_file"
  rejected_payload=$(host_b64_file "$rejected_payload_file") || return 1
  MOCK_DAEMON_REJECT_ALLOWED_ON_START=rejected.example
  export MOCK_DAEMON_REJECT_ALLOWED_ON_START
  output=$(run_control save-list-b64 allowed-names "$rejected_payload" apply 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "a rejected save-and-apply was reported as success" || return 1
  assert_contains "$output" 'previous working list was restored' \
    "failed save-and-apply did not report rollback: $output" || return 1
  cmp -s "$applied_payload_file" "$DNSCRYPT_RUNTIME_ROOT/config/allowed-names.txt" \
    || fail "failed save-and-apply changed the canonical working list" || return 1
  cmp -s "$applied_payload_file" "$DNSCRYPT_RUNTIME_ROOT/active/allowed-names.txt" \
    || fail "failed save-and-apply did not restore the active snapshot" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "failed save-and-apply did not recover the prior daemon generation" || return 1

  rollback_failure_file="$CURRENT_CASE_DIR/rollback-failure-list.txt"
  printf 'rollback-failure.example\n' > "$rollback_failure_file"
  rollback_failure_payload=$(host_b64_file "$rollback_failure_file") || return 1
  MOCK_DAEMON_REJECT_ALLOWED_ON_START=rollback-failure.example
  MOCK_MV_MODE=fail_nth
  MOCK_INSTALL_TARGET="$DNSCRYPT_RUNTIME_ROOT/config/allowed-names.txt"
  MOCK_MV_FAIL_MATCH_COUNT=2
  : > "$MOCK_MV_MATCH_COUNT_FILE"
  export MOCK_DAEMON_REJECT_ALLOWED_ON_START MOCK_MV_MODE MOCK_INSTALL_TARGET
  export MOCK_MV_FAIL_MATCH_COUNT MOCK_MV_MATCH_COUNT_FILE
  output=$(run_control save-list-b64 allowed-names "$rollback_failure_payload" apply 2>&1)
  status=$?
  assert_eq 3 "$status" "list rollback-install failure did not return status 3: $output" || return 1
  assert_contains "$output" 'rollback_failed' \
    "list rollback-install failure was reported as a successful restore: $output" || return 1
  preserved_backup=
  preserved_backup_count=0
  for backup_candidate in \
    "$DNSCRYPT_RUNTIME_ROOT/config"/.list-backup.allowed-names.*
  do
    [ -e "$backup_candidate" ] || [ -L "$backup_candidate" ] || continue
    preserved_backup=$backup_candidate
    preserved_backup_count=$((preserved_backup_count + 1))
  done
  assert_eq 1 "$preserved_backup_count" \
    "rollback-install failure did not preserve exactly one working-list backup" || return 1
  assert_contains "$output" "$preserved_backup" \
    "rollback-install failure did not report the preserved backup path: $output" || return 1
  cmp -s "$applied_payload_file" "$preserved_backup" \
    || fail "preserved working-list backup does not contain the prior canonical bytes" || return 1
  run_common_probe "managed_config_input_is_trusted '$preserved_backup'" \
    || fail "preserved working-list backup does not retain trusted owner/mode" || return 1

  MOCK_MV_MODE=success
  MOCK_INSTALL_TARGET=
  MOCK_MV_FAIL_MATCH_COUNT=0
  MOCK_DAEMON_REJECT_ALLOWED_ON_START=
  export MOCK_MV_MODE MOCK_INSTALL_TARGET MOCK_MV_FAIL_MATCH_COUNT
  export MOCK_DAEMON_REJECT_ALLOWED_ON_START
  "$TOOL_BIN/mv" -f "$preserved_backup" \
    "$DNSCRYPT_RUNTIME_ROOT/config/allowed-names.txt" || return 1
  output=$(run_control start 2>&1)
  status=$?
  assert_eq 0 "$status" "the preserved working-list backup could not recover service: $output" || return 1
  cmp -s "$applied_payload_file" "$DNSCRYPT_RUNTIME_ROOT/config/allowed-names.txt" \
    || fail "manual recovery did not restore the prior canonical list" || return 1
  cmp -s "$applied_payload_file" "$DNSCRYPT_RUNTIME_ROOT/active/allowed-names.txt" \
    || fail "manual recovery did not restore the prior active list" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "manual recovery from the preserved list backup did not revive the daemon" || return 1

  before_pending_apply="$CURRENT_CASE_DIR/allowed-before-pending-apply.txt"
  cp "$DNSCRYPT_RUNTIME_ROOT/config/allowed-names.txt" "$before_pending_apply"
  printf 'unrelated-pending.example\n' \
    > "$DNSCRYPT_RUNTIME_ROOT/config/blocked-names.txt"
  pending_apply_file="$CURRENT_CASE_DIR/pending-apply-list.txt"
  printf 'must-not-install.example\n' > "$pending_apply_file"
  pending_apply_payload=$(host_b64_file "$pending_apply_file") || return 1
  output=$(run_control save-list-b64 allowed-names "$pending_apply_payload" apply 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "save-and-apply accepted an already pending generation" || return 1
  assert_contains "$output" 'canonical generation already has pending' \
    "pending-generation apply refusal was ambiguous: $output" || return 1
  cmp -s "$before_pending_apply" "$DNSCRYPT_RUNTIME_ROOT/config/allowed-names.txt" \
    || fail "refused pending-generation apply changed its target list" || return 1
  cmp -s "$before_pending_apply" "$DNSCRYPT_RUNTIME_ROOT/active/allowed-names.txt" \
    || fail "refused pending-generation apply changed the active target list" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "refused pending-generation apply disturbed the working daemon" || return 1
  output=$(run_control status 2>&1)
  assert_contains "$output" '"config_apply_state":"pending"' \
    "refused pending-generation apply did not preserve the pending state" || return 1

  pending_payload_file="$CURRENT_CASE_DIR/pending-list.txt"
  printf 'pending.example\n' > "$pending_payload_file"
  pending_payload=$(host_b64_file "$pending_payload_file") || return 1
  output=$(run_control save-list-b64 allowed-names "$pending_payload" 2>&1)
  status=$?
  assert_eq 0 "$status" "save-only rejected a valid list: $output" || return 1
  assert_contains "$output" 'pending application' "save-only hid its pending state" || return 1
  output=$(run_control status 2>&1)
  assert_contains "$output" '"config_apply_state":"pending"' \
    "status did not expose unapplied canonical changes" || return 1
  run_control stop >/dev/null 2>&1
}

test_query_stats_matches_official_tsv_contract() {
  config_file="$MODULE_DIR/config/dnscrypt-proxy.toml"
  query_log="$MODULE_DIR/data/query-fixture.log"
  printf '%s\n' \
    "server_names = ['cloudflare']" \
    "listen_addresses = ['127.0.0.1:5354']" \
    '[query_log]' \
    "  file = '../data/query-fixture.log'" \
    "  format = 'tsv'" > "$config_file"

  # dnscrypt-proxy's official TSV order is timestamp, client, qname, qtype,
  # return code, duration, server, relay. StringQuote-escaped qnames can carry
  # literal backslashes and escaped quotes, which must remain valid JSON.
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    '[2026-08-28 01:00:00]' '127.0.0.1' 'pass.example' 'A' 'PASS' '1ms' 'cloudflare' '-' \
    '[2026-08-28 01:01:00]' '127.0.0.1' 'ad.example' 'A' 'REJECT' '2ms' '-' '-' \
    '[2026-08-28 01:02:00]' '127.0.0.1' 'tracker.example' 'AAAA' 'DROP' '3ms' '-' '-' \
    '[2026-08-28 01:03:00]' '127.0.0.1' 'BLOCK.example' 'A' 'PASS' '4ms' 'cloudflare' '-' \
    '[2026-08-28 01:04:00]' '127.0.0.1' 'quote\"slash\\name.example' 'TXT' 'PASS' '5ms' 'cloudflare' '-' \
    '[2026-08-28 02:00:00]' '127.0.0.1' 'pass.example' 'A' 'PASS' '6ms' 'cloudflare' '-' \
    > "$query_log"
  printf 'malformed\trow\n' >> "$query_log"

  output=$(run_control query-stats 2>&1)
  status=$?
  assert_eq 0 "$status" "query-stats failed: $output; calls: $(tr '\n' ';' < "$MOCK_CALL_LOG")" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'su 3003 -c ' \
    "query-stats did not snapshot the daemon-owned log as UID3003" || return 1
  QUERY_STATS_JSON=$output "$HOST_NODE" - <<'NODE'
let stats;
try {
  stats = JSON.parse(process.env.QUERY_STATS_JSON);
} catch (error) {
  console.error(`query-stats did not emit valid JSON: ${error.message}`);
  process.exit(1);
}
function assert(condition, message) {
  if (!condition) {
    console.error(message);
    process.exit(1);
  }
}
assert(stats.totalQueries === 6, `expected 6 valid rows, got ${stats.totalQueries}`);
assert(stats.blockedCount === 2, `expected only REJECT/DROP to be blocked, got ${stats.blockedCount}`);
assert(stats.blockRate === 33.3, `expected a 33.3 block rate, got ${stats.blockRate}`);
assert(stats.uniqueDomains === 5, `expected 5 unique domains, got ${stats.uniqueDomains}`);
assert(stats.topDomains.some(({domain, count}) => domain === 'pass.example' && count === 2),
  'topDomains did not count repeated PASS rows');
const expectedEscapedName = 'quote\\"slash\\\\name.example';
assert(stats.topDomains.some(({domain}) => domain === expectedEscapedName),
  'StringQuote escapes were not preserved through JSON encoding');
const blockedNames = stats.topBlocked.map(({domain}) => domain);
assert(blockedNames.includes('ad.example') && blockedNames.includes('tracker.example'),
  'topBlocked omitted a REJECT or DROP row');
assert(!blockedNames.includes('BLOCK.example'),
  'a PASS qname containing BLOCK was misclassified as blocked');
const hour01 = stats.timeline.find(({hour}) => hour === '01');
const hour02 = stats.timeline.find(({hour}) => hour === '02');
assert(hour01 && hour01.queries === 5 && hour01.blocked === 2,
  '01:00 timeline bucket is incorrect');
assert(hour02 && hour02.queries === 1 && hour02.blocked === 0,
  '02:00 timeline bucket is incorrect');
NODE
}

# Prints query-log rows from "<day> <time> <name> <return code>" arguments.
query_log_rows() {
  for query_row in "$@"; do
    # shellcheck disable=SC2086
    set -- $query_row
    printf '[%s %s]\t127.0.0.1\t%s\tA\t%s\t1ms\tcloudflare\t-\n' "$1" "$2" "$3" "$4"
  done
}

# Checks the JSON in $1 with the JavaScript expressions that follow, as "stats".
assert_json() {
  ASSERT_JSON=$1 "$HOST_NODE" - "$@" <<'NODE'
let stats;
try {
  stats = JSON.parse(process.env.ASSERT_JSON);
} catch (error) {
  console.error(`    invalid JSON: ${error.message}: ${process.env.ASSERT_JSON}`);
  process.exit(1);
}
for (const expression of process.argv.slice(3)) {
  if (!new Function('stats', `return (${expression});`)(stats)) {
    console.error(`    not true: ${expression}\n    ${JSON.stringify(stats)}`);
    process.exit(1);
  }
}
NODE
}

test_query_stats_today_includes_the_rotated_log() {
  printf '%s\n' \
    "server_names = ['cloudflare']" \
    "listen_addresses = ['127.0.0.1:5354']" \
    '[query_log]' \
    "  file = '../data/query.log'" > "$MODULE_DIR/config/dnscrypt-proxy.toml"
  link_host_tool gzip || return 1
  printf '#!/bin/sh\necho 2026-08-28\n' > "$TOOL_BIN/date"
  # dnscrypt-proxy starts a new file at 10 MB and compresses the full one.
  archive="$MODULE_DIR/data/query-2026-08-28T09-30-00.000.log"
  query_log_rows \
    '2026-08-27 23:59:59 old.example PASS' \
    '2026-08-28 00:00:05 night.example PASS' \
    '2026-08-28 08:10:00 ad.example REJECT' > "$CURRENT_CASE_DIR/archived.log"
  gzip -c "$CURRENT_CASE_DIR/archived.log" > "$archive.gz"
  query_log_rows \
    '2026-08-28 09:31:00 ad.example REJECT' \
    '2026-08-28 09:40:00 shop.example PASS' > "$MODULE_DIR/data/query.log"

  output=$(run_control query-stats today 2>&1)
  assert_eq 0 "$?" "today's statistics failed: $output" || return 1
  today_expected='stats.totalQueries === 4 && stats.blockedCount === 2 && stats.blockRate === 50'
  assert_json "$output" "$today_expected" \
    'stats.range === "today" && stats.day === "2026-08-28" && stats.logging === "on"' \
    'stats.since === "2026-08-28 00:00:05" && stats.uniqueDomains === 3' \
    'stats.topBlocked.length === 1 && stats.topBlocked[0].domain === "ad.example" && stats.topBlocked[0].count === 2' \
    'stats.timeline.length === 24 && stats.timeline[0].queries === 1 && stats.timeline[8].blocked === 1 && stats.timeline[9].queries === 2' \
    || return 1

  output=$(run_control query-stats 2>&1)
  assert_eq 0 "$?" "statistics of the whole log failed: $output" || return 1
  assert_json "$output" \
    'stats.range === "all" && stats.totalQueries === 5 && stats.since === "2026-08-27 23:59:59"' \
    || return 1
  assert_file_contains "$MOCK_CALL_LOG" "su 3003 -c tail -c 16777216 '$archive.gz'" \
    "the rotated log was not read as UID3003" || return 1

  # While the full file is being compressed, both exist and only one is complete.
  cp "$CURRENT_CASE_DIR/archived.log" "$archive"
  printf 'partial' > "$archive.gz"
  output=$(run_control query-stats today 2>&1)
  assert_eq 0 "$?" "statistics failed during compression: $output" || return 1
  assert_json "$output" "$today_expected" || return 1

  rm -f "$archive" "$archive.gz"
  ln -s "$CURRENT_CASE_DIR/archived.log" "$archive"
  output=$(run_control query-stats today 2>&1)
  assert_eq 0 "$?" "a symlinked archive stopped the statistics: $output" || return 1
  assert_json "$output" 'stats.totalQueries === 2' || return 1

  if output=$(run_control query-stats yesterday 2>&1); then
    fail "an unknown range was accepted"
    return 1
  fi
  assert_contains "$output" 'invalid_range' "an unknown range was not reported" || return 1
  for leftover in "$MODULE_DIR"/tmp/.dnscrypt-log-snapshot.*; do
    [ ! -e "$leftover" ] || fail "a private copy of the log was left behind: $leftover" || return 1
  done
}

test_query_stats_leave_out_the_checks_of_the_module() {
  printf '%s\n' \
    "server_names = ['cloudflare']" \
    "listen_addresses = ['127.0.0.1:5354']" \
    '[query_log]' \
    "  file = '../data/query.log'" > "$MODULE_DIR/config/dnscrypt-proxy.toml"

  # Rows of a real log: in strict mode, apps appear with the address of the phone.
  # Every health check asks for the first name. The lookup each minute is the
  # -resolve command of dnscrypt-proxy, which begins with resolver.dnscrypt.info.
  while read -r row_time row_client row_name row_type row_code; do
    printf '[2026-08-28 %s]\t%s\t%s\t%s\t%s\t1ms\tcloudflare\t-\n' \
      "$row_time" "$row_client" "$row_name" "$row_type" "$row_code"
  done > "$MODULE_DIR/data/query.log" <<'ROWS'
08:00:00 127.0.0.1 use-application-dns.net A SYNTH
08:00:01 127.0.0.1 resolver.dnscrypt.info TXT PASS
08:00:01 127.0.0.1 235.17.63.74.in-addr.arpa PTR NXDOMAIN
08:00:01 127.0.0.1 nonexistent-zone.dnscrypt-test A NXDOMAIN
08:00:02 127.0.0.1 dnssec-failed.org A SERVFAIL
08:00:02 127.0.0.1 dns.google CNAME PASS
08:00:02 10.0.2.15 dns.google A PASS
08:00:02 127.0.0.1 dns.google A PASS
08:00:09 127.0.0.1 dns.google HINFO PASS
08:05:00 127.0.0.1 dns.google A PASS
08:06:00 10.0.2.15 use-application-dns.net A SYNTH
08:07:00 10.0.2.15 ads.example A REJECT
08:08:00 127.0.0.1 resolver.dnscrypt.info TXT PASS
08:08:00 127.0.0.1 1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.1.1.1.1.0.0.7.4.0.0.7.4.6.0.6.2.ip6.arpa PTR PASS
08:08:01 127.0.0.1 tested.example A PASS
23:59:58 127.0.0.1 resolver.dnscrypt.info TXT PASS
00:00:01 127.0.0.1 dns.google A PASS
00:00:30 127.0.0.1 resolver.dnscrypt.info TXT SERVFAIL
00:00:41 127.0.0.1 dns.google A PASS
ROWS

  output=$(run_control query-stats 2>&1)
  assert_eq 0 "$?" "statistics failed: $output" || return 1
  assert_json "$output" \
    'stats.topDomains.map((item) => item.domain + " " + item.count).join() === "dns.google 3,ads.example 1,tested.example 1,use-application-dns.net 1"' \
    'stats.totalQueries === 6 && stats.uniqueDomains === 4 && stats.blockRate === 16.7' \
    'stats.since === "2026-08-28 08:00:02" && stats.timeline[8].queries === 5 && stats.timeline[0].queries === 1 && stats.timeline[23].queries === 0'
}

test_query_stats_says_whether_queries_are_logged() {
  config_file="$MODULE_DIR/config/dnscrypt-proxy.toml"
  printf '%s\n' "server_names = ['cloudflare']" \
    "listen_addresses = ['127.0.0.1:5354']" > "$config_file"
  output=$(run_control query-stats today 2>&1)
  assert_eq 0 "$?" "statistics without a query log failed: $output" || return 1
  assert_json "$output" 'stats.logging === "off" && stats.totalQueries === 0' || return 1

  # dnscrypt-proxy logs nothing either if the section names no file.
  cp "$config_file" "$CURRENT_CASE_DIR/no-log.toml"
  for log_file in "# file = '../data/query.log'" "file = ''"; do
    { cat "$CURRENT_CASE_DIR/no-log.toml"; printf '%s\n' '[query_log]' "  $log_file" "  format = 'tsv'"; } > "$config_file"
    output=$(run_control query-stats today 2>&1)
    assert_json "$output" 'stats.logging === "off" && stats.totalQueries === 0' || return 1
    assert_contains "$(run_control leak-test 2>&1)" query_log_disabled \
      "the check of the DNS path does not say that nothing is logged" || return 1
  done

  { cat "$CURRENT_CASE_DIR/no-log.toml"; printf '%s\n' '[query_log]' "  file = '/sdcard/query.log'"; } > "$config_file"
  output=$(run_control query-stats 2>&1)
  assert_json "$output" 'stats.logging === "unsupported" && stats.totalQueries === 0' || return 1

  { cat "$CURRENT_CASE_DIR/no-log.toml"; printf '%s\n' '[query_log]' "  file = '../data/query.log'" "  format = 'ltsv'"; } > "$config_file"
  rm -f "$MODULE_DIR/logs/control.log"
  output=$(run_control query-stats 2>&1)
  assert_json "$output" 'stats.logging === "unsupported" && stats.totalQueries === 0' || return 1
  # The WebUI asks every minute.
  [ ! -s "$MODULE_DIR/logs/control.log" ] || fail "every look at the statistics adds a line to the log" || return 1

  # TOML allows a comment after the name of a section.
  { cat "$CURRENT_CASE_DIR/no-log.toml"; printf '%s\n' '[query_log] # for the statistics' "  file = '../data/query.log'" "  format = 'tsv'"; } > "$config_file"
  output=$(run_control query-stats today 2>&1)
  assert_json "$output" 'stats.logging === "on" && stats.totalQueries === 0 && stats.since === ""'
}

# A blocklist with own rules around two subscriptions.
write_managed_blocklist() {
  printf '%s\n' '# my own' 'manual.example' '' \
    '## BEGIN dnscrypt-proxy-root managed subscriptions' \
    '## Auto-generated from subscriptions on 2026-08-01' \
    '# subscription-1: https://lists.example/one.txt' 'a.example' 'b.example' \
    '# subscription-2: https://lists.example/off.txt' 'c.example' \
    '# subscription-3: https://lists.example/gone.txt' 'd.example' \
    '## END dnscrypt-proxy-root managed subscriptions' \
    'after.example' '' > "$MODULE_DIR/config/blocked-names.txt"
}

test_own_blocklist_rules_are_edited_without_the_subscriptions() {
  blocklist="$MODULE_DIR/config/blocked-names.txt"
  write_managed_blocklist
  managed_before=$(sed -n '/^## BEGIN/,/^## END/p' "$blocklist")

  output=$(run_control get-list own-blocked-names 2>&1)
  assert_eq 0 "$?" "own rules were not read: $output" || return 1
  assert_eq "$(printf '%s\n' '# my own' manual.example after.example)" "$output" \
    "own rules contain something else" || return 1

  output=$(run_control save-list-b64 own-blocked-names "$(host_b64_text 'mine.example
')" 2>&1)
  assert_eq 0 "$?" "own rules were not saved: $output" || return 1
  assert_eq "$(printf '%s\n' mine.example '' "$managed_before")" "$(cat "$blocklist")" \
    "saving own rules changed the subscriptions" || return 1
  assert_eq mine.example "$(run_control get-list own-blocked-names 2>&1)" \
    "own rules were not replaced" || return 1

  output=$(run_control save-list-b64 own-blocked-names '' 2>&1)
  assert_eq 0 "$?" "own rules could not be cleared: $output" || return 1
  assert_eq "$managed_before" "$(cat "$blocklist")" \
    "clearing own rules did not leave exactly the subscriptions" || return 1

  # Older releases wrote the generated rules below their header, without markers.
  printf '%s\n' manual.example '## Auto-generated from subscriptions on 2026-01-01' old.example > "$blocklist"
  assert_eq manual.example "$(run_control get-list own-blocked-names 2>&1)" \
    "an old generated tail was shown as own rules" || return 1
  run_control save-list-b64 own-blocked-names "$(host_b64_text 'mine.example
')" >/dev/null 2>&1
  assert_file_contains "$blocklist" old.example "an old generated tail was lost" || return 1

  printf 'plain.example\n' > "$blocklist"
  run_control save-list-b64 own-blocked-names "$(host_b64_text 'mine.example
')" >/dev/null 2>&1
  assert_eq mine.example "$(cat "$blocklist")" "a list without subscriptions was not replaced"
}

test_updating_subscriptions_does_not_grow_own_rules() {
  printf '%s\n' '[{"url":"https://lists.example/one.txt","enabled":true}]' \
    > "$MODULE_DIR/config/subscriptions.json"
  chmod 0600 "$MODULE_DIR/config/subscriptions.json"
  printf 'first.example\n' > "$MOCK_SUBSCRIPTION_PAYLOAD"
  printf 'manual.example\n' > "$MODULE_DIR/config/blocked-names.txt"
  run_control apply-subscriptions >/dev/null 2>&1 || fail "the first update failed" || return 1
  cp "$MODULE_DIR/config/blocked-names.txt" "$CURRENT_CASE_DIR/first-update"
  run_control apply-subscriptions >/dev/null 2>&1 || fail "the second update failed" || return 1
  cmp -s "$MODULE_DIR/config/blocked-names.txt" "$CURRENT_CASE_DIR/first-update" \
    || fail "updating again changed the own rules"
}

test_list_summary_counts_rules_per_list_and_subscription() {
  write_managed_blocklist
  printf 'ok.example\n' > "$MODULE_DIR/config/allowed-names.txt"
  printf '# note\n10.0.0.1\n\n10.0.0.2' > "$MODULE_DIR/config/blocked-ips.txt"
  subscriptions="$MODULE_DIR/config/subscriptions.json"
  printf '%s\n' '[{"url":"https://lists.example/one.txt","enabled":true},' \
    '{"enabled":true,"url":"https://lists.example/new.txt?a=1&b=2"},' \
    '{"url":"https://lists.example/off.txt","enabled":false}]' > "$subscriptions"
  chmod 0600 "$subscriptions"

  output=$(run_control list-summary 2>&1)
  assert_eq 0 "$?" "list-summary failed: $output" || return 1
  assert_json "$output" \
    'JSON.stringify(stats.own) === JSON.stringify({"blocked-names": 2, "allowed-names": 1, "blocked-ips": 2, "allowed-ips": 0})' \
    'stats.updated === "2026-08-01" && stats.removed === 1' \
    'stats.subscriptions.length === 3' \
    'stats.subscriptions[0].url === "https://lists.example/one.txt" && stats.subscriptions[0].enabled === true && stats.subscriptions[0].rules === 2' \
    'stats.subscriptions[1].url === "https://lists.example/new.txt?a=1&b=2" && stats.subscriptions[1].rules === null' \
    'stats.subscriptions[2].enabled === false && stats.subscriptions[2].rules === 1' \
    || return 1

  # A generated rule that belongs to no subscription goes away with the next update too.
  printf '%s\n' manual.example '## Auto-generated from subscriptions on 2026-01-01' old.example older.example \
    > "$MODULE_DIR/config/blocked-names.txt"
  printf '[]\n' > "$subscriptions"
  output=$(run_control list-summary 2>&1)
  assert_json "$output" 'stats.removed === 1 && stats.own["blocked-names"] === 1' || return 1

  # A list nobody can parse must not look like an empty one.
  printf 'broken\n' > "$subscriptions"
  output=$(run_control list-summary 2>&1)
  assert_eq 0 "$?" "list-summary failed with broken subscriptions: $output" || return 1
  assert_json "$output" 'stats.subscriptions === null && stats.own["allowed-names"] === 1' || return 1

  rm -f "$subscriptions"
  : > "$MODULE_DIR/config/blocked-names.txt"
  output=$(run_control list-summary 2>&1)
  assert_eq 0 "$?" "list-summary failed without subscriptions: $output" || return 1
  assert_json "$output" \
    'stats.subscriptions.length === 0 && stats.updated === "" && stats.removed === 0 && stats.own["blocked-names"] === 0'
}

test_subscription_section_replacement_and_failure_rollback() {
  printf '%s\n' \
    'manual.example' \
    '## Auto-generated from subscriptions on 2026-01-01' \
    'legacy-stale.example' > "$MODULE_DIR/config/blocked-names.txt"
  printf '%s\n' '[{"url":"https://lists.example/one.txt","enabled":true}]' \
    > "$MODULE_DIR/config/subscriptions.json"
  chmod 0600 "$MODULE_DIR/config/subscriptions.json"
  printf '%s\n' '# comment' 'first.example' '! ignored' '' > "$MOCK_SUBSCRIPTION_PAYLOAD"

  output=$(run_control apply-subscriptions 2>&1)
  status=$?
  assert_eq 0 "$status" "initial subscription application failed: $output" || return 1
  blocklist="$MODULE_DIR/config/blocked-names.txt"
  assert_file_contains "$blocklist" 'manual.example' "manual rule was lost" || return 1
  assert_file_contains "$blocklist" 'first.example' "downloaded rule was not installed" || return 1
  assert_file_not_contains "$blocklist" 'legacy-stale.example' "legacy managed tail was retained" || return 1
  assert_eq 1 "$(grep -cF '## BEGIN dnscrypt-proxy-root managed subscriptions' "$blocklist")" \
    "managed begin marker count is wrong" || return 1
  assert_eq 1 "$(grep -cF '## END dnscrypt-proxy-root managed subscriptions' "$blocklist")" \
    "managed end marker count is wrong" || return 1

  printf '%s\n' 'manual-after.example' >> "$blocklist"
  printf '%s\n' 'second.example' > "$MOCK_SUBSCRIPTION_PAYLOAD"
  output=$(run_control apply-subscriptions 2>&1)
  status=$?
  assert_eq 0 "$status" "managed subscription replacement failed: $output" || return 1
  assert_file_contains "$blocklist" 'manual.example' "manual rule before section was lost" || return 1
  assert_file_contains "$blocklist" 'manual-after.example' "manual rule after section was lost" || return 1
  assert_file_contains "$blocklist" 'second.example' "replacement rule was not installed" || return 1
  assert_file_not_contains "$blocklist" 'first.example' "old managed rule accumulated" || return 1

  cp "$blocklist" "$CURRENT_CASE_DIR/pre-download-list"
  before=$(cat "$blocklist")
  MOCK_DOWNLOAD_MODE=failure
  output=$(run_control apply-subscriptions 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "failed subscription download was reported as success" || return 1
  assert_contains "$output" 'previous blocklist was kept' "rollback message is missing" || return 1
  after=$(cat "$blocklist")
  assert_eq "$before" "$after" "failed download changed the live blocklist" || return 1
  "$HOST_CMP" -s "$blocklist" "$CURRENT_CASE_DIR/pre-download-list" \
    || fail "failed download changed exact canonical bytes" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'busybox wget ' \
    "subscription download did not exercise BusyBox wget fallback"
}

# Prints the rules between the managed markers without comment lines.
managed_subscription_rules() {
  sed -n '/^## BEGIN dnscrypt-proxy-root managed subscriptions$/,/^## END dnscrypt-proxy-root managed subscriptions$/p' \
    "$MODULE_DIR/config/blocked-names.txt" | grep -v '^#'
}

test_subscription_formats_become_blocking_rules() {
  printf '%s\n' '[{"url":"https://lists.example/mixed.txt","enabled":true}]' \
    > "$MODULE_DIR/config/subscriptions.json"
  chmod 0600 "$MODULE_DIR/config/subscriptions.json"
  {
    printf '\357\273\277[Adblock Plus 2.0]\r\n'
    printf '%s\r\n' '! Title: mixed list' '# hosts comment' '' \
      '127.0.0.1 localhost' '::1 ip6-localhost' '0.0.0.0 0.0.0.0' \
      '0.0.0.0 hosts-v4.example' ':: hosts-v4.example' \
      '127.0.0.1	hosts-a.example hosts-b.example # two names' \
      '140.82.112.3 mapped.example' \
      '||adblock.example^' '||Important.Example^$important' '||zip^' \
      '||third-party.example^$third-party' '||path.example/ads^' '||ads*.wild.example^' \
      '||removed.example^' '||sub.removed.example^' '@@||removed.example^' \
      '||disabled.example^' '||disabled.example^$badfilter' \
      '/^ads[0-9]+\./' 'regex: `^ads[0-9`' 'page.example##.banner' \
      'plain.example' 'plain.example' '*.wildcard.example' '.dotted.example' \
      '=exact.example' 'tracker[0-9].example' 'ads.*' '*.*' 'open[0-9.example' \
      'not a rule' 'word'
  } > "$MOCK_SUBSCRIPTION_PAYLOAD"

  output=$(run_control apply-subscriptions 2>&1)
  status=$?
  assert_eq 0 "$status" "mixed subscription was not applied: $output" || return 1
  expected=$(printf '%s\n' hosts-v4.example hosts-a.example hosts-b.example \
    adblock.example important.example zip plain.example wildcard.example dotted.example \
    '=exact.example' 'tracker[0-9].example' 'ads.*')
  assert_eq "$expected" "$(managed_subscription_rules)" \
    'subscription formats were not converted to dnscrypt-proxy rules' || return 1
  assert_contains "$output" 'Subscription 1: 12 rules' 'converted rule count is not reported' || return 1
  assert_contains "$output" 'unsupported lines skipped' 'skipped lines are not reported'
}

test_subscription_exceptions_and_priorities() {
  printf '%s\n' '[{"url":"https://lists.example/exceptions.txt","enabled":true}]' \
    > "$MODULE_DIR/config/subscriptions.json"
  chmod 0600 "$MODULE_DIR/config/subscriptions.json"
  # An ordinary exception does not release an important rule. "badfilter" disables
  # one Adblock rule, not the hosts entry for the same name. No blocklist rule can
  # release a name below a blocked one, so that exception counts as skipped.
  printf '%s\n' \
    '||forced.example^' '||forced.example^$important' '@@||forced.example^' \
    '||released.example^$important' '@@||released.example^$important' \
    '||kept.example^' '||kept.example^$badfilter' '0.0.0.0 kept.example' \
    '||parent.example^' '@@||child.parent.example^' > "$MOCK_SUBSCRIPTION_PAYLOAD"

  output=$(run_control apply-subscriptions 2>&1)
  assert_eq 0 "$?" "a subscription with exceptions was not applied: $output" || return 1
  assert_eq "$(printf '%s\n' forced.example kept.example parent.example)" \
    "$(managed_subscription_rules)" 'exceptions released the wrong names' || return 1
  assert_contains "$output" 'Subscription 1: 3 rules, 0 duplicates, 1 unsupported lines skipped.' \
    'the exception below a blocked name is not reported'
}

test_subscription_without_usable_rules_is_rejected() {
  printf '%s\n' 'manual.example' > "$MODULE_DIR/config/blocked-names.txt"
  cp "$MODULE_DIR/config/blocked-names.txt" "$CURRENT_CASE_DIR/old-list"
  printf '%s\n' '[{"url":"https://lists.example/page.txt","enabled":true}]' \
    > "$MODULE_DIR/config/subscriptions.json"
  chmod 0600 "$MODULE_DIR/config/subscriptions.json"
  printf '%s\n' '<!DOCTYPE html>' '<html><body>' 'Please sign in' '</body></html>' \
    > "$MOCK_SUBSCRIPTION_PAYLOAD"

  output=$(run_control apply-subscriptions 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail 'a list without usable rules was reported as applied' || return 1
  assert_contains "$output" 'previous blocklist was kept' 'rejection does not say the old list is kept' || return 1
  assert_contains "$output" 'subscription 1 has no usable rules' 'rejection reason is missing' || return 1
  "$HOST_CMP" -s "$MODULE_DIR/config/blocked-names.txt" "$CURRENT_CASE_DIR/old-list" \
    || fail 'a rejected list changed the canonical blocklist'
}

test_dynamic_nx_log_path_and_disabled_nx_log() {
  config_file="$MODULE_DIR/config/dnscrypt-proxy.toml"
  printf '%s\n' \
    "user_name = '3003'" \
    "server_names = ['cloudflare']" \
    "listen_addresses = ['127.0.0.1:5354']" \
    '[query_log]' \
    "  file = '../data/custom-query.log'" \
    '[nx_log]' \
    "  file = '../data/custom-nx.log'" > "$config_file"
  : > "$MODULE_DIR/data/custom-query.log"
  MOCK_NX_LOG="$MODULE_DIR/data/custom-nx.log"
  : > "$MOCK_NX_LOG"

  output=$(run_control leak-test 2>&1)
  status=$?
  assert_eq 0 "$status" "leak test with custom nx log failed: $output" || return 1
  assert_contains "$output" '"status":"protected"' \
    "custom nx_log path was not used" || return 1
  assert_contains "$output" '"matched":4' "not all custom nx log entries matched" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'su 3003 -c ' \
    "leak-test did not snapshot daemon-owned logs as UID3003" || return 1
  assert_eq 2 "$(grep -c '^su 3003 -c ' "$MOCK_CALL_LOG")" \
    "leak-test did not snapshot both query and NX logs as UID3003" || return 1
  assert_eq 4 "$(wc -l < "$MOCK_NX_LOG" | tr -d ' ')" \
    "nslookup mock did not record four queries" || return 1
  assert_eq 4 "$(grep -c '^busybox timeout 8 nslookup ' "$MOCK_CALL_LOG")" \
    "system DNS leak-test triggers were not all bounded" || return 1

  printf '%s\n' \
    "user_name = '3003'" \
    "server_names = ['cloudflare']" \
    "listen_addresses = ['127.0.0.1:5354']" \
    '[query_log]' \
    "  file = '../data/custom-query.log'" > "$config_file"
  : > "$MODULE_DIR/data/custom-query.log"
  MOCK_NX_LOG="$MODULE_DIR/data/nx.log"
  : > "$MOCK_NX_LOG"
  output=$(run_control leak-test 2>&1)
  status=$?
  assert_eq 0 "$status" "leak test without nx_log failed: $output" || return 1
  assert_contains "$output" '"status":"leaking"' \
    "disabled nx_log incorrectly consumed a stale default nx.log" || return 1
  assert_eq 3 "$(grep -c '^su 3003 -c ' "$MOCK_CALL_LOG")" \
    "disabled nx_log caused an extra privileged log read" || return 1
  assert_eq 8 "$(grep -c '^busybox timeout 8 nslookup ' "$MOCK_CALL_LOG")" \
    "second leak-test run bypassed the bounded system resolver wrapper"
}

test_dns_test_uses_one_bounded_local_and_direct_query() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" \
    > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  MOCK_DAEMON_REQUIRE_CHECK_CONFIG_DIR=1
  MOCK_DAEMON_REQUIRE_SU=1
  export MOCK_DAEMON_REQUIRE_CHECK_CONFIG_DIR MOCK_DAEMON_REQUIRE_SU

  output=$(run_control dns-test dns.google 2>&1)
  status=$?
  assert_eq 0 "$status" "bounded DNS diagnostic failed: $output" || return 1
  assert_contains "$output" '"domain":"dns.google"' \
    "DNS diagnostic did not return the requested domain" || return 1
  assert_contains "$output" '"latency_ms":' \
    "DNS diagnostic omitted latency" || return 1
  DNS_TEST_JSON=$output "$HOST_NODE" -e 'JSON.parse(process.env.DNS_TEST_JSON)' 2>/dev/null ||
    fail "DNS diagnostic is not valid JSON: $output" || return 1
  assert_contains "$output" '"direct":"Server:  9.9.9.9|Address: 9.9.9.9:53"' \
    "DNS diagnostic lost the answer of the named destination" || return 1
  assert_eq 1 "$(grep -c '^daemon-resolve-config ' "$MOCK_CALL_LOG")" \
    "DNS diagnostic ran the local resolver more than once" || return 1
  assert_eq 1 "$(grep -c '^su 3003 -c ' "$MOCK_CALL_LOG")" \
    "DNS diagnostic did not run its one-shot resolver as UID3003" || return 1
  assert_eq 1 "$(grep -c '^busybox timeout 8 nslookup dns.google 9.9.9.9$' "$MOCK_CALL_LOG")" \
    "policy-affected DNS comparison was not bounded by eight seconds" || return 1
  assert_contains "$output" '"comparison_scope":"policy_affected"' \
    "strict-mode diagnostics claimed or implied a true policy bypass"
}

# Exercise production functions in the fixture without adding backend actions.
install_control_probe_body() {
  for probe_script in "$MODULE_DIR/scripts/dnscrypt-control.sh" "$BUSYBOX_CONTROL_SCRIPT"; do
    awk '/^if \[ -e "\$IMPORT_TRANSACTION_FILE"/ {exit} {print}' "$probe_script" > "$probe_script.probe"
    cat "$CURRENT_CASE_DIR/probe-body" >> "$probe_script.probe"
    mv "$probe_script.probe" "$probe_script"
  done
}

prepare_query_portability_fixture() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  MOCK_DAEMON_REQUIRE_CHECK_CONFIG_DIR=1
  MOCK_DAEMON_REQUIRE_SU=1
  export MOCK_DAEMON_REQUIRE_CHECK_CONFIG_DIR MOCK_DAEMON_REQUIRE_SU
}

test_query_timeout_absolute_and_standalone() {
  prepare_query_portability_fixture
  setup_ready_daemon_fixture
  link_host_tool timeout || return 1
  output=$(run_control probe-upstream 2>&1)
  status=$?
  assert_eq 0 "$status" "absolute timeout probe failed: $output" || return 1
  assert_file_contains "$MODULE_DIR/run/upstream-status.env" 'state=online' 'absolute probe is offline' || return 1

  # Confirm real standalone discovery, then map Android's immutable system
  # executable into the fixture. Never create or alter the host's /system.
  discovered=$(ASH_STANDALONE=1 "$HOST_BUSYBOX" sh -c 'command -v timeout')
  assert_eq timeout "$discovered" 'host BusyBox did not reproduce applet discovery' || return 1
  # Android commonly exposes timeout as a Toybox symlink. Preserve its invoked
  # name while validating the resolved binary and both paths' ancestry.
  ln -s timeout "$TOOL_BIN/system-timeout"
  for probe_script in "$MODULE_DIR/scripts/dnscrypt-control.sh" "$BUSYBOX_CONTROL_SCRIPT"; do
    sed "s#/system/bin/timeout#$TOOL_BIN/system-timeout#g" "$probe_script" > "$probe_script.new"
    mv "$probe_script.new" "$probe_script"
  done
  cat > "$CURRENT_CASE_DIR/probe-body" <<'PROBE'
command() {
  [ "$1" = -v ] && [ "$2" = timeout ] && { printf 'timeout\n'; return 0; }
  if [ "$1" = -v ]; then
    [ -x "$MOCK_QUERY_TOOL_ROOT/$2" ] || return 127
    printf '%s/%s\n' "$MOCK_QUERY_TOOL_ROOT" "$2"; return 0
  fi
  _probe_tool=$1; shift
  "$MOCK_QUERY_TOOL_ROOT/$_probe_tool" "$@"
}
has_cmd timeout || exit 1
[ "$(command -v timeout)" = timeout ] || exit 1
ensure_config || exit 1
local_dns_query dns.google 8 || exit $?
probe_upstream || exit $?
grep -qx state=online "$UPSTREAM_STATUS_FILE" || exit 1
for leftover in "$RUNTIME_ROOT/.config-check."*; do
  [ ! -e "$leftover" ] || exit 1
done
PROBE
  install_control_probe_body
  ASH_STANDALONE=1
  export ASH_STANDALONE
  output=$(run_control probe-upstream 2>&1)
  status=$?
  assert_eq 0 "$status" "standalone query/probe returned $status (126 is the regression): $output" || return 1
  assert_file_contains "$MOCK_CALL_LOG" "exec '$TOOL_BIN/system-timeout' '8'" \
    'UID3003 query did not use the absolute system timeout'
}

test_query_timeout_rejects_unsafe_paths() {
  prepare_query_portability_fixture
  link_host_tool timeout || return 1
  cat > "$CURRENT_CASE_DIR/probe-body" <<'PROBE'
command() {
  [ "$1" = -v ] && [ "$2" = timeout ] && { printf '%s\n' "$MOCK_TIMEOUT_DISCOVERY"; return 0; }
  if [ "$1" = -v ]; then
    [ -x "$MOCK_QUERY_TOOL_ROOT/$2" ] || return 127
    printf '%s/%s\n' "$MOCK_QUERY_TOOL_ROOT" "$2"; return 0
  fi
  _probe_tool=$1; shift
  "$MOCK_QUERY_TOOL_ROOT/$_probe_tool" "$@"
}
ensure_config || exit 1
local_dns_query dns.google 8
status=$?
[ "$status" -eq 126 ] || { echo "unsafe timeout returned $status"; exit 1; }
for leftover in "$RUNTIME_ROOT/.config-check."*; do
  [ ! -e "$leftover" ] || exit 1
done
PROBE
  install_control_probe_body
  for unsafe_timeout in timeout relative/timeout "/tmp/unsafe'path" /data/adb/ksu/bin/busybox; do
    MOCK_TIMEOUT_DISCOVERY=$unsafe_timeout
    export MOCK_TIMEOUT_DISCOVERY
    output=$(run_control probe-upstream 2>&1)
    assert_eq 0 "$?" "unsafe timeout was not rejected: $output" || return 1
  done
  MOCK_TIMEOUT_DISCOVERY="$TOOL_BIN/timeout"
  export MOCK_TIMEOUT_DISCOVERY
  for bad_spec in 'file:3003:755' 'file:0:777' 'parent:0:700' 'parent:0:777'; do
    case "$bad_spec" in file:*) MOCK_QUERY_BAD_PATH="$TOOL_BIN/timeout" ;; *) MOCK_QUERY_BAD_PATH="$TOOL_BIN" ;; esac
    MOCK_QUERY_BAD_ATTR=${bad_spec#*:}
    export MOCK_QUERY_BAD_PATH MOCK_QUERY_BAD_ATTR
    output=$(run_control probe-upstream 2>&1)
    assert_eq 0 "$?" "unsafe executable ancestry was accepted: $bad_spec: $output" || return 1
  done
  assert_eq 0 "$(grep -c '^daemon-resolve-config ' "$MOCK_CALL_LOG")" 'unsafe executable reached resolver'
}

test_query_snapshot_exact_cleanup_contract() {
  run_common_probe '
    exact="$RUNTIME_ROOT/.config-check.$$"
    manual="$RUNTIME_ROOT/.config-check.manual.$$"
    mkdir "$exact" "$manual" || exit 1
    chown 3003:0 "$exact" "$manual" || exit 1
    config_check_snapshot_is_owned "$exact" || exit 1
    if config_check_snapshot_is_owned "$manual"; then exit 1; fi
    if cleanup_config_check_snapshot "$manual"; then exit 1; fi
    [ -d "$manual" ] || exit 1
    cleanup_config_check_snapshot "$exact" || exit 1
    [ ! -e "$exact" ] && [ -d "$manual" ]
  ' || fail 'snapshot cleanup exact-path contract changed'
}

test_dns_test_monotonic_and_fallback_latency() {
  prepare_query_portability_fixture
  MOCK_QUERY_CLOCK_FILE="$CURRENT_CASE_DIR/clock"
  export MOCK_QUERY_CLOCK_FILE
  cat > "$TOOL_BIN/date" <<'DATE'
#!/bin/sh
case "$1" in
  +%s%N)
    if [ "${MOCK_QUERY_SECONDS_ONLY:-0}" = 1 ]; then printf '200%%N\n'; else cat "$MOCK_QUERY_CLOCK_FILE"; fi
    ;;
  +%s) value=$(cat "$MOCK_QUERY_CLOCK_FILE"); echo "$((value / 1000000000))" ;;
  *) printf '2026-09-29 00:00:00\n' ;;
esac
DATE
  chmod 0755 "$TOOL_BIN/date"
  for timing_case in uptime fallback-backwards fallback-forward fallback-seconds source-lost; do
    printf '200000000000\n' > "$MOCK_QUERY_CLOCK_FILE"
    MOCK_QUERY_CLOCK_AFTER=199526000000
    MOCK_QUERY_UPTIME_AFTER=
    MOCK_QUERY_SECONDS_ONLY=0
    case "$timing_case" in
      uptime|source-lost)
        printf '100.250 50.00\n' > "$DNSCRYPT_PROC_ROOT/uptime"
        MOCK_QUERY_UPTIME_AFTER='100.375 50.00'
        expected_latency=125
        if [ "$timing_case" = source-lost ]; then MOCK_QUERY_UPTIME_AFTER=invalid; expected_latency=0; fi
        ;;
      fallback-backwards) rm -f "$DNSCRYPT_PROC_ROOT/uptime"; expected_latency=0 ;;
      fallback-forward) printf 'invalid\n' > "$DNSCRYPT_PROC_ROOT/uptime"; MOCK_QUERY_CLOCK_AFTER=200250000000; expected_latency=250 ;;
      fallback-seconds) rm -f "$DNSCRYPT_PROC_ROOT/uptime"; MOCK_QUERY_SECONDS_ONLY=1; expected_latency=0 ;;
    esac
    export MOCK_QUERY_CLOCK_AFTER MOCK_QUERY_UPTIME_AFTER
    export MOCK_QUERY_SECONDS_ONLY
    : > "$MOCK_CALL_LOG"
    output=$(run_control dns-test dns.google 2>&1)
    assert_eq 0 "$?" "$timing_case DNS test failed: $output" || return 1
    assert_contains "$output" "\"latency_ms\":$expected_latency," "$timing_case elapsed time incorrect: $output" || return 1
    assert_eq 1 "$(grep -c '^daemon-resolve-config ' "$MOCK_CALL_LOG")" 'timing performed multiple local queries' || return 1
  done
}

test_resolver_rtt_log_parsing() {
  config_file="$MODULE_DIR/config/dnscrypt-proxy.toml"
  printf '%s\n' \
    "user_name = '3003'" \
    "server_names = ['cloudflare', 'quad9-dnscrypt-ip4-filter-pri', 'missing']" \
    "listen_addresses = ['127.0.0.1:5354']" > "$config_file"
  printf '%s\n' \
    '[2026-08-28 10:00:00] [cloudflare] OK (DoH) - rtt: 91ms' \
    '[2026-08-28 10:00:01] [cloudflare] OK (DoH) - rtt: 17ms' \
    '[2026-08-28 10:00:02] [not-cloudflare] OK (DoH) - rtt: 1ms' \
    '[2026-08-28 10:00:03] [quad9-dnscrypt-ip4-filter-pri] OK (DNSCrypt) - rtt: 44ms' \
    > "$MODULE_DIR/logs/service.log"

  output=$(run_control ping-resolver cloudflare 2>&1)
  assert_eq '{"name":"cloudflare","latency_ms":17}' "$output" \
    "latest exact resolver RTT was not returned" || return 1
  output=$(run_control ping-resolver quad9-dnscrypt-ip4-filter-pri 2>&1)
  assert_eq '{"name":"quad9-dnscrypt-ip4-filter-pri","latency_ms":44}' "$output" \
    "service log RTT fallback was not returned" || return 1
  output=$(run_control ping-resolver missing 2>&1)
  assert_contains "$output" '"latency_ms":-1' "missing RTT was reported as a real latency" || return 1
  output=$(run_control ping-all 2>&1)
  assert_contains "$output" '"name":"cloudflare","latency_ms":17' \
    "ping-all missed custom proxy log RTT" || return 1
  assert_contains "$output" '"name":"quad9-dnscrypt-ip4-filter-pri","latency_ms":44' \
    "ping-all missed service log RTT" || return 1
  assert_contains "$output" '"name":"missing","latency_ms":-1' \
    "ping-all did not mark unavailable RTT"
}

test_protocol_status_counts_auto_selected_live_resolvers() {
  config_file="$MODULE_DIR/config/dnscrypt-proxy.toml"
  printf '%s\n' \
    "user_name = '3003'" \
    "server_names = []" \
    "dnscrypt_servers = true" \
    "doh_servers = false" \
    "odoh_servers = false" \
    "listen_addresses = ['127.0.0.1:5354']" > "$config_file"
  printf '%s\n' \
    '[2026-09-29 19:11:55] Server with the lowest initial latency: cs-singapore (rtt: 74ms), live servers: 12' \
    '[2026-09-29 19:11:56] Server with the lowest initial latency: cs-singapore (rtt: 73ms), live servers: 175' \
    > "$MODULE_DIR/logs/service.log"

  start_protocol_count_daemon 175 || return 1
  output=$(run_control protocol-status 2>&1)
  status=$?
  assert_eq 0 "$status" "protocol-status rejected automatic resolver selection: $output" || return 1
  assert_contains "$output" '"active_resolvers":175' \
    "automatic resolver selection did not report dnscrypt-proxy's live server count: $output" || return 1

  printf '%s\n' \
    "user_name = '3003'" \
    "server_names = ['cloudflare']" \
    "dnscrypt_servers = true" \
    "doh_servers = true" \
    "odoh_servers = false" \
    "listen_addresses = ['127.0.0.1:5354']" > "$config_file"
  printf '%s\n' \
    '[2026-09-29 19:12:00] [cloudflare] OK (DoH) - rtt: 17ms' \
    '[2026-09-29 19:12:00] Server with the lowest initial latency: cloudflare (rtt: 17ms), live servers: 175' \
    > "$MODULE_DIR/logs/service.log"

  output=$(run_control protocol-status 2>&1)
  status=$?
  assert_eq 0 "$status" "protocol-status rejected explicit resolver selection: $output" || return 1
  assert_contains "$output" '"active_resolvers":1' \
    "explicit resolver selection stopped counting only configured resolvers: $output"
}

setup_protocol_resolver_fixture() {
  printf '%s\n' \
    "user_name = '3003'" \
    "$1" \
    'dnscrypt_servers = true' \
    'doh_servers = true' \
    'odoh_servers = false' \
    "listen_addresses = ['127.0.0.1:5354']" \
    > "$MODULE_DIR/config/dnscrypt-proxy.toml"
  printf '%s\n' \
    '[NOTICE] [cloudflare] OK (DoH) - rtt: 17ms' \
    '[NOTICE] [other-resolver] OK (DNSCrypt) - rtt: 20ms' \
    '[NOTICE] Server with the lowest initial latency: cloudflare (rtt: 17ms), live servers: 175' \
    > "$MODULE_DIR/logs/service.log"
}

assert_protocol_resolver_count() {
  expected_count=$1
  output=$(run_control protocol-status 2>&1)
  status=$?
  assert_eq 0 "$status" "protocol-status failed: $output" || return 1
  assert_contains "$output" "\"active_resolvers\":$expected_count}" \
    "protocol-status returned the wrong resolver count: $output"
}

test_protocol_status_compact_empty_array() {
  setup_protocol_resolver_fixture 'server_names=[]'
  start_protocol_count_daemon 175 || return 1
  assert_protocol_resolver_count 175
}

test_protocol_status_spaced_empty_array() {
  setup_protocol_resolver_fixture '  server_names = [ ] # automatic selection'
  start_protocol_count_daemon 175 || return 1
  assert_protocol_resolver_count 175 || return 1
  setup_protocol_resolver_fixture 'server_names = [ ]'
  assert_protocol_resolver_count 175
}

test_protocol_status_indented_explicit_array() {
  setup_protocol_resolver_fixture "  server_names = ['cloudflare']"
  assert_protocol_resolver_count 1
}

test_protocol_status_multiline_arrays() {
  setup_protocol_resolver_fixture '  server_names = [ # automatic selection
  ]'
  start_protocol_count_daemon 175 || return 1
  assert_protocol_resolver_count 175 || return 1
  setup_protocol_resolver_fixture '  server_names = [
    "cloudflare", # this name has a successful RTT
    "unavailable", # this name does not
  ]'
  assert_protocol_resolver_count 1
}

test_protocol_status_large_service_log() {
  setup_protocol_resolver_fixture 'server_names = []'
  # Exceed the old 16 MiB whole-file limit; keep two summaries near the tail
  # so the latest count, rather than the first match, must be reported.
  "$HOST_NODE" -e '
    const fs = require("fs");
    fs.writeFileSync(process.argv[1], Buffer.alloc(17 * 1024 * 1024, 10));
    fs.appendFileSync(process.argv[1], "[NOTICE] live servers: 12\n[NOTICE] live servers: 175\n");
  ' "$MODULE_DIR/logs/service.log" || return 1
  start_protocol_count_daemon 175 || return 1
  assert_protocol_resolver_count 175
}

start_protocol_count_daemon() {
  PROTOCOL_COUNT_DAEMON=1
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state"
  MOCK_DAEMON_LIVE_COUNT=${1:-175}
  export MOCK_DAEMON_LIVE_COUNT
  output=$(run_control start 2>&1)
  status=$?
  assert_eq "${2:-0}" "$status" "resolver-count daemon startup returned unexpected status: $output"
}

test_protocol_status_count_after_policy_failure() {
  setup_protocol_resolver_fixture 'server_names = []'
  PROTOCOL_COUNT_DAEMON=1
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  printf '%s\n' strict > "$MODULE_DIR/state/dns-mode.state"
  MOCK_DAEMON_LIVE_COUNT=175
  MOCK_SETTINGS_FAIL_MODE_PUT=1
  export MOCK_DAEMON_LIVE_COUNT MOCK_SETTINGS_FAIL_MODE_PUT
  output=$(run_control start 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail 'policy failure was reported as startup success' || return 1
  assert_contains "$output" 'locally ready' 'policy failure lost local readiness description' || return 1
  run_common_probe 'is_dnscrypt_ready' || fail 'policy failure killed the locally ready daemon' || return 1
  assert_protocol_resolver_count 175
}

test_protocol_status_count_repair_on_ready_start() {
  setup_protocol_resolver_fixture 'server_names = []'
  start_protocol_count_daemon 175 || return 1
  original_pid=$(cat "$MODULE_DIR/run/dnscrypt-proxy.pid")
  for policy_outcome in success failure; do
    rm -f "$MODULE_DIR/run/active-resolvers.state"
    assert_protocol_resolver_count 0 || return 1
    case "$policy_outcome" in
      success) printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state" ;;
      failure)
        printf '%s\n' strict > "$MODULE_DIR/state/dns-mode.state"
        MOCK_SETTINGS_FAIL_MODE_PUT=1
        export MOCK_SETTINGS_FAIL_MODE_PUT
        ;;
    esac
    output=$(run_control start 2>&1)
    status=$?
    case "$policy_outcome" in
      success) assert_eq 0 "$status" "ready repair failed: $output" || return 1 ;;
      failure)
        [ "$status" -ne 0 ] || fail 'failed policy repair was reported healthy' || return 1
        assert_contains "$output" 'locally ready' 'ready daemon was not preserved' || return 1
        ;;
    esac
    assert_eq "$original_pid" "$(cat "$MODULE_DIR/run/dnscrypt-proxy.pid")" 'repair replaced the ready daemon' || return 1
    run_common_probe 'is_dnscrypt_ready' || return 1
    assert_protocol_resolver_count 175 || return 1
  done
}

test_protocol_status_count_publication_failure_is_visible() {
  setup_protocol_resolver_fixture 'server_names = []'
  MOCK_MV_MODE=fail
  MOCK_INSTALL_TARGET="$MODULE_DIR/run/active-resolvers.state"
  export MOCK_MV_MODE MOCK_INSTALL_TARGET
  start_protocol_count_daemon 175 1 || return 1
  assert_contains "$output" 'locally ready' 'publication failure hid local readiness' || return 1
  assert_contains "$output" 'resolver count' 'publication failure was not reported' || return 1
  run_common_probe 'is_dnscrypt_ready' || return 1
  assert_protocol_resolver_count 0 || return 1
  MOCK_MV_MODE=success
  export MOCK_MV_MODE
  output=$(run_control start 2>&1)
  assert_eq 0 "$?" "publication retry failed: $output" || return 1
  assert_protocol_resolver_count 175
}

test_protocol_status_count_repair_rejects_untrusted_origin() {
  setup_protocol_resolver_fixture 'server_names = []'
  start_protocol_count_daemon 175 || return 1
  count_pid=$(cat "$MODULE_DIR/run/dnscrypt-proxy.pid")
  cp "$DNSCRYPT_PROC_ROOT/$count_pid/stat" "$CURRENT_CASE_DIR/original.stat"
  cp "$MODULE_DIR/logs/service.log" "$CURRENT_CASE_DIR/original.log"
  rm -f "$MODULE_DIR/run/active-resolvers.state"
  for invalid_origin in boot ticks missing replaced symlink; do
    case "$invalid_origin" in
      boot) printf '%s\n' another-boot > "$DNSCRYPT_PROC_SYS_ROOT/kernel/random/boot_id" ;;
      ticks) awk '{$22=$22+1; print}' "$CURRENT_CASE_DIR/original.stat" > "$DNSCRYPT_PROC_ROOT/$count_pid/stat" ;;
      missing) printf '%s\n' '[NOTICE] live servers: 999' > "$MODULE_DIR/logs/service.log" ;;
      replaced|symlink)
        mv "$MODULE_DIR/logs/service.log" "$CURRENT_CASE_DIR/moved.log"
        if [ "$invalid_origin" = replaced ]; then
          cp "$CURRENT_CASE_DIR/moved.log" "$MODULE_DIR/logs/service.log"
        else
          ln -s "$CURRENT_CASE_DIR/moved.log" "$MODULE_DIR/logs/service.log"
        fi
        ;;
    esac
    output=$(run_control start 2>&1)
    status=$?
    [ "$status" -ne 0 ] || fail "$invalid_origin origin was reported repaired: $output" || return 1
    assert_protocol_resolver_count 0 || return 1
    [ ! -e "$MODULE_DIR/run/active-resolvers.state" ] || fail "$invalid_origin origin published state" || return 1
    case "$invalid_origin" in
      boot) printf '%s\n' fixture-boot-id > "$DNSCRYPT_PROC_SYS_ROOT/kernel/random/boot_id" ;;
      ticks) cp "$CURRENT_CASE_DIR/original.stat" "$DNSCRYPT_PROC_ROOT/$count_pid/stat" ;;
      missing) cat "$CURRENT_CASE_DIR/original.log" > "$MODULE_DIR/logs/service.log" ;;
      replaced|symlink)
        rm "$MODULE_DIR/logs/service.log"
        mv "$CURRENT_CASE_DIR/moved.log" "$MODULE_DIR/logs/service.log"
        ;;
    esac
  done
  run_control start >/dev/null 2>&1 || return 1
  assert_protocol_resolver_count 175
}

test_protocol_status_count_repair_shutdown_race() {
  setup_protocol_resolver_fixture 'server_names = []'
  start_protocol_count_daemon 175 || return 1
  rm -f "$MODULE_DIR/run/active-resolvers.state"
  cat > "$TOOL_BIN/mktemp" <<'EOF'
#!/bin/sh
case "$1" in
  */.active-resolvers.XXXXXX) : > "$MODULE_DIR/state/shutdown-requested" ;;
esac
exec "$MOCK_HOST_MKTEMP" "$@"
EOF
  output=$(run_control start 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail 'shutdown during repair was reported successful' || return 1
  [ ! -e "$MODULE_DIR/run/active-resolvers.state" ] || fail 'shutdown during repair republished state' || return 1
  assert_protocol_resolver_count 0
}

test_protocol_status_preserves_count_after_log_growth() {
  setup_protocol_resolver_fixture 'server_names = []'
  start_protocol_count_daemon 175 || return 1
  assert_file_contains "$MODULE_DIR/logs/service.log" 'live servers: 175' \
    'startup did not record the live count' || return 1
  # Do not query protocol-status before this append: lifecycle must preserve
  # the count even if nobody read status while the summary was near EOF.
  "$HOST_NODE" -e '
    require("fs").appendFileSync(process.argv[1], Buffer.alloc(17 * 1024 * 1024, 10));
  ' "$MODULE_DIR/logs/service.log" || return 1
  assert_protocol_resolver_count 175
}

test_protocol_status_count_after_delayed_summary() {
  setup_protocol_resolver_fixture 'server_names = []'
  # Local listener readiness can precede the upstream resolver refresh.
  start_protocol_count_daemon unavailable || return 1
  assert_protocol_resolver_count 0 || return 1
  printf '%s\n' '[NOTICE] live servers: 175' >> "$MODULE_DIR/logs/service.log"
  "$HOST_NODE" -e '
    require("fs").appendFileSync(process.argv[1], Buffer.alloc(17 * 1024 * 1024, 10));
  ' "$MODULE_DIR/logs/service.log" || return 1
  assert_protocol_resolver_count 175 || return 1
  rm "$MODULE_DIR/logs/service.log"
  assert_protocol_resolver_count 175
}

test_protocol_status_pending_count_trust() {
  setup_protocol_resolver_fixture 'server_names=[]'
  start_protocol_count_daemon unavailable || return 1
  count_state="$MODULE_DIR/run/active-resolvers.state"
  assert_file_contains "$count_state" ' pending ' 'startup did not record its pending generation' || return 1
  cp "$count_state" "$CURRENT_CASE_DIR/pending-count"
  printf '%s\n' next-boot-id > "$DNSCRYPT_PROC_SYS_ROOT/kernel/random/boot_id"
  printf '%s\n' '[NOTICE] live servers: 175' >> "$MODULE_DIR/logs/service.log"
  assert_protocol_resolver_count 0 || return 1
  cmp "$count_state" "$CURRENT_CASE_DIR/pending-count" || fail 'stale pending state was rewritten' || return 1
  printf '%s\n' fixture-boot-id > "$DNSCRYPT_PROC_SYS_ROOT/kernel/random/boot_id"
  mv "$MODULE_DIR/logs/service.log" "$CURRENT_CASE_DIR/original-service.log"
  printf '%s\n' '[NOTICE] live servers: 999' > "$MODULE_DIR/logs/service.log"
  assert_protocol_resolver_count 0 || return 1
  mv "$CURRENT_CASE_DIR/original-service.log" "$MODULE_DIR/logs/service.log"
  assert_protocol_resolver_count 175
}

test_protocol_status_current_generation_state() {
  setup_protocol_resolver_fixture 'server_names=[]'
  start_protocol_count_daemon 175 || return 1
  count_state="$MODULE_DIR/run/active-resolvers.state"
  [ -f "$count_state" ] && [ ! -L "$count_state" ] \
    || fail 'successful startup did not publish a regular count state' || return 1
  identity=$(run_common_probe "stat -c '%u:%g:%a' '$count_state'")
  assert_eq '0:0:600' "$identity" 'count state is not control-only' || return 1
  [ "$(wc -c < "$count_state")" -le 160 ] || fail 'count state is not bounded' || return 1
  assert_eq 1 "$(wc -l < "$count_state" | tr -d ' ')" 'count state is not one complete record' || return 1
  # Once startup has published the count, status must not need the log at all.
  rm -f "$MODULE_DIR/logs/service.log"
  assert_protocol_resolver_count 175
}

test_protocol_status_rejects_bad_count_state() {
  setup_protocol_resolver_fixture 'server_names=[]'
  start_protocol_count_daemon 175 || return 1
  count_state="$MODULE_DIR/run/active-resolvers.state"
  valid_record=$(cat "$count_state")
  printf ' \n%s\n' "$valid_record" > "$count_state"
  assert_protocol_resolver_count 0 || return 1
  for invalid_record in '' '175' 'v1 fixture-boot-id 1 2 invalid' \
    'v1 fixture-boot-id 1 2 175 extra'; do
    printf '%s\n' "$invalid_record" > "$count_state"
    assert_protocol_resolver_count 0 || return 1
  done
  "$HOST_NODE" -e 'require("fs").writeFileSync(process.argv[1], "x".repeat(257))' "$count_state"
  assert_protocol_resolver_count 0
}

test_protocol_status_rejects_stale_generation() {
  setup_protocol_resolver_fixture 'server_names=[]'
  start_protocol_count_daemon 175 || return 1
  count_pid=$(cat "$MODULE_DIR/run/dnscrypt-proxy.pid")
  cp "$DNSCRYPT_PROC_ROOT/$count_pid/stat" "$CURRENT_CASE_DIR/current.stat"
  # Same PID and argv, different kernel start time: model PID reuse.
  awk '{$22=$22+1; print}' "$CURRENT_CASE_DIR/current.stat" > "$DNSCRYPT_PROC_ROOT/$count_pid/stat"
  assert_protocol_resolver_count 0 || return 1
  cp "$CURRENT_CASE_DIR/current.stat" "$DNSCRYPT_PROC_ROOT/$count_pid/stat"
  printf '%s\n' next-boot-id > "$DNSCRYPT_PROC_SYS_ROOT/kernel/random/boot_id"
  assert_protocol_resolver_count 0 || return 1
  printf '%s\n' fixture-boot-id > "$DNSCRYPT_PROC_SYS_ROOT/kernel/random/boot_id"
  printf 'pid=%s\ndeadline=9999999999\n' "$count_pid" > "$MODULE_DIR/run/startup.state"
  assert_protocol_resolver_count 0
}

test_protocol_status_missing_count_state() {
  setup_protocol_resolver_fixture 'server_names=[]'
  start_protocol_count_daemon 175 || return 1
  rm -f "$MODULE_DIR/run/active-resolvers.state"
  # An arbitrary old summary must not bootstrap a count for a live PID.
  assert_protocol_resolver_count 0
}

test_protocol_status_count_state_trust() {
  setup_protocol_resolver_fixture 'server_names=[]'
  start_protocol_count_daemon 175 || return 1
  count_state="$MODULE_DIR/run/active-resolvers.state"
  run_common_probe "chmod 0644 '$count_state'" || return 1
  assert_protocol_resolver_count 0 || return 1
  run_common_probe "chmod 0600 '$count_state'" || return 1
  MOCK_STAT_UNTRUSTED_PATH=$count_state
  export MOCK_STAT_UNTRUSTED_PATH
  assert_protocol_resolver_count 0 || return 1
  MOCK_STAT_UNTRUSTED_PATH=
  mv "$count_state" "$CURRENT_CASE_DIR/count-state-target"
  ln -s "$CURRENT_CASE_DIR/count-state-target" "$count_state"
  assert_protocol_resolver_count 0 || return 1
  rm "$count_state"
  cp "$CURRENT_CASE_DIR/count-state-target" "$count_state"
  run_common_probe "chmod 0777 '$MODULE_DIR/run'" || return 1
  assert_protocol_resolver_count 0
}

test_protocol_status_count_state_atomic_failure() {
  setup_protocol_resolver_fixture 'server_names=[]'
  MOCK_MV_MODE=fail
  MOCK_INSTALL_TARGET="$MODULE_DIR/run/active-resolvers.state"
  export MOCK_MV_MODE MOCK_INSTALL_TARGET
  start_protocol_count_daemon 175 1 || return 1
  assert_protocol_resolver_count 0 || return 1
  [ ! -e "$MOCK_INSTALL_TARGET" ] || fail 'failed rename published state' || return 1
  for count_temp in "$MODULE_DIR/run"/.active-resolvers.*; do
    [ ! -e "$count_temp" ] || fail 'failed publication leaked a temporary count state' || return 1
  done
}

test_protocol_status_count_lifecycle() {
  setup_protocol_resolver_fixture 'server_names=[]'
  start_protocol_count_daemon 175 || return 1
  count_state="$MODULE_DIR/run/active-resolvers.state"
  cp "$count_state" "$CURRENT_CASE_DIR/old-count"
  run_control stop >/dev/null 2>&1 || return 1
  [ ! -e "$count_state" ] || fail 'stop retained count state' || return 1
  assert_protocol_resolver_count 0 || return 1
  cp "$CURRENT_CASE_DIR/old-count" "$count_state"
  MOCK_DAEMON_START_MODE='exit'
  export MOCK_DAEMON_START_MODE
  if run_control start >/dev/null 2>&1; then
    fail 'failed generation B was reported started'; return 1
  fi
  assert_protocol_resolver_count 0 || return 1
  MOCK_DAEMON_START_MODE=success
  start_protocol_count_daemon 23 || return 1
  assert_protocol_resolver_count 23 || return 1
  # A successful new generation without a summary must not inherit 23 or 175.
  MOCK_DAEMON_LIVE_COUNT=
  run_control restart >/dev/null 2>&1 || return 1
  assert_protocol_resolver_count 0 || return 1
  MOCK_DAEMON_LIVE_COUNT=7
  run_control restart >/dev/null 2>&1 || return 1
  assert_protocol_resolver_count 7 || return 1
  : > "$MODULE_DIR/state/shutdown-requested"
  assert_protocol_resolver_count 0 || return 1
  run_control shutdown-stop >/dev/null 2>&1 || return 1
  [ ! -e "$count_state" ] || fail 'shutdown retained count state'
}

test_protocol_status_count_after_daemon_crash() {
  setup_protocol_resolver_fixture 'server_names=[]'
  start_protocol_count_daemon 175 || return 1
  count_pid=$(cat "$MODULE_DIR/run/dnscrypt-proxy.pid")
  "$HOST_KILL" -KILL "$count_pid" || return 1
  # Model removal of procfs entries after exit/reaping, without a control stop.
  rm -f "$DNSCRYPT_PROC_ROOT/$count_pid/cmdline"
  assert_protocol_resolver_count 0 || return 1
  MOCK_DAEMON_START_MODE='exit'
  export MOCK_DAEMON_START_MODE
  if run_control start >/dev/null 2>&1; then
    fail 'failed replacement daemon was reported started'; return 1
  fi
  assert_protocol_resolver_count 0
}

test_protocol_status_count_writer_rejects_symlink() {
  setup_protocol_resolver_fixture 'server_names=[]'
  printf '%s\n' preserved > "$CURRENT_CASE_DIR/count-victim"
  ln -s "$CURRENT_CASE_DIR/count-victim" "$MODULE_DIR/run/active-resolvers.state"
  start_protocol_count_daemon 175 1 || return 1
  assert_protocol_resolver_count 0 || return 1
  assert_eq preserved "$(cat "$CURRENT_CASE_DIR/count-victim")" 'state writer followed a symlink'
}

test_protocol_status_count_writer_rejects_unsafe_temp() {
  setup_protocol_resolver_fixture 'server_names=[]'
  printf '%s\n' preserved > "$MODULE_DIR/count-victim"
  chmod 0644 "$MODULE_DIR/count-victim"
  cat > "$TOOL_BIN/mktemp" <<'EOF'
#!/bin/sh
case "$1" in
  */.active-resolvers.XXXXXX)
    forced_path=${1%XXXXXX}forced
    ln -s "$MODULE_DIR/count-victim" "$forced_path" || exit 1
    printf '%s\n' "$forced_path"
    ;;
  *) exec "$MOCK_HOST_MKTEMP" "$@" ;;
esac
EOF
  start_protocol_count_daemon 175 1 || return 1
  assert_protocol_resolver_count 0 || return 1
  assert_eq preserved "$(cat "$MODULE_DIR/count-victim")" 'temporary state followed a symlink' || return 1
  assert_eq 644 "$("$HOST_STAT" -c %a "$MODULE_DIR/count-victim")" 'temporary state changed symlink target mode'
}

test_protocol_status_rejects_unsafe_service_log() {
  setup_protocol_resolver_fixture 'server_names=[]'
  mv "$MODULE_DIR/logs/service.log" "$CURRENT_CASE_DIR/untrusted.log"
  ln -s "$CURRENT_CASE_DIR/untrusted.log" "$MODULE_DIR/logs/service.log"
  start_protocol_count_daemon 175 1 || return 1
  assert_protocol_resolver_count 0
}


test_runtime_private_umask_fresh_files() {
  setup_protocol_resolver_fixture 'server_names=[]'
  rm -f "$MODULE_DIR/logs/service.log" "$MODULE_DIR/logs/control.log"
  previous_umask=$(umask)
  umask 000
  start_protocol_count_daemon 175
  status=$?
  umask "$previous_umask"
  [ "$status" -eq 0 ] || return 1
  for private_file in logs/service.log run/dnscrypt-proxy.pid run/active-resolvers.state; do
    assert_eq 600 "$("$HOST_STAT" -c %a "$MODULE_DIR/$private_file")" "$private_file inherited permissive umask" || return 1
  done
  assert_file_contains "$MODULE_DIR/logs/service.log" 'dnscrypt-resolver-origin=v1' 'startup origin is missing' || return 1
  output=$(run_control status 2>&1)
  assert_contains "$output" '"start_failure":"none"' 'fresh private startup recorded a failure' || return 1
  assert_protocol_resolver_count 175
}

test_status_reports_the_module_version() {
  printf '%s\n' id=dnscrypt-proxy-root version=v9.8.7 versionCode=1 > "$MODULE_DIR/module.prop"
  output=$(run_control status 2>&1)
  assert_contains "$output" '"module_version":"v9.8.7"' 'status omits the module.prop version' || return 1
  printf '%s\n' 'version=v1"<b>' > "$MODULE_DIR/module.prop"
  output=$(run_control status 2>&1)
  assert_contains "$output" '"module_version":""' 'status exposes a malformed version' || return 1
  rm -f "$MODULE_DIR/module.prop"
  output=$(run_control status 2>&1)
  assert_contains "$output" '"module_version":""' 'status fails without module.prop'
}

test_runtime_private_normalization_trusted_files() {
  for private_file in logs/service.log logs/control.log logs/update.log \
    run/dnscrypt-proxy.pid run/control.lock run/runtime-tree.lock run/update.lock \
    run/watchdog-start.lock run/last-update-check state/dns-mode.state; do
    printf '%s\n' fixture > "$MODULE_DIR/$private_file"
    chmod 0666 "$MODULE_DIR/$private_file"
  done
  run_common_probe ':' || return 1
  for private_file in logs/service.log logs/control.log logs/update.log \
    run/dnscrypt-proxy.pid run/control.lock run/runtime-tree.lock run/update.lock \
    run/watchdog-start.lock run/last-update-check state/dns-mode.state; do
    assert_eq 600 "$("$HOST_STAT" -c %a "$MODULE_DIR/$private_file")" "$private_file was not normalized" || return 1
    assert_eq fixture "$(cat "$MODULE_DIR/$private_file")" "$private_file contents changed" || return 1
  done
}

test_runtime_private_normalization_rejects_untrusted_paths() {
  private_log="$MODULE_DIR/logs/service.log"
  printf '%s\n' victim > "$CURRENT_CASE_DIR/victim"
  chmod 0666 "$CURRENT_CASE_DIR/victim"
  ln -s "$CURRENT_CASE_DIR/victim" "$private_log"
  run_common_probe 'if repair_private_root_file "$SERVICE_LOG"; then exit 1; fi' || return 1
  assert_eq 666 "$("$HOST_STAT" -c %a "$CURRENT_CASE_DIR/victim")" 'normalization followed a symlink' || return 1
  rm "$private_log"
  printf '%s\n' original > "$private_log"
  chmod 0666 "$private_log"
  MOCK_STAT_UNTRUSTED_PATH="$private_log"
  export MOCK_STAT_UNTRUSTED_PATH
  run_common_probe 'if repair_private_root_file "$SERVICE_LOG"; then exit 1; fi' || return 1
  assert_eq 666 "$("$HOST_STAT" -c %a "$private_log")" 'normalization adopted an untrusted owner' || return 1
  unset MOCK_STAT_UNTRUSTED_PATH
  rm "$private_log"
  mkdir "$private_log"
  run_common_probe 'if repair_private_root_file "$SERVICE_LOG"; then exit 1; fi' || return 1
}

test_runtime_private_normalization_rejects_parent() {
  private_log="$MODULE_DIR/logs/service.log"
  printf '%s\n' original > "$private_log"
  for parent_fault in writable owner symlink; do
    chmod 0666 "$private_log"
    case "$parent_fault" in
      writable) chmod 0777 "$MODULE_DIR/logs" ;;
      owner) MOCK_STAT_UNTRUSTED_PATH="$MODULE_DIR/logs"; export MOCK_STAT_UNTRUSTED_PATH ;;
      symlink)
        mv "$MODULE_DIR/logs" "$CURRENT_CASE_DIR/other-logs"
        ln -s "$CURRENT_CASE_DIR/other-logs" "$MODULE_DIR/logs"
        ;;
    esac
    run_common_probe 'if repair_private_root_file "$SERVICE_LOG"; then exit 1; fi' || fail "$parent_fault parent was accepted" || return 1
    assert_eq 666 "$("$HOST_STAT" -c %a "$private_log")" "$parent_fault parent was hidden by chmod" || return 1
    case "$parent_fault" in
      writable) chmod 0755 "$MODULE_DIR/logs" ;;
      owner) unset MOCK_STAT_UNTRUSTED_PATH ;;
      symlink) rm "$MODULE_DIR/logs"; mv "$CURRENT_CASE_DIR/other-logs" "$MODULE_DIR/logs" ;;
    esac
  done
}

test_runtime_private_resolver_trust_still_rejects_unsafe_mode() {
  setup_protocol_resolver_fixture 'server_names=[]'
  cat > "$CURRENT_CASE_DIR/probe-body" <<'PROBE'
chmod 0666 "$SERVICE_LOG" || exit 1
if active_resolver_log_origin; then exit 1; fi
PROBE
  install_control_probe_body
  run_control protocol-status >/dev/null 2>&1 || fail 'resolver trust accepted an unsafe log mode'
}

test_runtime_private_umask_repairs_existing_service_log() {
  setup_protocol_resolver_fixture 'server_names=[]'
  chmod 0666 "$MODULE_DIR/logs/service.log"

  PROTOCOL_COUNT_DAEMON=1
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state"
  MOCK_DAEMON_LIVE_COUNT=175
  export MOCK_DAEMON_LIVE_COUNT

  previous_umask=$(umask)
  umask 000
  output=$(run_control start 2>&1)
  status=$?
  umask "$previous_umask"

  assert_eq 0 "$status" "permissive inherited umask broke startup: $output" || return 1
  assert_eq 600 "$("$HOST_STAT" -c %a "$MODULE_DIR/logs/service.log")"     'startup did not repair an existing root-owned service.log to 0600' || return 1
  assert_eq 600 "$("$HOST_STAT" -c %a "$MODULE_DIR/run/dnscrypt-proxy.pid")"     'startup inherited a permissive umask for the PID record' || return 1
  assert_eq 600 "$("$HOST_STAT" -c %a "$MODULE_DIR/run/active-resolvers.state")"     'resolver count state is not private under a permissive inherited umask' || return 1
  assert_protocol_resolver_count 175
}

test_firewall_rule_cleanup_is_idempotent() {
  setup_ready_daemon_fixture
  printf '%s\n' strict > "$MODULE_DIR/state/dns-mode.state"
  printf '%s\n' present > "$MOCK_MANAGED_FIREWALL_POLICY_FILE"
  MOCK_MANAGED_FIREWALL_POLICY=present
  MOCK_FIREWALL_STATEFUL=1
  printf '%s\n' fixture-boot-id > "$MODULE_DIR/state/legacy-firewall-adopt.state"
  MOCK_FOREIGN_IPV6_REJECTS=present
  export MOCK_MANAGED_FIREWALL_POLICY MOCK_FIREWALL_STATEFUL MOCK_FOREIGN_IPV6_REJECTS
  output=$(run_control apply-iptables 2>&1)
  status=$?
  if ! assert_eq 0 "$status" "iptables application failed: $output"; then
    printf '%s\n' '    firewall mock call log:' >&2
    sed 's/^/      /' "$MOCK_CALL_LOG" >&2
    printf '%s\n' '    control log:' >&2
    sed 's/^/      /' "$MODULE_DIR/logs/control.log" >&2 2>/dev/null || true
    return 1
  fi
  assert_eq 4 "$(grep -cF 'iptables -t nat -D OUTPUT -p udp --dport 53 -j DNSCRYPT_PROXY' "$MOCK_CALL_LOG")" \
    "legacy and token-bound IPv4 UDP jumps were not each deleted until absent" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" \
    'ip6tables -t filter -D OUTPUT -p udp --dport 53 -j REJECT' \
    "foreign direct IPv6 DNS rules were deleted during apply" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" \
    'ip6tables -t filter -D OUTPUT -p tcp --dport 53 -j REJECT' \
    "foreign direct IPv6 TCP DNS rules were deleted during apply" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" \
    'ip6tables -t filter -D INPUT -p udp --dport 53 -j REJECT' \
    "foreign direct IPv6 input rules were deleted during apply" || return 1
  assert_file_contains "$MOCK_CALL_LOG" \
    'ip6tables -t filter -I OUTPUT 1 -j DNSCRYPT_PROXY6' \
    "IPv6 dedicated chain was not installed" || return 1
  assert_eq "$(printf 'tcp\nudp')" "$(cat "$MOCK_FIREWALL_STATE/ipv4-output-order")" \
    "stateful -I position semantics did not produce TCP then UDP" || return 1

  rm -rf "$MOCK_FIREWALL_STATE"
  mkdir -p "$MOCK_FIREWALL_STATE"
  : > "$MOCK_CALL_LOG"
  MOCK_MANAGED_FIREWALL_POLICY=absent
  export MOCK_MANAGED_FIREWALL_POLICY
  output=$(run_control remove-iptables 2>&1)
  status=$?
  assert_eq 0 "$status" "iptables removal failed: $output" || return 1
  assert_eq 3 "$(grep -cF 'ip6tables -t filter -D OUTPUT -j DNSCRYPT_PROXY6' "$MOCK_CALL_LOG")" \
    "IPv6 chain jumps were not deleted until absent" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'ip6tables -t filter -X DNSCRYPT_PROXY6' \
    "IPv6 dedicated chain was not removed" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" \
    'ip6tables -t filter -D OUTPUT -p udp --dport 53 -j REJECT' \
    "foreign direct IPv6 DNS rules were deleted during removal" || return 1

  : > "$MOCK_CALL_LOG"
  printf '%s\n' fixture-boot-id > "$MODULE_DIR/state/legacy-ipv6-reboot.state"
  output=$(run_control remove-iptables 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "indistinguishable legacy IPv6 rules were deleted without a reboot" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" \
    'ip6tables -t filter -D OUTPUT -p udp --dport 53 -j REJECT' \
    "legacy IPv6 UDP output rule was deleted despite ambiguous ownership" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" \
    'ip6tables -t filter -D OUTPUT -p tcp --dport 53 -j REJECT' \
    "legacy IPv6 TCP output rule was deleted despite ambiguous ownership" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" \
    'ip6tables -t filter -D INPUT -p udp --dport 53 -j REJECT' \
    "legacy IPv6 input rule was deleted despite ambiguous ownership" || return 1
  [ -e "$MODULE_DIR/state/legacy-ipv6-reboot.state" ] \
    || fail "legacy IPv6 reboot marker disappeared before reboot" || return 1
  printf '%s\n' next-boot-id > "$DNSCRYPT_PROC_SYS_ROOT/kernel/random/boot_id"
  output=$(run_control remove-iptables 2>&1)
  status=$?
  assert_eq 0 "$status" "stale legacy marker did not clear after simulated reboot: $output" || return 1
  [ ! -e "$MODULE_DIR/state/legacy-ipv6-reboot.state" ] \
    || fail "stale legacy IPv6 reboot marker survived the next boot"
}

test_foreign_same_name_firewall_chains_are_never_claimed() {
  printf '%s\n' strict > "$MODULE_DIR/state/dns-mode.state"
  for policy_shape in foreign present; do
    MOCK_MANAGED_FIREWALL_POLICY=$policy_shape
    printf '%s\n' "$policy_shape" > "$MOCK_MANAGED_FIREWALL_POLICY_FILE"
    export MOCK_MANAGED_FIREWALL_POLICY
    rm -f "$MODULE_DIR/state/firewall-owned.state" \
      "$MODULE_DIR/state/legacy-firewall-adopt.state"
    : > "$MOCK_CALL_LOG"
    output=$(run_control apply-iptables 2>&1)
    status=$?
    [ "$status" -ne 0 ] \
      || fail "unproven $policy_shape same-name chains were claimed" || return 1
    assert_file_not_contains "$MOCK_CALL_LOG" ' -F DNSCRYPT_PROXY' \
      "unproven IPv4 chain was flushed" || return 1
    assert_file_not_contains "$MOCK_CALL_LOG" ' -F DNSCRYPT_PROXY6' \
      "unproven IPv6 chain was flushed" || return 1

    : > "$MOCK_CALL_LOG"
    output=$(run_control remove-iptables 2>&1)
    status=$?
    assert_eq 0 "$status" "foreign-chain preserving removal failed: $output" || return 1
    assert_file_not_contains "$MOCK_CALL_LOG" ' -F DNSCRYPT_PROXY' \
      "unproven IPv4 chain was flushed during removal" || return 1
    assert_file_not_contains "$MOCK_CALL_LOG" ' -X DNSCRYPT_PROXY' \
      "unproven IPv4 chain was deleted during removal" || return 1
    assert_file_not_contains "$MOCK_CALL_LOG" ' -F DNSCRYPT_PROXY6' \
      "unproven IPv6 chain was flushed during removal" || return 1
    assert_file_not_contains "$MOCK_CALL_LOG" ' -X DNSCRYPT_PROXY6' \
      "unproven IPv6 chain was deleted during removal" || return 1
  done

  # A valid marker from an earlier generation must not authorize a foreign
  # replacement created after an external firewall reset.
  MOCK_MANAGED_FIREWALL_POLICY=foreign
  printf '%s\n' foreign > "$MOCK_MANAGED_FIREWALL_POLICY_FILE"
  printf '%s\n' 'fixture-boot-id:Ab12Cd' > "$MODULE_DIR/state/firewall-owned.state"
  export MOCK_MANAGED_FIREWALL_POLICY
  : > "$MOCK_CALL_LOG"
  output=$(run_control remove-iptables 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "orphan marker authorized foreign replacement deletion" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" ' -F DNSCRYPT_PROXY' \
    "orphan marker flushed a token-mismatched IPv4 chain" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" ' -X DNSCRYPT_PROXY6' \
    "orphan marker deleted a token-mismatched IPv6 chain" || return 1
  : > "$MOCK_CALL_LOG"
  output=$(run_control apply-iptables 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "orphan marker authorized foreign replacement mutation" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" ' -F DNSCRYPT_PROXY' \
    "orphan marker flushed a replacement chain during apply"
}

test_lifecycle_lock_wait_and_shutdown_interlock() {
  MOCK_FLOCK_FAILURES=2
  export MOCK_FLOCK_FAILURES
  DNSCRYPT_CONTROL_LOCK_WAIT_SECONDS=2
  export DNSCRYPT_CONTROL_LOCK_WAIT_SECONDS
  output=$(run_control get-config 2>&1)
  status=$?
  assert_eq 0 "$status" "bounded control-lock wait did not recover: $output" || return 1
  assert_eq 3 "$(grep -cF 'busybox flock -n 0' "$MOCK_CALL_LOG")" \
    "control lock was not retried for the requested bound" || return 1

  rm -f "$MOCK_FLOCK_STATE"
  : > "$MOCK_CALL_LOG"
  MOCK_FLOCK_FAILURES=3
  export MOCK_FLOCK_FAILURES
  output=$(run_control get-config 2>&1)
  status=$?
  assert_eq 2 "$status" "exhausted lock contention did not return status 2: $output" || return 1
  assert_eq 3 "$(grep -cF 'busybox flock -n 0' "$MOCK_CALL_LOG")" \
    "control lock exceeded or undershot its bounded retries" || return 1

  unset DNSCRYPT_CONTROL_LOCK_WAIT_SECONDS
  MOCK_FLOCK_FAILURES=0
  export MOCK_FLOCK_FAILURES
  rm -f "$MOCK_FLOCK_STATE"
  : > "$MOCK_CALL_LOG"
  : > "$MODULE_DIR/state/shutdown-requested"
  output=$(run_control apply-iptables 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "firewall installation succeeded during lifecycle shutdown" || return 1
  if grep -E '^(ip6?tables) ' "$MOCK_CALL_LOG" >/dev/null 2>&1; then
    fail "shutdown-interlocked firewall action still invoked iptables"
    return 1
  fi
}

test_managed_inputs_fail_closed_on_mode_owner_and_symlink() {
  config_file="$MODULE_DIR/config/dnscrypt-proxy.toml"
  config_before="$CURRENT_CASE_DIR/config.before"
  "$HOST_CP" "$config_file" "$config_before" || return 1

  "$TOOL_BIN/chmod" 0666 "$config_file"
  output=$(run_control get-config 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "get-config read a mode-unsafe TOML" || return 1
  assert_file_not_contains "$CURRENT_CASE_DIR/calls.log" 'dnscrypt-control-daemon' \
    "unsafe get-config unexpectedly launched the proxy" || return 1
  "$TOOL_BIN/chmod" 0600 "$config_file"

  "$TOOL_BIN/chmod" 0666 "$MODULE_DIR/config/blocked-names.txt"
  output=$(run_control set-resolvers cloudflare 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "set-resolvers laundered an unsafe managed list" || return 1
  "$HOST_CMP" -s "$config_before" "$config_file" \
    || fail "set-resolvers changed TOML after an auxiliary input trust failure" || return 1
  "$TOOL_BIN/chmod" 0600 "$MODULE_DIR/config/blocked-names.txt"

  secret_file="$CURRENT_CASE_DIR/root-only-secret"
  printf '%s\n' 'must-not-be-exposed' > "$secret_file"
  ln -s "$secret_file" "$MODULE_DIR/config/subscriptions.json"
  output=$(run_control get-subscriptions 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "get-subscriptions followed a symlink" || return 1
  case "$output" in
    *must-not-be-exposed*) fail "symlink target contents were exposed"; return 1 ;;
  esac
  output=$(run_control apply-subscriptions 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "apply-subscriptions parsed a symlink" || return 1
  assert_eq must-not-be-exposed "$(cat "$secret_file")" \
    "subscription symlink target was modified" || return 1

  rm -f "$MODULE_DIR/config/subscriptions.json"
  printf '%s\n' '[]' > "$MODULE_DIR/config/subscriptions.json"
  chmod 0600 "$MODULE_DIR/config/subscriptions.json"
  install_mock dnscrypt-control-stat stat || return 1
  MOCK_STAT_UNTRUSTED_PATH="$MODULE_DIR/config/subscriptions.json"
  MOCK_STAT_UNTRUSTED_UID=3003
  export MOCK_STAT_UNTRUSTED_PATH MOCK_STAT_UNTRUSTED_UID
  output=$(run_control get-subscriptions 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "UID-3003-owned subscriptions were trusted" || return 1
  output=$(run_control export-config 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "UID-3003-owned subscriptions were exported by root" || return 1
}

test_log_readers_reject_symlinks_and_unbounded_paths() {
  config_file="$MODULE_DIR/config/dnscrypt-proxy.toml"
  printf '%s\n' \
    "user_name = '3003'" \
    "server_names = ['cloudflare']" \
    "listen_addresses = ['127.0.0.1:5354']" \
    '[query_log]' \
    "  file = '../data/query-link.log'" \
    "  format = 'tsv'" > "$config_file"
  chmod 0600 "$config_file"
  secret_file="$CURRENT_CASE_DIR/root-log-secret"
  printf '%s\n' 'root-log-secret-value' > "$secret_file"
  ln -s "$secret_file" "$MODULE_DIR/data/query-link.log"

  echo 'line of the service log' >> "$MODULE_DIR/logs/service.log"
  output=$(run_control logs 999999999 2>&1)
  status=$?
  assert_eq 0 "$status" "logs command failed while refusing a symlink: $output" || return 1
  assert_eq 1 "$(printf '%s\n' "$output" | grep -c 'line of the service log')" \
    "the service log was not listed exactly once" || return 1
  case "$output" in
    *root-log-secret-value*) fail "logs followed an attacker-controlled symlink"; return 1 ;;
  esac
  case "$output" in
    *unsafe*) fail "protected proxy log was unexpectedly rejected"; return 1 ;;
  esac

  output=$(run_control query-stats 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "query-stats followed a symlink" || return 1
  assert_contains "$output" 'unsafe_query_log' "unsafe query log was not reported" || return 1

  printf '%s\n' \
    "user_name = '3003'" \
    "server_names = ['cloudflare']" \
    "listen_addresses = ['127.0.0.1:5354']" \
    "log_file = '../data/proxy-link.log'" > "$config_file"
  ln -s "$secret_file" "$MODULE_DIR/data/proxy-link.log"
  output=$(run_control logs 100 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "unsafe pre-drop log path passed config validation" || return 1
  case "$output" in
    *root-log-secret-value*) fail "unsafe pre-drop log target contents were exposed"; return 1 ;;
  esac
  assert_eq root-log-secret-value "$(cat "$secret_file")" \
    "unsafe pre-drop log target was modified"
}

run_private_dns_state_validation() {
  state_file=$1
  case "$TEST_SHELL_KIND" in
    sh)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" "$HOST_SH" -c \
        '. "$1"; private_dns_state_valid "$2"' lifecycle \
        "$MODULE_DIR/scripts/common.sh" "$state_file"
      ;;
    dash)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" "$HOST_DASH" -c \
        '. "$1"; private_dns_state_valid "$2"' lifecycle \
        "$MODULE_DIR/scripts/common.sh" "$state_file"
      ;;
    mksh)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" "$HOST_MKSH" -c \
        '. "$1"; private_dns_state_valid "$2"' lifecycle \
        "$MODULE_DIR/scripts/common.sh" "$state_file"
      ;;
    busybox-ash)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" \
        "$HOST_BUSYBOX" ash -c \
        '. "$1"; private_dns_state_valid "$2"' lifecycle \
        "$MODULE_DIR/scripts/common.sh" "$state_file"
      ;;
  esac
}

# Runs a script of the fixture module, or a script it left in service.d.
run_module_script() {
  case "$TEST_SHELL_KIND" in
    sh) "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_SH" "$@" ;;
    dash) "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_DASH" "$@" ;;
    mksh) "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_MKSH" "$@" ;;
    busybox-ash) "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_BUSYBOX" ash "$@" ;;
  esac
}

run_dnscrypt_pid_probe() {
  case "$TEST_SHELL_KIND" in
    sh)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" DNSCRYPT_PROC_ROOT="$DNSCRYPT_PROC_ROOT" \
        "$HOST_SH" -c '. "$1"; dnscrypt_pid' pid-probe "$MODULE_DIR/scripts/common.sh"
      ;;
    dash)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" DNSCRYPT_PROC_ROOT="$DNSCRYPT_PROC_ROOT" \
        "$HOST_DASH" -c '. "$1"; dnscrypt_pid' pid-probe "$MODULE_DIR/scripts/common.sh"
      ;;
    mksh)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" DNSCRYPT_PROC_ROOT="$DNSCRYPT_PROC_ROOT" \
        "$HOST_MKSH" -c '. "$1"; dnscrypt_pid' pid-probe "$MODULE_DIR/scripts/common.sh"
      ;;
    busybox-ash)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" DNSCRYPT_PROC_ROOT="$DNSCRYPT_PROC_ROOT" \
        "$HOST_BUSYBOX" ash -c '. "$1"; dnscrypt_pid' pid-probe "$MODULE_DIR/scripts/common.sh"
      ;;
  esac
}

run_common_probe() {
  probe=$1
  case "$TEST_SHELL_KIND" in
    sh)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" \
        DNSCRYPT_PROC_ROOT="$DNSCRYPT_PROC_ROOT" DNSCRYPT_PROC_SYS_ROOT="$DNSCRYPT_PROC_SYS_ROOT" \
        "$HOST_SH" -c '. "$1"; eval "$2"' common-probe \
        "$MODULE_DIR/scripts/common.sh" "$probe"
      ;;
    dash)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" \
        DNSCRYPT_PROC_ROOT="$DNSCRYPT_PROC_ROOT" DNSCRYPT_PROC_SYS_ROOT="$DNSCRYPT_PROC_SYS_ROOT" \
        "$HOST_DASH" -c '. "$1"; eval "$2"' common-probe \
        "$MODULE_DIR/scripts/common.sh" "$probe"
      ;;
    mksh)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" \
        DNSCRYPT_PROC_ROOT="$DNSCRYPT_PROC_ROOT" DNSCRYPT_PROC_SYS_ROOT="$DNSCRYPT_PROC_SYS_ROOT" \
        "$HOST_MKSH" -c '. "$1"; eval "$2"' common-probe \
        "$MODULE_DIR/scripts/common.sh" "$probe"
      ;;
    busybox-ash)
      "$HOST_ENV" PATH="$TOOL_BIN" MODDIR="$MODULE_DIR" MOCK_COMMAND_DIR="$TOOL_BIN" \
        DNSCRYPT_PROC_ROOT="$DNSCRYPT_PROC_ROOT" DNSCRYPT_PROC_SYS_ROOT="$DNSCRYPT_PROC_SYS_ROOT" \
        "$HOST_BUSYBOX" ash -c '. "$1"; . "$2"; eval "$3"' common-probe \
        "$BUSYBOX_PRELUDE" "$MODULE_DIR/scripts/common.sh" "$probe"
      ;;
  esac
}

prepare_runtime_tree_fixture() {
  runtime_parent="$CURRENT_CASE_DIR/runtime-parent"
  runtime_root="$runtime_parent/dnscrypt-runtime"
  rm -rf "$runtime_parent"
  : > "$MOCK_CHMOD_STATE"
  : > "$MOCK_CHOWN_STATE"
  mkdir -p "$runtime_parent" || return 1
  "$HOST_CHMOD" 0755 "$runtime_parent" || return 1
  MOCK_RUNTIME_SOURCE_ROOT="$MODULE_DIR"
  MOCK_RUNTIME_PARENT="$runtime_parent"
  MOCK_RUNTIME_ROOT="$runtime_root"
  MOCK_RUNTIME_PARENT_UID=0
  MOCK_RUNTIME_PARENT_GID=0
  MOCK_RUNTIME_PARENT_MODE=755
  DNSCRYPT_RUNTIME_ROOT="$runtime_root"
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  "$HOST_CHMOD" 0755 "$MODULE_DIR/bin/dnscrypt-proxy" || return 1
  : > "$MOCK_CALL_LOG"
  export MOCK_RUNTIME_SOURCE_ROOT MOCK_RUNTIME_PARENT MOCK_RUNTIME_ROOT
  export MOCK_RUNTIME_PARENT_UID MOCK_RUNTIME_PARENT_GID MOCK_RUNTIME_PARENT_MODE
  export DNSCRYPT_RUNTIME_ROOT
}

test_runtime_tree_is_copied_with_exact_layout_and_canonical_argv() {
  prepare_runtime_tree_fixture || return 1

  output=$(run_common_probe '
    ensure_runtime_tree || exit $?
    printf "%s\n%s\n%s\n%s\n" \
      "$RUNTIME_ROOT" "$RUNTIME_BIN" "$RUNTIME_CONFIG_DIR" "$RUNTIME_CONFIG_FILE"
  ' 2>&1)
  status=$?
  expected=$(printf '%s\n%s\n%s\n%s' \
    "$DNSCRYPT_RUNTIME_ROOT" \
    "$DNSCRYPT_RUNTIME_ROOT/bin/dnscrypt-proxy" \
    "$DNSCRYPT_RUNTIME_ROOT/active" \
    "$DNSCRYPT_RUNTIME_ROOT/active/dnscrypt-proxy.toml")
  assert_eq 0 "$status" "safe runtime tree creation failed: $output" || return 1
  assert_eq "$expected" "$output" "canonical runtime variables did not use the persistent tree" || return 1

  assert_eq 755 "$("$TOOL_BIN/stat" -c %a "$DNSCRYPT_RUNTIME_ROOT")" \
    "runtime root did not have exact mode 0755" || return 1
  assert_eq 755 "$("$TOOL_BIN/stat" -c %a "$DNSCRYPT_RUNTIME_ROOT/bin")" \
    "runtime bin directory did not have exact mode 0755" || return 1
  assert_eq 755 "$("$TOOL_BIN/stat" -c %a "$DNSCRYPT_RUNTIME_ROOT/bin/dnscrypt-proxy")" \
    "runtime binary did not have exact mode 0755" || return 1
  assert_eq 700 "$("$TOOL_BIN/stat" -c %a "$DNSCRYPT_RUNTIME_ROOT/config")" \
    "canonical config directory did not have exact mode 0700" || return 1
  assert_eq 500 "$("$TOOL_BIN/stat" -c %a "$DNSCRYPT_RUNTIME_ROOT/active")" \
    "active config directory did not have exact mode 0500" || return 1
  assert_eq 700 "$("$TOOL_BIN/stat" -c %a "$DNSCRYPT_RUNTIME_ROOT/data")" \
    "runtime data directory did not have exact mode 0700" || return 1
  assert_eq 600 "$("$TOOL_BIN/stat" -c %a "$DNSCRYPT_RUNTIME_ROOT/.layout-owner")" \
    "runtime layout marker did not have exact mode 0600" || return 1
  assert_eq 'dnscrypt-proxy-root:5' "$(cat "$DNSCRYPT_RUNTIME_ROOT/.layout-owner")" \
    "runtime layout marker content was not exact" || return 1
  assert_eq 22 "$(wc -c < "$DNSCRYPT_RUNTIME_ROOT/.layout-owner" | tr -d ' ')" \
    "runtime layout marker was not exactly one LF-terminated line" || return 1

  for runtime_input in dnscrypt-proxy.toml allowed-names.txt blocked-names.txt allowed-ips.txt blocked-ips.txt; do
    canonical_path="$DNSCRYPT_RUNTIME_ROOT/config/$runtime_input"
    active_path="$DNSCRYPT_RUNTIME_ROOT/active/$runtime_input"
    [ -f "$canonical_path" ] && [ ! -L "$canonical_path" ] \
      || fail "canonical runtime input was not copied as a regular file: $runtime_input" || return 1
    assert_eq '0:0:600' "$("$TOOL_BIN/stat" -c %u:%g:%a "$canonical_path")" \
      "canonical runtime input was not root-only: $runtime_input" || return 1
    [ -f "$active_path" ] && [ ! -L "$active_path" ] \
      || fail "managed runtime input was not copied as a regular file: $runtime_input" || return 1
    assert_eq 400 "$("$TOOL_BIN/stat" -c %a "$active_path")" \
      "managed runtime input did not have exact mode 0400: $runtime_input" || return 1
    assert_eq '3003:0:400' "$("$TOOL_BIN/stat" -c %u:%g:%a "$active_path")" \
      "managed runtime input was readable through the shared AID_INET group: $runtime_input" || return 1
    cmp -s "$MODULE_DIR/config/$runtime_input" "$canonical_path" \
      || fail "canonical runtime input bytes changed during copy: $runtime_input" || return 1
    if [ "$runtime_input" = dnscrypt-proxy.toml ]; then
      assert_file_not_contains "$active_path" 'user_name' \
        "UID3003 execution config retained a second privilege-drop directive" || return 1
      assert_file_contains "$canonical_path" "user_name = '3003'" \
        "canonical config lost the documented UID invariant" || return 1
    else
      cmp -s "$MODULE_DIR/config/$runtime_input" "$active_path" \
        || fail "managed runtime input bytes changed during copy: $runtime_input" || return 1
    fi
  done
  assert_eq '0:0:755' "$("$TOOL_BIN/stat" -c %u:%g:%a "$DNSCRYPT_RUNTIME_ROOT/bin")" \
    "runtime bin ownership contract was not root:root" || return 1
  assert_eq '0:0:700' "$("$TOOL_BIN/stat" -c %u:%g:%a "$DNSCRYPT_RUNTIME_ROOT/config")" \
    "canonical config ownership contract was not root-only" || return 1
  assert_eq '3003:0:500' "$("$TOOL_BIN/stat" -c %u:%g:%a "$DNSCRYPT_RUNTIME_ROOT/active")" \
    "active config directory was not private to the daemon UID" || return 1
  assert_eq '3003:0:700' "$("$TOOL_BIN/stat" -c %u:%g:%a "$DNSCRYPT_RUNTIME_ROOT/data")" \
    "runtime data ownership contract was not UID-3003 private" || return 1
  assert_eq '3003:0:600' "$("$TOOL_BIN/stat" -c %u:%g:%a "$DNSCRYPT_RUNTIME_ROOT/.daemon-pid")" \
    "unprivileged daemon PID handshake did not have the exact owner-only mode" || return 1
  assert_file_not_exact_line "$MOCK_CALL_LOG" "chmod 0755 $MOCK_RUNTIME_PARENT" \
    "runtime setup changed the parent directory mode" || return 1

  # This check starts an external mock through background su and waits for its
  # completion or PID handshake. Most tests replace sleep with a no-op, but that
  # turns the bounded startup wait into a scheduler-dependent tight loop on a
  # loaded CI runner. Preserve the real bounded wait at this async boundary.
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$HOST_SLEEP" > "$TOOL_BIN/sleep" \
    || return 1
  "$HOST_CHMOD" 0755 "$TOOL_BIN/sleep" || return 1

  : > "$MOCK_CALL_LOG"
  output=$(run_common_probe '
    ensure_runtime_tree || exit $?
    run_bounded_config_check "$CONFIG_FILE" "$CONTROL_LOG" "$RUNTIME_BIN"
  ' 2>&1)
  status=$?
  assert_eq 0 "$status" "canonical runtime config check failed: $output" || return 1
  assert_file_contains "$MOCK_CALL_LOG" \
    "daemon-check-config $DNSCRYPT_RUNTIME_ROOT/.config-check." \
    "config check did not use the canonical runtime config argv"
}

test_runtime_tree_rejects_unsafe_parent_symlink_and_collisions() {
  prepare_runtime_tree_fixture || return 1
  MOCK_RUNTIME_PARENT_MODE=775
  export MOCK_RUNTIME_PARENT_MODE
  if run_common_probe 'ensure_runtime_tree' >/dev/null 2>&1; then
    fail "a group-writable runtime parent was accepted"
    return 1
  fi
  [ ! -e "$DNSCRYPT_RUNTIME_ROOT" ] \
    || fail "unsafe runtime parent still created a runtime tree" || return 1
  assert_file_not_exact_line "$MOCK_CALL_LOG" "chmod 0755 $MOCK_RUNTIME_PARENT" \
    "unsafe runtime parent was repaired with chmod" || return 1

  prepare_runtime_tree_fixture || return 1
  mkdir -p "$CURRENT_CASE_DIR/runtime-symlink-target" || return 1
  ln -s "$CURRENT_CASE_DIR/runtime-symlink-target" "$DNSCRYPT_RUNTIME_ROOT" || return 1
  if run_common_probe 'ensure_runtime_tree' >/dev/null 2>&1; then
    fail "a symlink runtime target was accepted"
    return 1
  fi
  [ ! -e "$CURRENT_CASE_DIR/runtime-symlink-target/.layout-owner" ] \
    || fail "runtime creation followed a symlink target" || return 1

  prepare_runtime_tree_fixture || return 1
  mkdir -p "$DNSCRYPT_RUNTIME_ROOT" || return 1
  printf '%s\n' occupied > "$DNSCRYPT_RUNTIME_ROOT/foreign-entry"
  if run_common_probe 'ensure_runtime_tree' >/dev/null 2>&1; then
    fail "a nonempty runtime target was accepted"
    return 1
  fi
  assert_eq occupied "$(cat "$DNSCRYPT_RUNTIME_ROOT/foreign-entry")" \
    "collision handling modified foreign runtime content" || return 1
  [ ! -e "$DNSCRYPT_RUNTIME_ROOT/.layout-owner" ] \
    || fail "collision handling claimed a foreign runtime tree" || return 1

  prepare_runtime_tree_fixture || return 1
  mkdir -p "$DNSCRYPT_RUNTIME_ROOT/bin" "$DNSCRYPT_RUNTIME_ROOT/config" || return 1
  printf '%s\n' 'wrong-owner' > "$DNSCRYPT_RUNTIME_ROOT/.layout-owner"
  "$HOST_CHMOD" 0600 "$DNSCRYPT_RUNTIME_ROOT/.layout-owner" || return 1
  if run_common_probe 'ensure_runtime_tree' >/dev/null 2>&1; then
    fail "a runtime tree with a foreign layout marker was accepted"
    return 1
  fi
  assert_file_not_exact_line "$MOCK_CALL_LOG" "chmod 0755 $MOCK_RUNTIME_PARENT" \
    "collision recovery changed the parent directory mode"

  prepare_runtime_tree_fixture || return 1
  run_common_probe 'ensure_runtime_tree' >/dev/null 2>&1 || {
    fail "safe runtime fixture could not be created for active-snapshot trust test"
    return 1
  }
  printf '%s|%s\n' 600 \
    "$DNSCRYPT_RUNTIME_ROOT/active/dnscrypt-proxy.toml" >> "$MOCK_CHMOD_STATE"
  if run_common_probe 'ensure_runtime_tree' >/dev/null 2>&1; then
    fail "a runtime tree with an unexpected active-configuration mode was accepted"
    return 1
  fi
}

test_runtime_tree_recovers_transactions_and_honors_shutdown_lock() {
  prepare_runtime_tree_fixture || return 1

  # A failed atomic publish must not expose a partial canonical tree, and a
  # subsequent invocation must be able to create it from scratch.
  MOCK_MV_MODE=fail
  MOCK_INSTALL_TARGET=$DNSCRYPT_RUNTIME_ROOT
  export MOCK_MV_MODE MOCK_INSTALL_TARGET
  if run_common_probe 'ensure_runtime_tree' >/dev/null 2>&1; then
    fail "a failed runtime publish was reported as success"
    return 1
  fi
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT" \
    "failed runtime publish exposed the canonical path" || return 1
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT.creating" \
    "failed runtime publish left its owned staging tree" || return 1
  assert_not_exists "$MODULE_DIR/state/runtime-tree-op.state" \
    "failed runtime publish left a stale creation operation" || return 1

  # Recreate the exact durable state left by a process killed after mkdir but
  # before the private staging tree was populated. The next ensure must prove
  # ownership, discard the partial tree, and complete a fresh publication.
  output=$(run_common_probe '
    write_runtime_operation create || exit $?
    mkdir "$RUNTIME_CREATE_PATH" || exit $?
    chown 0:0 "$RUNTIME_CREATE_PATH" || exit $?
    chmod 0700 "$RUNTIME_CREATE_PATH"
  ' 2>&1)
  status=$?
  assert_eq 0 "$status" "failed to construct interrupted creation fixture: $output" || return 1

  MOCK_MV_MODE=success
  MOCK_INSTALL_TARGET=
  export MOCK_MV_MODE MOCK_INSTALL_TARGET
  output=$(run_common_probe 'ensure_runtime_tree' 2>&1)
  status=$?
  assert_eq 0 "$status" "runtime creation could not recover after failed publish: $output" || return 1

  # Simulate a power loss after the durable remove state and atomic tombstone
  # rename. A retry must finish deletion instead of treating absence as done.
  output=$(run_common_probe '
    write_runtime_operation remove || exit $?
    mv "$RUNTIME_ROOT" "$RUNTIME_REMOVE_PATH"
  ' 2>&1)
  status=$?
  assert_eq 0 "$status" "failed to construct interrupted removal fixture: $output" || return 1
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT" \
    "interrupted removal fixture retained the canonical path" || return 1
  [ -d "$DNSCRYPT_RUNTIME_ROOT.removing" ] \
    || fail "interrupted removal fixture did not retain the tombstone" || return 1
  output=$(run_common_probe 'remove_runtime_tree' 2>&1)
  status=$?
  assert_eq 0 "$status" "runtime removal retry failed: $output" || return 1
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT.removing" \
    "runtime removal retry left the tombstone" || return 1
  assert_not_exists "$MODULE_DIR/state/runtime-tree-op.state" \
    "runtime removal retry left durable operation state" || return 1

  # A real kernel-held lifecycle lock must fail without creating state or
  # paths. Install the host flock only for this isolated case so the separate
  # BusyBox fallback tests still exercise their own dispatch path.
  prepare_runtime_tree_fixture || return 1
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$HOST_FLOCK" > "$TOOL_BIN/flock"
  chmod 0755 "$TOOL_BIN/flock"
  exec 7>> "$MODULE_DIR/run/runtime-tree.lock" || return 1
  "$HOST_FLOCK" -n 0 <&7 || return 1
  if run_common_probe '
      DNSCRYPT_RUNTIME_LOCK_WAIT_SECONDS=0
      export DNSCRYPT_RUNTIME_LOCK_WAIT_SECONDS
      ensure_runtime_tree
    ' >/dev/null 2>&1; then
    fail "runtime creation bypassed a contended lifecycle lock"
    "$HOST_FLOCK" -u 0 <&7
    exec 7>&-
    return 1
  fi
  "$HOST_FLOCK" -u 0 <&7 || return 1
  exec 7>&-
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT" \
    "lock contention still created the canonical runtime" || return 1
  assert_not_exists "$MODULE_DIR/state/runtime-tree-op.state" \
    "lock contention still created durable operation state" || return 1

  # Trigger shutdown at the final stage chmod. The publish-time recheck must
  # cancel creation and clean its own private staging state.
  rm -f "$TOOL_BIN/flock" "$MOCK_FLOCK_STATE"
  MOCK_FLOCK_FAILURES=0
  MOCK_CHMOD_SHUTDOWN_PATH="$DNSCRYPT_RUNTIME_ROOT.creating"
  export MOCK_FLOCK_FAILURES MOCK_CHMOD_SHUTDOWN_PATH
  if run_common_probe 'ensure_runtime_tree' >/dev/null 2>&1; then
    fail "runtime tree was published after shutdown began"
    return 1
  fi
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT" \
    "shutdown-time creation exposed the canonical runtime" || return 1
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT.creating" \
    "shutdown-time creation left its staging tree" || return 1
  assert_not_exists "$MODULE_DIR/state/runtime-tree-op.state" \
    "shutdown-time creation left durable operation state"
}

test_runtime_version_authority_ignores_module_marker() {
  prepare_runtime_tree_fixture || return 1
  output=$(run_common_probe 'ensure_runtime_tree' 2>&1)
  status=$?
  assert_eq 0 "$status" "runtime setup failed: $output" || return 1

  printf '%s\n' '#!/bin/sh' "printf '%s\\n' '1.0.0'" \
    > "$DNSCRYPT_RUNTIME_ROOT/bin/dnscrypt-proxy"
  chmod 0755 "$DNSCRYPT_RUNTIME_ROOT/bin/dnscrypt-proxy"
  printf '%s\n' '2.1.18' > "$MODULE_DIR/run/installed-version"
  chmod 0600 "$MODULE_DIR/run/installed-version"

  output=$(run_common_probe 'installed_version' 2>&1)
  status=$?
  assert_eq 0 "$status" "installed_version failed: $output" || return 1
  assert_eq 1.0.0 "$output" \
    "module-local marker masked the canonical executable version"
}

test_module_binary_is_promoted_before_persistent_start_and_rolled_back() {
  prepare_runtime_tree_fixture || return 1
  output=$(run_common_probe 'ensure_runtime_tree' 2>&1)
  status=$?
  assert_eq 0 "$status" "runtime setup failed: $output" || return 1

  # Model an offline module upgrade: the persistent executable is still 1.0.0,
  # while the already-verified module-local executable is 2.1.18.  No network
  # updater should be needed and the very first daemon argv must use 2.1.18.
  sed "s/'2\.1\.18'/'1.0.0'/" "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" \
    > "$DNSCRYPT_RUNTIME_ROOT/bin/dnscrypt-proxy" || return 1
  chmod 0755 "$DNSCRYPT_RUNTIME_ROOT/bin/dnscrypt-proxy" || return 1
  printf '%s\n' '99.0.0' > "$MODULE_DIR/run/installed-version"
  chmod 0600 "$MODULE_DIR/run/installed-version" || return 1
  printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state"
  : > "$MOCK_CALL_LOG"

  output=$(run_control start 2>&1)
  status=$?
  assert_eq 0 "$status" "pre-start module binary promotion failed: $output" || return 1
  output=$(run_common_probe 'installed_version' 2>&1)
  status=$?
  assert_eq 0 "$status" "promoted runtime version probe failed: $output" || return 1
  assert_eq 2.1.18 "$output" \
    "stale installed-version bookkeeping overrode the promoted executable" || return 1
  cmp -s "$MODULE_DIR/bin/dnscrypt-proxy" "$DNSCRYPT_RUNTIME_ROOT/bin/dnscrypt-proxy" \
    || fail "persistent daemon did not receive the verified module executable" || return 1
  assert_file_contains "$MOCK_CALL_LOG" \
    "daemon-check-config $DNSCRYPT_RUNTIME_ROOT/.config-check." \
    "promoted candidate was not checked through a UID3003 snapshot" || return 1
  assert_file_contains "$MOCK_CALL_LOG" \
    "daemon-start $DNSCRYPT_RUNTIME_ROOT/active/dnscrypt-proxy.toml" \
    "first persistent start did not use the protected active snapshot" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'su 3003 -c ' \
    "persistent daemon was not launched directly as UID3003" || return 1
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT/bin/.dnscrypt-proxy-module-stage" \
    "successful promotion left its candidate stage" || return 1
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT/bin/.dnscrypt-proxy-prestart-backup" \
    "successful startup left its rollback backup" || return 1
  run_control stop >/dev/null 2>&1 || return 1

  # A failure after the atomic promotion must restore the former executable,
  # regardless of the deliberately stale high bookkeeping marker.
  sed "s/'2\.1\.18'/'1.0.0'/" "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" \
    > "$DNSCRYPT_RUNTIME_ROOT/bin/dnscrypt-proxy" || return 1
  chmod 0755 "$DNSCRYPT_RUNTIME_ROOT/bin/dnscrypt-proxy" || return 1
  printf '%s\n' '99.0.0' > "$MODULE_DIR/run/installed-version"
  MOCK_DAEMON_START_MODE='exit'
  export MOCK_DAEMON_START_MODE
  : > "$MOCK_CALL_LOG"

  output=$(run_control start 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "post-promotion daemon failure was reported successful" || return 1
  output=$(run_common_probe 'installed_version' 2>&1)
  status=$?
  assert_eq 0 "$status" "rolled-back runtime version probe failed: $output" || return 1
  assert_eq 1.0.0 "$output" \
    "failed start did not restore the previous persistent executable" || return 1
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT/bin/.dnscrypt-proxy-module-stage" \
    "failed startup left its candidate stage" || return 1
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT/bin/.dnscrypt-proxy-prestart-backup" \
    "successful rollback left its backup copy" || return 1
  assert_file_contains "$MODULE_DIR/logs/service.log" \
    'Rolled back the pre-start module binary promotion after startup failed.' \
    "binary rollback was not recorded" || return 1

  # Reconstruct the durable state left by SIGKILL immediately after the atomic
  # binary rename. A new control process must keep the backup armed rather than
  # discarding it merely because the promoted executable has a valid version.
  output=$(run_common_probe '
    copy_runtime_template \
      "$RUNTIME_BIN" "$RUNTIME_MODULE_BINARY_BACKUP" 0755 0:0 || exit $?
    copy_runtime_template \
      "$MODULE_BIN_DIR/dnscrypt-proxy" "$RUNTIME_MODULE_BINARY_STAGE" 0755 0:0 || exit $?
    mv -f "$RUNTIME_MODULE_BINARY_STAGE" "$RUNTIME_BIN"
  ' 2>&1)
  status=$?
  assert_eq 0 "$status" "failed to construct interrupted binary transaction: $output" || return 1
  : > "$MOCK_CALL_LOG"
  output=$(run_control start 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "interrupted promotion followed by daemon failure was reported successful" || return 1
  output=$(run_common_probe 'installed_version' 2>&1)
  status=$?
  assert_eq 0 "$status" "interrupted-transaction rollback version probe failed: $output" || return 1
  assert_eq 1.0.0 "$output" \
    "next-process recovery discarded the still-needed rollback backup" || return 1
  assert_file_contains "$MODULE_DIR/logs/service.log" \
    'Recovered an interrupted pre-start binary promotion; rollback remains armed' \
    "interrupted promotion was not resumed as a recoverable transaction" || return 1
  assert_not_exists "$DNSCRYPT_RUNTIME_ROOT/bin/.dnscrypt-proxy-prestart-backup" \
    "interrupted-transaction rollback left its backup"
}

test_config_root_open_paths_are_restricted_before_check() {
  config_file="$MODULE_DIR/config/dnscrypt-proxy.toml"
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" \
    > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  printf '%s\n' \
    "user_name = '3003'" \
    "listen_addresses = ['127.0.0.1:5354']" \
    '[query_log]' \
    "  file = '../data/query.log'" > "$config_file"
  : > "$MOCK_CALL_LOG"
  output=$(run_common_probe '
    run_bounded_config_check "$CONFIG_FILE" "$CONTROL_LOG" "$RUNTIME_BIN"
  ' 2>&1)
  status=$?
  assert_eq 0 "$status" "safe root-only canonical config was rejected: $output" || return 1
  assert_file_contains "$MOCK_CALL_LOG" \
    "daemon-check-config $MODULE_DIR/.config-check." \
    "safe config did not reach dnscrypt-proxy -check" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'su 3003 -c ' \
    "safe config check was not executed as UID3003" || return 1

  for unsafe_line in \
    "log_file = '../logs/dnscrypt-proxy.log'" \
    "log_file = '/tmp/root-target'" \
    "tls_key_log_file = '/tmp/tls-keys'" \
    '[[doh_client_x509_auth.creds]]'
  do
    printf '%s\n' \
      "user_name = '3003'" \
      "listen_addresses = ['127.0.0.1:5354']" \
      "$unsafe_line" > "$config_file"
    : > "$MOCK_CALL_LOG"
    if run_common_probe '
        run_bounded_config_check "$CONFIG_FILE" "$CONTROL_LOG" "$RUNTIME_BIN"
      ' >/dev/null 2>&1; then
      fail "unsafe pre-drop config path passed validation: $unsafe_line"
      return 1
    fi
    if grep -F 'daemon-check-config ' "$MOCK_CALL_LOG" >/dev/null 2>&1; then
      fail "unsafe pre-drop path reached dnscrypt-proxy -check: $unsafe_line"
      return 1
    fi
  done

  printf '%s\n' \
    "listen_addresses = ['127.0.0.1:5354']" > "$config_file"
  : > "$MOCK_CALL_LOG"
  if run_common_probe '
      run_bounded_config_check "$CONFIG_FILE" "$CONTROL_LOG" "$RUNTIME_BIN"
    ' >/dev/null 2>&1; then
    fail "a config without the required UID 3003 runtime user passed validation"
    return 1
  fi
  if grep -F 'daemon-check-config ' "$MOCK_CALL_LOG" >/dev/null 2>&1; then
    fail "a config without user_name reached dnscrypt-proxy -check"
    return 1
  fi
}

# How many processes the command starts, counted by the kernel.
processes_started_by() {
  _started_before=$(awk '/^processes / { print $2 }' /proc/stat)
  "$@" >/dev/null 2>&1
  echo $(($(awk '/^processes / { print $2 }' /proc/stat) - _started_before))
}

test_process_lookup_cost_is_independent_of_other_processes() {
  status_cost=$(processes_started_by run_control status)
  watchdog_cost=$(processes_started_by run_common_probe watchdog_pid)

  # A phone runs over a thousand processes, and neither PID file exists while the
  # service starts after a reboot.
  set --
  other_pid=9000001
  while [ "$other_pid" -le 9000400 ]; do
    set -- "$@" "$DNSCRYPT_PROC_ROOT/$other_pid"
    other_pid=$((other_pid + 1))
  done
  mkdir "$@" || return 1
  for proc_dir in "$@"; do printf 'com.example.app\0' > "$proc_dir/cmdline"; done

  status_cost=$(($(processes_started_by run_control status) - status_cost))
  watchdog_cost=$(($(processes_started_by run_common_probe watchdog_pid) - watchdog_cost))
  [ "$status_cost" -lt 200 ] \
    || fail "status started $status_cost more processes because 400 others exist" || return 1
  [ "$watchdog_cost" -lt 200 ] \
    || fail "the watchdog lookup started $watchdog_cost more processes because 400 others exist" || return 1

  # The lookup must still find a watchdog whose PID file was never written.
  mkdir -p "$DNSCRYPT_PROC_ROOT/$$"
  printf 'sh\0%s\0' "$MODULE_DIR/scripts/watchdog.sh" > "$DNSCRYPT_PROC_ROOT/$$/cmdline"
  assert_eq "$$" "$(run_common_probe watchdog_pid)" 'an untracked watchdog was not found'
}

test_dnscrypt_pid_requires_exact_daemon_argv() {
  proc_dir="$DNSCRYPT_PROC_ROOT/$$"
  pid_file="$MODULE_DIR/run/dnscrypt-proxy.pid"
  binary="$MODULE_DIR/bin/dnscrypt-proxy"
  config="$MODULE_DIR/config/dnscrypt-proxy.toml"
  mkdir -p "$proc_dir"
  printf '%s\n' "$$" > "$pid_file"

  # A control shell whose script path contains dnscrypt-proxy must not be
  # mistaken for the daemon merely because its cmdline contains that string.
  printf '%s\0%s\0%s\0' '/system/bin/sh' \
    "$MODULE_DIR/scripts/dnscrypt-control.sh" 'status' > "$proc_dir/cmdline"
  if run_dnscrypt_pid_probe >/dev/null 2>&1; then
    fail "control script cmdline was mistaken for dnscrypt-proxy"
    return 1
  fi

  printf '%s\0%s\0%s\0' "$binary" '-config' "$MODULE_DIR/config/other.toml" \
    > "$proc_dir/cmdline"
  if run_dnscrypt_pid_probe >/dev/null 2>&1; then
    fail "dnscrypt-proxy using another config was claimed by this module"
    return 1
  fi

  printf '%s\0%s\0%s\0%s\0' "$binary" '-config' "$config" '-resolve' \
    > "$proc_dir/cmdline"
  if run_dnscrypt_pid_probe >/dev/null 2>&1; then
    fail "one-shot dnscrypt-proxy -resolve was mistaken for the daemon"
    return 1
  fi

  printf '%s\0%s\0%s\0' "$binary" '-config' "$config" > "$proc_dir/cmdline"
  output=$(run_dnscrypt_pid_probe 2>&1)
  status=$?
  assert_eq 0 "$status" "exact daemon PID was rejected: $output" || return 1
  assert_eq "$$" "$output" "exact daemon PID lookup returned the wrong process" || return 1

  rm -f "$pid_file"
  output=$(run_dnscrypt_pid_probe 2>&1)
  status=$?
  assert_eq 0 "$status" "exact /proc fallback scan failed: $output" || return 1
  assert_eq "$$" "$output" "fallback scan returned the wrong daemon PID"

  printf '%s\0%s\0%s\0%s\0' "$binary" '-config' "$config" '-child' > "$proc_dir/cmdline"
  output=$(run_dnscrypt_pid_probe 2>&1)
  status=$?
  assert_eq 0 "$status" "the upstream exec -child daemon form was rejected: $output" || return 1
  assert_eq "$$" "$output" "the -child daemon PID lookup returned the wrong process" || return 1

  printf '%s\0%s\0%s\0%s\0%s\0' "$binary" '-config' "$config" '-child' '-resolve' \
    > "$proc_dir/cmdline"
  if run_dnscrypt_pid_probe >/dev/null 2>&1; then
    fail "a -child command with an extra argument was mistaken for the daemon"
    return 1
  fi

  printf '%s\0%s\0%s\0%s\0' "$binary" '-config' "$config" '' > "$proc_dir/cmdline"
  if run_dnscrypt_pid_probe >/dev/null 2>&1; then
    fail "an empty fourth argv bypassed exact parent-daemon identity"
    return 1
  fi

  printf '%s\0%s\0%s\0%s\0%s\0' "$binary" '-config' "$config" '-child' '' \
    > "$proc_dir/cmdline"
  if run_dnscrypt_pid_probe >/dev/null 2>&1; then
    fail "an empty fifth argv bypassed exact child-daemon identity"
    return 1
  fi

  printf '%s\0%s\0%s\0%s\0%s\0%s\0' "$binary" '-config' "$config" '-child' '' '-resolve' \
    > "$proc_dir/cmdline"
  if run_dnscrypt_pid_probe >/dev/null 2>&1; then
    fail "a child command with an empty argv and later one-shot command was accepted"
    return 1
  fi
}

test_dns_mode_state_is_exact_and_never_sourced() {
  mode_file="$MODULE_DIR/state/dns-mode.state"

  output=$(run_common_probe 'get_dns_mode' 2>&1)
  status=$?
  assert_eq 0 "$status" "an absent DNS mode did not default safely: $output" || return 1
  assert_eq strict "$output" "an absent DNS mode did not default to strict" || return 1

  for mode in strict upstream_only; do
    printf '%s\n' "$mode" > "$mode_file"
    output=$(run_common_probe 'get_dns_mode' 2>&1)
    status=$?
    assert_eq 0 "$status" "valid DNS mode $mode was rejected: $output" || return 1
    assert_eq "$mode" "$output" "valid DNS mode $mode was parsed incorrectly" || return 1
  done

  marker="$CURRENT_CASE_DIR/injection-ran"
  for invalid in 'strict extra' 'STRICT' 'strict;touch injection-ran'; do
    printf '%s\n' "$invalid" > "$mode_file"
    if run_common_probe 'get_dns_mode' >/dev/null 2>&1; then
      fail "invalid DNS mode state was accepted: $invalid"
      return 1
    fi
  done
  [ ! -e "$marker" ] || fail "DNS mode state content was executed" || return 1

  printf 'strict\r\n' > "$mode_file"
  if run_common_probe 'get_dns_mode' >/dev/null 2>&1; then
    fail "CRLF DNS mode state was accepted"
    return 1
  fi
  printf '%s\n%s\n' strict upstream_only > "$mode_file"
  if run_common_probe 'get_dns_mode' >/dev/null 2>&1; then
    fail "multi-line DNS mode state was accepted"
    return 1
  fi
  rm -f "$mode_file"
  ln -s "$MODULE_DIR/config/dnscrypt-proxy.toml" "$mode_file"
  if run_common_probe 'get_dns_mode' >/dev/null 2>&1; then
    fail "symlinked DNS mode state was accepted"
    return 1
  fi
  rm -f "$mode_file"
  mkdir "$mode_file"
  if run_common_probe 'get_dns_mode' >/dev/null 2>&1; then
    fail "directory DNS mode state was accepted"
    return 1
  fi
}

write_listener_table() {
  table=$1
  endpoint=$2
  state=$3
  inode=$4
  printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    "   0: $endpoint 00000000:0000 $state 00000000:00000000 00:00000000 00000000 0 0 $inode 1" \
    > "$DNSCRYPT_PROC_ROOT/net/$table"
}

setup_ready_daemon_fixture() {
  proc_dir="$DNSCRYPT_PROC_ROOT/$$"
  mkdir -p "$proc_dir/fd" "$DNSCRYPT_PROC_ROOT/net"
  printf '%s\0%s\0%s\0%s\0' \
    "$MODULE_DIR/bin/dnscrypt-proxy" '-config' \
    "$MODULE_DIR/config/dnscrypt-proxy.toml" '-child' > "$proc_dir/cmdline"
  printf 'Uid:\t3003\t3003\t3003\t3003\n' > "$proc_dir/status"
  printf 'socket:[111]\n' > "$proc_dir/fd/3"
  printf 'socket:[222]\n' > "$proc_dir/fd/4"
  write_listener_table tcp 0100007F:14EA 0A 111
  write_listener_table udp 0100007F:14EA 07 222
  printf '%s\n' "$$" > "$MODULE_DIR/run/dnscrypt-proxy.pid"
}

test_listener_readiness_requires_owned_tcp_and_udp_loopback_sockets() {
  proc_dir="$DNSCRYPT_PROC_ROOT/$$"
  binary="$MODULE_DIR/bin/dnscrypt-proxy"
  config="$MODULE_DIR/config/dnscrypt-proxy.toml"
  mkdir -p "$proc_dir/fd" "$DNSCRYPT_PROC_ROOT/net"
  printf '%s\0%s\0%s\0%s\0' "$binary" '-config' "$config" '-child' > "$proc_dir/cmdline"
  printf 'Uid:\t3003\t3003\t3003\t3003\n' > "$proc_dir/status"
  printf 'socket:[111]\n' > "$proc_dir/fd/3"
  printf 'socket:[222]\n' > "$proc_dir/fd/4"
  write_listener_table tcp 0100007F:14EA 0A 111
  write_listener_table udp 0100007F:14EA 07 222

  run_common_probe "dnscrypt_listener_ready $$" \
    || fail "owned TCP and UDP loopback listener sockets were rejected" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "a UID-3003 daemon with both owned listener sockets was not locally ready" || return 1

  MOCK_LOCAL_HANDLER_MODE=empty_success
  export MOCK_LOCAL_HANDLER_MODE
  if run_common_probe 'is_dnscrypt_ready' >/dev/null 2>&1; then
    fail "an empty TCP close with no valid local DNS response was accepted"
    return 1
  fi

  MOCK_LOCAL_HANDLER_MODE=wrong_response
  export MOCK_LOCAL_HANDLER_MODE
  if run_common_probe 'is_dnscrypt_ready' >/dev/null 2>&1; then
    fail "a DNS response with the wrong transaction ID was accepted"
    return 1
  fi

  MOCK_LOCAL_HANDLER_MODE=wedged
  export MOCK_LOCAL_HANDLER_MODE
  run_common_probe "dnscrypt_listener_ready $$" \
    || fail "wedged-handler fixture lost its owned socket evidence" || return 1
  if run_common_probe 'is_dnscrypt_ready' >/dev/null 2>&1; then
    fail "a daemon that never processed the bounded local DNS frame was accepted"
    return 1
  fi
  output=$(run_control status 2>&1)
  assert_contains "$output" '"listener":true' \
    "status lost the independent listener signal" || return 1
  assert_contains "$output" '"local_dns":false' \
    "status did not expose the wedged local DNS handler" || return 1
  output=$(run_control service-state 2>&1)
  assert_eq local_fault "$output" \
    "wedged local DNS handler was not classified as a local fault" || return 1
  MOCK_LOCAL_HANDLER_MODE=success
  export MOCK_LOCAL_HANDLER_MODE

  # A foreign SO_REUSEPORT-style entry can appear first in /proc/net. Search
  # every matching inode rather than rejecting the owned listener after the
  # first foreign row.
  printf '%s\n' \
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode' \
    '   0: 0100007F:14EA 00000000:0000 0A 00000000:00000000 00:00000000 00000000 0 0 999 1' \
    '   1: 0100007F:14EA 00000000:0000 0A 00000000:00000000 00:00000000 00000000 0 0 111 1' \
    > "$DNSCRYPT_PROC_ROOT/net/tcp"
  run_common_probe "dnscrypt_listener_ready $$" \
    || fail "a preceding foreign inode hid the daemon-owned TCP listener" || return 1

  write_listener_table tcp 00000000:14EA 0A 111
  if run_common_probe "dnscrypt_listener_ready $$" >/dev/null 2>&1; then
    fail "a wildcard TCP listener was accepted as the loopback service"
    return 1
  fi
  write_listener_table tcp 0100007F:14EA 01 111
  if run_common_probe "dnscrypt_listener_ready $$" >/dev/null 2>&1; then
    fail "a non-LISTEN TCP socket was accepted"
    return 1
  fi
  write_listener_table tcp 0100007F:14EA 0A 111
  printf 'socket:[999]\n' > "$proc_dir/fd/4"
  if run_common_probe "dnscrypt_listener_ready $$" >/dev/null 2>&1; then
    fail "a UDP socket owned by another process was accepted"
    return 1
  fi
  printf 'socket:[222]\n' > "$proc_dir/fd/4"
  printf 'Uid:\t0\t0\t0\t0\n' > "$proc_dir/status"
  if run_common_probe 'is_dnscrypt_ready' >/dev/null 2>&1; then
    fail "a root daemon was accepted instead of the dedicated UID"
    return 1
  fi
}

test_dns_mode_actions_are_stopped_safe_and_live_transactional() {
  mode_file="$MODULE_DIR/state/dns-mode.state"
  MOCK_MANAGED_FIREWALL_POLICY=absent
  MOCK_FIREWALL_STATEFUL=1
  printf '%s\n' absent > "$MOCK_MANAGED_FIREWALL_POLICY_FILE"
  export MOCK_MANAGED_FIREWALL_POLICY MOCK_FIREWALL_STATEFUL

  output=$(run_control set-dns-mode upstream_only 2>&1)
  status=$?
  assert_eq 0 "$status" "stopped switch to upstream_only failed: $output" || return 1
  assert_eq upstream_only "$(cat "$mode_file")" "stopped switch did not persist upstream_only" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" ' -N ' \
    "stopped switch unexpectedly created firewall policy" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" ' -I ' \
    "stopped switch unexpectedly attached firewall policy" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" 'settings ' \
    "stopped upstream_only switch changed Android Private DNS" || return 1

  output=$(run_control get-dns-mode 2>&1)
  assert_eq upstream_only "$output" "get-dns-mode did not report the integration mode" || return 1
  output=$(run_control leak-test 2>&1)
  assert_contains "$output" '"status":"not_applicable"' \
    "upstream_only leak-test claimed global protection" || return 1

  printf '%s\n' 'mode=opportunistic' 'specifier=null' \
    > "$MODULE_DIR/state/private-dns.state"
  printf '%s\n' present > "$MOCK_MANAGED_FIREWALL_POLICY_FILE"
  printf '%s\n' fixture-boot-id > "$MODULE_DIR/state/legacy-firewall-adopt.state"
  : > "$MOCK_CALL_LOG"
  output=$(run_control apply-iptables 2>&1)
  status=$?
  assert_eq 0 "$status" "stopped upstream_only reconcile did not remove stale policy: $output" || return 1
  assert_eq absent "$(cat "$MOCK_MANAGED_FIREWALL_POLICY_FILE")" \
    "stopped upstream_only reconcile left managed firewall policy" || return 1
  [ ! -e "$MODULE_DIR/state/private-dns.state" ] \
    || fail "stopped upstream_only reconcile left Private DNS rollback state" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" ' -I ' \
    "stopped upstream_only reconcile installed global firewall policy" || return 1

  setup_ready_daemon_fixture
  printf '%s\n' 'mode=opportunistic' 'specifier=null' \
    > "$MODULE_DIR/state/private-dns.state"
  : > "$MOCK_CALL_LOG"
  output=$(run_control set-dns-mode strict 2>&1)
  status=$?
  assert_eq 0 "$status" "live switch to strict failed: $output" || return 1
  assert_eq strict "$(cat "$mode_file")" "live strict switch did not commit last" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'settings put global private_dns_mode off' \
    "strict switch did not disable Private DNS" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'iptables -t nat -I OUTPUT 1 -p udp --dport 53 -j DNSCRYPT_PROXY' \
    "strict switch did not attach the managed IPv4 policy" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "live strict switch restarted or damaged the daemon" || return 1

  : > "$MOCK_CALL_LOG"
  output=$(run_control set-dns-mode upstream_only 2>&1)
  status=$?
  assert_eq 0 "$status" "live switch to upstream_only failed: $output" || return 1
  assert_eq upstream_only "$(cat "$mode_file")" "live upstream_only switch did not commit" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'settings put global private_dns_mode opportunistic' \
    "upstream_only switch did not restore Private DNS" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" ' -I ' \
    "upstream_only switch installed a global firewall rule" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "live upstream_only switch restarted or damaged the daemon" || return 1

  MOCK_INSTALL_TARGET=$mode_file
  MOCK_MV_MODE=fail
  export MOCK_INSTALL_TARGET MOCK_MV_MODE
  output=$(run_control set-dns-mode strict 2>&1)
  status=$?
  MOCK_INSTALL_TARGET=
  MOCK_MV_MODE=success
  export MOCK_INSTALL_TARGET MOCK_MV_MODE
  [ "$status" -ne 0 ] || fail "failed mode-state commit was reported as success" || return 1
  assert_contains "$output" 'rolled back' "failed mode commit did not report rollback: $output" || return 1
  assert_eq upstream_only "$(cat "$mode_file")" \
    "failed commit changed the authoritative DNS mode" || return 1
  [ ! -e "$MODULE_DIR/state/private-dns.state" ] \
    || fail "failed strict commit left Private DNS rollback state behind" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "failed DNS mode commit restarted or damaged the daemon" || return 1

  MOCK_INSTALL_TARGET=$mode_file
  MOCK_MV_MODE=fail
  MOCK_SETTINGS_FAIL_MODE_PUT_VALUE=opportunistic
  export MOCK_INSTALL_TARGET MOCK_MV_MODE MOCK_SETTINGS_FAIL_MODE_PUT_VALUE
  output=$(run_control set-dns-mode strict 2>&1)
  status=$?
  assert_eq 3 "$status" "rollback failure did not return its distinct failure status: $output" || return 1
  assert_contains "$output" 'rollback_failed' \
    "rollback failure was hidden behind a restored-policy claim" || return 1
  assert_eq upstream_only "$(cat "$mode_file")" \
    "rollback failure changed the authoritative mode state" || return 1
  output=$(run_control service-state 2>&1)
  assert_eq policy_fault "$output" "rollback failure was not externally visible as policy_fault" || return 1

  MOCK_INSTALL_TARGET=
  MOCK_MV_MODE=success
  MOCK_SETTINGS_FAIL_MODE_PUT_VALUE=
  export MOCK_INSTALL_TARGET MOCK_MV_MODE MOCK_SETTINGS_FAIL_MODE_PUT_VALUE
  run_control set-dns-mode upstream_only >/dev/null 2>&1 || return 1

  printf '%s\n' strict > "$mode_file"
  MOCK_SETTINGS_FAIL_MODE_PUT=1
  export MOCK_SETTINGS_FAIL_MODE_PUT
  output=$(run_control start 2>&1)
  status=$?
  MOCK_SETTINGS_FAIL_MODE_PUT=0
  export MOCK_SETTINGS_FAIL_MODE_PUT
  [ "$status" -ne 0 ] || fail "failed strict policy reconciliation was reported as healthy" || return 1
  assert_contains "$output" 'locally ready' \
    "policy failure did not distinguish local daemon health" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "policy reconciliation failure killed the healthy daemon"
}

test_upstream_probe_requires_explicit_success_output() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  setup_ready_daemon_fixture
  printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state"
  MOCK_FIREWALL_STATEFUL=1
  MOCK_DAEMON_REQUIRE_CHECK_CONFIG_DIR=1
  MOCK_DAEMON_REQUIRE_SU=1
  printf '%s\n' absent > "$MOCK_MANAGED_FIREWALL_POLICY_FILE"
  export MOCK_FIREWALL_STATEFUL MOCK_DAEMON_REQUIRE_CHECK_CONFIG_DIR MOCK_DAEMON_REQUIRE_SU

  for probe_mode in incomplete exit_nonzero timeout; do
    MOCK_DAEMON_PROBE_MODE=$probe_mode
    export MOCK_DAEMON_PROBE_MODE
    output=$(run_control probe-upstream 2>&1)
    status=$?
    [ "$status" -ne 0 ] || fail "$probe_mode upstream probe was reported online: $output" || return 1
    output=$(run_control status 2>&1)
    assert_contains "$output" '"upstream":"offline"' \
      "$probe_mode upstream probe did not persist offline state" || return 1
    output=$(run_control protocol-status 2>&1)
    assert_contains "$output" '"quality":"degraded"' \
      "$probe_mode protocol diagnostic trusted only the resolve exit status" || return 1
  done

  MOCK_DAEMON_PROBE_MODE=success
  export MOCK_DAEMON_PROBE_MODE
  output=$(run_control probe-upstream 2>&1)
  status=$?
  assert_eq 0 "$status" "explicit successful upstream probe was rejected: $output" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'su 3003 -c' \
    "upstream diagnostics did not drop to UID 3003" || return 1
  assert_file_contains "$MOCK_CALL_LOG" '/.config-check.' \
    "upstream diagnostics did not use a disposable configuration snapshot" || return 1
  for leftover in "$DNSCRYPT_RUNTIME_ROOT/.config-check."*; do
    [ ! -e "$leftover" ] && [ ! -L "$leftover" ] \
      || fail "upstream diagnostics left a disposable configuration snapshot" || return 1
  done
  output=$(run_control status 2>&1)
  assert_contains "$output" '"upstream":"online"' \
    "successful upstream probe did not recover offline state to online" || return 1
  output=$(run_control protocol-status 2>&1)
  assert_contains "$output" '"quality":"good"' \
    "explicit IPv4 answer was not reflected in protocol quality"
}

test_invalid_dns_mode_blocks_policy_but_status_is_safe() {
  printf '%s\n' 'strict;touch /data/local/tmp/pwned' > "$MODULE_DIR/state/dns-mode.state"
  : > "$MOCK_CALL_LOG"
  for action in start apply-iptables health; do
    output=$(run_control "$action" 2>&1)
    status=$?
    [ "$status" -ne 0 ] || fail "invalid DNS mode allowed $action" || return 1
  done
  if grep -E '^(ip6?tables|settings) ' "$MOCK_CALL_LOG" >/dev/null 2>&1; then
    fail "invalid DNS mode still changed firewall or Android settings"
    return 1
  fi
  output=$(run_control status 2>&1)
  status=$?
  assert_eq 0 "$status" "status failed on invalid DNS mode: $output" || return 1
  assert_contains "$output" '"dns_mode":"invalid"' \
    "status did not expose invalid DNS mode safely"
}

test_cold_start_waits_for_local_listener_before_selected_policy() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  printf '%s\n' strict > "$MODULE_DIR/state/dns-mode.state"
  MOCK_MANAGED_FIREWALL_POLICY=absent
  MOCK_FIREWALL_STATEFUL=1
  printf '%s\n' absent > "$MOCK_MANAGED_FIREWALL_POLICY_FILE"
  export MOCK_MANAGED_FIREWALL_POLICY MOCK_FIREWALL_STATEFUL

  output=$(run_control start 2>&1)
  status=$?
  assert_eq 0 "$status" "strict cold start failed: $output" || return 1
  assert_contains "$output" 'started in strict mode' "strict cold start did not report its policy" || return 1
  output=$(run_control health 2>&1)
  status=$?
  assert_eq 0 "$status" "strict local listener and policy were not healthy: $output" || return 1
  [ ! -e "$MODULE_DIR/run/startup.state" ] || fail "startup marker survived readiness" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'settings put global private_dns_mode off' \
    "strict policy did not disable Private DNS after readiness" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'iptables -t nat -I OUTPUT 1 -p udp --dport 53 -j DNSCRYPT_PROXY' \
    "strict policy did not attach redirection after readiness" || return 1

  MOCK_MANAGED_FIREWALL_POLICY=absent
  export MOCK_MANAGED_FIREWALL_POLICY
  run_control stop >/dev/null 2>&1 || return 1
  run_control set-dns-mode upstream_only >/dev/null 2>&1 || return 1
  : > "$MOCK_CALL_LOG"
  output=$(run_control start 2>&1)
  status=$?
  assert_eq 0 "$status" "upstream_only cold start failed: $output" || return 1
  assert_contains "$output" 'started in upstream_only mode' \
    "upstream_only cold start did not report its policy" || return 1
  output=$(run_control health 2>&1)
  status=$?
  assert_eq 0 "$status" "upstream_only local listener was not healthy: $output" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" 'settings ' \
    "upstream_only cold start changed Private DNS" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" ' -I ' \
    "upstream_only cold start attached global firewall policy" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "upstream_only did not keep the 127.0.0.1:5354 daemon available"
}

test_cold_start_failure_reasons_are_distinct_and_recoverable() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state"
  MOCK_FIREWALL_STATEFUL=1
  printf '%s\n' absent > "$MOCK_MANAGED_FIREWALL_POLICY_FILE"
  export MOCK_FIREWALL_STATEFUL

  for failure_spec in \
    config_error:config_error \
    missing_cache_key:config_error \
    source_cache_error:source_cache_unavailable \
    check_timeout:source_cache_unavailable \
    check_shutdown:shutdown_cancelled \
    no_listener_shutdown:shutdown_cancelled \
    exit:process_exit \
    no_listener:listener_timeout; do
    MOCK_DAEMON_START_MODE=${failure_spec%%:*}
    expected_failure=${failure_spec#*:}
    export MOCK_DAEMON_START_MODE
    : > "$MOCK_CALL_LOG"
    output=$(run_control start 2>&1)
    status=$?
    [ "$status" -ne 0 ] || fail "$MOCK_DAEMON_START_MODE cold start was reported successful" || return 1
    # While the injected marker exists, service-state correctly reports the
    # higher-level `shutdown` state. Remove only the fixture marker before
    # checking that the underlying startup failure was persisted distinctly.
    [ "$expected_failure" != shutdown_cancelled ] \
      || rm -f "$MODULE_DIR/state/shutdown-requested"
    output=$(run_control service-state 2>&1)
    assert_eq "start_$expected_failure" "$output" \
      "$MOCK_DAEMON_START_MODE failure was not classified distinctly" || return 1
    output=$(run_control status 2>&1)
    assert_contains "$output" "\"start_failure\":\"$expected_failure\"" \
      "$MOCK_DAEMON_START_MODE failure reason was absent from status JSON" || return 1
    [ ! -e "$MODULE_DIR/run/startup.state" ] \
      || fail "$MOCK_DAEMON_START_MODE failure left a stale startup marker" || return 1
    assert_file_not_contains "$MOCK_CALL_LOG" ' -I ' \
      "$MOCK_DAEMON_START_MODE failure installed global DNS policy" || return 1
    case "$MOCK_DAEMON_START_MODE" in
      config_error|missing_cache_key|source_cache_error|check_timeout|check_shutdown)
        assert_file_not_contains "$MOCK_CALL_LOG" 'daemon-start ' \
          "$MOCK_DAEMON_START_MODE was not stopped by source/config preflight" || return 1
        ;;
      *)
        assert_file_contains "$MOCK_CALL_LOG" 'daemon-start ' \
          "$MOCK_DAEMON_START_MODE did not exercise the post-preflight daemon path" || return 1
        ;;
    esac
    rm -f "$MODULE_DIR/state/shutdown-requested"
  done

  MOCK_DAEMON_START_MODE=success
  export MOCK_DAEMON_START_MODE
  output=$(run_control start 2>&1)
  status=$?
  assert_eq 0 "$status" "cold start did not recover after prior failures: $output" || return 1
  output=$(run_control status 2>&1)
  assert_contains "$output" '"start_failure":"none"' \
    "successful recovery did not clear the previous start failure" || return 1
  run_control stop >/dev/null 2>&1 || return 1
  output=$(run_control service-state 2>&1)
  assert_eq stopped "$output" "intentional stop retained a stale start failure"
}

test_config_check_pid_reuse_is_not_sigkilled() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state"
  MOCK_DAEMON_START_MODE=check_pid_reuse
  MOCK_KILL_MODE=replace_after_term
  DNSCRYPT_CONFIG_CHECK_TIMEOUT_SECONDS=1
  DNSCRYPT_CONFIG_CHECK_KILL_COMMAND="$TOOL_BIN/kill"
  export MOCK_DAEMON_START_MODE MOCK_KILL_MODE DNSCRYPT_CONFIG_CHECK_TIMEOUT_SECONDS
  export DNSCRYPT_CONFIG_CHECK_KILL_COMMAND
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$HOST_SLEEP" > "$TOOL_BIN/sleep"
  chmod 0755 "$TOOL_BIN/sleep"

  output=$(run_control start 2>&1)
  status=$?
  install_short_sleep
  [ "$status" -ne 0 ] || fail "timed-out config check was reported successful" || return 1
  assert_contains "$output" 'source_cache_unavailable' \
    "timed-out config check was not classified" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'kill -TERM ' \
    "owned config check did not receive TERM; calls: $(tr '\n' ' ' < "$MOCK_CALL_LOG")" || return 1
  assert_file_not_contains "$MOCK_CALL_LOG" 'kill -KILL ' \
    "replacement PID received SIGKILL after identity changed"
}

test_startup_grace_matches_upstream_netprobe_semantics() {
  config="$MODULE_DIR/config/dnscrypt-proxy.toml"
  for grace_spec in '600:630' '-1:3630' '1_200:1230' '0:30' '0x10:3630'; do
    raw=${grace_spec%%:*}
    expected_grace=${grace_spec#*:}
    sed -i "s/^[[:space:]]*netprobe_timeout[[:space:]]*=.*/netprobe_timeout = $raw/" "$config"
    output=$(run_common_probe 'dnscrypt_startup_grace_seconds' 2>&1)
    status=$?
    assert_eq 0 "$status" "startup grace parser rejected $raw: $output" || return 1
    assert_eq "$expected_grace" "$output" "startup grace did not match upstream semantics for $raw" || return 1
  done
  sed -i '/^[[:space:]]*netprobe_timeout[[:space:]]*=/d' "$config"
  output=$(run_common_probe 'dnscrypt_startup_grace_seconds' 2>&1)
  status=$?
  assert_eq 0 "$status" "startup grace parser rejected an absent netprobe_timeout: $output" || return 1
  assert_eq 90 "$output" "absent netprobe_timeout did not retain upstream's 60-second default"
}

test_preset_canonical_semantics() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  config="$MODULE_DIR/config/dnscrypt-proxy.toml"
  for preset in privacy family fastest; do
    output=$(run_control quick-mode "$preset" 2>&1)
    assert_eq 0 "$?" "$preset apply failed: $output" || return 1
    assert_file_contains "$config" 'ipv4_servers = true' 'preset changed IPv4 eligibility' || return 1
    assert_file_contains "$config" 'ipv6_servers = false' 'preset changed IPv6 eligibility' || return 1
    case "$preset" in
      privacy)
        for setting in 'server_names = []' 'dnscrypt_servers = true' 'doh_servers = false' 'odoh_servers = false' 'require_dnssec = true' 'require_nolog = true' 'require_nofilter = false' 'skip_incompatible = true'; do
          assert_file_contains "$config" "$setting" "privacy omitted $setting" || return 1
        done
        assert_file_not_contains "$config" mullvad-doh 'privacy retained obsolete named resolver' || return 1
        assert_file_contains "$config" "via = ['anon-cs-fr', 'anon-cs-de', 'anon-tiarap', 'anon-kama']" 'privacy changed relay routes' || return 1
        ;;
      family)
        assert_file_contains "$config" "server_names = ['cloudflare-family', 'adguard-dns-family', 'cleanbrowsing-family']" 'family stopped using curated names' || return 1
        assert_contains "$output" 'curated family-filtering resolvers' 'family CLI claims unsupported enforcement' || return 1
        ;;
      fastest)
        assert_file_contains "$config" "server_names = ['cloudflare', 'google', 'nextdns', 'cloudflare-ipv6']" 'fastest stopped using curated names' || return 1
        assert_contains "$output" 'curated low-latency / non-filtering-oriented candidates' 'fastest CLI claims no filtering enforcement' || return 1
        ;;
    esac
      output=$(run_control get-mode 2>&1)
      assert_eq "$preset" "$output" 'canonical preset was not recognized' || return 1
      cp "$config" "$CURRENT_CASE_DIR/canonical"
      case "$preset" in
        privacy) sed 's/skip_incompatible = true/skip_incompatible = false/' "$config" > "$config.new" ;;
        fastest) sed 's/doh_servers = true/doh_servers = false/' "$config" > "$config.new" ;;
        family) sed 's/require_nolog = true/require_nolog = false/' "$config" > "$config.new" ;;
      esac
      mv "$config.new" "$config"
      chmod 0600 "$config"
      output=$(run_control get-mode 2>&1)
      assert_eq custom "$output" 'partial preset signature was incorrectly recognized' || return 1
      cp "$CURRENT_CASE_DIR/canonical" "$config"
  done
}

test_preset_custom_false_positives() {
  config="$MODULE_DIR/config/dnscrypt-proxy.toml"
  cp "$config" "$CURRENT_CASE_DIR/original"
  for custom_case in anonymized nofilter family_name; do
    cp "$CURRENT_CASE_DIR/original" "$config"
    case "$custom_case" in
      anonymized) printf '\n[anonymized_dns]\nroutes = []\n' >> "$config" ;;
      nofilter) sed 's/require_nofilter = false/require_nofilter = true/' "$config" > "$config.new"; mv "$config.new" "$config" ;;
      family_name) sed "s/^server_names =.*/server_names = ['custom-family']/" "$config" > "$config.new"; mv "$config.new" "$config" ;;
    esac
    chmod 0600 "$config"
    output=$(run_control get-mode 2>&1)
    assert_eq custom "$output" "$custom_case was falsely recognized as a preset" || return 1
  done
}

write_quick_mode_fixture() {
  printf '%s\n' \
    "user_name = '3003'" \
    "listen_addresses = ['127.0.0.1:5354']" \
    '  server_names = ['"'"'cloudflare'"'"']' \
    '  dnscrypt_servers = true' \
    '  doh_servers = true' \
    '  odoh_servers = false' \
    '  require_dnssec = true' \
    '  require_nolog = true' \
    '  require_nofilter = false' \
    'note = "literal [anonymized_dns] is not a header"' \
    ' [anonymized_dns]' \
    '   routes = [' \
    '     { server_name = '"'"'*'"'"', via = ['"'"'anon-example'"'"'] }' \
    '   ]' \
    '  [sources.'"'"'custom'"'"']' \
    '  require_nofilter = false' \
    '  urls = ['"'"'https://example.invalid/list.md'"'"']' \
    > "$MODULE_DIR/config/dnscrypt-proxy.toml"
}

test_quick_mode_rewrite_is_scoped_atomic_and_fail_closed() {
  config="$MODULE_DIR/config/dnscrypt-proxy.toml"
  write_quick_mode_fixture
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  MOCK_DAEMON_REQUIRE_CHECK_CONFIG_DIR=1
  export MOCK_DAEMON_REQUIRE_CHECK_CONFIG_DIR

  output=$(run_control quick-mode fastest 2>&1)
  status=$?
  assert_eq 0 "$status" "safe fastest TOML rewrite failed: $output" || return 1
  assert_file_contains "$MOCK_CALL_LOG" "daemon-check-config $MODULE_DIR/.config-check." \
    "quick-mode validation did not use the disposable UID3003 check snapshot" || return 1
  assert_file_contains "$config" \
    "  server_names = ['cloudflare', 'google', 'nextdns', 'cloudflare-ipv6']" \
    "leading-space root server_names was not rewritten" || return 1
  assert_file_contains "$config" '  [sources.'"'"'custom'"'"']' \
    "the indented section after anonymized_dns was consumed" || return 1
  assert_file_contains "$config" '  require_nofilter = false' \
    "a nested same-name key was rewritten" || return 1
  assert_file_contains "$config" 'note = "literal [anonymized_dns] is not a header"' \
    "a quoted header-like string was damaged" || return 1
  if grep -Eq '^[[:space:]]*\[anonymized_dns\][[:space:]]*$' "$config"; then
    fail "fastest mode retained the anonymized_dns table"
    return 1
  fi

  once=$(cat "$config")
  run_control quick-mode fastest >/dev/null 2>&1 || return 1
  twice=$(cat "$config")
  assert_eq "$once" "$twice" "repeating the same quick mode was not idempotent" || return 1

  rm -f "$MODULE_DIR/bin/dnscrypt-proxy"
  output=$(run_control quick-mode privacy 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "quick-mode skipped validation when the binary was unavailable" || return 1
  assert_contains "$output" 'dnscrypt-proxy is unavailable' \
    "missing validator binary was not reported" || return 1
  assert_eq "$once" "$(cat "$config")" \
    "missing validator binary changed the live TOML" || return 1
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"

  printf '#!/bin/sh\nexec "%s" "$@"\n' "$HOST_SLEEP" > "$TOOL_BIN/sleep"
  chmod 0755 "$TOOL_BIN/sleep"
  for check_spec in check_timeout:source_cache_unavailable check_shutdown:shutdown_cancelled; do
    MOCK_DAEMON_START_MODE=${check_spec%%:*}
    expected_check_failure=${check_spec#*:}
    DNSCRYPT_CONFIG_CHECK_TIMEOUT_SECONDS=1
    export MOCK_DAEMON_START_MODE DNSCRYPT_CONFIG_CHECK_TIMEOUT_SECONDS
    output=$(run_control quick-mode privacy 2>&1)
    status=$?
    [ "$status" -ne 0 ] || fail "$MOCK_DAEMON_START_MODE validation was reported successful" || return 1
    assert_contains "$output" "$expected_check_failure" \
      "$MOCK_DAEMON_START_MODE was not classified distinctly" || return 1
    assert_eq "$once" "$(cat "$config")" \
      "$MOCK_DAEMON_START_MODE changed the live TOML" || return 1
    rm -f "$MODULE_DIR/state/shutdown-requested"
  done
  install_short_sleep
  MOCK_DAEMON_START_MODE=success
  unset DNSCRYPT_CONFIG_CHECK_TIMEOUT_SECONDS
  export MOCK_DAEMON_START_MODE

  output=$(run_control quick-mode privacy 2>&1)
  status=$?
  assert_eq 0 "$status" "privacy TOML rewrite failed: $output" || return 1
  assert_eq 1 "$(grep -Ec '^[[:space:]]*\[anonymized_dns\][[:space:]]*$' "$config")" \
    "privacy mode did not create one canonical anonymized_dns table" || return 1
  assert_file_contains "$config" '  [sources.'"'"'custom'"'"']' \
    "privacy rewrite damaged the following indented table" || return 1

  # A target table at EOF, including an input with no terminating newline,
  # must be removed without requiring a following header as a sentinel.
  printf '%s\n' \
    "user_name = '3003'" \
    "listen_addresses = ['127.0.0.1:5354']" \
    "server_names = ['cloudflare']" \
    'dnscrypt_servers = true' \
    'doh_servers = true' \
    'odoh_servers = false' \
    'require_dnssec = true' \
    'require_nolog = true' \
    'require_nofilter = false' \
    > "$config"
  printf '%s' '[anonymized_dns]
  routes = [{ server_name = '"'"'*'"'"', via = ['"'"'anon-example'"'"'] }]' >> "$config"
  output=$(run_control quick-mode fastest 2>&1)
  status=$?
  assert_eq 0 "$status" "EOF/no-newline anonymized_dns rewrite failed: $output" || return 1
  if grep -Eq '^[[:space:]]*\[anonymized_dns\][[:space:]]*$' "$config"; then
    fail "an anonymized_dns table at EOF was retained"
    return 1
  fi
  assert_file_contains "$config" "server_names = ['cloudflare', 'google', 'nextdns', 'cloudflare-ipv6']" \
    "EOF/no-newline rewrite damaged root settings" || return 1

  # Even a compromised/non-conforming mktemp result must never make root follow
  # a stage symlink supplied from the proxy-writable directory.
  sentinel="$CURRENT_CASE_DIR/symlink-target"
  printf '%s\n' untouched > "$sentinel"
  write_quick_mode_fixture
  before=$(cat "$config")
  MOCK_MKTEMP_MODE=symlink_stage
  MOCK_MKTEMP_SYMLINK_TARGET=$sentinel
  export MOCK_MKTEMP_MODE MOCK_MKTEMP_SYMLINK_TARGET
  output=$(run_control quick-mode fastest 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "a symlink returned as the stage was accepted" || return 1
  assert_eq untouched "$(cat "$sentinel")" "stage symlink target was modified" || return 1
  assert_eq "$before" "$(cat "$config")" "stage symlink attempt changed live TOML" || return 1
  MOCK_MKTEMP_MODE=normal
  export MOCK_MKTEMP_MODE

  # Replacing the already validated stage during dnscrypt-proxy -check must be
  # detected by the device/inode comparison before commit.
  write_quick_mode_fixture
  before=$(cat "$config")
  MOCK_DAEMON_REPLACE_CHECK_STAGE_TARGET=$sentinel
  export MOCK_DAEMON_REPLACE_CHECK_STAGE_TARGET
  output=$(run_control quick-mode fastest 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "a replaced stage inode was accepted" || return 1
  assert_eq untouched "$(cat "$sentinel")" "replacement symlink target was modified" || return 1
  assert_eq "$before" "$(cat "$config")" "replaced stage inode changed live TOML" || return 1
  MOCK_DAEMON_REPLACE_CHECK_STAGE_TARGET=
  export MOCK_DAEMON_REPLACE_CHECK_STAGE_TARGET

  for invalid_kind in missing duplicate multiline multiline_string; do
    write_quick_mode_fixture
    case "$invalid_kind" in
      missing) sed -i '/^[[:space:]]*require_nolog[[:space:]]*=/d' "$config" ;;
      duplicate) sed -i '2i dnscrypt_servers = false' "$config" ;;
      multiline)
        sed -i '1c server_names = [' "$config"
        sed -i '2i   '"'"'cloudflare'"'"',' "$config"
        ;;
      multiline_string) sed -i '8i note = """unsupported\nmultiline"""' "$config" ;;
    esac
    before=$(cat "$config")
    output=$(run_control quick-mode family 2>&1)
    status=$?
    [ "$status" -ne 0 ] || fail "$invalid_kind target syntax was accepted" || return 1
    after=$(cat "$config")
    assert_eq "$before" "$after" "$invalid_kind rewrite changed the live TOML" || return 1
  done

  write_quick_mode_fixture
  before=$(cat "$config")
  MOCK_MV_MODE=fail
  MOCK_INSTALL_TARGET=$config
  export MOCK_MV_MODE MOCK_INSTALL_TARGET
  output=$(run_control quick-mode family 2>&1)
  status=$?
  MOCK_MV_MODE=success
  MOCK_INSTALL_TARGET=
  export MOCK_MV_MODE MOCK_INSTALL_TARGET
  [ "$status" -ne 0 ] || fail "failed atomic TOML install was reported as success" || return 1
  after=$(cat "$config")
  assert_eq "$before" "$after" "failed atomic TOML install changed the live file" || return 1

  # A staged config can pass -check yet fail only when the daemon restarts.
  # The control path must restore the exact old bytes and revive that config.
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state"
  MOCK_MANAGED_FIREWALL_POLICY=absent
  export MOCK_MANAGED_FIREWALL_POLICY
  run_control start >/dev/null 2>&1 || return 1
  before=$(cat "$config")
  MOCK_DAEMON_REJECT_FAMILY_ON_START=1
  export MOCK_DAEMON_REJECT_FAMILY_ON_START
  output=$(run_control quick-mode family 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "restart failure was reported as a successful quick mode" || return 1
  assert_contains "$output" 'previous TOML was restored' \
    "restart failure did not report rollback" || return 1
  after=$(cat "$config")
  assert_eq "$before" "$after" "restart failure did not restore the original TOML bytes" || return 1
  run_common_probe 'is_dnscrypt_ready' \
    || fail "restart rollback did not revive the old configuration" || return 1
  MOCK_DAEMON_REJECT_FAMILY_ON_START=0
  export MOCK_DAEMON_REJECT_FAMILY_ON_START

  # A symlink returned for the rollback restore temp must fail closed and leave
  # its target untouched; the distinct status makes recovery requirements clear.
  run_control start >/dev/null 2>&1 || return 1
  printf '%s\n' untouched > "$sentinel"
  MOCK_DAEMON_REJECT_FAMILY_ON_START=1
  MOCK_MKTEMP_MODE=symlink_restore
  MOCK_MKTEMP_SYMLINK_TARGET=$sentinel
  export MOCK_DAEMON_REJECT_FAMILY_ON_START MOCK_MKTEMP_MODE MOCK_MKTEMP_SYMLINK_TARGET
  output=$(run_control quick-mode family 2>&1)
  status=$?
  assert_eq 3 "$status" "restore symlink failure did not return status 3: $output" || return 1
  assert_contains "$output" 'rollback_failed' \
    "restore symlink failure was reported as a successful rollback" || return 1
  assert_eq untouched "$(cat "$sentinel")" "restore symlink target was modified" || return 1
  MOCK_MKTEMP_MODE=normal
  MOCK_DAEMON_REJECT_FAMILY_ON_START=0
  export MOCK_MKTEMP_MODE MOCK_DAEMON_REJECT_FAMILY_ON_START

  # A rollback install can fail independently after the new TOML was committed.
  # The command must expose that fault instead of claiming the old file is live.
  run_control start >/dev/null 2>&1 || return 1
  MOCK_DAEMON_REJECT_FAMILY_ON_START=1
  MOCK_MV_MODE=fail_nth
  MOCK_INSTALL_TARGET=$config
  MOCK_MV_FAIL_MATCH_COUNT=2
  : > "$MOCK_MV_MATCH_COUNT_FILE"
  export MOCK_DAEMON_REJECT_FAMILY_ON_START MOCK_MV_MODE MOCK_INSTALL_TARGET
  export MOCK_MV_FAIL_MATCH_COUNT MOCK_MV_MATCH_COUNT_FILE
  output=$(run_control quick-mode family 2>&1)
  status=$?
  assert_eq 3 "$status" "quick-mode rollback failure did not return status 3: $output" || return 1
  assert_contains "$output" 'rollback_failed' \
    "quick-mode rollback failure was reported as a restored TOML" || return 1
  MOCK_MV_MODE=success
  MOCK_INSTALL_TARGET=
  MOCK_MV_FAIL_MATCH_COUNT=0
  MOCK_DAEMON_REJECT_FAMILY_ON_START=0
  export MOCK_MV_MODE MOCK_INSTALL_TARGET MOCK_MV_FAIL_MATCH_COUNT
  export MOCK_DAEMON_REJECT_FAMILY_ON_START
  run_control stop >/dev/null 2>&1
}

test_private_dns_state_validation_is_fail_closed() {
  state_file="$MODULE_DIR/state/private-dns.state"
  printf '%s\n' 'mode=hostname' 'specifier=dns.example' > "$state_file"
  run_private_dns_state_validation "$state_file" \
    || fail "valid Private DNS rollback state was rejected" || return 1

  printf '%s\n' 'mode=hostname' 'specifier=null' > "$state_file"
  if run_private_dns_state_validation "$state_file"; then
    fail "hostname mode without a provider was accepted"
    return 1
  fi
  printf '%s\n' 'mode=off' 'specifier=null' 'injected=1' > "$state_file"
  if run_private_dns_state_validation "$state_file"; then
    fail "Private DNS state with extra fields was accepted"
    return 1
  fi
  printf '%s\n' 'mode=invalid' 'specifier=dns.example' > "$state_file"
  if run_private_dns_state_validation "$state_file"; then
    fail "invalid Private DNS mode was accepted"
    return 1
  fi
}

# Prints "<mode> <specifier>" as Android currently has them.
private_dns_setting() {
  printf '%s %s\n' "$(cat "$MOCK_PRIVATE_DNS_MODE_FILE")" "$(cat "$MOCK_PRIVATE_DNS_SPECIFIER_FILE")"
}

setup_live_strict_fixture() {
  private_dns_guard="$DNSCRYPT_SERVICE_D_DIR/dnscrypt-proxy-root-private-dns.sh"
  printf '#!/bin/sh\n[ "${1:-}" != sys.boot_completed ] || echo 1\n' > "$TOOL_BIN/getprop"
  chmod 0755 "$TOOL_BIN/getprop"
  printf '%s\n' hostname > "$MOCK_PRIVATE_DNS_MODE_FILE"
  printf '%s\n' dns.example > "$MOCK_PRIVATE_DNS_SPECIFIER_FILE"
  MOCK_FIREWALL_STATEFUL=1
  export MOCK_FIREWALL_STATEFUL
  setup_ready_daemon_fixture
  output=$(run_control set-dns-mode strict 2>&1)
  status=$?
  assert_eq 0 "$status" "strict could not be enabled: $output" || return 1
  assert_eq 'off dns.example' "$(private_dns_setting)" "strict did not turn Private DNS off" || return 1
  [ -x "$private_dns_guard" ] || fail "strict did not install the Private DNS boot guard"
}

# Drops what a reboot does not keep: processes, firewall rules and the boot ID.
simulate_reboot() {
  rm -rf "${DNSCRYPT_PROC_ROOT:?}/$$" "$MODULE_DIR/run/dnscrypt-proxy.pid"
  printf '%s\n' absent > "$MOCK_MANAGED_FIREWALL_POLICY_FILE"
  printf '%s\n' next-boot-id > "$DNSCRYPT_PROC_SYS_ROOT/kernel/random/boot_id"
}

test_private_dns_guard_covers_a_quick_reboot_after_disable() {
  setup_live_strict_fixture || return 1

  run_module_script "$private_dns_guard" || fail "the guard failed while the module is enabled" || return 1
  assert_eq 'off dns.example' "$(private_dns_setting)" "the guard interfered with an enabled module" || return 1
  [ -x "$private_dns_guard" ] || fail "the guard removed itself while strict still needs it" || return 1

  : > "$MODULE_DIR/disable"
  run_module_script "$private_dns_guard" || fail "the guard failed for a disabled module" || return 1
  assert_eq 'hostname dns.example' "$(private_dns_setting)" \
    "Private DNS stayed off after disabling the module and rebooting" || return 1
  assert_not_exists "$MODULE_DIR/state/private-dns.state" "the guard kept a stale rollback state" || return 1
  assert_not_exists "$private_dns_guard" "the guard did not remove itself" || return 1

  # A setting the user has changed in the meantime wins.
  rm -f "$MODULE_DIR/disable"
  run_control set-dns-mode upstream_only >/dev/null 2>&1 \
    && run_control set-dns-mode strict >/dev/null 2>&1 \
    && [ -x "$private_dns_guard" ] || fail "strict could not be enabled again" || return 1
  : > "$MODULE_DIR/disable"
  printf '%s\n' opportunistic > "$MOCK_PRIVATE_DNS_MODE_FILE"
  run_module_script "$private_dns_guard" || return 1
  assert_eq 'opportunistic dns.example' "$(private_dns_setting)" \
    "the guard overwrote a newer Private DNS choice" || return 1
  assert_not_exists "$private_dns_guard" "the guard did not remove itself"
}

test_private_dns_guard_is_removed_after_ordinary_restore() {
  setup_live_strict_fixture || return 1
  output=$(run_control set-dns-mode upstream_only 2>&1)
  status=$?
  assert_eq 0 "$status" "leaving strict failed: $output" || return 1
  assert_eq 'hostname dns.example' "$(private_dns_setting)" "leaving strict did not restore Private DNS" || return 1
  assert_not_exists "$private_dns_guard" "the boot guard outlived the restored setting"
}

test_uninstall_at_early_boot_leaves_private_dns_to_the_guard() {
  setup_live_strict_fixture || return 1
  sed 's/\r$//' "$ROOT_DIR/uninstall.sh" > "$MODULE_DIR/uninstall.sh"
  : > "$MODULE_DIR/remove"
  simulate_reboot
  # Root managers run uninstall.sh before Android's settings service is up.
  cp "$TOOL_BIN/settings" "$CURRENT_CASE_DIR/settings"
  printf '#!/bin/sh\necho "cmd: Can'"'"'t find service: settings" >&2\nexit 20\n' > "$TOOL_BIN/settings"

  run_module_script "$MODULE_DIR/uninstall.sh" >/dev/null 2>&1
  assert_not_exists "$MODULE_DIR/run" \
    "uninstall reported incomplete cleanup only because Private DNS could not be restored yet" || return 1
  [ -x "$private_dns_guard" ] || fail "uninstall removed the guard before Private DNS was restored" || return 1

  rm -rf "$MODULE_DIR"
  cp "$CURRENT_CASE_DIR/settings" "$TOOL_BIN/settings"
  run_module_script "$private_dns_guard" || fail "the guard failed without the module" || return 1
  assert_eq 'hostname dns.example' "$(private_dns_setting)" \
    "Private DNS stayed off after uninstalling the module and rebooting" || return 1
  assert_not_exists "$private_dns_guard" "the guard did not remove itself"
}

test_strict_leaves_route_localnet_off() {
  setup_live_strict_fixture || return 1
  # The kernel accepts packets for 127.0.0.0/8 from other devices once this is 1.
  assert_eq 0 "$(cat "$DNSCRYPT_PROC_SYS_ROOT/net/ipv4/conf/all/route_localnet")" \
    "strict exposed loopback-only services to the local network" || return 1
  output=$(run_control status 2>&1)
  assert_contains "$output" '"service_state":"healthy"' "strict is not healthy without route_localnet: $output"
}

test_strict_waits_for_a_busy_xtables_lock() {
  # Android's netd holds the lock whenever it changes the firewall itself.
  for MOCK_XTABLES_LOCK in busy busy-android7; do
    export MOCK_XTABLES_LOCK
    setup_live_strict_fixture || return 1
    assert_eq present "$(cat "$MOCK_MANAGED_FIREWALL_POLICY_FILE")" \
      "$MOCK_XTABLES_LOCK: strict installed no policy" || return 1
    output=$(run_control set-dns-mode upstream_only 2>&1)
    status=$?
    assert_eq 0 "$status" "$MOCK_XTABLES_LOCK: strict could not be left: $output" || return 1
    assert_eq absent "$(cat "$MOCK_MANAGED_FIREWALL_POLICY_FILE")" \
      "$MOCK_XTABLES_LOCK: leaving strict left the policy behind" || return 1
    rm -f "$MODULE_DIR/state/dns-mode.state"
  done
}

test_stop_keeps_the_daemon_while_the_firewall_is_unavailable() {
  setup_live_strict_fixture || return 1
  # A separate process stands in for the daemon, because stop may really kill it.
  "$HOST_SLEEP" 60 &
  daemon_pid=$!
  mv "$DNSCRYPT_PROC_ROOT/$$" "$DNSCRYPT_PROC_ROOT/$daemon_pid"
  printf '%s\n' "$daemon_pid" > "$MODULE_DIR/run/dnscrypt-proxy.pid"
  MOCK_XTABLES_LOCK=${1:-stuck}
  export MOCK_XTABLES_LOCK

  output=$(run_control stop 2>&1)
  status=$?
  kill "$daemon_pid" 2>/dev/null
  daemon_was_running=$?
  [ "$status" -ne 0 ] || fail "stop reported success although the redirect rules remain" || return 1
  assert_eq 0 "$daemon_was_running" \
    "stop killed the daemon but left the redirect rules, which cuts off DNS" || return 1
  assert_contains "$output" 'keeps running' "stop does not say that the service still runs" || return 1
  assert_not_exists "$MODULE_DIR/run/user_stopped" "the refused stop disabled the watchdog's recovery"
}

test_stop_keeps_the_daemon_when_the_firewall_becomes_unavailable() {
  test_stop_keeps_the_daemon_while_the_firewall_is_unavailable stuck-at-removal
}

test_stop_never_forgets_rules_it_could_not_remove() {
  marker="$MODULE_DIR/state/firewall-owned.state"
  # The lock is held during the whole stop, or taken after the IPv4 chain is gone.
  for lock_case in stuck stuck-after-ipv4; do
    setup_live_strict_fixture || return 1
    rm -rf "${DNSCRYPT_PROC_ROOT:?}/$$" "$MODULE_DIR/run/dnscrypt-proxy.pid"
    MOCK_XTABLES_LOCK=$lock_case
    export MOCK_XTABLES_LOCK
    output=$(run_control stop 2>&1)
    status=$?
    [ "$status" -ne 0 ] || fail "$lock_case: stop reported success but left firewall rules behind" || return 1
    [ -f "$marker" ] || fail "$lock_case: stop dropped the ownership marker of existing rules" || return 1

    MOCK_XTABLES_LOCK=free
    export MOCK_XTABLES_LOCK
    rm -f "$MOCK_FIREWALL_STATE/stuck"
    output=$(run_control stop 2>&1)
    status=$?
    assert_eq 0 "$status" "$lock_case: a second stop could not finish the cleanup: $output" || return 1
    assert_not_exists "$marker" "$lock_case: the completed cleanup left the ownership marker" || return 1
    assert_eq absent "$(cat "$MOCK_MANAGED_FIREWALL_POLICY_FILE")" \
      "$lock_case: the completed cleanup left firewall rules" || return 1
    rm -f "$MOCK_FIREWALL_STATE/ipv4-removed" "$MOCK_FIREWALL_STATE"/ip*tables-*
  done
}

# Adds DNS packets to the counters of the strict rules: <IPv4> <IPv6>.
add_dns_packets() {
  for packet_family in "ipv4 $1" "ipv6 $2"; do
    packet_file="$MOCK_FIREWALL_STATE/${packet_family% *}-dns-packets"
    printf '%s\n' "$(($(cat "$packet_file" 2>/dev/null || echo 0) + ${packet_family#* }))" > "$packet_file"
  done
}

test_strict_reports_a_network_with_only_ipv6_dns() {
  setup_live_strict_fixture || return 1
  link_host_tool timeout || return 1
  MOCK_PING_LOG="$CURRENT_CASE_DIR/ping-log"
  MOCK_NETWORK_DNS="$CURRENT_CASE_DIR/network-dns"
  DNSCRYPT_SYSTEM_PING="$TOOL_BIN/ping"
  export MOCK_PING_LOG MOCK_NETWORK_DNS DNSCRYPT_SYSTEM_PING
  # Android's resolver asks the DNS servers of the current network, nobody else.
  cat > "$TOOL_BIN/ping" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$MOCK_PING_LOG"
for family in $(cat "$MOCK_NETWORK_DNS"); do
  file="$MOCK_FIREWALL_STATE/$family-dns-packets"
  printf '%s\n' "$(($(cat "$file") + 2))" > "$file"
done
exit 1
EOF
  chmod 0755 "$TOOL_BIN/ping"

  # <case>:<IPv4 packets>:<IPv6 packets>:<DNS servers of the network>:<verdict>:<asks Android>
  # The cases build on each other, like the minutes of a day.
  for dns_case in \
    'idle:0:0:ipv4:ok:no' \
    'both-families:6:6:ipv6 ipv4:ok:no' \
    'one-app-uses-ipv6:0:4:ipv4:ok:yes' \
    'ipv6-only:0:8:ipv6:blocked:yes' \
    'ipv6-only-and-idle:0:0:ipv6:blocked:yes' \
    'ipv6-only-with-one-ipv4-app:3:8:ipv6:blocked:yes' \
    'back-on-ipv4:0:0:ipv4:ok:yes' \
    'ipv6-only-again:0:8:ipv6:blocked:yes' \
    'no-network:0:0::ok:yes'; do
    old_ifs=$IFS
    IFS=:
    # shellcheck disable=SC2086
    set -- $dns_case
    IFS=$old_ifs
    : > "$MOCK_PING_LOG"
    printf '%s\n' "$4" > "$MOCK_NETWORK_DNS"
    add_dns_packets "$2" "$3"
    output=$(run_control check-ipv6-dns 2>&1)
    assert_eq "$5" "$output" "$1: wrong verdict" || return 1
    asked=no
    [ ! -s "$MOCK_PING_LOG" ] || asked=yes
    assert_eq "$6" "$asked" "$1: unexpected use of Android's resolver" || return 1
    output=$(run_control status 2>&1)
    case "$5" in
      ok) expected_health='"healthy":true' expected_state='"service_state":"healthy"' ;;
      *) expected_health='"healthy":false' expected_state='"service_state":"ipv6_dns_blocked"' ;;
    esac
    assert_contains "$output" "$expected_health" "$1: wrong health: $output" || return 1
    assert_contains "$output" "$expected_state" "$1: wrong state: $output" || return 1
    assert_contains "$output" '"firewall":"strict"' "$1: strict stopped blocking IPv6 DNS" || return 1
  done

  # A verdict belongs to one set of rules. New rules start counting from zero.
  printf '%s\n' 'zzzzzz 0 0 blocked' > "$MODULE_DIR/run/ipv6-dns.state"
  output=$(run_control service-state 2>&1)
  assert_eq healthy "$output" "a verdict about earlier rules was used" || return 1
  rules_token=$(cat "$MODULE_DIR/state/firewall-owned.state")
  printf '%s\n' "${rules_token#*:}" > "$MODULE_DIR/run/ipv6-dns.state"
  output=$(run_control check-ipv6-dns 2>&1)
  assert_eq ok "$output" "a damaged state file broke the check" || return 1

  run_control set-dns-mode upstream_only >/dev/null 2>&1 || return 1
  output=$(run_control check-ipv6-dns 2>&1)
  unset DNSCRYPT_SYSTEM_PING
  assert_eq ok "$output" "upstream_only does not block DNS"
}

test_watchdog_reports_ipv6_only_dns_without_restarting() {
  MOCK_WATCHDOG_CALLS="$CURRENT_CASE_DIR/watchdog-calls"
  MOCK_WATCHDOG_TICKS="$CURRENT_CASE_DIR/watchdog-ticks"
  export MOCK_WATCHDOG_CALLS MOCK_WATCHDOG_TICKS
  : > "$MOCK_WATCHDOG_CALLS"
  : > "$MOCK_WATCHDOG_TICKS"
  # Minutes 2 to 4 and 6 are spent on a network with only IPv6 DNS.
  cat > "$MODULE_DIR/scripts/dnscrypt-control.sh" <<'EOF'
#!/bin/sh
printf '%s\n' "$1" >> "$MOCK_WATCHDOG_CALLS"
case "$1:$(grep -c . "$MOCK_WATCHDOG_TICKS")" in
  service-state:[2346]) echo ipv6_dns_blocked; exit 1 ;;
  service-state:*) echo healthy ;;
  check-ipv6-dns:[2346]) echo blocked ;;
  check-ipv6-dns:*) echo ok ;;
esac
EOF
  cat > "$TOOL_BIN/sleep" <<'EOF'
#!/bin/sh
printf '%s\n' "$1" >> "$MOCK_WATCHDOG_TICKS"
[ "$(grep -c . "$MOCK_WATCHDOG_TICKS")" -lt 8 ] || rm -f "$MODULE_DIR/module.prop"
EOF
  cat > "$TOOL_BIN/cmd" <<'EOF'
#!/bin/sh
printf '%s\n' "notification: $*" >> "$MOCK_WATCHDOG_CALLS"
EOF
  chmod 0755 "$MODULE_DIR/scripts/dnscrypt-control.sh" "$TOOL_BIN/sleep" "$TOOL_BIN/cmd"
  : > "$MODULE_DIR/module.prop"
  DNSCRYPT_WATCHDOG_INTERVAL_SECONDS=60
  DNSCRYPT_WATCHDOG_TEST_SLEEP="$TOOL_BIN/sleep"
  export DNSCRYPT_WATCHDOG_INTERVAL_SECONDS DNSCRYPT_WATCHDOG_TEST_SLEEP
  run_module_script "$MODULE_DIR/scripts/watchdog.sh"
  status=$?
  unset DNSCRYPT_WATCHDOG_INTERVAL_SECONDS DNSCRYPT_WATCHDOG_TEST_SLEEP
  assert_eq 0 "$status" "the watchdog failed" || return 1
  assert_file_not_exact_line "$MOCK_WATCHDOG_CALLS" start \
    "the watchdog restarted a working service because the network has no IPv4 DNS" || return 1
  assert_eq '60 60 60 60 60 60 60 60 ' "$(tr '\n' ' ' < "$MOCK_WATCHDOG_TICKS")" \
    "the watchdog changed its pace" || return 1
  assert_eq 2 "$(grep -c '^notification: .*IPv6 DNS' "$MOCK_WATCHDOG_CALLS")" \
    "each stay on such a network must be reported exactly once"
}

test_watchdog_uses_capped_backoff_and_resets() {
  watchdog_sleep_log="$CURRENT_CASE_DIR/watchdog-sleeps"
  watchdog_sleep_count="$CURRENT_CASE_DIR/watchdog-sleep-count"
  watchdog_start_count="$CURRENT_CASE_DIR/watchdog-start-count"
  watchdog_state_count="$CURRENT_CASE_DIR/watchdog-state-count"
  MOCK_WATCHDOG_SLEEP_LOG=$watchdog_sleep_log
  MOCK_WATCHDOG_SLEEP_COUNT=$watchdog_sleep_count
  MOCK_WATCHDOG_START_COUNT=$watchdog_start_count
  MOCK_WATCHDOG_STATE_COUNT=$watchdog_state_count

  cat > "$MODULE_DIR/scripts/dnscrypt-control.sh" <<'EOF'
#!/bin/sh
set -u

increment_file() {
  count=0
  [ ! -f "$1" ] || count=$(cat "$1")
  count=$((count + 1))
  printf '%s\n' "$count" > "$1"
  printf '%s\n' "$count"
}

case "${1:-}" in
  service-state)
    state_count=$(increment_file "$MOCK_WATCHDOG_STATE_COUNT")
    case "${MOCK_WATCHDOG_SCENARIO:-}" in
      health_recovery)
        [ "$state_count" -eq 2 ] && { echo degraded; exit 0; }
        ;;
    esac
    echo stopped
    exit 1
    ;;
  start)
    start_count=$(increment_file "$MOCK_WATCHDOG_START_COUNT")
    case "${MOCK_WATCHDOG_SCENARIO:-}" in
      capped_success) [ "$start_count" -ge 4 ] && exit 0 ;;
      contention) exit 2 ;;
    esac
    exit 1
    ;;
  health)
    [ "${MOCK_WATCHDOG_SCENARIO:-}" = capped_success ] \
      && [ "$(cat "$MOCK_WATCHDOG_START_COUNT" 2>/dev/null || echo 0)" -ge 4 ]
    ;;
  probe-upstream|stop|shutdown-stop) exit 0 ;;
  *) exit 1 ;;
esac
EOF
  chmod 0755 "$MODULE_DIR/scripts/dnscrypt-control.sh"

  cat > "$TOOL_BIN/sleep" <<'EOF'
#!/bin/sh
set -u
printf '%s\n' "${1:-}" >> "$MOCK_WATCHDOG_SLEEP_LOG"
count=0
[ ! -f "$MOCK_WATCHDOG_SLEEP_COUNT" ] || count=$(cat "$MOCK_WATCHDOG_SLEEP_COUNT")
count=$((count + 1))
printf '%s\n' "$count" > "$MOCK_WATCHDOG_SLEEP_COUNT"
case "${MOCK_WATCHDOG_SCENARIO:-}" in
  capped_success) [ "$count" -ge 5 ] && rm -f "$MODULE_DIR/module.prop" ;;
  health_recovery) [ "$count" -ge 3 ] && rm -f "$MODULE_DIR/module.prop" ;;
  manual_stop)
    [ "$count" -eq 2 ] && : > "$MODULE_DIR/run/user_stopped"
    [ "$count" -ge 3 ] && rm -f "$MODULE_DIR/module.prop"
    ;;
  contention) [ "$count" -ge 2 ] && rm -f "$MODULE_DIR/module.prop" ;;
esac
exit 0
EOF
  chmod 0755 "$TOOL_BIN/sleep"

  export MOCK_WATCHDOG_SLEEP_LOG MOCK_WATCHDOG_SLEEP_COUNT
  export MOCK_WATCHDOG_START_COUNT MOCK_WATCHDOG_STATE_COUNT MOCK_WATCHDOG_SCENARIO
  for watchdog_spec in \
    'capped_success:2 4 8 8 2' \
    'health_recovery:2 4 2' \
    'manual_stop:2 4 2' \
    'contention:2 2'; do
    MOCK_WATCHDOG_SCENARIO=${watchdog_spec%%:*}
    expected_sleeps=${watchdog_spec#*:}
    export MOCK_WATCHDOG_SCENARIO
    : > "$watchdog_sleep_log"
    rm -f "$watchdog_sleep_count" "$watchdog_start_count" "$watchdog_state_count" \
      "$MODULE_DIR/run/user_stopped" "$MODULE_DIR/run/watchdog.pid"
    : > "$MODULE_DIR/module.prop"
    case "$TEST_SHELL_KIND" in
      sh)
        "$HOST_ENV" PATH="$TOOL_BIN" DNSCRYPT_WATCHDOG_INTERVAL_SECONDS=2 \
          DNSCRYPT_WATCHDOG_MAX_BACKOFF_SECONDS=8 DNSCRYPT_WATCHDOG_TEST_SLEEP="$TOOL_BIN/sleep" \
          "$HOST_SH" "$MODULE_DIR/scripts/watchdog.sh"
        ;;
      dash)
        "$HOST_ENV" PATH="$TOOL_BIN" DNSCRYPT_WATCHDOG_INTERVAL_SECONDS=2 \
          DNSCRYPT_WATCHDOG_MAX_BACKOFF_SECONDS=8 DNSCRYPT_WATCHDOG_TEST_SLEEP="$TOOL_BIN/sleep" \
          "$HOST_DASH" "$MODULE_DIR/scripts/watchdog.sh"
        ;;
      mksh)
        "$HOST_ENV" PATH="$TOOL_BIN" DNSCRYPT_WATCHDOG_INTERVAL_SECONDS=2 \
          DNSCRYPT_WATCHDOG_MAX_BACKOFF_SECONDS=8 DNSCRYPT_WATCHDOG_TEST_SLEEP="$TOOL_BIN/sleep" \
          "$HOST_MKSH" "$MODULE_DIR/scripts/watchdog.sh"
        ;;
      busybox-ash)
        "$HOST_ENV" PATH="$TOOL_BIN" DNSCRYPT_WATCHDOG_INTERVAL_SECONDS=2 \
          DNSCRYPT_WATCHDOG_MAX_BACKOFF_SECONDS=8 DNSCRYPT_WATCHDOG_TEST_SLEEP="$TOOL_BIN/sleep" \
          "$HOST_BUSYBOX" ash "$MODULE_DIR/scripts/watchdog.sh"
        ;;
    esac
    status=$?
    assert_eq 0 "$status" "$MOCK_WATCHDOG_SCENARIO watchdog run failed" || return 1
    actual_sleeps=$(tr '\n' ' ' < "$watchdog_sleep_log" | sed 's/[[:space:]]*$//')
    assert_eq "$expected_sleeps" "$actual_sleeps" \
      "$MOCK_WATCHDOG_SCENARIO backoff/reset sequence was wrong" || return 1
  done
}

test_webui_relative_assets_and_android_source_invariants() {
  index_file="$ROOT_DIR/webroot/index.html"
  if grep -E '(src|href)="/(assets|addons)/' "$index_file" >/dev/null 2>&1; then
    fail "WebUI contains an origin-root asset URL"
    return 1
  fi
  asset_count=0
  asset_paths=$(sed -n 's/.*\(src\|href\)="\.\/\([^"]*\)".*/\2/p' "$index_file" | sort -u)
  for asset_path in $asset_paths; do
    case "$asset_path" in
      assets/*|icon.svg) ;;
      # The root manager answers these two requests itself.
      internal/colors.css|internal/insets.css) continue ;;
      *) fail "unexpected relative WebUI asset path: $asset_path"; return 1 ;;
    esac
    [ -f "$ROOT_DIR/webroot/$asset_path" ] || {
      fail "relative WebUI asset does not exist: $asset_path"
      return 1
    }
    asset_count=$((asset_count + 1))
  done
  assert_eq 4 "$asset_count" "not all WebUI entry assets were checked" || return 1
  [ ! -d "$ROOT_DIR/webroot/addons" ] || {
    fail "legacy WebUI addons directory is still packaged"
    return 1
  }
  [ ! -e "$ROOT_DIR/webroot/internal" ] || {
    fail "the module replaces files of the root manager"
    return 1
  }

  if grep -F -- '-port=5354' "$ROOT_DIR/scripts/dnscrypt-control.sh" >/dev/null 2>&1; then
    fail "Android-incompatible nslookup -port usage returned"
    return 1
  fi
  if grep -F '[ "$notify_count" -ge 3 ] && continue' "$ROOT_DIR/service.sh" >/dev/null 2>&1; then
    fail "notification throttling can still bypass watchdog recovery"
    return 1
  fi
  assert_file_contains "$ROOT_DIR/scripts/dnscrypt-control.sh" \
    'is_dnscrypt_pid "$pid" && kill -9 "$pid"' \
    "SIGKILL is not protected by exact PID identity revalidation" || return 1
  assert_file_contains "$ROOT_DIR/uninstall.sh" \
    'DNSCRYPT_CONTROL_LOCK_WAIT_SECONDS=30' \
    "uninstall does not wait on the stable control lock inode" || return 1
  assert_file_contains "$ROOT_DIR/uninstall.sh" \
    'shutdown-stop' \
    "uninstall has no marker-gated cleanup fallback" || return 1
  if grep -E 'OLD_MODPATH/config"/\*\.(toml|txt|json|conf|rules)' "$ROOT_DIR/customize.sh" >/dev/null 2>&1; then
    fail "upgrade migration reverted to a broad extension glob"
    return 1
  fi
  assert_file_contains "$ROOT_DIR/customize.sh" \
    'for MIGRATION_STATE in private-dns.state dns-mode.state' \
    "upgrade does not migrate the exact root-only DNS mode state" || return 1
  assert_file_contains "$ROOT_DIR/customize.sh" \
    'OLD_CONFIG_META" = "0:0:700"' \
    "upgrade migration does not require the root-owned non-writable config boundary" || return 1
  if grep -F 'OLD_MODPATH/config/dns-mode.state' "$ROOT_DIR/customize.sh" >/dev/null 2>&1; then
    fail "DNS mode state migration trusts the proxy-writable config directory"
    return 1
  fi
  assert_file_contains "$ROOT_DIR/scripts/watchdog.sh" 'healthy|degraded|ipv6_dns_blocked)' \
    "watchdog does not preserve locally healthy service during upstream degradation" || return 1
  assert_file_contains "$ROOT_DIR/scripts/watchdog.sh" 'probe-upstream' \
    "watchdog does not record upstream reachability separately"
}

test_subscription_limit() {
  limit_name=$1
  blocklist="$MODULE_DIR/config/blocked-names.txt"
  printf '%s\n' 'manual.example' > "$blocklist"
  cp "$blocklist" "$CURRENT_CASE_DIR/old-list"
  printf '%s\n' '[{"url":"https://example.invalid/a","enabled":true},{"url":"https://example.invalid/b","enabled":true},{"url":"https://example.invalid/disabled","enabled":false}]' > "$MODULE_DIR/config/subscriptions.json"
  chmod 0600 "$MODULE_DIR/config/subscriptions.json"
  printf '%s\n' 'download.example' > "$MOCK_SUBSCRIPTION_PAYLOAD"
  output=$(run_control apply-subscriptions 2>&1)
  assert_eq 0 "$?" "limit fixture apply failed: $output" || return 1
  case "$limit_name" in
    SUBSCRIPTION_MAX_ENABLED) measured=2 ;;
    SUBSCRIPTION_DOWNLOAD_MAX_BYTES) measured=$(wc -c < "$MOCK_SUBSCRIPTION_PAYLOAD") ;;
    SUBSCRIPTION_TOTAL_MAX_BYTES) measured=$((2 * $(wc -c < "$MOCK_SUBSCRIPTION_PAYLOAD"))) ;;
    SUBSCRIPTION_GENERATED_MAX_BYTES)
      measured=$(sed -n '/^## BEGIN dnscrypt-proxy-root managed subscriptions/,$p' "$blocklist" | wc -c)
      ;;
    SUBSCRIPTION_FINAL_MAX_BYTES) measured=$(wc -c < "$blocklist") ;;
  esac
  for delta in 1 0 -1; do
    budget=$((measured + delta))
    # Scale the literal in the fixture only; production has no environment override.
    for script in "$MODULE_DIR/scripts/dnscrypt-control.sh" "$BUSYBOX_CONTROL_SCRIPT"; do
      sed -i "s/^$limit_name=.*/$limit_name=$budget/" "$script"
    done
    cp "$CURRENT_CASE_DIR/old-list" "$blocklist"
    output=$(run_control apply-subscriptions 2>&1)
    status=$?
    if [ "$delta" -ge 0 ]; then
      assert_eq 0 "$status" "at/below $limit_name rejected: $output" || return 1
      assert_file_contains "$blocklist" manual.example "manual rule lost" || return 1
    else
      [ "$status" -ne 0 ] || fail "$limit_name exceeded without rejection" || return 1
      "$HOST_CMP" -s "$blocklist" "$CURRENT_CASE_DIR/old-list" || fail "$limit_name changed old list" || return 1
    fi
    for leftover in "$MODULE_DIR/run"/subscription-* "$MODULE_DIR/config"/.subscription-*; do
      [ ! -e "$leftover" ] || fail "$limit_name leaked transaction temporary file: $leftover" || return 1
    done
  done
}

test_subscription_count_limit() { test_subscription_limit SUBSCRIPTION_MAX_ENABLED; }
test_subscription_download_limit() { test_subscription_limit SUBSCRIPTION_DOWNLOAD_MAX_BYTES; }
test_subscription_total_limit() { test_subscription_limit SUBSCRIPTION_TOTAL_MAX_BYTES; }
test_subscription_generated_limit() { test_subscription_limit SUBSCRIPTION_GENERATED_MAX_BYTES; }
test_subscription_final_limit() { test_subscription_limit SUBSCRIPTION_FINAL_MAX_BYTES; }

test_subscription_restart_transaction() {
  expected_status=${1:-1}
  printf '%s\n' upstream_only > "$MODULE_DIR/state/dns-mode.state"
  prepare_runtime_tree_fixture || return 1
  blocklist="$MODULE_DIR/config/blocked-names.txt"
  printf '%s\n' 'manual-before.example' \
    '## BEGIN dnscrypt-proxy-root managed subscriptions' 'old.example' \
    '## END dnscrypt-proxy-root managed subscriptions' 'manual-after.example' > "$blocklist"
  cp "$blocklist" "$CURRENT_CASE_DIR/old-list"
  printf '%s\n' '[{"url":"https://example.invalid/list","enabled":true}]' > "$MODULE_DIR/config/subscriptions.json"
  chmod 0600 "$MODULE_DIR/config/subscriptions.json"
  printf '%s\n' 'new.example' > "$MOCK_SUBSCRIPTION_PAYLOAD"
  output=$(run_control start 2>&1)
  assert_eq 0 "$?" "subscription fixture start failed: $output" || return 1
  blocklist="$DNSCRYPT_RUNTIME_ROOT/config/blocked-names.txt"
  output=$(run_control apply-subscriptions 2>&1)
  assert_eq 0 "$?" "live successful apply failed: $output" || return 1
  "$HOST_CMP" -s "$blocklist" "$DNSCRYPT_RUNTIME_ROOT/active/blocked-names.txt" \
    || fail "successful apply did not activate new generation" || return 1
  assert_file_contains "$blocklist" manual-before.example "manual rule before markers lost" || return 1
  assert_file_contains "$blocklist" manual-after.example "manual rule after markers lost" || return 1
  cp "$blocklist" "$CURRENT_CASE_DIR/old-list"
  printf '%s\n' 'rejected.example' > "$MOCK_SUBSCRIPTION_PAYLOAD"
  MOCK_DAEMON_REJECT_BLOCKED_ON_START=rejected.example
  export MOCK_DAEMON_REJECT_BLOCKED_ON_START
  if [ "$expected_status" = 3 ]; then
    MOCK_DAEMON_START_MODE='exit'
    export MOCK_DAEMON_START_MODE
  fi
  output=$(run_control apply-subscriptions 2>&1)
  status=$?
  assert_eq "$expected_status" "$status" "restart failure status incorrect: $output" || return 1
  "$HOST_CMP" -s "$blocklist" "$CURRENT_CASE_DIR/old-list" || fail "restart failure did not restore exact old list" || return 1
  if [ "$expected_status" = 3 ]; then
    assert_contains "$output" 'recovery' "rollback restart failure omitted recovery-required state" || return 1
    assert_contains "$output" 'previous canonical blocklist was restored' "recovery message did not identify the restored canonical list" || return 1
  else
    run_common_probe 'is_dnscrypt_ready' || fail "previous generation was not restarted" || return 1
    "$HOST_CMP" -s "$blocklist" "$DNSCRYPT_RUNTIME_ROOT/active/blocked-names.txt" \
      || fail "rollback did not activate old generation" || return 1
  fi
  assert_file_contains "$MODULE_DIR/logs/control.log" '(process_exit)' "the log does not say why the service did not restart" || return 1
  assert_file_contains "$MODULE_DIR/logs/control.log" 'Subscriptions not applied' "the log does not say that the subscriptions were not applied" || return 1
  run_control stop >/dev/null 2>&1
}

test_subscription_recovery() {
  test_subscription_restart_transaction 3
}

test_default_template_recreation() {
  prepare_runtime_tree_fixture || return 1
  run_control get-config >/dev/null 2>&1 || return 1
  # A template-only comment simulates the next shipped default revision.
  printf '\n# template drift sentinel\n' >> "$MODULE_DIR/config/dnscrypt-proxy.toml"
  rm -f "$DNSCRYPT_RUNTIME_ROOT/config/dnscrypt-proxy.toml"
  output=$(run_control get-config 2>&1)
  assert_eq 0 "$?" "default recreation failed: $output" || return 1
  "$HOST_CMP" -s "$MODULE_DIR/config/dnscrypt-proxy.toml" "$DNSCRYPT_RUNTIME_ROOT/config/dnscrypt-proxy.toml" \
    || fail "recreated default drifted from shipped template"
}

test_decoded_config_size() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  cp "$MODULE_DIR/config/dnscrypt-proxy.toml" "$CURRENT_CASE_DIR/old-config"
  for size in 65535 65536 65537; do
    candidate="$CURRENT_CASE_DIR/size.toml"
    cp "$CURRENT_CASE_DIR/old-config" "$candidate"
    remaining=$((size - $(wc -c < "$candidate") - 2))
    printf '\n#' >> "$candidate"
    head -c "$remaining" /dev/zero | tr '\000' x >> "$candidate"
    payload=$(host_b64_file "$candidate")
    : > "$MOCK_CALL_LOG"
    output=$(run_control save-config-b64 "$payload" 2>&1)
    status=$?
    if [ "$size" -le 65536 ]; then
      assert_eq 0 "$status" "in-limit TOML rejected: $output" || return 1
      cp "$MODULE_DIR/config/dnscrypt-proxy.toml" "$CURRENT_CASE_DIR/last-valid-config"
    else
      [ "$status" -ne 0 ] || fail "oversized decoded TOML accepted" || return 1
      assert_file_not_contains "$MOCK_CALL_LOG" daemon-check-config "oversized config reached expensive validation" || return 1
      assert_contains "$output" 'size limit' "oversized config lacks clear size error" || return 1
      "$HOST_CMP" -s "$MODULE_DIR/config/dnscrypt-proxy.toml" "$CURRENT_CASE_DIR/last-valid-config" \
        || fail "oversized TOML changed canonical bytes" || return 1
    fi
  done
}

test_listener_contract() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  config="$MODULE_DIR/config/dnscrypt-proxy.toml"
  cp "$config" "$CURRENT_CASE_DIR/before.toml"
  payload=$(host_b64_file "$config")
  output=$(run_control save-config-b64 "$payload" 2>&1)
  assert_eq 0 "$?" "supported listener rejected: $output" || return 1
  for listener in "['127.0.0.1:5454']" "['0.0.0.0:5354']" "['192.168.1.2:5354']" "['127.0.0.1:5354', '127.0.0.1:5454']" "['127.0.0.1 :5354']"; do
    sed "s/\['127.0.0.1:5354'\]/$listener/" "$config" > "$CURRENT_CASE_DIR/new.toml"
    payload=$(host_b64_file "$CURRENT_CASE_DIR/new.toml")
    output=$(run_control save-config-b64 "$payload" 2>&1)
    status=$?
    [ "$status" -ne 0 ] || fail "unsupported listener accepted: $listener" || return 1
    "$HOST_CMP" -s "$config" "$CURRENT_CASE_DIR/before.toml" || fail "rejected listener changed canonical bytes" || return 1
  done
  for ambiguous in duplicate quoted multiline; do
    cp "$config" "$CURRENT_CASE_DIR/new.toml"
    case "$ambiguous" in
      duplicate) sed -i '1p' "$CURRENT_CASE_DIR/new.toml" ;;
      quoted) sed -i '1i "listen_addresses" = ["127.0.0.1:5454"]' "$CURRENT_CASE_DIR/new.toml" ;;
      multiline) sed -i '1c listen_addresses = [\n"127.0.0.1:5354"\n]' "$CURRENT_CASE_DIR/new.toml" ;;
    esac
    payload=$(host_b64_file "$CURRENT_CASE_DIR/new.toml")
    output=$(run_control save-config-b64 "$payload" 2>&1)
    status=$?
    [ "$status" -ne 0 ] || fail "ambiguous listener accepted: $ambiguous" || return 1
    "$HOST_CMP" -s "$config" "$CURRENT_CASE_DIR/before.toml" || return 1
  done
}

test_rejected_configuration_is_explained() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  config="$MODULE_DIR/config/dnscrypt-proxy.toml"
  printf '%s\n' '[2026-08-27 09:00:00] [FATAL] toml: line 1: an older mistake' > "$MODULE_DIR/logs/control.log"
  MOCK_DAEMON_START_MODE=config_error
  export MOCK_DAEMON_START_MODE

  if output=$(run_control save-config-b64 "$(host_b64_file "$config")" 2>&1); then
    fail "a configuration was saved although dnscrypt-proxy rejects it"
    return 1
  fi
  assert_eq 'dnscrypt-proxy rejected the new configuration (config_error). Original file was kept.
Unsupported key in configuration file: [invalid_mock_key]' "$output" \
    "the reason of dnscrypt-proxy is missing or not the last one" || return 1
  output=$(run_control set-resolvers cloudflare 2>&1)
  assert_contains "$output" 'original file was kept.
Unsupported key in configuration file: [invalid_mock_key]' \
    "a rejected resolver list is not explained" || return 1

  # This is refused before dnscrypt-proxy sees it.
  sed 's/127.0.0.1:5354/0.0.0.0:5354/' "$config" > "$CURRENT_CASE_DIR/new.toml"
  output=$(run_control save-config-b64 "$(host_b64_file "$CURRENT_CASE_DIR/new.toml")" 2>&1)
  assert_contains "$output" 'exactly one listener: 127.0.0.1:5354' "a rejected listener is not explained"
}

test_listener_repair_existing_config() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  config="$MODULE_DIR/config/dnscrypt-proxy.toml"
  payload=$(host_b64_file "$config")
  sed -i 's/127.0.0.1:5354/127.0.0.1:5454/' "$config"
  output=$(run_control save-config-b64 "$payload" 2>&1)
  assert_eq 0 "$?" "valid replacement could not repair legacy listener: $output"
}

test_listener_shared_write_validation() {
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-daemon" > "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  config="$MODULE_DIR/config/dnscrypt-proxy.toml"
  cp "$config" "$CURRENT_CASE_DIR/listener-baseline"
  sed 's/127.0.0.1:5354/0.0.0.0:5354/' "$config" > "$CURRENT_CASE_DIR/listener-import"
  encoded_config=$(host_b64_file "$CURRENT_CASE_DIR/listener-import")
  printf '{"version":1,"config":"%s","blocked_names":"","allowed_names":"","blocked_ips":"","allowed_ips":"","subscriptions":""}\n' \
    "$encoded_config" > "$CURRENT_CASE_DIR/listener-manifest"
  payload=$(host_b64_file "$CURRENT_CASE_DIR/listener-manifest")
  output=$(run_control import-config-b64 "$payload" 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "import accepted unsupported listener" || return 1
  "$HOST_CMP" -s "$config" "$CURRENT_CASE_DIR/listener-baseline" || fail "import changed old config" || return 1
  cp "$CURRENT_CASE_DIR/listener-import" "$config"
  output=$(run_control quick-mode fastest 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "quick preset accepted unsupported listener" || return 1
  "$HOST_CMP" -s "$config" "$CURRENT_CASE_DIR/listener-import" || fail "preset changed old config" || return 1
  output=$(run_control set-resolvers cloudflare 2>&1)
  status=$?
  [ "$status" -ne 0 ] || fail "resolver setter accepted unsupported listener" || return 1
  "$HOST_CMP" -s "$config" "$CURRENT_CASE_DIR/listener-import" || fail "resolver setter changed old config"
}

run_case() {
  case_name=$1
  case_function=$2
  case "$case_name" in
    *"${TEST_CASE_FILTER:-}"*) ;;
    *) return 0 ;;
  esac
  printf '  %-68s ' "$case_name"
  if ! setup_fixture; then
    echo 'FAIL'
    fail "fixture setup failed"
    FAIL_COUNT=$((FAIL_COUNT + 1))
    cleanup_fixture
    return
  fi
  if "$case_function"; then
    echo 'PASS'
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo 'FAIL'
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
  cleanup_fixture
}

echo "Running dnscrypt-control tests with $TEST_SHELL_KIND"

run_case 'preset canonical resolver semantics and CLI wording' test_preset_canonical_semantics
run_case 'preset custom configurations are never guessed from one field' test_preset_custom_false_positives

run_case 'portability timeout absolute and standalone applet discovery' test_query_timeout_absolute_and_standalone
run_case 'portability timeout rejects unsafe executables and ancestry' test_query_timeout_rejects_unsafe_paths
run_case 'portability snapshot cleanup keeps exact path contract' test_query_snapshot_exact_cleanup_contract
run_case 'portability DNS latency uses monotonic time and safe fallback' test_dns_test_monotonic_and_fallback_latency

run_case 'hardening listener contract rejects unsupported and ambiguous listeners' test_listener_contract
run_case 'a rejected configuration is explained in the words of dnscrypt-proxy' test_rejected_configuration_is_explained
run_case 'hardening listener valid replacement repairs legacy config' test_listener_repair_existing_config
run_case 'hardening listener validation covers import preset and resolver writes' test_listener_shared_write_validation
run_case 'hardening subscription rollback restores exact list and service' test_subscription_restart_transaction
run_case 'hardening subscription recovery failure is explicit' test_subscription_recovery
run_case 'hardening default recreation follows shipped template' test_default_template_recreation
run_case 'hardening decoded config byte boundaries' test_decoded_config_size
run_case 'hardening limit enabled count boundaries' test_subscription_count_limit
run_case 'hardening limit single download boundaries' test_subscription_download_limit
run_case 'hardening limit cumulative download boundaries' test_subscription_total_limit
run_case 'hardening limit generated bytes boundaries' test_subscription_generated_limit
run_case 'hardening limit final merged bytes boundaries' test_subscription_final_limit

run_case 'backup pruning combines both filename families' test_backup_pruning_combines_both_name_families
run_case 'resolver whitespace is normalized and empty elements rejected' test_resolver_whitespace_and_empty_elements
run_case 'BusyBox base64 fallback imports empty lists exactly' test_busybox_base64_fallback_and_empty_import
run_case 'save-list-b64 is exact, atomic, and fail-closed' test_save_list_b64_is_exact_atomic_and_fail_closed
run_case 'large lists can be saved, exported and imported' test_large_lists_can_be_saved_exported_and_imported
run_case 'get-list reads the canonical validated list only' test_get_list_reads_only_the_canonical_validated_target
run_case 'subscription JSON schema is strict and multiline-portable' test_subscription_schema_is_strict_and_multiline_portable
run_case 'imports validate and transact one complete generation' test_import_schema_generation_validation_and_failure_rollback
run_case 'save-and-apply restarts or restores the working list' test_save_list_apply_restarts_and_rolls_back_as_one_operation
run_case 'query stats follow the official TSV fields and emit valid JSON' test_query_stats_matches_official_tsv_contract
run_case 'query stats of today include the rotated log' test_query_stats_today_includes_the_rotated_log
run_case 'query stats leave out the checks of the module' test_query_stats_leave_out_the_checks_of_the_module
run_case 'query stats say whether queries are logged' test_query_stats_says_whether_queries_are_logged
run_case 'own blocklist rules are edited without the subscriptions' test_own_blocklist_rules_are_edited_without_the_subscriptions
run_case 'updating subscriptions does not grow own rules' test_updating_subscriptions_does_not_grow_own_rules
run_case 'list summary counts rules per list and subscription' test_list_summary_counts_rules_per_list_and_subscription
run_case 'subscription section replacement and failed-download rollback' test_subscription_section_replacement_and_failure_rollback
run_case 'subscription formats become blocking rules' test_subscription_formats_become_blocking_rules
run_case 'subscription exceptions follow Adblock priorities' test_subscription_exceptions_and_priorities
run_case 'subscription without usable rules is rejected' test_subscription_without_usable_rules_is_rejected
run_case 'custom and disabled nx_log paths are honored' test_dynamic_nx_log_path_and_disabled_nx_log
run_case 'DNS diagnostics use one bounded local and direct query' test_dns_test_uses_one_bounded_local_and_direct_query
run_case 'resolver RTTs are parsed from the real proxy logs' test_resolver_rtt_log_parsing
run_case 'protocol status counts auto-selected live resolvers' test_protocol_status_counts_auto_selected_live_resolvers
run_case 'protocol status handles server_names=[]' test_protocol_status_compact_empty_array
run_case 'protocol status handles spaced empty arrays' test_protocol_status_spaced_empty_array
run_case 'protocol status counts only indented explicit selections' test_protocol_status_indented_explicit_array
run_case 'protocol status handles multiline resolver arrays' test_protocol_status_multiline_arrays
run_case 'protocol status reads the latest count beyond 16 MiB' test_protocol_status_large_service_log
run_case 'protocol status preserves startup count after 17 MiB append' test_protocol_status_preserves_count_after_log_growth
run_case 'protocol status retains count after locally-ready policy failure' test_protocol_status_count_after_policy_failure
run_case 'protocol status repairs missing count on already-ready start' test_protocol_status_count_repair_on_ready_start
run_case 'protocol status reports and repairs count publication failure' test_protocol_status_count_publication_failure_is_visible
run_case 'protocol status ready repair rejects untrusted launch origins' test_protocol_status_count_repair_rejects_untrusted_origin
run_case 'protocol status ready repair rejects shutdown during publication' test_protocol_status_count_repair_shutdown_race
run_case 'protocol status preserves a delayed summary before 17 MiB append' test_protocol_status_count_after_delayed_summary
run_case 'protocol status pending count validates generation and log identity' test_protocol_status_pending_count_trust
run_case 'protocol status uses bounded trusted current-generation state' test_protocol_status_current_generation_state
run_case 'protocol status rejects malformed count state' test_protocol_status_rejects_bad_count_state
run_case 'protocol status rejects stale PID boot and starting generations' test_protocol_status_rejects_stale_generation
run_case 'protocol status fails safe with absent count state' test_protocol_status_missing_count_state
run_case 'protocol status enforces count-state trust boundaries' test_protocol_status_count_state_trust
run_case 'protocol status count-state publication is atomic' test_protocol_status_count_state_atomic_failure
run_case 'protocol status count follows stop failure restart and shutdown' test_protocol_status_count_lifecycle
run_case 'protocol status rejects counts after daemon crash and failed replacement' test_protocol_status_count_after_daemon_crash
run_case 'protocol status count writer refuses a symlink destination' test_protocol_status_count_writer_rejects_symlink
run_case 'protocol status count writer refuses an unsafe temporary file' test_protocol_status_count_writer_rejects_unsafe_temp
run_case 'protocol status rejects symlinked service logs' test_protocol_status_rejects_unsafe_service_log
run_case 'runtime repairs private control files under permissive inherited umask' test_runtime_private_umask_repairs_existing_service_log
run_case 'runtime private umask protects fresh boot files' test_runtime_private_umask_fresh_files
run_case 'status reports the module version from module.prop' test_status_reports_the_module_version
run_case 'runtime private normalization preserves trusted file contents' test_runtime_private_normalization_trusted_files
run_case 'runtime private normalization rejects untrusted file identities' test_runtime_private_normalization_rejects_untrusted_paths
run_case 'runtime private normalization rejects untrusted parent directories' test_runtime_private_normalization_rejects_parent
run_case 'runtime private normalization does not relax resolver trust' test_runtime_private_resolver_trust_still_rejects_unsafe_mode
run_case 'IPv4 and IPv6 firewall cleanup is idempotent' test_firewall_rule_cleanup_is_idempotent
run_case 'unproven same-name firewall chains are preserved' test_foreign_same_name_firewall_chains_are_never_claimed
run_case 'lifecycle lock waits are bounded and shutdown blocks firewall commits' test_lifecycle_lock_wait_and_shutdown_interlock
run_case 'managed inputs reject unsafe modes, owners, and symlinks' test_managed_inputs_fail_closed_on_mode_owner_and_symlink
run_case 'log readers reject symlinks and unsafe unbounded paths' test_log_readers_reject_symlinks_and_unbounded_paths
run_case 'runtime tree copies exact layout and uses canonical argv' test_runtime_tree_is_copied_with_exact_layout_and_canonical_argv
run_case 'runtime tree rejects unsafe parent, symlink, and collisions' test_runtime_tree_rejects_unsafe_parent_symlink_and_collisions
run_case 'runtime tree transactions recover and honor shutdown locking' test_runtime_tree_recovers_transactions_and_honors_shutdown_lock
run_case 'runtime executable is the installed-version authority' test_runtime_version_authority_ignores_module_marker
run_case 'module binary promotion precedes persistent start and rolls back' test_module_binary_is_promoted_before_persistent_start_and_rolled_back
run_case 'pre-drop root-open paths are rejected before config check' test_config_root_open_paths_are_restricted_before_check
run_case 'PID discovery requires the exact daemon argv and config' test_dnscrypt_pid_requires_exact_daemon_argv
run_case 'process lookups do not get slower with more processes' test_process_lookup_cost_is_independent_of_other_processes
run_case 'DNS mode state is exact, fail-closed, and never sourced' test_dns_mode_state_is_exact_and_never_sourced
run_case 'local readiness separates owned sockets and handler response' test_listener_readiness_requires_owned_tcp_and_udp_loopback_sockets
run_case 'DNS mode actions are stopped-safe and live-transactional' test_dns_mode_actions_are_stopped_safe_and_live_transactional
run_case 'upstream probe requires explicit successful answer output' test_upstream_probe_requires_explicit_success_output
run_case 'invalid DNS mode blocks policy while status remains safe' test_invalid_dns_mode_blocks_policy_but_status_is_safe
run_case 'cold start waits for local listeners before applying selected policy' test_cold_start_waits_for_local_listener_before_selected_policy
run_case 'cold start failure reasons are distinct and recoverable' test_cold_start_failure_reasons_are_distinct_and_recoverable
run_case 'config-check PID reuse is revalidated before SIGKILL' test_config_check_pid_reuse_is_not_sigkilled
run_case 'startup grace matches upstream NetProbe timeout semantics' test_startup_grace_matches_upstream_netprobe_semantics
run_case 'quick-mode TOML rewrite is scoped, atomic, and fail-closed' test_quick_mode_rewrite_is_scoped_atomic_and_fail_closed
run_case 'Private DNS rollback state validation is fail-closed' test_private_dns_state_validation_is_fail_closed
run_case 'Private DNS guard covers a quick reboot after disable' test_private_dns_guard_covers_a_quick_reboot_after_disable
run_case 'Private DNS guard is removed after an ordinary restore' test_private_dns_guard_is_removed_after_ordinary_restore
run_case 'uninstall at early boot leaves Private DNS to the guard' test_uninstall_at_early_boot_leaves_private_dns_to_the_guard
run_case 'strict leaves route_localnet off' test_strict_leaves_route_localnet_off
run_case 'strict waits for a busy xtables lock' test_strict_waits_for_a_busy_xtables_lock
run_case 'stop keeps the daemon while the firewall is unavailable' test_stop_keeps_the_daemon_while_the_firewall_is_unavailable
run_case 'stop keeps the daemon when the firewall becomes unavailable' test_stop_keeps_the_daemon_when_the_firewall_becomes_unavailable
run_case 'stop never forgets rules it could not remove' test_stop_never_forgets_rules_it_could_not_remove
run_case 'strict reports a network with only IPv6 DNS' test_strict_reports_a_network_with_only_ipv6_dns
run_case 'watchdog reports IPv6-only DNS without restarting' test_watchdog_reports_ipv6_only_dns_without_restarting
run_case 'watchdog retry backoff is capped and reset by recovery or control' test_watchdog_uses_capped_backoff_and_resets
run_case 'WebUI assets and Android portability source invariants' test_webui_relative_assets_and_android_source_invariants

printf '\n%s passed, %s failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

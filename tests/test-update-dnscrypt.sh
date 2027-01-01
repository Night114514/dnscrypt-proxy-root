#!/bin/sh
# SPDX-FileCopyrightText: 2026 Night114514
# SPDX-License-Identifier: AGPL-3.0-or-later
set -u

TEST_DIR=$(CDPATH='' cd "${0%/*}" 2>/dev/null && pwd)
ROOT_DIR=$(CDPATH='' cd "$TEST_DIR/.." 2>/dev/null && pwd)
MOCK_SOURCE_DIR="$TEST_DIR/mocks"
HOST_PATH=$PATH

find_host_tool() {
  FIND_TOOL_NAME=$1
  FIND_TOOL_OLD_IFS=$IFS
  IFS=:
  for FIND_TOOL_DIR in $HOST_PATH; do
    [ -n "$FIND_TOOL_DIR" ] || FIND_TOOL_DIR=.
    if [ -f "$FIND_TOOL_DIR/$FIND_TOOL_NAME" ] && [ -x "$FIND_TOOL_DIR/$FIND_TOOL_NAME" ]; then
      printf '%s\n' "$FIND_TOOL_DIR/$FIND_TOOL_NAME"
      IFS=$FIND_TOOL_OLD_IFS
      return 0
    fi
  done
  IFS=$FIND_TOOL_OLD_IFS
  return 1
}

HOST_SH=$(find_host_tool sh 2>/dev/null || true)
HOST_DASH=$(find_host_tool dash 2>/dev/null || true)
HOST_MKSH=$(find_host_tool mksh 2>/dev/null || true)
HOST_BUSYBOX=$(find_host_tool busybox 2>/dev/null || true)
HOST_MV=$(find_host_tool mv 2>/dev/null || true)
HOST_READLINK=$(find_host_tool readlink 2>/dev/null || true)
HOST_SLEEP=$(find_host_tool sleep 2>/dev/null || true)
HOST_ENV=$(find_host_tool env 2>/dev/null || true)
HOST_FLOCK=$(find_host_tool flock 2>/dev/null || true)
HOST_STAT=$(find_host_tool stat 2>/dev/null || true)
HOST_CHMOD=$(find_host_tool chmod 2>/dev/null || true)
TEST_SHELL_KIND=${TEST_SHELL_KIND:-sh}

[ -n "$HOST_ENV" ] || {
  echo "env is required" >&2
  exit 2
}
[ -n "$HOST_FLOCK" ] || {
  echo "flock is required" >&2
  exit 2
}
[ -n "$HOST_READLINK" ] || {
  echo "readlink is required" >&2
  exit 2
}
[ -n "$HOST_STAT" ] || {
  echo "stat is required" >&2
  exit 2
}
[ -n "$HOST_CHMOD" ] || {
  echo "chmod is required" >&2
  exit 2
}

case "$TEST_SHELL_KIND" in
  sh)
    [ -n "$HOST_SH" ] || {
      echo "sh is required" >&2
      exit 2
    }
    ;;
  dash)
    [ -n "$HOST_DASH" ] || {
      echo "dash is required for TEST_SHELL_KIND=dash" >&2
      exit 2
    }
    ;;
  mksh)
    [ -n "$HOST_MKSH" ] || {
      echo "mksh is required for TEST_SHELL_KIND=mksh" >&2
      exit 2
    }
    ;;
  busybox-ash)
    [ -n "$HOST_BUSYBOX" ] || {
      echo "busybox is required for TEST_SHELL_KIND=busybox-ash" >&2
      exit 2
    }
    ;;
  *)
    echo "Unknown TEST_SHELL_KIND: $TEST_SHELL_KIND" >&2
    exit 2
    ;;
esac

PASS_COUNT=0
FAIL_COUNT=0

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

assert_exists() {
  [ -e "$1" ] || fail "$2 (missing '$1')"
}

assert_not_exists() {
  [ ! -e "$1" ] || fail "$2 (unexpected '$1')"
}

assert_file_contains() {
  grep -F "$2" "$1" >/dev/null 2>&1 || fail "$3 (missing '$2' in '$1')"
}

assert_file_not_contains() {
  if grep -F "$2" "$1" >/dev/null 2>&1; then
    fail "$3 (unexpected '$2' in '$1')"
  fi
}

assert_no_candidate_stage() {
  for CANDIDATE_STAGE in "$MODULE_DIR/bin"/.dnscrypt-proxy-candidate.*; do
    if [ -e "$CANDIDATE_STAGE" ] || [ -L "$CANDIDATE_STAGE" ]; then
      fail "$1 (unexpected '$CANDIDATE_STAGE')"
      return 1
    fi
  done
}

run_test_shell_with_path() {
  TEST_PATH_VALUE=$1
  shift
  case "$TEST_SHELL_KIND" in
    sh) "$HOST_ENV" PATH="$TEST_PATH_VALUE" "$HOST_SH" "$@" ;;
    dash) "$HOST_ENV" PATH="$TEST_PATH_VALUE" "$HOST_DASH" "$@" ;;
    mksh) "$HOST_ENV" PATH="$TEST_PATH_VALUE" "$HOST_MKSH" "$@" ;;
    busybox-ash) "$HOST_ENV" PATH="$TEST_PATH_VALUE" MOCK_COMMAND_DIR="$TEST_PATH_VALUE" "$HOST_BUSYBOX" ash "$@" ;;
  esac
}

link_host_tool() {
  LINK_NAME=$1
  LINK_SOURCE=$(find_host_tool "$LINK_NAME" 2>/dev/null || true)
  [ -n "$LINK_SOURCE" ] || return 1
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$LINK_SOURCE" > "$TOOL_BIN/$LINK_NAME"
  chmod 0755 "$TOOL_BIN/$LINK_NAME"
}

install_mock() {
  MOCK_SOURCE=$1
  MOCK_TARGET=$2
  sed 's/\r$//' "$MOCK_SOURCE_DIR/$MOCK_SOURCE" > "$TOOL_BIN/$MOCK_TARGET"
  chmod 0755 "$TOOL_BIN/$MOCK_TARGET"
}

install_busybox_mock() {
  install_mock busybox busybox-mock
  cp "$TOOL_BIN/busybox-mock" "$TOOL_BIN/busybox"
}

setup_fixture() {
  unset DNSCRYPT_RUNTIME_ROOT DNSCRYPT_RUNTIME_TEST_MODE
  unset DNSCRYPT_INSTALLER_DOWNLOAD_ONLY DNSCRYPT_INSTALLER_STAGE
  CASE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/dnscrypt-update-test.XXXXXX") || return 1
  MODULE_DIR="$CASE_DIR/module"
  TOOL_BIN="$CASE_DIR/bin"
  MOCK_CALL_LOG="$CASE_DIR/calls.log"
  MOCK_DOWNLOAD_HELPER="$CASE_DIR/download-helper"
  MOCK_WAIT_READY="$CASE_DIR/download-ready"
  MOCK_WAIT_RELEASE="$CASE_DIR/download-release"
  DNSCRYPT_PROC_ROOT="$CASE_DIR/proc"
  BUSYBOX_UPDATE_SCRIPT="$MODULE_DIR/scripts/update-dnscrypt-busybox.sh"

  mkdir -p "$MODULE_DIR/scripts" "$MODULE_DIR/bin" "$MODULE_DIR/config" \
    "$MODULE_DIR/state" "$MODULE_DIR/run" "$MODULE_DIR/logs" "$MODULE_DIR/tmp" "$DNSCRYPT_PROC_ROOT" "$TOOL_BIN"
  chmod 0700 "$MODULE_DIR/config"
  chmod 0700 "$MODULE_DIR/state"
  sed 's/\r$//' "$ROOT_DIR/scripts/common.sh" > "$MODULE_DIR/scripts/common.sh"
  sed 's/\r$//' "$ROOT_DIR/scripts/update-dnscrypt.sh" > "$MODULE_DIR/scripts/update-dnscrypt.sh"
  sed 's/\r$//' "$MOCK_SOURCE_DIR/busybox-ash-prelude" > "$BUSYBOX_UPDATE_SCRIPT"
  sed '1d; s/\r$//' "$ROOT_DIR/scripts/update-dnscrypt.sh" >> "$BUSYBOX_UPDATE_SCRIPT"
  sed 's/\r$//' "$MOCK_SOURCE_DIR/dnscrypt-control-updater" > "$MODULE_DIR/scripts/dnscrypt-control.sh"
  chmod 0755 "$MODULE_DIR/scripts/dnscrypt-control.sh"
  sed 's/\r$//' "$ROOT_DIR/module.prop" > "$MODULE_DIR/module.prop"
  sed 's/\r$//' "$ROOT_DIR/config/dnscrypt-proxy.toml" > "$MODULE_DIR/config/dnscrypt-proxy.toml"
  chmod 0600 "$MODULE_DIR/config/dnscrypt-proxy.toml"
  sed 's/\r$//' "$MOCK_SOURCE_DIR/download" > "$MOCK_DOWNLOAD_HELPER"
  chmod 0755 "$MOCK_DOWNLOAD_HELPER"
  : > "$MOCK_CALL_LOG"
  for MANAGED_LIST in allowed-names.txt blocked-names.txt allowed-ips.txt blocked-ips.txt; do
    : > "$MODULE_DIR/config/$MANAGED_LIST"
    chmod 0600 "$MODULE_DIR/config/$MANAGED_LIST"
  done

  for FIXTURE_TOOL in printf awk cat chmod cmp cp flock grep head ln mkdir mv readlink rm rmdir sed sh sleep stat timeout tr wc; do
    link_host_tool "$FIXTURE_TOOL" || return 1
  done

  install_mock date date
  install_mock getprop getprop
  install_mock uname uname
  install_mock download curl
  install_mock sha256sum sha256sum
  install_mock unzip unzip
  install_mock notify cmd
  install_mock dnscrypt-control-su su

  MOCK_HOST_SH=$HOST_SH
  MOCK_HOST_FLOCK=$HOST_FLOCK
  MOCK_HOST_SLEEP=$HOST_SLEEP
  MOCK_REAL_MV=$HOST_MV
  MOCK_UPSTREAM_API='https://api.github.com/repos/DNSCrypt/dnscrypt-proxy/releases/latest'
  MOCK_LATEST_VERSION='9.9.9'
  MOCK_ASSET_NAME='dnscrypt-proxy-android_arm64-9.9.9.zip'
  MOCK_METADATA_MODE=success
  MOCK_ASSET_MODE=success
  MOCK_CHECKSUM_MODE=match
  MOCK_UNZIP_MODE=success
  MOCK_MV_MODE=success
  MOCK_DATE_MODE=success
  MOCK_NOW=200000
  MOCK_ABI='arm64-v8a'
  MOCK_UNAME='aarch64'
  MOCK_ACTUAL_SHA='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
  MOCK_INNER_DIR='android-arm64'
  MOCK_BINARY_MODE=success
  MOCK_BINARY_VERSION="$MOCK_LATEST_VERSION"
  MOCK_INSTALL_TARGET="$MODULE_DIR/bin/dnscrypt-proxy"
  MOCK_CONTROL_LOCK_FILE="$MODULE_DIR/run/control.lock"
  MOCK_CONTROL_MODE=success
  DNSCRYPT_UPDATE_INTERVAL_SECONDS=86400
  MOCK_RUNTIME_SOURCE_ROOT="$MODULE_DIR"
  MOCK_RUNTIME_PARENT=
  MOCK_RUNTIME_ROOT="$MODULE_DIR"
  MOCK_RUNTIME_PARENT_UID=0
  MOCK_RUNTIME_PARENT_GID=0
  MOCK_RUNTIME_PARENT_MODE=755
  MOCK_CHMOD_STATE="$CASE_DIR/chmod.state"
  MOCK_CHOWN_STATE="$CASE_DIR/chown.state"
  MOCK_STAT_UNTRUSTED_PATH=
  MOCK_STAT_UNTRUSTED_UID=3003
  MOCK_HOST_STAT=$HOST_STAT
  MOCK_HOST_CHMOD=$HOST_CHMOD
  MOCK_CANDIDATE_REQUIRE_RUNTIME_ROOT=0
  DNSCRYPT_RUNTIME_ROOT=$MODULE_DIR
  DNSCRYPT_RUNTIME_TEST_MODE=1

  install_mock dnscrypt-control-stat stat
  install_mock dnscrypt-control-chmod chmod
  install_mock dnscrypt-control-chown chown

  : > "$MOCK_CHMOD_STATE"
  : > "$MOCK_CHOWN_STATE"

  export MOCK_HOST_SH MOCK_HOST_FLOCK MOCK_HOST_SLEEP MOCK_REAL_MV MOCK_CALL_LOG MOCK_DOWNLOAD_HELPER MODULE_DIR
  export MOCK_WAIT_READY MOCK_WAIT_RELEASE
  export MOCK_UPSTREAM_API MOCK_LATEST_VERSION MOCK_ASSET_NAME
  export MOCK_METADATA_MODE MOCK_ASSET_MODE MOCK_CHECKSUM_MODE MOCK_UNZIP_MODE
  export MOCK_MV_MODE MOCK_DATE_MODE MOCK_NOW MOCK_ABI MOCK_UNAME
  export MOCK_ACTUAL_SHA MOCK_INNER_DIR MOCK_BINARY_MODE MOCK_BINARY_VERSION MOCK_INSTALL_TARGET
  export MOCK_CONTROL_LOCK_FILE MOCK_CONTROL_MODE DNSCRYPT_PROC_ROOT
  export DNSCRYPT_UPDATE_INTERVAL_SECONDS
  export MOCK_HOST_STAT MOCK_HOST_CHMOD MOCK_STAT_UNTRUSTED_PATH MOCK_STAT_UNTRUSTED_UID
  export MOCK_RUNTIME_SOURCE_ROOT MOCK_RUNTIME_PARENT MOCK_RUNTIME_ROOT
  export MOCK_RUNTIME_PARENT_UID MOCK_RUNTIME_PARENT_GID MOCK_RUNTIME_PARENT_MODE
  export MOCK_CHMOD_STATE MOCK_CHOWN_STATE
  export DNSCRYPT_RUNTIME_ROOT DNSCRYPT_RUNTIME_TEST_MODE
  export MOCK_CANDIDATE_REQUIRE_RUNTIME_ROOT

  trap 'rm -rf "$CASE_DIR"' 0 HUP INT TERM
}

run_update() {
  case "$TEST_SHELL_KIND" in
    sh) "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_SH" "$MODULE_DIR/scripts/update-dnscrypt.sh" "$@" ;;
    dash) "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_DASH" "$MODULE_DIR/scripts/update-dnscrypt.sh" "$@" ;;
    mksh)
      if [ "${DNSCRYPT_CONTROL_LOCK_HELD:-0}" = 1 ]; then
        "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_MKSH" "$MODULE_DIR/scripts/update-dnscrypt.sh" "$@" 8>&8
      else
        "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_MKSH" "$MODULE_DIR/scripts/update-dnscrypt.sh" "$@"
      fi
      ;;
    busybox-ash)
      "$HOST_ENV" PATH="$TOOL_BIN" MOCK_COMMAND_DIR="$TOOL_BIN" \
        "$HOST_BUSYBOX" ash "$BUSYBOX_UPDATE_SCRIPT" "$@"
      ;;
  esac
}

start_update_in_background() {
  BACKGROUND_OUTPUT=$1
  shift
  case "$TEST_SHELL_KIND" in
    sh) "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_SH" "$MODULE_DIR/scripts/update-dnscrypt.sh" "$@" > "$BACKGROUND_OUTPUT" 2>&1 & ;;
    dash) "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_DASH" "$MODULE_DIR/scripts/update-dnscrypt.sh" "$@" > "$BACKGROUND_OUTPUT" 2>&1 & ;;
    mksh) "$HOST_ENV" PATH="$TOOL_BIN" "$HOST_MKSH" "$MODULE_DIR/scripts/update-dnscrypt.sh" "$@" > "$BACKGROUND_OUTPUT" 2>&1 & ;;
    busybox-ash)
      "$HOST_ENV" PATH="$TOOL_BIN" MOCK_COMMAND_DIR="$TOOL_BIN" \
        "$HOST_BUSYBOX" ash "$BUSYBOX_UPDATE_SCRIPT" "$@" > "$BACKGROUND_OUTPUT" 2>&1 &
      ;;
  esac
  UPDATE_PID=$!
}

wait_for_file() {
  WAIT_PATH=$1
  WAIT_COUNT=0
  while [ ! -e "$WAIT_PATH" ]; do
    WAIT_COUNT=$((WAIT_COUNT + 1))
    [ "$WAIT_COUNT" -le 500 ] || return 1
    "$HOST_SLEEP" 0.02
  done
}

wait_for_lock_available() {
  WAIT_LOCK_PATH=$1
  WAIT_LOCK_COUNT=0
  while :; do
    exec 7>> "$WAIT_LOCK_PATH" || return 1
    if "$HOST_FLOCK" -n 0 <&7; then
      exec 7>&-
      return 0
    fi
    exec 7>&-
    WAIT_LOCK_COUNT=$((WAIT_LOCK_COUNT + 1))
    [ "$WAIT_LOCK_COUNT" -le 500 ] || return 1
    "$HOST_SLEEP" 0.02
  done
}

run_common() {
  # The snippet is intentionally expanded by the isolated child shell.
  # shellcheck disable=SC2016
  case "$TEST_SHELL_KIND" in
    sh|dash|mksh)
      run_test_shell_with_path "$TOOL_BIN" -c '
        MODDIR=$1
        export MODDIR
        . "$MODDIR/scripts/common.sh"
        common_function=$2
        shift 2
        "$common_function" "$@"
      ' test "$MODULE_DIR" "$@"
      ;;
    busybox-ash)
      "$HOST_ENV" PATH="$TOOL_BIN" MOCK_COMMAND_DIR="$TOOL_BIN" \
        "$HOST_BUSYBOX" ash -c '
          . "$1"
          MODDIR=$2
          export MODDIR
          . "$MODDIR/scripts/common.sh"
          common_function=$3
          shift 3
          "$common_function" "$@"
        ' test "$MOCK_SOURCE_DIR/busybox-ash-prelude" "$MODULE_DIR" "$@"
      ;;
  esac
}

make_current_install() {
  printf '%s\n' "$MOCK_LATEST_VERSION" > "$MODULE_DIR/run/installed-version"
  write_installed_binary "$MOCK_LATEST_VERSION" "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
}

make_old_install() {
  printf '%s\n' '1.0.0' > "$MODULE_DIR/run/installed-version"
  write_installed_binary 1.0.0 "$MODULE_DIR/bin/dnscrypt-proxy"
  chmod 0755 "$MODULE_DIR/bin/dnscrypt-proxy"
  cp "$MODULE_DIR/bin/dnscrypt-proxy" "$CASE_DIR/old-binary.expected"
}

write_installed_binary() {
  installed_binary_version=$1
  installed_binary_target=$2
  printf '%s\n' \
    '#!/bin/sh' \
    'if [ "${1:-}" = "-version" ]; then' \
    "  printf '%s\\n' '$installed_binary_version'" \
    '  exit 0' \
    'fi' \
    'exit 0' > "$installed_binary_target"
}

assert_old_binary_preserved() {
  cmp -s "$CASE_DIR/old-binary.expected" "$1" || fail "$2"
}

make_fake_running_install() {
  make_old_install || return 1
  mkdir -p "$DNSCRYPT_PROC_ROOT/$$"
  FAKE_RUNNING_VARIANT=${1:-child}
  case "$FAKE_RUNNING_VARIANT" in
    parent)
      printf '%s\0%s\0%s\0' \
        "$MODULE_DIR/bin/dnscrypt-proxy" '-config' "$MODULE_DIR/config/dnscrypt-proxy.toml" \
        > "$DNSCRYPT_PROC_ROOT/$$/cmdline"
      ;;
    child)
      printf '%s\0%s\0%s\0%s\0' \
        "$MODULE_DIR/bin/dnscrypt-proxy" '-config' "$MODULE_DIR/config/dnscrypt-proxy.toml" '-child' \
        > "$DNSCRYPT_PROC_ROOT/$$/cmdline"
      ;;
    child-extra)
      printf '%s\0%s\0%s\0%s\0%s\0' \
        "$MODULE_DIR/bin/dnscrypt-proxy" '-config' "$MODULE_DIR/config/dnscrypt-proxy.toml" '-child' '-resolve' \
        > "$DNSCRYPT_PROC_ROOT/$$/cmdline"
      ;;
    *)
      return 64
      ;;
  esac
  printf '%s\n' "$$" > "$MODULE_DIR/run/dnscrypt-proxy.pid"
}

api_call_count() {
  grep -F -c "$MOCK_UPSTREAM_API" "$MOCK_CALL_LOG" 2>/dev/null || true
}

test_all_abi_mappings() {
  setup_fixture || return 1

  for ABI_CASE in \
    'arm64-v8a:android_arm64' \
    'aarch64:android_arm64' \
    'arm64:android_arm64' \
    'armeabi-v7a:android_arm' \
    'armeabi:android_arm' \
    'armv7l:android_arm' \
    'armv8l:android_arm' \
    'arm:android_arm' \
    'x86:android_i386' \
    'i386:android_i386' \
    'i686:android_i386' \
    'x86_64:android_x86_64' \
    'amd64:android_x86_64' \
    'mips64:unknown'
  do
    MOCK_ABI=${ABI_CASE%%:*}
    ABI_EXPECTED=${ABI_CASE#*:}
    export MOCK_ABI
    ABI_ACTUAL=$(run_common asset_arch_name) || return 1
    assert_eq "$ABI_EXPECTED" "$ABI_ACTUAL" "ABI mapping failed for $MOCK_ABI" || return 1
  done
}

test_asset_digest_parser_handles_compact_json() {
  setup_fixture || return 1
  COMPACT_JSON="$CASE_DIR/compact-release.json"
  printf '%s\n' \
    '{"tag_name":"9.9.9","assets":[{"url":"one","name":"target.zip","uploader":{"name":"fixture","note":"brace } in string"},"digest":"sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},{"url":"two","name":"next.zip","digest":"sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}]}' \
    > "$COMPACT_JSON"

  PARSED_DIGEST=$(run_common extract_asset_sha256 "$COMPACT_JSON" target.zip) || return 1
  assert_eq 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' \
    "$PARSED_DIGEST" 'compact GitHub JSON digest was not associated with the target asset' || return 1

  MISSING_DIGEST=$(run_common extract_asset_sha256 "$COMPACT_JSON" missing.zip) || return 1
  assert_eq '' "$MISSING_DIGEST" 'missing target incorrectly consumed a later asset digest' || return 1

  printf '%s\n' \
    '{"assets":[{"name":"target.zip","digest":null},{"name":"next.zip","digest":"sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}]}' \
    > "$COMPACT_JSON"
  NULL_DIGEST=$(run_common extract_asset_sha256 "$COMPACT_JSON" target.zip) || return 1
  assert_eq '' "$NULL_DIGEST" 'null target digest incorrectly consumed the next asset digest' || return 1
}

test_unknown_mode_aborts_before_network() {
  setup_fixture || return 1

  MODE_OUTPUT=$(run_update chek 2>&1)
  MODE_STATUS=$?

  assert_eq 64 "$MODE_STATUS" 'unknown updater mode should be a usage error' || return 1
  assert_contains "$MODE_OUTPUT" 'Unknown update mode: chek' 'unknown-mode reason missing' || return 1
  assert_eq 0 "$(api_call_count)" 'unknown mode should not contact GitHub' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'unknown mode should not create cooldown state' || return 1
}

test_malformed_cooldown_marker_is_ignored() {
  setup_fixture || return 1
  make_current_install
  printf '%s\n' 'not-an-epoch' > "$MODULE_DIR/run/last-update-check"

  COOLDOWN_OUTPUT=$(run_update auto 2>&1)
  COOLDOWN_STATUS=$?

  assert_eq 0 "$COOLDOWN_STATUS" 'malformed cooldown marker should trigger a normal recheck' || return 1
  assert_contains "$COOLDOWN_OUTPUT" 'Already up to date' 'malformed cooldown marker skipped the recheck' || return 1
  assert_eq 1 "$(api_call_count)" 'malformed cooldown marker did not contact GitHub' || return 1
}

test_overflow_and_future_cooldown_markers_are_ignored() {
  setup_fixture || return 1
  make_current_install
  printf '%s\n' '999999999999999999999999999999999999' > "$MODULE_DIR/run/last-update-check"

  OVERFLOW_OUTPUT=$(run_update auto 2>&1)
  OVERFLOW_STATUS=$?
  assert_eq 0 "$OVERFLOW_STATUS" 'overflow cooldown marker should not abort the updater' || return 1
  assert_contains "$OVERFLOW_OUTPUT" 'Already up to date' 'overflow cooldown marker was not ignored' || return 1

  : > "$MOCK_CALL_LOG"
  printf '%s\n' '999999999999' > "$MODULE_DIR/run/last-update-check"
  FUTURE_OUTPUT=$(run_update auto 2>&1)
  FUTURE_STATUS=$?
  assert_eq 0 "$FUTURE_STATUS" 'future cooldown marker should trigger a normal recheck' || return 1
  assert_contains "$FUTURE_OUTPUT" 'Already up to date' 'clock rollback/future marker incorrectly skipped the check' || return 1
  assert_eq 1 "$(api_call_count)" 'future cooldown marker did not recheck GitHub' || return 1
}

test_unknown_abi_aborts_before_network() {
  setup_fixture || return 1
  MOCK_ABI=mips64
  export MOCK_ABI

  ABI_OUTPUT=$(run_update auto 2>&1)
  ABI_STATUS=$?

  assert_eq 1 "$ABI_STATUS" 'unknown ABI should fail' || return 1
  assert_contains "$ABI_OUTPUT" 'Unsupported architecture: unknown' 'unknown ABI reason missing' || return 1
  assert_eq 0 "$(api_call_count)" 'unknown ABI should not contact GitHub' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'unknown ABI should not start a cooldown' || return 1
}

test_download_fallbacks() {
  setup_fixture || return 1
  DOWNLOAD_OUTPUT="$CASE_DIR/download.out"

  run_common download_file "$MOCK_UPSTREAM_API" "$DOWNLOAD_OUTPUT" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'curl ' 'curl should be the first downloader' || return 1

  : > "$MOCK_CALL_LOG"
  rm -f "$TOOL_BIN/curl"
  install_mock download wget
  run_common download_file "$MOCK_UPSTREAM_API" "$DOWNLOAD_OUTPUT" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'wget ' 'wget should be used when curl is absent' || return 1

  : > "$MOCK_CALL_LOG"
  rm -f "$TOOL_BIN/wget"
  install_busybox_mock
  run_common download_file "$MOCK_UPSTREAM_API" "$DOWNLOAD_OUTPUT" || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'busybox ' 'BusyBox wget should be the final fallback' || return 1
}

test_sha256_fallbacks() {
  setup_fixture || return 1
  printf 'archive\n' > "$CASE_DIR/archive.zip"

  SHA_ACTUAL=$(run_common sha256_of "$CASE_DIR/archive.zip") || return 1
  assert_eq "$MOCK_ACTUAL_SHA" "$SHA_ACTUAL" 'sha256sum output was not used' || return 1

  rm -f "$TOOL_BIN/sha256sum"
  install_busybox_mock
  SHA_ACTUAL=$(run_common sha256_of "$CASE_DIR/archive.zip") || return 1
  assert_eq "$MOCK_ACTUAL_SHA" "$SHA_ACTUAL" 'BusyBox sha256sum fallback failed' || return 1
}

test_metadata_network_failure_is_immediately_retryable() {
  setup_fixture || return 1
  MOCK_METADATA_MODE=fail
  export MOCK_METADATA_MODE

  FIRST_OUTPUT=$(run_update auto 2>&1)
  FIRST_STATUS=$?
  SECOND_OUTPUT=$(run_update auto 2>&1)
  SECOND_STATUS=$?

  assert_eq 1 "$FIRST_STATUS" 'first failed metadata request should fail' || return 1
  assert_eq 1 "$SECOND_STATUS" 'second failed metadata request should retry and fail' || return 1
  assert_contains "$SECOND_OUTPUT" 'Failed to download GitHub release metadata.' 'second call did not retry metadata' || return 1
  assert_eq 2 "$(api_call_count)" 'metadata endpoint should be called twice' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'failed metadata must not create cooldown state' || return 1
}

test_malformed_metadata_is_immediately_retryable() {
  setup_fixture || return 1
  MOCK_METADATA_MODE=malformed
  export MOCK_METADATA_MODE

  FIRST_OUTPUT=$(run_update auto 2>&1)
  FIRST_STATUS=$?
  SECOND_OUTPUT=$(run_update auto 2>&1)
  SECOND_STATUS=$?

  assert_eq 1 "$FIRST_STATUS" 'first malformed metadata request should fail' || return 1
  assert_eq 1 "$SECOND_STATUS" 'second malformed metadata request should retry and fail' || return 1
  assert_contains "$SECOND_OUTPUT" 'Failed to parse latest dnscrypt-proxy version.' 'second call did not retry malformed metadata' || return 1
  assert_eq 2 "$(api_call_count)" 'malformed metadata should be downloaded twice' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'malformed metadata must not create cooldown state' || return 1
}

test_successful_metadata_starts_cooldown() {
  setup_fixture || return 1
  make_current_install

  FIRST_OUTPUT=$(run_update auto 2>&1)
  FIRST_STATUS=$?
  SECOND_OUTPUT=$(run_update auto 2>&1)
  SECOND_STATUS=$?

  assert_eq 0 "$FIRST_STATUS" 'successful metadata check should succeed' || return 1
  assert_contains "$FIRST_OUTPUT" 'Already up to date' 'first check did not complete normally' || return 1
  assert_eq "$MOCK_NOW" "$(cat "$MODULE_DIR/run/last-update-check")" 'successful metadata did not record its epoch' || return 1
  assert_eq 0 "$SECOND_STATUS" 'cooldown skip should succeed' || return 1
  assert_contains "$SECOND_OUTPUT" 'skip: checked recently' 'second check should be rate-limited' || return 1
  assert_eq 1 "$(api_call_count)" 'cooldown should prevent a second metadata request' || return 1
}

test_active_lock_is_preserved() {
  setup_fixture || return 1
  exec 8>> "$MODULE_DIR/run/update.lock.guard" || return 1
  "$HOST_FLOCK" -n 0 <&8 || return 1
  printf 'flock:%s\n' "$$" > "$MODULE_DIR/run/update.lock"

  LOCK_OUTPUT=$(run_update auto 2>&1)
  LOCK_STATUS=$?

  assert_eq 2 "$LOCK_STATUS" 'active lock should reject the second updater' || return 1
  assert_contains "$LOCK_OUTPUT" 'Another update process is running.' 'active-lock error message missing' || return 1
  assert_exists "$MODULE_DIR/run/update.lock" 'a process must not delete another updater lock' || return 1
  assert_eq "flock:$$" "$(cat "$MODULE_DIR/run/update.lock")" 'active lock owner changed' || return 1
  exec 8>&-
}

test_active_legacy_lock_is_preserved() {
  setup_fixture || return 1
  printf '%s\n' "$$" > "$MODULE_DIR/run/update.lock"

  LEGACY_ACTIVE_OUTPUT=$(run_update auto 2>&1)
  LEGACY_ACTIVE_STATUS=$?

  assert_eq 2 "$LEGACY_ACTIVE_STATUS" 'an active pre-flock updater should reject the new updater' || return 1
  assert_contains "$LEGACY_ACTIVE_OUTPUT" 'Another update process is running.' 'legacy active-lock error message missing' || return 1
  assert_eq "$$" "$(cat "$MODULE_DIR/run/update.lock")" 'the active legacy owner marker was overwritten' || return 1
}

test_current_marker_pid_reuse_does_not_block() {
  setup_fixture || return 1
  make_current_install
  printf 'flock:%s\n' "$$" > "$MODULE_DIR/run/update.lock"

  REUSED_OUTPUT=$(run_update auto 2>&1)
  REUSED_STATUS=$?

  assert_eq 0 "$REUSED_STATUS" 'a stale current-format marker must not become authoritative after guard release' || return 1
  assert_contains "$REUSED_OUTPUT" 'Already up to date' 'current-format marker recovery did not continue' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock" 'current-format stale marker was not cleaned' || return 1
}

test_abandoned_legacy_reaper_gate_is_recovered() {
  setup_fixture || return 1
  make_current_install
  printf '%s\n' '99999999' > "$MODULE_DIR/run/update.lock.reap"

  REAPER_OUTPUT=$(run_update auto 2>&1)
  REAPER_STATUS=$?

  assert_eq 0 "$REAPER_STATUS" 'an abandoned legacy reaper gate should not block future updates' || return 1
  assert_contains "$REAPER_OUTPUT" 'Already up to date' 'reaper-gate recovery did not continue' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock.reap" 'abandoned legacy reaper gate was not cleaned' || return 1
}

test_stale_legacy_lock_file_is_migrated() {
  setup_fixture || return 1
  make_current_install
  printf '%s\n' '99999999' > "$MODULE_DIR/run/update.lock"

  LEGACY_OUTPUT=$(run_update auto 2>&1)
  LEGACY_STATUS=$?

  assert_eq 0 "$LEGACY_STATUS" 'a stale lock file from the previous updater should be migrated' || return 1
  assert_contains "$LEGACY_OUTPUT" 'Already up to date' 'legacy stale-lock run did not continue' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock" 'migrated legacy lock or replacement lock was not cleaned' || return 1
}

test_empty_lock_file_is_recovered() {
  setup_fixture || return 1
  make_current_install
  : > "$MODULE_DIR/run/update.lock"

  EMPTY_LOCK_OUTPUT=$(run_update auto 2>&1)
  EMPTY_LOCK_STATUS=$?

  assert_eq 0 "$EMPTY_LOCK_STATUS" 'an empty lock left before owner publication should be recovered' || return 1
  assert_contains "$EMPTY_LOCK_OUTPUT" 'Already up to date' 'empty-lock recovery did not continue' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock" 'empty lock or replacement lock was not cleaned' || return 1
}

test_malformed_lock_file_is_recovered() {
  setup_fixture || return 1
  make_current_install
  printf '%s\n' 'not-a-pid' > "$MODULE_DIR/run/update.lock"

  MALFORMED_LOCK_OUTPUT=$(run_update auto 2>&1)
  MALFORMED_LOCK_STATUS=$?

  assert_eq 0 "$MALFORMED_LOCK_STATUS" 'a malformed legacy lock should be recovered' || return 1
  assert_contains "$MALFORMED_LOCK_OUTPUT" 'Already up to date' 'malformed-lock recovery did not continue' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock" 'malformed lock or replacement lock was not cleaned' || return 1
}

test_atomic_lock_preserves_first_owner() {
  setup_fixture || return 1
  make_current_install
  MOCK_METADATA_MODE=wait-success
  export MOCK_METADATA_MODE

  start_update_in_background "$CASE_DIR/first-update.out" auto
  FIRST_UPDATE_PID=$UPDATE_PID
  wait_for_file "$MOCK_WAIT_READY" || {
    kill -TERM "$FIRST_UPDATE_PID" 2>/dev/null || true
    return 1
  }

  if [ -f "$MODULE_DIR/run/update.lock" ]; then
    FIRST_LOCK_TYPE='owner-file'
    FIRST_LOCK_OWNER=$(cat "$MODULE_DIR/run/update.lock" 2>/dev/null || true)
  else
    FIRST_LOCK_TYPE='other'
    FIRST_LOCK_OWNER=
  fi

  SECOND_OUTPUT=$(run_update auto 2>&1)
  SECOND_STATUS=$?
  SECOND_LOCK_OWNER=$(cat "$MODULE_DIR/run/update.lock" 2>/dev/null || true)

  : > "$MOCK_WAIT_RELEASE"
  wait "$FIRST_UPDATE_PID"
  FIRST_STATUS=$?

  assert_eq owner-file "$FIRST_LOCK_TYPE" 'the updater did not publish its diagnostic owner marker' || return 1
  assert_eq "flock:$FIRST_UPDATE_PID" "$FIRST_LOCK_OWNER" 'the first updater did not publish its versioned owner marker' || return 1
  assert_eq 2 "$SECOND_STATUS" 'a concurrent updater should be rejected' || return 1
  assert_contains "$SECOND_OUTPUT" 'Another update process is running.' 'concurrent-updater error message missing' || return 1
  assert_eq "$FIRST_LOCK_OWNER" "$SECOND_LOCK_OWNER" 'a competing updater replaced the first owner token' || return 1
  assert_eq 0 "$FIRST_STATUS" 'the first updater should finish normally' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock" 'the first updater did not clean its lock' || return 1
  assert_exists "$MODULE_DIR/run/update.lock.guard" 'the stable kernel-lock inode should not be unlinked' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock.reap" 'kernel locking must not leave a reaper gate' || return 1
}

test_sigkill_releases_kernel_lock() {
  setup_fixture || return 1
  make_current_install
  MOCK_METADATA_MODE=wait-success
  export MOCK_METADATA_MODE

  start_update_in_background "$CASE_DIR/killed-update.out" auto
  KILLED_PID=$UPDATE_PID
  wait_for_file "$MOCK_WAIT_READY" || {
    kill -KILL "$KILLED_PID" 2>/dev/null || true
    return 1
  }

  kill -KILL "$KILLED_PID"
  wait "$KILLED_PID" 2>/dev/null
  KILLED_STATUS=$?
  # The first download child already inherited wait-success.  Make a faulty
  # second updater finish instead of hanging, so this assertion fails clearly.
  MOCK_METADATA_MODE=success
  export MOCK_METADATA_MODE
  INHERITED_OUTPUT=$(run_update auto 2>&1)
  INHERITED_STATUS=$?
  : > "$MOCK_WAIT_RELEASE"
  wait_for_lock_available "$MODULE_DIR/run/update.lock.guard" || return 1

  if [ "$TEST_SHELL_KIND" = mksh ]; then
    # The first post-crash retry already succeeded (no inherited FD 9), so
    # clear only its cooldown before exercising another acquisition below.
    rm -f "$MODULE_DIR/run/last-update-check"
  fi
  RECOVERY_OUTPUT=$(run_update auto 2>&1)
  RECOVERY_STATUS=$?

  assert_eq 137 "$KILLED_STATUS" 'SIGKILL should terminate the first updater' || return 1
  if [ "$TEST_SHELL_KIND" = mksh ]; then
    # mksh keeps FD 9 private: the downloader does not retain the lock after
    # owner death. Explicitly delegated control FD 8 is tested separately.
    assert_eq 0 "$INHERITED_STATUS" 'the private mksh lock should release on owner death' || return 1
  else
    assert_eq 2 "$INHERITED_STATUS" 'an inherited lock descriptor must stay authoritative until the child exits' || return 1
    assert_contains "$INHERITED_OUTPUT" 'Another update process is running.' 'the inherited descriptor did not reject a concurrent updater' || return 1
  fi
  assert_eq 0 "$RECOVERY_STATUS" 'the kernel lock should be reusable after SIGKILL' || return 1
  assert_contains "$RECOVERY_OUTPUT" 'Already up to date' 'the post-SIGKILL retry did not continue' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock" 'the retry did not clean the stale diagnostic marker' || return 1
}

test_busybox_flock_fallback_dispatch() {
  setup_fixture || return 1
  make_current_install
  rm -f "$TOOL_BIN/flock"
  install_busybox_mock

  FALLBACK_OUTPUT=$(run_update auto 2>&1)
  FALLBACK_STATUS=$?

  assert_eq 0 "$FALLBACK_STATUS" 'BusyBox flock fallback should allow an update check' || return 1
  assert_contains "$FALLBACK_OUTPUT" 'Already up to date' 'BusyBox flock fallback did not continue' || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'busybox flock -n 0' 'BusyBox flock fallback was not invoked' || return 1
}

test_busybox_flock_busy_maps_to_concurrent_status() {
  setup_fixture || return 1
  exec 8>> "$MODULE_DIR/run/update.lock.guard" || return 1
  "$HOST_FLOCK" -n 0 <&8 || return 1
  printf 'flock:%s\n' "$$" > "$MODULE_DIR/run/update.lock"
  rm -f "$TOOL_BIN/flock"
  install_busybox_mock

  BUSY_OUTPUT=$(run_update auto 2>&1)
  BUSY_STATUS=$?

  assert_eq 2 "$BUSY_STATUS" 'BusyBox flock contention should map to concurrent-update status' || return 1
  assert_contains "$BUSY_OUTPUT" 'Another update process is running.' 'BusyBox contention reason missing' || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'busybox flock -n 0' 'BusyBox contention path was not invoked' || return 1
  assert_eq "flock:$$" "$(cat "$MODULE_DIR/run/update.lock")" 'BusyBox contention overwrote the active marker' || return 1
  exec 8>&-
}

test_missing_flock_fails_closed() {
  setup_fixture || return 1
  rm -f "$TOOL_BIN/flock"

  MISSING_FLOCK_OUTPUT=$(run_update auto 2>&1)
  MISSING_FLOCK_STATUS=$?

  assert_eq 1 "$MISSING_FLOCK_STATUS" 'missing flock implementations should fail closed' || return 1
  assert_contains "$MISSING_FLOCK_OUTPUT" 'Failed to acquire update lock.' 'missing-flock reason was not reported' || return 1
  assert_eq 0 "$(api_call_count)" 'an updater without a lock primitive must not contact GitHub' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock" 'an updater without flock left an owner marker' || return 1
}

test_term_signal_stops_update_and_cleans_lock() {
  setup_fixture || return 1
  make_old_install
  MOCK_METADATA_MODE=wait-success
  export MOCK_METADATA_MODE
  UNRELATED_WORKSPACE="$MODULE_DIR/tmp/update-unrelated"
  mkdir -p "$UNRELATED_WORKSPACE" || return 1
  printf '%s\n' preserve-me > "$UNRELATED_WORKSPACE/sentinel"

  start_update_in_background "$CASE_DIR/signaled-update.out" force
  SIGNALED_PID=$UPDATE_PID
  wait_for_file "$MOCK_WAIT_READY" || {
    kill -TERM "$SIGNALED_PID" 2>/dev/null || true
    return 1
  }
  assert_exists "$MODULE_DIR/tmp/update-$SIGNALED_PID" \
    'the updater did not create the process-owned workspace expected by this test' || {
      kill -TERM "$SIGNALED_PID" 2>/dev/null || true
      : > "$MOCK_WAIT_RELEASE"
      wait "$SIGNALED_PID" 2>/dev/null || true
      return 1
    }

  kill -TERM "$SIGNALED_PID"
  : > "$MOCK_WAIT_RELEASE"
  wait "$SIGNALED_PID"
  SIGNAL_STATUS=$?

  assert_eq 143 "$SIGNAL_STATUS" 'TERM must report cancellation, never success' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock" 'a signaled updater should clean its owned lock' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'a signaled metadata request must not start cooldown' || return 1
  assert_old_binary_preserved "$MODULE_DIR/bin/dnscrypt-proxy" \
    'a signaled updater continued into installation' || return 1
  assert_not_exists "$MODULE_DIR/tmp/update-$SIGNALED_PID" \
    'a signaled updater left its process-owned workspace behind' || return 1
  assert_exists "$UNRELATED_WORKSPACE/sentinel" \
    'a signaled updater removed an unrelated sibling workspace' || return 1
  assert_eq preserve-me "$(cat "$UNRELATED_WORKSPACE/sentinel")" \
    'a signaled updater changed an unrelated sibling workspace' || return 1
}

test_owned_lock_is_cleaned_on_failure() {
  setup_fixture || return 1
  MOCK_METADATA_MODE=fail
  export MOCK_METADATA_MODE

  FAILURE_OUTPUT=$(run_update auto 2>&1)
  FAILURE_STATUS=$?

  assert_eq 1 "$FAILURE_STATUS" 'metadata failure should be reported' || return 1
  assert_contains "$FAILURE_OUTPUT" 'Failed to download GitHub release metadata.' 'metadata failure message missing' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock" 'owned lock should be cleaned on failure' || return 1
}

test_checksum_match_installs() {
  setup_fixture || return 1

  MATCH_OUTPUT=$(run_update force 2>&1)
  MATCH_STATUS=$?

  assert_eq 0 "$MATCH_STATUS" 'matching checksum should allow installation' || return 1
  assert_contains "$MATCH_OUTPUT" 'Installed dnscrypt-proxy' 'successful install message missing' || return 1
  assert_file_contains "$MODULE_DIR/logs/update.log" 'GitHub release-asset SHA256 matched for' 'hash match should be described as a match' || return 1
  assert_file_contains "$MODULE_DIR/bin/dnscrypt-proxy" '# mock dnscrypt binary' 'new binary was not installed' || return 1
}

test_compact_release_metadata_installs() {
  setup_fixture || return 1
  MOCK_METADATA_MODE=compact
  export MOCK_METADATA_MODE

  COMPACT_OUTPUT=$(run_update force 2>&1)
  COMPACT_STATUS=$?

  assert_eq 0 "$COMPACT_STATUS" 'compact GitHub release JSON should install successfully' || return 1
  assert_contains "$COMPACT_OUTPUT" 'Installed dnscrypt-proxy' 'compact metadata install did not complete' || return 1
  assert_file_contains "$MODULE_DIR/bin/dnscrypt-proxy" '# mock dnscrypt binary' 'compact metadata installed no binary' || return 1
}

test_control_lock_contention_aborts_before_commit() {
  setup_fixture || return 1
  make_old_install
  exec 7>> "$MODULE_DIR/run/control.lock" || return 1
  "$HOST_FLOCK" -n 0 <&7 || return 1
  # Shorten the wait, but do not skip it: the updater counts its attempts, so an
  # instant sleep would also cut its config-check limit to a few milliseconds.
  printf '#!/bin/sh\nexec "%s" 0.1\n' "$HOST_SLEEP" > "$TOOL_BIN/sleep"
  chmod 0755 "$TOOL_BIN/sleep"

  CONTROL_OUTPUT=$(run_update force 2>&1)
  CONTROL_STATUS=$?
  exec 7>&-

  assert_eq 2 "$CONTROL_STATUS" 'busy control transaction should defer the updater' || return 1
  assert_contains "$CONTROL_OUTPUT" 'control operation remained active' 'control contention reason missing' || return 1
  assert_old_binary_preserved "$MODULE_DIR/bin/dnscrypt-proxy" \
    'control contention replaced the binary' || return 1
  assert_eq '1.0.0' "$(cat "$MODULE_DIR/run/installed-version")" 'control contention advanced the version marker' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'control contention created a cooldown' || return 1
}

test_runtime_lock_contention_aborts_before_commit() {
  setup_fixture || return 1
  make_old_install
  MOCK_METADATA_MODE=wait-success
  DNSCRYPT_RUNTIME_LOCK_WAIT_SECONDS=0
  export MOCK_METADATA_MODE DNSCRYPT_RUNTIME_LOCK_WAIT_SECONDS

  start_update_in_background "$CASE_DIR/runtime-contended-update.out" force
  RUNTIME_CONTENDED_PID=$UPDATE_PID
  wait_for_file "$MOCK_WAIT_READY" || {
    kill -TERM "$RUNTIME_CONTENDED_PID" 2>/dev/null || true
    return 1
  }
  # Initial ensure_runtime_tree has completed before the metadata barrier. Hold
  # the real inode lock only for the later binary/marker commit phase.
  exec 7>> "$MODULE_DIR/run/runtime-tree.lock" || return 1
  "$HOST_FLOCK" -n 0 <&7 || return 1
  : > "$MOCK_WAIT_RELEASE"
  wait "$RUNTIME_CONTENDED_PID"
  RUNTIME_CONTENDED_STATUS=$?
  "$HOST_FLOCK" -u 0 <&7 || return 1
  exec 7>&-
  unset DNSCRYPT_RUNTIME_LOCK_WAIT_SECONDS

  RUNTIME_CONTENDED_OUTPUT=$(cat "$CASE_DIR/runtime-contended-update.out")
  assert_eq 2 "$RUNTIME_CONTENDED_STATUS" \
    'busy runtime-tree transaction should defer the updater commit' || return 1
  assert_contains "$RUNTIME_CONTENDED_OUTPUT" 'runtime-tree operation remained active' \
    'runtime-tree contention reason missing' || return 1
  assert_old_binary_preserved "$MODULE_DIR/bin/dnscrypt-proxy" \
    'runtime-tree contention replaced the binary' || return 1
  assert_eq '1.0.0' "$(cat "$MODULE_DIR/run/installed-version")" \
    'runtime-tree contention advanced the version marker' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" \
    'runtime-tree contention created a cooldown'
}

test_inherited_control_lock_allows_missing_binary_recovery() {
  setup_fixture || return 1
  exec 8>> "$MODULE_DIR/run/control.lock" || return 1
  "$HOST_FLOCK" -n 0 <&8 || return 1
  DNSCRYPT_CONTROL_LOCK_HELD=1
  export DNSCRYPT_CONTROL_LOCK_HELD

  INHERITED_OUTPUT=$(run_update install 8>&8 2>&1)
  INHERITED_STATUS=$?

  unset DNSCRYPT_CONTROL_LOCK_HELD
  exec 8>&-
  assert_eq 0 "$INHERITED_STATUS" "valid inherited control lock should permit install recovery: $INHERITED_OUTPUT" || return 1
  assert_contains "$INHERITED_OUTPUT" 'Installed dnscrypt-proxy' 'inherited-lock recovery did not install the binary' || return 1
  assert_file_contains "$MODULE_DIR/bin/dnscrypt-proxy" '# mock dnscrypt binary' 'inherited-lock recovery installed no binary' || return 1
}

test_shutdown_marker_aborts_before_commit() {
  setup_fixture || return 1
  make_old_install
  mkdir -p "$MODULE_DIR/state"
  printf '%s\n' 'shutdown' > "$MODULE_DIR/state/shutdown-requested"

  SHUTDOWN_OUTPUT=$(run_update force 2>&1)
  SHUTDOWN_STATUS=$?

  assert_eq 1 "$SHUTDOWN_STATUS" 'shutdown marker must reject a validated update' || return 1
  assert_contains "$SHUTDOWN_OUTPUT" 'Module shutdown is pending' 'shutdown rejection reason missing' || return 1
  assert_old_binary_preserved "$MODULE_DIR/bin/dnscrypt-proxy" \
    'shutdown marker allowed binary replacement' || return 1
  assert_eq '1.0.0' "$(cat "$MODULE_DIR/run/installed-version")" 'shutdown marker advanced the version marker' || return 1
}

test_running_update_restarts_under_inherited_control_lock() {
  setup_fixture || return 1
  make_fake_running_install

  RUNNING_OUTPUT=$(run_update force 2>&1)
  RUNNING_STATUS=$?

  assert_eq 0 "$RUNNING_STATUS" 'running service update should commit and restart' || return 1
  assert_contains "$RUNNING_OUTPUT" 'Installed dnscrypt-proxy' 'running update success message missing' || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'control restart held=1' 'restart did not inherit the control lock' || return 1
  assert_file_contains "$MOCK_CALL_LOG" "fd8=$MODULE_DIR/run/control.lock" 'restart inherited the wrong lock inode' || return 1
  assert_eq "$MOCK_LATEST_VERSION" "$(cat "$MODULE_DIR/run/installed-version")" 'running update did not advance the marker' || return 1
}

test_running_parent_update_restarts_under_inherited_control_lock() {
  setup_fixture || return 1
  make_fake_running_install parent

  PARENT_OUTPUT=$(run_update force 2>&1)
  PARENT_STATUS=$?

  assert_eq 0 "$PARENT_STATUS" 'running parent update should commit and restart' || return 1
  assert_contains "$PARENT_OUTPUT" 'Installed dnscrypt-proxy' 'running parent update success message missing' || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'control restart held=1' 'running parent was not restarted under the inherited lock' || return 1
  assert_file_contains "$MOCK_CALL_LOG" "fd8=$MODULE_DIR/run/control.lock" 'running parent restart inherited the wrong lock inode' || return 1
}

test_child_with_extra_argument_is_not_treated_as_running() {
  setup_fixture || return 1
  make_fake_running_install child-extra

  EXTRA_OUTPUT=$(run_update force 2>&1)
  EXTRA_STATUS=$?

  assert_eq 0 "$EXTRA_STATUS" 'an update beside a non-daemon child command should still install' || return 1
  assert_contains "$EXTRA_OUTPUT" 'Installed dnscrypt-proxy' 'non-daemon child command blocked the update' || return 1
  if grep -F 'control restart held=1' "$MOCK_CALL_LOG" >/dev/null 2>&1; then
    fail 'dnscrypt-proxy -child with an extra argument was mistaken for the daemon'
    return 1
  fi
}

test_restart_failure_restores_binary_marker_and_service() {
  setup_fixture || return 1
  make_fake_running_install
  MOCK_CONTROL_MODE=restart-fail-recover
  export MOCK_CONTROL_MODE

  ROLLBACK_OUTPUT=$(run_update force 2>&1)
  ROLLBACK_STATUS=$?

  assert_eq 1 "$ROLLBACK_STATUS" 'failed new-version restart should report update failure' || return 1
  assert_contains "$ROLLBACK_OUTPUT" 'previous binary was restored and restarted' 'successful rollback recovery was not reported' || return 1
  assert_old_binary_preserved "$MODULE_DIR/bin/dnscrypt-proxy" \
    'restart failure did not restore the old binary' || return 1
  assert_eq '1.0.0' "$(cat "$MODULE_DIR/run/installed-version")" 'restart failure did not restore the old marker' || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'control restart held=1' 'failed restart did not run under inherited lock' || return 1
  assert_file_contains "$MOCK_CALL_LOG" 'control start held=1' 'rollback recovery did not restart under inherited lock' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'restart failure created a cooldown' || return 1
}

test_checksum_mismatch_aborts() {
  setup_fixture || return 1
  make_old_install
  MOCK_CHECKSUM_MODE=mismatch
  export MOCK_CHECKSUM_MODE

  MISMATCH_OUTPUT=$(run_update force 2>&1)
  MISMATCH_STATUS=$?

  assert_eq 1 "$MISMATCH_STATUS" 'checksum mismatch must abort installation' || return 1
  assert_contains "$MISMATCH_OUTPUT" 'SHA256 mismatch' 'checksum mismatch reason missing' || return 1
  assert_old_binary_preserved "$MODULE_DIR/bin/dnscrypt-proxy" \
    'mismatch replaced the installed binary' || return 1
  assert_file_contains "$MODULE_DIR/run/update-status.env" 'state=error' 'mismatch status was not recorded as error' || return 1
}

test_missing_checksum_entry_fails_closed() {
  setup_fixture || return 1
  MOCK_CHECKSUM_MODE=missing-entry
  export MOCK_CHECKSUM_MODE

  MISSING_OUTPUT=$(run_update force 2>&1)
  MISSING_STATUS=$?

  assert_eq 1 "$MISSING_STATUS" 'missing asset digest must fail closed' || return 1
  assert_contains "$MISSING_OUTPUT" 'did not provide a SHA256 digest' 'missing digest reason is unclear' || return 1
  assert_not_exists "$MODULE_DIR/bin/dnscrypt-proxy" 'missing digest installed an executable' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'missing digest created a cooldown' || return 1
}

test_missing_digest_fails_closed() {
  setup_fixture || return 1
  MOCK_CHECKSUM_MODE=missing-digest
  export MOCK_CHECKSUM_MODE

  FAILURE_OUTPUT=$(run_update force 2>&1)
  FAILURE_STATUS=$?

  assert_eq 1 "$FAILURE_STATUS" 'null/missing digest must fail closed' || return 1
  assert_contains "$FAILURE_OUTPUT" 'did not provide a SHA256 digest' 'null digest reason is unclear' || return 1
  assert_not_exists "$MODULE_DIR/bin/dnscrypt-proxy" 'null digest installed an executable' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'null digest created a cooldown' || return 1
}

test_binary_version_mismatch_aborts() {
  setup_fixture || return 1
  MOCK_BINARY_VERSION=8.8.8
  export MOCK_BINARY_VERSION

  VERSION_OUTPUT=$(run_update force 2>&1)
  VERSION_STATUS=$?

  assert_eq 1 "$VERSION_STATUS" 'binary version mismatch must abort' || return 1
  assert_contains "$VERSION_OUTPUT" "does not match release $MOCK_LATEST_VERSION" 'version mismatch reason missing' || return 1
  assert_not_exists "$MODULE_DIR/bin/dnscrypt-proxy" 'wrong-version binary was installed' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'version mismatch created a cooldown' || return 1
}

test_binary_config_check_failure_aborts() {
  setup_fixture || return 1
  printf '%s\n' "user_name = '3003'" \
    "listen_addresses = ['127.0.0.1:5354']" > "$MODULE_DIR/config/dnscrypt-proxy.toml"
  chmod 0600 "$MODULE_DIR/config/dnscrypt-proxy.toml"
  MOCK_BINARY_MODE=config-fail
  export MOCK_BINARY_MODE

  CONFIG_OUTPUT=$(run_update force 2>&1)
  CONFIG_STATUS=$?

  assert_eq 1 "$CONFIG_STATUS" 'new binary config failure must abort' || return 1
  assert_contains "$CONFIG_OUTPUT" 'rejected the active configuration' 'config-check failure reason missing' || return 1
  assert_not_exists "$MODULE_DIR/bin/dnscrypt-proxy" 'config-incompatible binary was installed' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" 'config-check failure created a cooldown' || return 1
}

test_candidate_config_check_uses_runtime_paths_and_cleans_stage() {
  setup_fixture || return 1
  printf '%s\n' "user_name = '3003'" \
    "listen_addresses = ['127.0.0.1:5354']" > "$MODULE_DIR/config/dnscrypt-proxy.toml"
  chmod 0600 "$MODULE_DIR/config/dnscrypt-proxy.toml"

  MOCK_CANDIDATE_REQUIRE_RUNTIME_ROOT=1
  export MOCK_CANDIDATE_REQUIRE_RUNTIME_ROOT

  RUNTIME_OUTPUT=$(run_update force 2>&1)
  RUNTIME_STATUS=$?

  assert_eq 0 "$RUNTIME_STATUS" \
    "updater did not validate through the canonical runtime tree: $RUNTIME_OUTPUT" || return 1
  assert_file_contains "$MOCK_CALL_LOG" \
    "-check -config $DNSCRYPT_RUNTIME_ROOT/.config-check." \
    'candidate config check did not use the disposable UID3003 snapshot' || return 1
  if ! grep -F "candidate-exec $DNSCRYPT_RUNTIME_ROOT/bin/.dnscrypt-proxy-candidate." "$MOCK_CALL_LOG" \
    | grep -F ' -check ' >/dev/null 2>&1; then
    fail 'candidate config check did not execute the protected runtime stage'
    return 1
  fi
  if grep -F "candidate-exec $DNSCRYPT_RUNTIME_ROOT/tmp/" "$MOCK_CALL_LOG" \
    | grep -F ' -check ' >/dev/null 2>&1; then
    fail 'updater ran a configuration check directly from the root-only WORK directory'
    return 1
  fi
  assert_no_candidate_stage 'successful update left its validation candidate behind' || return 1

  : > "$MOCK_CALL_LOG"
  MOCK_BINARY_MODE=config-fail
  export MOCK_BINARY_MODE

  RUNTIME_OUTPUT=$(run_update force 2>&1)
  RUNTIME_STATUS=$?
  assert_eq 1 "$RUNTIME_STATUS" \
    "runtime candidate config failure was not propagated: $RUNTIME_OUTPUT" || return 1
  assert_file_contains "$MOCK_CALL_LOG" \
    "candidate-exec $DNSCRYPT_RUNTIME_ROOT/bin/.dnscrypt-proxy-candidate." \
    'failing config check did not execute the protected runtime candidate' || return 1
  assert_no_candidate_stage 'failed config check left its validation candidate behind'
}

test_installer_download_only_skips_runtime_config_check() {
  setup_fixture || return 1
  printf '%s\n' "user_name = '3003'" \
    "listen_addresses = ['127.0.0.1:5354']" > "$MODULE_DIR/config/dnscrypt-proxy.toml"
  chmod 0600 "$MODULE_DIR/config/dnscrypt-proxy.toml"
  MOCK_BINARY_MODE=config-fail
  DNSCRYPT_INSTALLER_DOWNLOAD_ONLY=1
  DNSCRYPT_INSTALLER_STAGE=1
  unset DNSCRYPT_RUNTIME_TEST_MODE
  export MOCK_BINARY_MODE DNSCRYPT_INSTALLER_DOWNLOAD_ONLY DNSCRYPT_INSTALLER_STAGE

  DOWNLOAD_ONLY_OUTPUT=$(run_update install 2>&1)
  DOWNLOAD_ONLY_STATUS=$?

  assert_eq 0 "$DOWNLOAD_ONLY_STATUS" \
    "installer download-only mode did not commit the verified binary: $DOWNLOAD_ONLY_OUTPUT" || return 1
  assert_file_contains "$MOCK_CALL_LOG" \
    'candidate -version' \
    'installer download-only mode skipped binary version validation' || return 1
  if grep -F 'candidate-exec ' "$MOCK_CALL_LOG" | grep -F ' -check ' >/dev/null 2>&1; then
    fail 'installer download-only mode executed a config/source check'
    return 1
  fi
  [ -x "$MODULE_DIR/bin/dnscrypt-proxy" ] \
    || fail 'installer download-only mode did not install the module binary template' || return 1
  assert_no_candidate_stage 'installer download-only mode left a validation candidate behind' || return 1
  assert_file_contains "$ROOT_DIR/customize.sh" 'DNSCRYPT_INSTALLER_DOWNLOAD_ONLY=1' \
    'customize does not request updater download-only mode' || return 1
  assert_file_contains "$ROOT_DIR/customize.sh" 'DNSCRYPT_INSTALLER_STAGE=1' \
    'customize does not mark the module-path installer stage'
}

test_binary_config_check_timeout_aborts() {
  setup_fixture || return 1
  printf '%s\n' "user_name = '3003'" \
    "listen_addresses = ['127.0.0.1:5354']" > "$MODULE_DIR/config/dnscrypt-proxy.toml"
  chmod 0600 "$MODULE_DIR/config/dnscrypt-proxy.toml"
  MOCK_BINARY_MODE=check-timeout
  DNSCRYPT_CONFIG_CHECK_TIMEOUT_SECONDS=1
  export MOCK_BINARY_MODE DNSCRYPT_CONFIG_CHECK_TIMEOUT_SECONDS

  CHECK_OUTPUT=$(run_update force 2>&1)
  CHECK_STATUS=$?

  assert_eq 1 "$CHECK_STATUS" 'timed-out candidate config check must abort' || return 1
  assert_contains "$CHECK_OUTPUT" 'configuration/source check timed out' \
    'candidate check timeout reason missing' || return 1
  assert_not_exists "$MODULE_DIR/bin/dnscrypt-proxy" \
    'timed-out candidate binary was installed' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" \
    'candidate check timeout created a cooldown' || return 1
}

test_binary_config_check_shutdown_is_cancellable() {
  setup_fixture || return 1
  printf '%s\n' "user_name = '3003'" \
    "listen_addresses = ['127.0.0.1:5354']" > "$MODULE_DIR/config/dnscrypt-proxy.toml"
  chmod 0600 "$MODULE_DIR/config/dnscrypt-proxy.toml"
  MOCK_BINARY_MODE=check-shutdown
  export MOCK_BINARY_MODE

  CHECK_OUTPUT=$(run_update force 2>&1)
  CHECK_STATUS=$?

  assert_eq 1 "$CHECK_STATUS" 'shutdown-cancelled candidate check must abort' || return 1
  assert_contains "$CHECK_OUTPUT" 'shutdown cancelled' \
    'candidate check shutdown reason missing' || return 1
  assert_not_exists "$MODULE_DIR/bin/dnscrypt-proxy" \
    'shutdown-cancelled candidate binary was installed' || return 1
  assert_not_exists "$MODULE_DIR/run/last-update-check" \
    'shutdown-cancelled candidate check created a cooldown' || return 1
}

test_unsafe_active_config_is_never_executed_by_candidate() {
  setup_fixture || return 1
  CONFIG_PATH="$MODULE_DIR/config/dnscrypt-proxy.toml"
  printf '%s\n' "user_name = '3003'" \
    "listen_addresses = ['127.0.0.1:5354']" > "$CONFIG_PATH"
  "$TOOL_BIN/chmod" 0666 "$CONFIG_PATH"

  UNSAFE_OUTPUT=$(run_update force 2>&1)
  UNSAFE_STATUS=$?
  assert_eq 1 "$UNSAFE_STATUS" 'mode-unsafe active config must abort update' || return 1
  assert_contains "$UNSAFE_OUTPUT" 'unsafe ownership' \
    'unsafe active config reason missing' || return 1
  if grep -F 'candidate ' "$MOCK_CALL_LOG" >/dev/null 2>&1; then
    fail 'downloaded candidate executed with a mode-unsafe active config'
    return 1
  fi
  assert_not_exists "$MODULE_DIR/bin/dnscrypt-proxy" \
    'unsafe active config still installed the candidate' || return 1

  rm -f "$CONFIG_PATH"
  printf '%s\n' 'root-only-target' > "$CASE_DIR/config-target"
  ln -s "$CASE_DIR/config-target" "$CONFIG_PATH"
  : > "$MOCK_CALL_LOG"
  UNSAFE_OUTPUT=$(run_update force 2>&1)
  UNSAFE_STATUS=$?
  assert_eq 1 "$UNSAFE_STATUS" 'symlinked active config must abort update' || return 1
  if grep -F 'candidate ' "$MOCK_CALL_LOG" >/dev/null 2>&1; then
    fail 'downloaded candidate executed with a symlinked active config'
    return 1
  fi
  assert_eq root-only-target "$(cat "$CASE_DIR/config-target")" \
    'symlink target changed during rejected update'
}

test_zip_without_binary_aborts() {
  setup_fixture || return 1
  MOCK_UNZIP_MODE=missing
  export MOCK_UNZIP_MODE

  MISSING_OUTPUT=$(run_update force 2>&1)
  MISSING_STATUS=$?

  assert_eq 1 "$MISSING_STATUS" 'archive without a binary must fail' || return 1
  assert_contains "$MISSING_OUTPUT" 'did not contain dnscrypt-proxy binary' 'missing binary reason not reported' || return 1
  assert_not_exists "$MODULE_DIR/bin/dnscrypt-proxy" 'missing archive binary created an installed binary' || return 1
}

test_empty_binary_aborts() {
  setup_fixture || return 1
  MOCK_UNZIP_MODE=empty
  export MOCK_UNZIP_MODE

  EMPTY_OUTPUT=$(run_update force 2>&1)
  EMPTY_STATUS=$?

  assert_eq 1 "$EMPTY_STATUS" 'empty extracted binary must fail' || return 1
  assert_contains "$EMPTY_OUTPUT" 'binary is empty' 'empty binary reason not reported' || return 1
  assert_not_exists "$MODULE_DIR/bin/dnscrypt-proxy" 'empty binary was installed' || return 1
}

test_atomic_install_keeps_backup_and_cleans_temporary_files() {
  setup_fixture || return 1
  make_old_install

  INSTALL_OUTPUT=$(run_update force 2>&1)
  INSTALL_STATUS=$?

  assert_eq 0 "$INSTALL_STATUS" 'valid update should install successfully' || return 1
  assert_contains "$INSTALL_OUTPUT" 'Installed dnscrypt-proxy' 'install success message missing' || return 1
  assert_file_contains "$MODULE_DIR/bin/dnscrypt-proxy" '# mock dnscrypt binary' 'installed binary content is wrong' || return 1
  assert_old_binary_preserved "$MODULE_DIR/bin/dnscrypt-proxy.bak" \
    'previous binary backup is wrong' || return 1
  assert_not_exists "$MODULE_DIR/bin/dnscrypt-proxy.tmp" 'temporary binary was not atomically moved' || return 1
  assert_eq "$MOCK_LATEST_VERSION" "$(cat "$MODULE_DIR/run/installed-version")" 'installed version was not updated' || return 1
  assert_not_exists "$MODULE_DIR/run/update.lock" 'lock remained after a successful install' || return 1
  TEMP_REMAINS=$(find "$MODULE_DIR/tmp" -mindepth 1 -print)
  assert_eq '' "$TEMP_REMAINS" 'update work directory was not cleaned' || return 1
}

test_atomic_move_failure_is_not_reported_as_success() {
  setup_fixture || return 1
  make_old_install
  rm -f "$TOOL_BIN/mv"
  install_mock mv mv
  MOCK_MV_MODE=fail
  export MOCK_MV_MODE

  MOVE_OUTPUT=$(run_update force 2>&1)
  MOVE_STATUS=$?

  assert_eq 1 "$MOVE_STATUS" 'failed atomic move must fail the update' || return 1
  assert_contains "$MOVE_OUTPUT" 'Failed to install new dnscrypt-proxy binary.' 'atomic move failure reason missing' || return 1
  assert_old_binary_preserved "$MODULE_DIR/bin/dnscrypt-proxy" \
    'failed move damaged the installed binary' || return 1
  assert_eq '1.0.0' "$(cat "$MODULE_DIR/run/installed-version")" 'failed move incorrectly advanced installed version' || return 1
  assert_file_contains "$MODULE_DIR/run/update-status.env" 'state=error' 'failed move was not recorded as error' || return 1
}

run_case() {
  CASE_NAME=$1
  CASE_FUNCTION=$2
  case "$CASE_NAME" in
    *"${TEST_CASE_FILTER:-}"*) ;;
    *) return 0 ;;
  esac
  printf '  %s ... ' "$CASE_NAME"
  if ("$CASE_FUNCTION"); then
    PASS_COUNT=$((PASS_COUNT + 1))
    echo 'ok'
  else
    FAIL_COUNT=$((FAIL_COUNT + 1))
    echo 'FAIL'
  fi
}

echo "Running updater tests with $TEST_SHELL_KIND"

run_case 'all ABI mappings' test_all_abi_mappings
run_case 'compact asset digests stay associated with their asset' test_asset_digest_parser_handles_compact_json
run_case 'unknown mode aborts before network' test_unknown_mode_aborts_before_network
run_case 'unknown ABI aborts before network' test_unknown_abi_aborts_before_network
run_case 'curl/wget/BusyBox download fallbacks' test_download_fallbacks
run_case 'sha256sum/BusyBox hash fallbacks' test_sha256_fallbacks
run_case 'metadata network failure is retryable' test_metadata_network_failure_is_immediately_retryable
run_case 'malformed metadata is retryable' test_malformed_metadata_is_immediately_retryable
run_case 'malformed cooldown marker is ignored' test_malformed_cooldown_marker_is_ignored
run_case 'overflow and future cooldown markers are ignored' test_overflow_and_future_cooldown_markers_are_ignored
run_case 'successful metadata starts cooldown' test_successful_metadata_starts_cooldown
run_case 'active lock is preserved' test_active_lock_is_preserved
run_case 'active legacy lock is preserved' test_active_legacy_lock_is_preserved
run_case 'current marker PID reuse does not block' test_current_marker_pid_reuse_does_not_block
run_case 'abandoned legacy reaper gate is recovered' test_abandoned_legacy_reaper_gate_is_recovered
run_case 'stale legacy lock file is migrated' test_stale_legacy_lock_file_is_migrated
run_case 'empty lock file is recovered' test_empty_lock_file_is_recovered
run_case 'malformed lock file is recovered' test_malformed_lock_file_is_recovered
run_case 'atomic lock preserves the first owner' test_atomic_lock_preserves_first_owner
run_case 'SIGKILL releases the kernel lock' test_sigkill_releases_kernel_lock
run_case 'BusyBox flock fallback dispatch' test_busybox_flock_fallback_dispatch
run_case 'BusyBox flock busy status mapping' test_busybox_flock_busy_maps_to_concurrent_status
run_case 'missing flock fails closed' test_missing_flock_fails_closed
run_case 'TERM stops update and cleans lock' test_term_signal_stops_update_and_cleans_lock
run_case 'owned lock is cleaned on failure' test_owned_lock_is_cleaned_on_failure
run_case 'matching checksum installs' test_checksum_match_installs
run_case 'compact release metadata installs' test_compact_release_metadata_installs
run_case 'control lock contention aborts before commit' test_control_lock_contention_aborts_before_commit
run_case 'runtime-tree lock contention aborts before commit' test_runtime_lock_contention_aborts_before_commit
run_case 'valid inherited control lock permits missing-binary recovery' test_inherited_control_lock_allows_missing_binary_recovery
run_case 'shutdown marker aborts before commit' test_shutdown_marker_aborts_before_commit
run_case 'running child update restarts under inherited lock' test_running_update_restarts_under_inherited_control_lock
run_case 'running parent update restarts under inherited lock' test_running_parent_update_restarts_under_inherited_control_lock
run_case 'child with an extra argument is not treated as running' test_child_with_extra_argument_is_not_treated_as_running
run_case 'restart failure rolls back binary, marker, and service' test_restart_failure_restores_binary_marker_and_service
run_case 'checksum mismatch aborts' test_checksum_mismatch_aborts
run_case 'missing asset digest fails closed' test_missing_checksum_entry_fails_closed
run_case 'null asset digest fails closed' test_missing_digest_fails_closed
run_case 'binary version mismatch aborts before install' test_binary_version_mismatch_aborts
run_case 'binary config check aborts before install' test_binary_config_check_failure_aborts
run_case 'candidate config check uses runtime paths and cleans its stage' test_candidate_config_check_uses_runtime_paths_and_cleans_stage
run_case 'installer download-only skips runtime config check' test_installer_download_only_skips_runtime_config_check
run_case 'candidate config check timeout aborts before install' test_binary_config_check_timeout_aborts
run_case 'candidate config check is cancelled by shutdown' test_binary_config_check_shutdown_is_cancellable
run_case 'unsafe active config never reaches downloaded candidate' test_unsafe_active_config_is_never_executed_by_candidate
run_case 'ZIP without binary aborts' test_zip_without_binary_aborts
run_case 'empty binary aborts' test_empty_binary_aborts
run_case 'successful install is atomic' test_atomic_install_keeps_backup_and_cleans_temporary_files
run_case 'failed atomic move is an error' test_atomic_move_failure_is_not_reported_as_success

printf '\n%s passed, %s failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

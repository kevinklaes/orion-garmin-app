#!/usr/bin/env bash
# Installs the Connect IQ device definitions for CI builds and checks that
# every product in manifest.xml has one.
#
# The definitions come from the private Forgejo repo
# kevinklaes/connectiq-devices (Devices/<product>/), read with the
# CIQ_DEVICES_TOKEN secret (a read token of a restricted user). No Garmin
# account login is used.
#
# The token never reaches argv, a URL, or .git/config: git gets an
# Authorization header through its environment config (GIT_CONFIG_*), and the
# base64 form of the header is masked in the log.
#
# Runners are host-mode, so ~/.Garmin can persist between jobs. The device
# set is replaced atomically on every run, so a stale cached device can't
# hide a missing one.
#
# Env knobs (mainly for local testing):
#   MANIFEST                manifest path (default manifest.xml)
#   CIQ_DEVICES_DIR         devices root (default ~/.Garmin/ConnectIQ/Devices)
#   CIQ_DEVICES_CHECK_ONLY=1  skip token, clone and install; run only the
#                           manifest check against CIQ_DEVICES_DIR
set -euo pipefail

manifest="${MANIFEST:-manifest.xml}"
devices_dir="${CIQ_DEVICES_DIR:-$HOME/.Garmin/ConnectIQ/Devices}"
repo_url="https://git.kevinklaes.us/kevinklaes/connectiq-devices.git"

if [ "${CIQ_DEVICES_CHECK_ONLY:-}" != "1" ]; then
  if [ -z "${CIQ_DEVICES_TOKEN:-}" ]; then
    echo "::error::CIQ_DEVICES_TOKEN is not set; it must be a read token for kevinklaes/connectiq-devices"
    exit 1
  fi

  basic=$(printf 'ciq-devices-reader:%s' "$CIQ_DEVICES_TOKEN" | base64 | tr -d '\n')
  echo "::add-mask::$basic"

  work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/connectiq-devices.XXXXXX")
  staging="$devices_dir.new.$$"
  cleanup() { rm -rf "$work" "$staging"; }
  trap cleanup EXIT

  if ! GIT_CONFIG_COUNT=1 \
    GIT_CONFIG_KEY_0="http.https://git.kevinklaes.us/.extraheader" \
    GIT_CONFIG_VALUE_0="Authorization: Basic $basic" \
    GIT_TERMINAL_PROMPT=0 \
    git clone --depth 1 --quiet "$repo_url" "$work/repo"; then
    echo "::error::could not clone kevinklaes/connectiq-devices with CIQ_DEVICES_TOKEN (revoked or missing read access?)"
    exit 1
  fi
  unset basic

  if [ ! -d "$work/repo/Devices" ]; then
    echo "::error::kevinklaes/connectiq-devices has no Devices/ directory"
    exit 1
  fi

  mkdir -p "$(dirname "$devices_dir")"
  rm -rf "$staging"
  cp -R "$work/repo/Devices" "$staging"
  rm -rf "$devices_dir"
  mv "$staging" "$devices_dir"
  echo "Installed device definitions into $devices_dir"
fi

if [ ! -f "$manifest" ]; then
  echo "::error::manifest not found: $manifest"
  exit 1
fi

products=$(sed -n 's/.*<iq:product id="\([^"]*\)".*/\1/p' "$manifest")
if [ -z "$products" ]; then
  echo "::error::no <iq:product> entries found in $manifest"
  exit 1
fi

total=0
missing=()
while IFS= read -r id; do
  total=$((total + 1))
  if [ ! -d "$devices_dir/$id" ]; then
    missing+=("$id")
  fi
done <<< "$products"

if [ "${#missing[@]}" -gt 0 ]; then
  echo "::error::missing device definitions for ${#missing[@]} product(s): ${missing[*]} — add them to kevinklaes/connectiq-devices"
  exit 1
fi

echo "Device definitions present for all $total manifest products"

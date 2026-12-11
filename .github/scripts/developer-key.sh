#!/usr/bin/env bash
# Writes developer_key.der for monkeyc -y.
#
# With the GARMIN_DEVELOPER_KEY_BASE64 secret set (base64 of the same .der
# used for local builds, see docs/TESTING.md), builds are signed with the
# real key and the .iq artifact can be uploaded to the store. Without it,
# a release tag (refs/tags/*) fails here, before any build. Any other run
# (PR, main, manual dispatch) generates a throwaway key so CI still proves
# every device compiles; that artifact is named OrionSleep-iq-NOT-PUBLISHABLE
# and must never be uploaded to the store.
#
# Writes publishable=true|false to $GITHUB_OUTPUT when that is set, so the
# workflow can name the artifact and gate the release job.
set -euo pipefail

umask 077

publishable=false

if [ -n "${GARMIN_DEVELOPER_KEY_BASE64:-}" ]; then
  # printf is a shell builtin, so the secret never reaches a process argv.
  if ! printf '%s' "$GARMIN_DEVELOPER_KEY_BASE64" | base64 -d > developer_key.der; then
    rm -f developer_key.der
    echo "::error title=Bad signing key::GARMIN_DEVELOPER_KEY_BASE64 is not valid base64."
    exit 1
  fi
  publishable=true
else
  case "${GITHUB_REF:-}" in
    refs/tags/*)
      echo "::error title=Missing signing key::GARMIN_DEVELOPER_KEY_BASE64 is not set; a release tag must be signed with the real developer key."
      exit 1
      ;;
  esac
  echo "::warning title=Unsigned build::GARMIN_DEVELOPER_KEY_BASE64 is not set -- signing with a throwaway key. The artifact is named OrionSleep-iq-NOT-PUBLISHABLE; never upload it to the store."
  openssl genrsa -out developer_key.pem 4096 2>/dev/null
  openssl pkcs8 -topk8 -inform PEM -outform DER -in developer_key.pem -out developer_key.der -nocrypt
  rm -f developer_key.pem
fi

if [ ! -s developer_key.der ]; then
  rm -f developer_key.der
  echo "::error title=Bad signing key::developer_key.der is empty after decoding GARMIN_DEVELOPER_KEY_BASE64."
  exit 1
fi

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  echo "publishable=$publishable" >> "$GITHUB_OUTPUT"
fi
echo "developer_key.der written (publishable=$publishable)"

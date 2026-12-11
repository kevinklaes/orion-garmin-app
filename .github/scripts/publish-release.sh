#!/usr/bin/env bash
# Creates (or reuses) the Forgejo release for a v* tag and attaches the signed
# store package as OrionSleep-<tag>.iq, replacing any asset of that name, so a
# re-run leaves exactly one.
#
# Usage: publish-release.sh <path-to-.iq>
# Env:   TAG           the pushed tag (github.ref_name)
#        API_URL       the forge API root (github.api_url; <server>/api/v1 on Forgejo)
#        REPOSITORY    owner/repo (github.repository)
#        RELEASE_TOKEN the job token (needs contents: write)
#
# Uses curl and jq only. The token reaches curl through a config on stdin,
# never argv.
set -euo pipefail

iq_path="${1:?usage: publish-release.sh <path-to-.iq>}"
: "${TAG:?TAG must be set}"
: "${API_URL:?API_URL must be set}"
: "${REPOSITORY:?REPOSITORY must be set}"
: "${RELEASE_TOKEN:?RELEASE_TOKEN must be set}"

if ! [[ "$TAG" =~ ^v[0-9A-Za-z._-]+$ ]]; then
  echo "::error::tag '$TAG' is not a release tag (expected v<x.y.z>)"
  exit 1
fi
if [ ! -s "$iq_path" ]; then
  echo "::error::store package not found or empty: $iq_path"
  exit 1
fi

asset_name="OrionSleep-$TAG.iq"
repo_api="$API_URL/repos/$REPOSITORY"

body_file=$(mktemp)
trap 'rm -f "$body_file"' EXIT

# api <expected-codes> <curl args...>: runs one request, leaves the response
# body in $body_file and the status in $status. Fails unless the status is
# one of the space-separated expected codes.
status=""
api() {
  local expected="$1"
  shift
  status=$(printf 'header = "Authorization: token %s"\n' "$RELEASE_TOKEN" |
    curl --config - -sS -o "$body_file" -w '%{http_code}' "$@")
  case " $expected " in
    *" $status "*) ;;
    *)
      echo "::error::unexpected HTTP $status from ${*: -1}"
      head -c 500 "$body_file" >&2 || true
      echo >&2
      exit 1
      ;;
  esac
}

api "200 404" "$repo_api/releases/tags/$TAG"
if [ "$status" = "200" ]; then
  release_id=$(jq -r '.id' "$body_file")
  echo "Reusing release $TAG (id $release_id)"
else
  payload=$(jq -n --arg tag "$TAG" '{
    tag_name: $tag,
    name: $tag,
    body: ("Signed Connect IQ store package for " + $tag + ". Upload OrionSleep-" + $tag + ".iq at the Garmin developer site."),
    draft: false,
    prerelease: ($tag | contains("-"))
  }')
  api "201" -X POST -H "Content-Type: application/json" --data "$payload" "$repo_api/releases"
  release_id=$(jq -r '.id' "$body_file")
  echo "Created release $TAG (id $release_id)"
fi
release_url=$(jq -r '.html_url' "$body_file")

if ! [[ "$release_id" =~ ^[0-9]+$ ]]; then
  echo "::error::release response has no numeric id"
  exit 1
fi

api "200" "$repo_api/releases/$release_id/assets"
old_ids=$(jq -r --arg n "$asset_name" '.[] | select(.name == $n) | .id' "$body_file")
for aid in $old_ids; do
  api "204" -X DELETE "$repo_api/releases/$release_id/assets/$aid"
  echo "Deleted existing asset $asset_name (id $aid)"
done

api "201" -X POST -F "attachment=@$iq_path;type=application/octet-stream" \
  "$repo_api/releases/$release_id/assets?name=$asset_name"
download_url=$(jq -r '.browser_download_url' "$body_file")

echo "Release: $release_url"
echo "Asset:   $download_url"

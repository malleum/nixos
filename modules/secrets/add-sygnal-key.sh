#!/usr/bin/env bash
# Store the Firebase service-account key for Sygnal (services/sygnal.nix) in
# modules/secrets/sygnal.yaml, encrypted to the recipients in .sops.yaml.
#
#   modules/secrets/add-sygnal-key.sh ~/Downloads/<project>-firebase-adminsdk-<id>.json
#   <something that prints the key> | modules/secrets/add-sygnal-key.sh -
#
# The key goes from the file (or stdin) through pipes straight into sops: no
# unencrypted copy is written, and nothing of it is printed. A downloaded file
# is shredded afterwards. Run it again to replace the key.
#
# Encrypting needs only the public age keys, so this works on any host. Then
# `nh os switch` on minimus (or deploy it from here).
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <service-account.json | ->" >&2
  exit 2
fi
src=$1

cd "$(dirname "$0")/../.."
out=modules/secrets/sygnal.yaml

run() {
  if command -v "$1" >/dev/null; then
    "$@"
  else
    nix run "nixpkgs#$1" -- "${@:2}"
  fi
}

if [[ $src == - ]]; then
  key=$(cat)
else
  key=$(<"$src")
fi

# A Firebase Admin SDK key, not google-services.json (the app's config file,
# which has no private key).
if ! printf '%s' "$key" | run jq -e '
  .type == "service_account"
  and (.project_id | type == "string")
  and (.private_key | type == "string")
' >/dev/null 2>&1; then
  echo "That isn't a Firebase service-account key (Project settings > Service accounts > Generate new private key)." >&2
  exit 1
fi

project=$(printf '%s' "$key" | run jq -r .project_id)

tmp=$(mktemp "$out.XXXXXX")
trap 'rm -f "$tmp"' EXIT
printf '%s' "$key" |
  run jq -Rs '{fcm_service_account: .}' |
  run sops encrypt --input-type json --output-type yaml \
    --filename-override "$out" /dev/stdin >"$tmp"
mv "$tmp" "$out"
trap - EXIT
unset key

# Flakes only see files git knows about.
git add "$out"

echo "Wrote $out (Firebase project $project)."

if [[ $src != - ]]; then
  shred -u "$src" 2>/dev/null || rm -f "$src"
  echo "Shredded $src."
fi

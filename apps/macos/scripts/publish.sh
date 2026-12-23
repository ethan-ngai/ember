#!/bin/bash
# Makes a draft from scripts/release.sh public and updates the Homebrew cask. Installed copies see the new version
# from then on. Safe to repeat if it fails halfway.
#
#   scripts/publish.sh 1.1
#
# TAP_DIR: a checkout of ethan-ngai/homebrew-tap that can push. Cloned with gh if not set.
set -euo pipefail
cd "$(dirname "$0")"

fail() { echo "error: $1" >&2; exit 1; }

version=${1:?usage: scripts/publish.sh <version>}
repository=ethan-ngai/ember
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

[[ $(gh repo view $repository --json visibility --jq .visibility) == PUBLIC ]] \
  || fail "$repository is private, so nobody could download the release"
# Of the uploaded file, not a local build, which would have another checksum.
gh release download "v$version" --repo $repository --pattern Ember.dmg --pattern appcast.xml --dir "$work"
[[ -s $work/appcast.xml ]] || fail "the release has no update feed"
sha256=$(shasum -a 256 "$work/Ember.dmg" | cut -d ' ' -f 1)

tap=${TAP_DIR:-$work/tap}
[[ -n ${TAP_DIR:-} ]] || gh repo clone ethan-ngai/homebrew-tap "$tap" -- --quiet

gh release edit "v$version" --repo $repository --draft=false --latest

mkdir -p "$tap/Casks"
sed -e "s/@VERSION@/$version/" -e "s/@SHA256@/$sha256/" ember.rb > "$tap/Casks/ember.rb"
git -C "$tap" add Casks/ember.rb
git -C "$tap" diff --cached --quiet || git -C "$tap" commit --quiet -m "ember $version"
git -C "$tap" push --quiet origin HEAD
echo "Published Ember $version"

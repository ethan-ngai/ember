#!/bin/zsh
# Builds Ember.dmg and the update feed in build/release. The version is MARKETING_VERSION in the project, and its
# section in CHANGELOG.md becomes the release notes. .github/workflows/release.yml runs this for every version tag.
#
#   scripts/release.sh --dry-run   ad hoc signed and not notarized, so macOS blocks it on other Macs
#   scripts/release.sh             signed with Developer ID and notarized
#   scripts/release.sh --draft     the same, then a draft release on GitHub for scripts/publish.sh
#
# Needs a "Developer ID Application" certificate in the keychain, and notarization credentials saved with:
#   xcrun notarytool store-credentials ember
# Updates are signed with the key "ember" in the login keychain. Without it, installed copies can never update again.
set -euo pipefail
script=${0:A}
cd "${script:h}/.."

mode=${1:-build}
[[ $mode == (build|--dry-run|--draft) ]] || { sed -n '2,11p' "$script"; exit 2 }

fail() { print -u2 "error: $1"; exit 1 }

repository=ethan-ngai/ember
out=$PWD/build/release
app=$out/Ember.app
archive=$out/Ember.xcarchive
dmg=$out/Ember.dmg
packages=$PWD/build/packages
sparkle=$packages/artifacts/sparkle/Sparkle/bin
version=$(xcodebuild -project ember.xcodeproj -target ember -configuration Release -showBuildSettings 2>/dev/null \
  | awk '$1 == "MARKETING_VERSION" { print $3 }')
[[ -n $version ]] || fail "no MARKETING_VERSION in the project"
notes=$(awk -v heading="## $version" '/^## / { found = $0 == heading; next } found' ../../CHANGELOG.md)
[[ $notes == *[![:space:]]* ]] || fail "CHANGELOG.md has no notes under \"## $version\""
# Has to grow with every release, and does.
build=$(git rev-list --count HEAD)

if [[ $mode == --draft ]]; then
  [[ -z $(git status --porcelain) ]] || fail "commit or stash your changes first"
  git fetch --quiet origin main
  git merge-base --is-ancestor HEAD FETCH_HEAD || fail "HEAD is not on the main branch of GitHub"
  [[ ${GITHUB_REF_NAME:-v$version} == "v$version" ]] || fail "the tag is $GITHUB_REF_NAME, but the project says $version"
  if gh release view "v$version" --repo $repository >/dev/null 2>&1; then
    fail "v$version already has a release; delete it if it is a draft, or raise MARKETING_VERSION"
  fi
fi

if [[ $mode == --dry-run ]]; then
  identity=-
  # The hardened runtime only loads Sparkle if both have the same team, and ad hoc signatures have none.
  signing=()
else
  identity=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)
  [[ -n $identity ]] || fail "no Developer ID Application certificate; needs the paid Apple Developer Program"
  xcrun notarytool history --keychain-profile ember >/dev/null \
    || fail "no notarization credentials; run: xcrun notarytool store-credentials ember"
  signing=(--options runtime --timestamp)
fi

xcodebuild -resolvePackageDependencies -quiet -project ember.xcodeproj -scheme ember -clonedSourcePackagesDirPath "$packages"
has_update_key=true
if [[ $("$sparkle/generate_keys" --account ember -p) != $(plutil -extract SUPublicEDKey raw ember/Info.plist) ]]; then
  [[ $mode == --dry-run ]] || fail "the update key in the keychain is missing or not the one in Info.plist"
  has_update_key=false
fi

rm -rf "$out"
mkdir -p "$out"

xcodebuild test -quiet -project ember.xcodeproj -scheme ember -destination 'platform=macOS' -only-testing:emberTests \
  -clonedSourcePackagesDirPath "$packages" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
xcodebuild archive -quiet -project ember.xcodeproj -scheme ember -destination 'generic/platform=macOS' \
  -clonedSourcePackagesDirPath "$packages" -archivePath "$archive" CURRENT_PROJECT_VERSION="$build" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
ditto "$archive/Products/Applications/Ember.app" "$app"
# Makes crash reports of this version readable.
ditto -c -k --keepParent "$archive/dSYMs/Ember.app.dSYM" "$out/Ember.dSYM.zip"
# Its license has to come with every copy. Before signing, which covers the resources.
cp "$packages/checkouts/Sparkle/LICENSE" "$app/Contents/Resources/Sparkle License.txt"

# Xcode leaves the programs inside Sparkle as they came, which Apple would not notarize. Inside out, as each
# signature covers the ones within.
framework=$app/Contents/Frameworks/Sparkle.framework
# Only sandboxed apps need these.
rm -r "$framework/XPCServices" "$framework/Versions/B/XPCServices"
for code in "$framework/Versions/B/Autoupdate" "$framework/Versions/B/Updater.app" "$framework" "$app"; do
  codesign --force --sign "$identity" $signing "$code"
done
codesign --verify --strict --deep "$app"

notarize() {
  # Exits with 0 even if Apple rejects it.
  local result=$(xcrun notarytool submit "$1" --keychain-profile ember --wait --output-format json)
  [[ $(plutil -extract status raw -o - - <<<"$result") == Accepted ]] && return
  xcrun notarytool log "$(plutil -extract id raw -o - - <<<"$result")" --keychain-profile ember >&2 || true
  fail "Apple did not notarize ${1:t}"
}

if [[ $mode != --dry-run ]]; then
  # The app gets a ticket of its own, so that it also opens offline once it has been copied out of the image.
  ditto -c -k --keepParent "$app" "$out/Ember.zip"
  notarize "$out/Ember.zip"
  rm "$out/Ember.zip"
  xcrun stapler staple -q "$app"
fi

mkdir "$out/layout"
/usr/bin/python3 -m venv "$out/layout/python"
"$out/layout/python/bin/pip" install --quiet --disable-pip-version-check --require-hashes --only-binary :all: \
  -r scripts/dmg/requirements.txt
swift scripts/dmg/background.swift "$out/layout/background.tiff"
"$out/layout/python/bin/dmgbuild" -s scripts/dmg/settings.py -D app="$app" -D background="$out/layout/background.tiff" \
  Ember "$dmg" >/dev/null
rm -r "$out/layout"

if [[ $mode != --dry-run ]]; then
  codesign --sign "$identity" --timestamp "$dmg"
  notarize "$dmg"
  xcrun stapler staple -q "$dmg"
  spctl --assess --type execute "$app"
  spctl --assess --type open --context context:primary-signature "$dmg"
fi

if $has_update_key; then
  # It takes every archive in the folder, so give it one with just this release.
  mkdir "$out/feed"
  ln "$dmg" "$out/feed/Ember.dmg"
  # Belongs to the archive because of its name.
  print -r -- "$notes" > "$out/feed/Ember.md"
  # Exported by the tool that owns the keychain item. generate_appcast would make macOS ask for access, which
  # nobody can answer on a runner.
  secrets=$(mktemp -d)
  trap 'rm -rf "$secrets"' EXIT
  "$sparkle/generate_keys" --account ember -x "$secrets/key" >/dev/null
  "$sparkle/generate_appcast" --ed-key-file "$secrets/key" --maximum-deltas 0 --embed-release-notes -o "$out/appcast.xml" \
    --download-url-prefix "https://github.com/$repository/releases/download/v$version/" \
    --link "https://github.com/$repository" --full-release-notes-url "https://github.com/$repository/releases" \
    "$out/feed"
  rm -r "$out/feed"
  rm -r "$secrets"
  grep -q 'sparkle:edSignature' "$out/appcast.xml" || fail "the update feed is not signed"
else
  print "Skipped the update feed: no update key"
fi

print "Built Ember $version ($build): $dmg"

if [[ $mode == --draft ]]; then
  gh release create "v$version" "$dmg" "$out/appcast.xml" "$out/Ember.dSYM.zip" --draft --repo $repository \
    --target "$(git rev-parse HEAD)" --title "Ember $version" --notes "$notes"
fi

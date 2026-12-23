#!/bin/zsh
# Builds Ember.dmg, the update feed and the Homebrew cask in build/release. The version is MARKETING_VERSION in
# the project.
#
#   scripts/release.sh --dry-run   ad hoc signed and not notarized, so macOS blocks it on other Macs
#   scripts/release.sh             signed with Developer ID and notarized
#   scripts/release.sh --publish   the same, then a GitHub release and the cask in ethan-ngai/homebrew-tap
#
# Needs a "Developer ID Application" certificate in the keychain, and notarization credentials saved with:
#   xcrun notarytool store-credentials ember
# Updates are signed with the key "ember" in the login keychain. Without it, installed copies can never update again.
set -euo pipefail
script=${0:A}
cd "${script:h}/.."

mode=${1:-build}
[[ $mode == (build|--dry-run|--publish) ]] || { sed -n '2,11p' "$script"; exit 2 }

fail() { print -u2 "error: $1"; exit 1 }

repository=ethan-ngai/ember
tap=ethan-ngai/homebrew-tap
out=$PWD/build/release
app=$out/Ember.app
dmg=$out/Ember.dmg
packages=$PWD/build/packages
sparkle=$packages/artifacts/sparkle/Sparkle/bin
version=$(xcodebuild -project ember.xcodeproj -target ember -configuration Release -showBuildSettings 2>/dev/null \
  | awk '$1 == "MARKETING_VERSION" { print $3 }')
[[ -n $version ]] || fail "no MARKETING_VERSION in the project"
# Has to grow with every release, and does.
build=$(git rev-list --count HEAD)

if [[ $mode == --publish ]]; then
  [[ -z $(git status --porcelain) ]] || fail "commit or stash your changes first"
  git fetch --quiet origin main
  [[ $(git rev-parse HEAD) == $(git rev-parse origin/main) ]] || fail "HEAD is not origin/main; push first"
  [[ $(gh repo view $repository --json visibility --jq .visibility) == PUBLIC ]] \
    || fail "$repository is private, so nobody could download the release"
  gh repo view $tap >/dev/null || fail "$tap does not exist"
  if gh release view "v$version" --repo $repository >/dev/null 2>&1; then
    fail "v$version is already released; raise MARKETING_VERSION"
  fi
fi

if [[ $mode == --dry-run ]]; then
  identity=-
  # The hardened runtime only loads Sparkle if both have the same team, and ad hoc signatures have none.
  signing=()
  archive=$out/Ember.xcarchive
else
  identity=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)
  [[ -n $identity ]] || fail "no Developer ID Application certificate; needs the paid Apple Developer Program"
  xcrun notarytool history --keychain-profile ember >/dev/null \
    || fail "no notarization credentials; run: xcrun notarytool store-credentials ember"
  signing=(--options runtime --timestamp)
  # Where Xcode's Organizer looks. Keep it: its dSYM is what makes crash reports of this version readable.
  archive="$HOME/Library/Developer/Xcode/Archives/$(date +%F)/Ember $version ($build).xcarchive"
fi

xcodebuild -resolvePackageDependencies -quiet -project ember.xcodeproj -scheme ember -clonedSourcePackagesDirPath "$packages"
if [[ $("$sparkle/generate_keys" --account ember -p) != $(plutil -extract SUPublicEDKey raw ember/Info.plist) ]]; then
  fail "the update key in the keychain is missing or not the one in Info.plist"
fi

rm -rf "$out"
mkdir -p "$out"

xcodebuild test -quiet -project ember.xcodeproj -scheme ember -destination 'platform=macOS' -only-testing:emberTests \
  -clonedSourcePackagesDirPath "$packages"
xcodebuild archive -quiet -project ember.xcodeproj -scheme ember -destination 'generic/platform=macOS' \
  -clonedSourcePackagesDirPath "$packages" -archivePath "$archive" CURRENT_PROJECT_VERSION="$build" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
ditto "$archive/Products/Applications/Ember.app" "$app"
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

mkdir "$out/image"
ditto "$app" "$out/image/Ember.app"
ln -s /Applications "$out/image/Applications"
hdiutil create -quiet -volname Ember -srcfolder "$out/image" -fs HFS+ -format ULFO "$dmg"
rm -r "$out/image"

if [[ $mode != --dry-run ]]; then
  codesign --sign "$identity" --timestamp "$dmg"
  notarize "$dmg"
  xcrun stapler staple -q "$dmg"
  spctl --assess --type execute "$app"
  spctl --assess --type open --context context:primary-signature "$dmg"
fi

sha256=$(shasum -a 256 "$dmg" | cut -d ' ' -f 1)
sed -e "s/@VERSION@/$version/" -e "s/@SHA256@/$sha256/" scripts/ember.rb > "$out/ember.rb"
# It takes every archive in the folder, so give it one with just this release.
mkdir "$out/feed"
ln "$dmg" "$out/feed/Ember.dmg"
"$sparkle/generate_appcast" --account ember --maximum-deltas 0 -o "$out/appcast.xml" \
  --download-url-prefix "https://github.com/$repository/releases/download/v$version/" \
  --link "https://github.com/$repository" --full-release-notes-url "https://github.com/$repository/releases" \
  "$out/feed"
rm -r "$out/feed"
grep -q 'sparkle:edSignature' "$out/appcast.xml" || fail "the update feed is not signed"

print "Built Ember $version ($build): $dmg"

if [[ $mode == --publish ]]; then
  gh release create "v$version" "$dmg" "$out/appcast.xml" --repo $repository --target "$(git rev-parse HEAD)" \
    --title "Ember $version" --generate-notes
  gh repo clone $tap "$out/tap" -- --quiet
  mkdir -p "$out/tap/Casks"
  cp "$out/ember.rb" "$out/tap/Casks/ember.rb"
  git -C "$out/tap" add Casks/ember.rb
  git -C "$out/tap" commit --quiet -m "ember $version"
  git -C "$out/tap" push --quiet origin HEAD
  print "Published: brew install --cask ethan-ngai/tap/ember"
fi

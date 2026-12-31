#!/bin/bash
# Builds the title font and Film.app, from the app's own sources, minus its entry point. Needs one earlier Xcode build, for Sparkle.
set -e
cd "$(dirname "$0")"; app=../../../apps/macos; out=../footage/Film.app/Contents
mkdir -p $out/MacOS $out/Resources $out/Frameworks
sparkle=$(ls -td ~/Library/Developer/Xcode/DerivedData/ember-*/Build/Products/*/Sparkle.framework | head -1)
[ -d $out/Frameworks/Sparkle.framework ] || cp -R "$sparkle" $out/Frameworks/
cp /Applications/Ember.app/Contents/Resources/Assets.car $out/Resources/
cp /Applications/Ember.app/Contents/Info.plist $out/Info.plist
plutil -replace CFBundleExecutable -string Film $out/Info.plist
plutil -replace CFBundleIdentifier -string com.ember.film $out/Info.plist
work=$(mktemp -d); trap 'rm -r "$work"' EXIT
find $app/ember -name '*.swift' ! -name EmberApp.swift -exec cp {} "$work" \;
# Everything is the app's own code, but for this: its animations can run slowly, to be filmed frame by frame; readings of
# the light are not waited for; the slider and the curve can be drawn as under the pointer.
change() { grep -qF -- "$2" "$work/$1" || { echo "$1 has no: $2"; exit 1; }; from="$2" to="$3" perl -pi -e 's/\Q$ENV{from}\E/$ENV{to}/g' "$work/$1"; }
change Theme.swift 'static let touch = Animation.snappy(duration: 0.15)' 'static var touch: Animation { .snappy(duration: 0.15 * filmSlowness) }'
change Theme.swift 'static let level = Animation.snappy(duration: 0.25)' 'static var level: Animation { .snappy(duration: 0.25 * filmSlowness) }'
change Theme.swift 'static let follow = Animation.interactiveSpring(response: 0.12, dampingFraction: 0.9)' 'static var follow: Animation { .interactiveSpring(response: 0.12 * filmSlowness, dampingFraction: 0.9) }'
change CurveEditor.swift 'by: 0.5' 'by: 0.02'
change BrightnessEditor.swift 'by: 0.5' 'by: 0.02'
change LevelSlider.swift 'isHovered = false' 'isHovered = filmPointer != nil'
change LevelSlider.swift 'pointer = 0.0' 'pointer = filmPointer ?? 0'
change CurveEditor.swift '@State private var hovered: Target?' 'private var hovered: Target? { get { filmStop.map(Target.stop) } nonmutating set {} }'
change CurveEditor.swift 'isGrabbed = isDragging && grabbed?.stop == stop' 'isGrabbed = filmGrabs && hovered == .stop(stop)'
# Materials do not draw into a bitmap.
change CurveEditor.swift '.regularMaterial' 'Color(white: 0.21)'
printf 'var filmSlowness = 0.001\nvar filmPointer: Double?\nvar filmStop: Int?\nvar filmGrabs = false\n' > "$work/Film.swift"
swiftc -O -swift-version 6 -default-isolation MainActor -enable-upcoming-feature MemberImportVisibility \
  -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferIsolatedConformances -target arm64-apple-macos26.0 \
  -F $out/Frameworks -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  ${MAIN:-main.swift} "$work"/*.swift -o $out/MacOS/Film
codesign -f -s - ../footage/Film.app 2>/dev/null
mkdir -p ../footage/ui ../footage/fonts
[ -f ../footage/fonts/figtree-560.ttf ] || uv run --with 'fonttools[woff]' python - ../../../apps/marketing/node_modules/@fontsource-variable/figtree/files/figtree-latin-wght-normal.woff2 ../footage/fonts/figtree-560.ttf <<'PY'
import sys
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
font = instantiateVariableFont(TTFont(sys.argv[1]), {"wght": 560})
font.flavor = None
for name in font["name"].names:
    if name.nameID in (1, 3, 4, 6, 16): name.string = "FilmFigtree"
font.save(sys.argv[2])
PY

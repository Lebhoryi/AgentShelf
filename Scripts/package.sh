#!/bin/bash
# Build one Apple silicon app and a distributable archive. No Xcode project or signing account required.
set -euo pipefail
cd "$(dirname "$0")/.."
# Refresh repository-backed official Agent icons when GitHub is reachable.
# The updater is best-effort and keeps bundled artwork available offline.
if command -v python3 >/dev/null 2>&1; then
    python3 Scripts/update-agent-icons.py || echo "Icon refresh skipped; using bundled artwork." >&2
fi
export MACOSX_DEPLOYMENT_TARGET=14.0
name=AgentShelf
archive="$name-macOS-arm64.zip"
build=(xcrun swift build -c release --arch arm64)
"${build[@]}" --product "$name"
bin=$("${build[@]}" --show-bin-path)
stage=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
app="$stage/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" dist
plutil -lint Resources/Info.plist
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
install -m 755 "$bin/$name" "$app/Contents/MacOS/$name"
mkdir -p "$app/Contents/Resources/AgentIcons"
for icon in Resources/AgentIcons/*.png; do
    [[ -f "$icon" ]] || continue
    install -m 644 "$icon" "$app/Contents/Resources/AgentIcons/$(basename "$icon")"
done
xcrun swift Scripts/Icon.swift "$stage/$name.iconset"
iconutil --convert icns "$stage/$name.iconset" --output "$app/Contents/Resources/$name.icns"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
ditto -c -k --keepParent --norsrc "$app" "$stage/$archive"
unzip -tq "$stage/$archive"

# Capture the exact running copy before moving the old bundle to the backup directory.
executable="$(pwd -P)/dist/$name.app/Contents/MacOS/$name"
running_pid=$(ps -axww -o pid=,comm= | awk -v path="$executable" '{
    pid=$1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == path) print pid
}')

# Preserve any previous output in the build directory. Leave installed apps untouched.
for artifact in "$name.app" "$archive"; do
    if [[ -e "dist/$artifact" || -L "dist/$artifact" ]]; then
        mv "dist/$artifact" "$stage/previous-$artifact"
    fi
    mv "$stage/$artifact" "dist/$artifact"
done
printf 'Built %s\n      %s\n' "$PWD/dist/$name.app" "$PWD/dist/$archive"
if [[ "$running_pid" =~ ^[0-9]+$ ]]; then
    xcrun swift Scripts/Relaunch.swift "$executable" "$running_pid"
fi

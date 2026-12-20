#!/bin/bash
# Refresh AgentShelf's vendored agent artwork from upstream official sources.
# Run from any directory. Packaged apps remain fully offline after this step.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
icons="$root/Resources/AgentIcons"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$icons"

fetch_github_asset() {
    local repo="$1" path="$2" ref="$3" output="$4"
    local url="https://api.github.com/repos/$repo/contents/$path?ref=$ref"
    /usr/bin/curl --http1.1 -4 --retry 3 --retry-delay 1 --connect-timeout 20 --max-time 90 \
        -A 'AgentShelf icon updater' -fsSL "$url" -o "$tmp/asset.json"
    /usr/bin/python3 - "$tmp/asset.json" "$tmp/$output" <<'PY'
import base64, json, pathlib, sys
metadata = json.loads(pathlib.Path(sys.argv[1]).read_text())
if metadata.get("type") != "file" or not metadata.get("content"):
    raise SystemExit(f"GitHub did not return file content for {metadata.get('path')}")
pathlib.Path(sys.argv[2]).write_bytes(base64.b64decode(metadata["content"]))
PY
}

rasterize_svg() {
    local input="$1" output="$2"
    /usr/bin/qlmanage -t -s 1024 -o "$tmp" "$input" >/dev/null 2>&1
    local generated="$tmp/$(basename "$input").png"
    test -s "$generated"
    /usr/bin/sips -s format png "$generated" --out "$output" >/dev/null
}

# Hermes Agent's own desktop icon artwork.
fetch_github_asset 'NousResearch/hermes-agent' 'apps/desktop/assets/icon-dark.png' 'main' 'Hermes-upstream.png'
/usr/bin/sips -s format png "$tmp/Hermes-upstream.png" --out "$icons/Hermes.png" >/dev/null

# DeepSeek Harness's app icon, maintained in the official web app public assets.
fetch_github_asset 'deepseek-ai/deepseek-harness' 'apps/web/public/icon-512.png' 'master' 'DeepSeek-upstream.png'
/usr/bin/sips -s format png "$tmp/DeepSeek-upstream.png" --out "$icons/DeepSeek.png" >/dev/null

# Pi's official README in earendil-works/pi points to this logo asset.
/usr/bin/curl --http1.1 -4 --retry 3 --retry-delay 1 --connect-timeout 20 --max-time 90 \
    -A 'AgentShelf icon updater' -fsSL 'https://pi.dev/logo-auto.svg' -o "$tmp/Pi.svg"
rasterize_svg "$tmp/Pi.svg" "$icons/Pi.png"

# Codex and Antigravity currently have no equivalent official brand assets in
# their public GitHub source repositories. Keep their existing official icons.
for name in Codex Antigravity; do
    test -s "$icons/$name.png" || { echo "Missing retained official icon: $name.png" >&2; exit 1; }
done

for name in Codex Hermes Pi DeepSeek Antigravity; do
    test -s "$icons/$name.png" || { echo "Missing icon: $name.png" >&2; exit 1; }
done
printf 'Refreshed official Hermes, Pi, and DeepSeek icons in %s\n' "$icons"
printf 'Codex and Antigravity icons were retained from their official app/site sources.\n'

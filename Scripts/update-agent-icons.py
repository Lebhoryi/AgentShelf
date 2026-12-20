#!/usr/bin/env python3
"""Refresh AgentShelf's bundled icons from upstream GitHub project assets.

Only upstream assets with an explicit official-product path are selected. Assets
without a suitable repository icon (currently Codex and Antigravity CLI) keep the
separately sourced official vendor artwork already bundled in Resources/AgentIcons.
"""
from __future__ import annotations

import json
import os
import pathlib
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEST = ROOT / "Resources" / "AgentIcons"
USER_AGENT = "AgentShelf-icon-updater/1.0"

# Ordered exact path candidates within the upstream repository trees.
UPSTREAM = {
    "Hermes": ("NousResearch/hermes-agent", ["apps/desktop/assets/icon-dark.png", "apps/desktop/assets/icon.png"]),
    "Pi": ("earendil-works/pi", ["apps/p4-mac/App/AppIcon.icon/Assets/pi-logo.svg", "apps/p4-mac/PiKit/Sources/Resources/Assets.xcassets/pi.logo.symbolset/pi.logo.svg"]),
    "DeepSeek": ("deepseek-ai/deepseek-harness", ["apps/desktop/resources/icon-macos.png", "apps/desktop/resources/icon-macos.svg"]),
    "Codex": ("openai/codex", []),
    "Antigravity": ("google-antigravity/antigravity-cli", []),
}


def get_json(url: str) -> dict:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "application/vnd.github+json"})
    with urllib.request.urlopen(request, timeout=15) as response:
        return json.load(response)


def download(url: str, target: pathlib.Path) -> None:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=25) as response:
        target.write_bytes(response.read())


def is_image(path: pathlib.Path) -> bool:
    try:
        result = subprocess.run(["sips", "-g", "format", str(path)], capture_output=True, text=True, check=True)
        return "format:" in result.stdout
    except (OSError, subprocess.CalledProcessError):
        return False


def main() -> int:
    DEST.mkdir(parents=True, exist_ok=True)
    print("检查上游 GitHub 仓库中的官方图标…")
    failures = []
    for name, (repo, preferred_paths) in UPSTREAM.items():
        if not preferred_paths:
            print(f"  {name}: 仓库没有可用的独立图标路径，保留现有官方资源")
            continue
        try:
            metadata = get_json(f"https://api.github.com/repos/{repo}")
            branch = metadata["default_branch"]
            tree = get_json(f"https://api.github.com/repos/{repo}/git/trees/{branch}?recursive=1")
            available = {item["path"] for item in tree.get("tree", []) if item.get("type") == "blob"}
            source = next((path for path in preferred_paths if path in available), None)
            if source is None:
                print(f"  {name}: 未找到预期官方图标，保留现有资源")
                continue
            raw_url = f"https://raw.githubusercontent.com/{repo}/{branch}/{source}"
            with tempfile.TemporaryDirectory(prefix="agentshelf-icon-") as temporary:
                temp = pathlib.Path(temporary) / pathlib.Path(source).name
                download(raw_url, temp)
                final = DEST / f"{name}.png"
                if source.lower().endswith(".svg"):
                    converted = pathlib.Path(temporary) / f"{name}.png"
                    subprocess.run(["sips", "-s", "format", "png", str(temp), "--out", str(converted)], capture_output=True, check=True)
                    if not is_image(converted):
                        raise RuntimeError("SVG 转 PNG 校验失败")
                    final.write_bytes(converted.read_bytes())
                else:
                    if not is_image(temp):
                        raise RuntimeError("下载内容不是可识别图片")
                    final.write_bytes(temp.read_bytes())
            print(f"  {name}: 已更新自 github.com/{repo}/{source}")
        except (urllib.error.URLError, urllib.error.HTTPError, KeyError, OSError, subprocess.CalledProcessError, RuntimeError) as error:
            failures.append(f"{name} ({error})")
            print(f"  {name}: 更新失败，保留或使用已缓存资源")
    if failures:
        print("部分 GitHub 图标不可访问，打包继续使用现有资源。", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

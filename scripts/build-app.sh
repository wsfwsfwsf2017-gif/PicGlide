#!/bin/bash
set -euo pipefail
task_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$task_root"
# Keep local updates on the same identity. Public packages are built independently.
task_signing=(-)
task_pin="$HOME/Library/Application Support/PicGlide/signing-identity"
case "${1:-}" in
    --distribution) ;;
    "")
        if [[ -e "$task_pin" || -L "$task_pin" ]]; then
            task_fingerprint="$(cat "$task_pin")"
            if [[ ! "$task_fingerprint" =~ ^[[:xdigit:]]{40}$ ]]; then
                echo "本机签名证书指纹无效：$task_pin" >&2
                exit 1
            fi
            task_requirement="identifier \"local.picglide.app\" and certificate leaf = H\"$task_fingerprint\""
            task_signing=("$task_fingerprint" --requirements "=designated => $task_requirement")
        fi
        if codesign -dvv /Applications/PicGlide.app 2>&1 | grep '^Authority=' >/dev/null; then
            if [[ "${task_signing[0]}" == "-" ]] || ! codesign --verify -R "=$task_requirement" /Applications/PicGlide.app; then
                echo "本机签名配置与已安装应用不一致，请检查证书指纹。" >&2
                exit 1
            fi
        fi ;;
    *) echo "用法：$0 [--distribution]" >&2; exit 2 ;;
esac
swift build -c release --arch arm64 --product PicGlide
task_bin="$(swift build -c release --arch arm64 --show-bin-path)"
mkdir -p "$task_root/build"
task_staging="$(mktemp -d "$task_root/build/.PicGlide.XXXXXX")"
trap 'rm -rf "$task_staging"' EXIT
task_app="$task_staging/PicGlide.app"
task_output="$task_root/build/PicGlide.app"
mkdir -p "$task_app/Contents/MacOS" "$task_app/Contents/Resources"
install -m 755 "$task_bin/PicGlide" "$task_app/Contents/MacOS/PicGlide"
install -m 644 Resources/Info.plist "$task_app/Contents/Info.plist"
install -m 644 LICENSE "$task_app/Contents/Resources/PicGlide-LICENSE.txt"
install -m 644 docs/agent.md "$task_app/Contents/Resources/Agent使用说明.md"
task_iconset="$task_root/.build/PicGlide.iconset"
swift scripts/make-icon.swift "$task_iconset"
iconutil -c icns "$task_iconset" -o "$task_app/Contents/Resources/PicGlide.icns"
install -m 644 .build/checkouts/libwebp-Xcode/LICENSE "$task_app/Contents/Resources/libwebp-LICENSE.txt"
if [ -f .build/checkouts/libwebp-Xcode/libwebp/COPYING ]; then
    install -m 644 .build/checkouts/libwebp-Xcode/libwebp/COPYING "$task_app/Contents/Resources/libwebp-COPYING.txt"
fi
plutil -lint "$task_app/Contents/Info.plist"
codesign --force --sign "${task_signing[@]}" "$task_app"
codesign --verify --strict "$task_app"
if [ -e "$task_output" ]; then
    mv "$task_output" "$task_staging/previous.app"
fi
if ! mv "$task_app" "$task_output"; then
    if [ -e "$task_staging/previous.app" ]; then
        mv "$task_staging/previous.app" "$task_output"
    fi
    exit 1
fi
printf '%s\n' "Built: $task_output"
du -sh "$task_output"

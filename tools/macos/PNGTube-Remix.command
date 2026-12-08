#!/bin/sh
# One-shot launcher for the macOS build.
#
# The app ships unsigned or with a broken ad-hoc signature (exported off-macOS,
# and Godot rewrites bundle contents afterwards), so:
#   - Gatekeeper answers a plain double-click with "damaged, move to Trash";
#   - arm64 refuses to exec a Mach-O that has no valid signature at all.
# This script fixes both, then runs the binary directly -- bypassing
# LaunchServices (and therefore App Translocation, which would leave the
# bundle read-only and break the settings file).
#
#  1. restores the UNIX exec bits (a zip repacked by a Windows tool or an
#     unarchiver that ignores POSIX modes leaves everything at 644),
#  2. clears the quarantine flag the browser / unarchiver attached,
#  3. re-signs ad-hoc only when the current signature does not verify,
#  4. runs the real binary in this terminal.
#
# None of these need sudo, so no admin password is asked. Keeping "sudo" out
# is deliberate -- sudo is what prompts for a password, not xattr/codesign.

cd "$(dirname "$0")" || exit 1

APP="PNGTube-Remix.app"
BIN="$APP/Contents/MacOS/PNGTube-Remix"

echo "== PNGTube-Remix 启动器 =="
echo "目录: $(pwd)"

if [ ! -f "$BIN" ]; then
    echo "找不到 $BIN —— 请确认本文件与 $APP 在同一个文件夹里（别只把 .app 拖出来）。"
    echo "按回车键关闭本窗口。"
    read -r _
    exit 1
fi

# arm64 macOS refuses to exec a bundle whose bits were reset to 644.
chmod +x "$BIN" 2>/dev/null
chmod +x "$APP/Contents/Frameworks/"* 2>/dev/null

# Quarantine is what makes Gatekeeper call the bundle "damaged".
xattr -cr "$APP" 2>/dev/null
# Clear this launcher's own quarantine too, otherwise the *next* double-click
# greets the tester with "Apple cannot verify ..." again.
xattr -c "$0" 2>/dev/null

if ! codesign --verify --deep "$APP" >/dev/null 2>&1; then
    echo "签名无效或缺失，正在重新签名（ad-hoc，不需要密码）..."
    if ! codesign --force --deep --sign - "$APP"; then
        echo "!! 重签失败。请在终端里单独跑下面这行，把报错发回给发布者："
        echo "   codesign --force --deep --sign - \"$APP\""
        echo "按回车键关闭本窗口。"
        read -r _
        exit 1
    fi
fi

echo "启动中..."
"$BIN" "$@"
status=$?

# Keep the window open when the app died on startup, so the error stays visible.
echo "PNGTube-Remix 已退出（退出码 $status）。"
if [ "$status" -ne 0 ] && [ -t 0 ]; then
    echo "按回车键关闭本窗口。"
    read -r _
fi
exit "$status"

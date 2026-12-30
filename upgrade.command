#!/bin/zsh
# Upgrade only an already installed copy of the same edition.
set -eu
cd "$(dirname "$0")"
dest=/Applications/叶笺.app
src="$PWD/build/叶笺.app"
check_idle() {
    if pgrep -x Dayleaf >/dev/null; then
        echo "请先保存草稿并退出叶笺。"; exit 1
    fi
}
check_idle
for app in "$src" "$dest"; do
    [[ ! -L "$app" && -d "$app" ]]
    codesign --verify --strict --deep "$app"
    [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == "io.github.fakeeeex.dayleaf" ]]
    [[ "$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" == Dayleaf ]]
done
version() { plutil -extract CFBundleVersion raw "$1/Contents/Info.plist"; }
[[ "$(version "$dest")" == <-> ]] || exit 1
if (( $(version "$dest") < 19 )); then
    echo "旧版不支持自动交接。请先在旧版核实没有待发提醒，再人工升级。"; exit 1
fi
for item in "$src" "$dest"; do
    [[ "$(version "$item")" == <-> ]] || exit 1
done
(( $(version "$src") >= $(version "$dest") ))
tmp=$(mktemp -d /Applications/.Dayleaf-upgrade.XXXXXXXX)
ditto "$src" "$tmp/new"
codesign --verify --strict --deep "$tmp/new"
diff -qr "$src" "$tmp/new"
check_idle
recover() {
    echo "升级中断，请核对提醒。备份目录为 $tmp" >&2
    if [[ ! -e "$dest" && -d "$tmp/previous.backup" ]]; then
        mv "$tmp/previous.backup" "$dest" || return 1
    fi
    if ! pgrep -x Dayleaf >/dev/null && [[ -d "$dest" ]]; then
        open "$dest" || echo "请手动打开叶笺以恢复提醒。" >&2
    fi
}
trap 'recover' EXIT
trap 'exit 1' INT TERM HUP
"$dest/Contents/MacOS/Dayleaf" --drain-before-upgrade
check_idle
mv "$dest" "$tmp/previous.backup"
[[ ! -e "$dest" ]]
mv "$tmp/new" "$dest"
open "$dest"
trap - EXIT
echo "已交接提醒。旧版本备份保留在 $tmp/previous.backup"

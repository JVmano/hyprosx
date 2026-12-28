#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

install=false
dmg=false
for arg in "$@"; do
    case $arg in
        --install) install=true ;;
        --dmg) dmg=true ;;
        *) print -u2 "usage: ${0:t} [--install] [--dmg]"; exit 2 ;;
    esac
done

swift build -c release --product HyprOSX
swift build -c release --product hyprctl
bin="$(swift build -c release --show-bin-path)"
app=".build/HyprOSX.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/HyprOSX" "$bin/hyprctl" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp NOTICE "$app/Contents/Resources/NOTICE"

identity="HyprOSX Local Signing"
identities="$(security find-identity -p codesigning)"
if [[ $identities == *"\"$identity\""* ]]; then
    sign="$identity"
else
    sign="-"
    print -u2 "note: no \"$identity\" identity, signing ad hoc; macOS asks for Accessibility again after each rebuild"
fi
codesign --force --sign "$sign" --identifier dev.hyprosx.hyprctl "$app/Contents/MacOS/hyprctl"
codesign --force --sign "$sign" --identifier dev.hyprosx.HyprOSX "$app"
codesign --verify --strict "$app"
print "built $app (signature: $sign)"

if $dmg; then
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
    out=".build/HyprOSX-$version.dmg"
    stage="$(mktemp -d)"
    cp -R "$app" "$stage/"
    ln -s /Applications "$stage/Applications"
    rm -f "$out"
    hdiutil create -volname "HyprOSX $version" -srcfolder "$stage" -fs APFS -format ULFO -quiet "$out"
    rm -r "$stage"
    print "built $out"
fi

if $install; then
    dest="$HOME/Applications/HyprOSX.app"
    running=false
    if pgrep -xq HyprOSX; then
        running=true
        pkill -TERM -x HyprOSX
        for _ in {1..50}; do pgrep -xq HyprOSX || break; sleep 0.1; done
        if pgrep -xq HyprOSX; then
            print -u2 "warning: HyprOSX is still running after 5 s; the old build keeps running until you quit it"
        fi
    fi
    mkdir -p "$HOME/Applications" "$HOME/.local/bin"
    rsync -a --delete "$app/" "$dest/"
    ln -sf "$dest/Contents/MacOS/hyprctl" "$HOME/.local/bin/hyprctl"
    print "installed $dest and $HOME/.local/bin/hyprctl"
    if $running; then open "$dest"; fi
fi

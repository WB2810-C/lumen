#!/bin/bash
# Installs Ultron (github.com/codeWithNitish01/OpenUltron, Apache 2.0) on a Mac, with Mac hands for
# Pilot and a link to the TV. Safe to run again: it skips what is there and repairs what isn't.
#   install.sh            install, repair or update
#   install.sh settings   change the AI, keys, language or TV link
#   install.sh remove     take it all off again
# No password, no Homebrew, no Xcode: everything goes in one folder of your own.
# Written for the bash 3.2 that macOS has.
set -eu -o pipefail
umask 077

# The exact version that was read and tested. A newer one is a deliberate change here, never automatic.
COMMIT=881ddba9c5fd29bb017a0e80c9a455c2aa47b849
UV=0.14.0
NODE=26.15.1
OLLAMA=0.40.26
MODEL=qwen3.5:2b            # Ultron won't start without a local model; this one also reads the screen
SELF=https://raw.githubusercontent.com/WB2810-C/lumen/${ULTRON_FROM:-main}/ultron-mac

ROOT="${ULTRON_HOME:-$HOME/Library/Ultron}"
SRC="$ROOT/src"
CONFIG="$HOME/.openjarvis"   # Ultron's own name for its settings folder
KEYS="$CONFIG/cloud-keys.env"
APP="$HOME/Applications/Ultron.app"
PY="$SRC/.venv/bin/python"
ASK=1; [ -n "${ULTRON_NO_QUESTIONS:-}" ] && ASK=0

if [ -t 1 ]; then C=$'\033[36m'; G=$'\033[32m'; R=$'\033[31m'; N=$'\033[0m'; else C=; G=; R=; N=; fi
step() { printf '\n%s== %s%s\n' "$C" "$1" "$N"; }
good() { printf '   %s[OK] %s%s\n' "$G" "$1" "$N"; }
note() { printf '   %s\n' "$1"; }
stop() { printf '\n   %s[X] %s%s\n' "$R" "$1" "$N" >&2; exit 1; }
again="Check the internet connection, then run this again: it carries on where it stopped."
trap 'printf "\n   %s[X] Something went wrong at line %s. %s%s\n" "$R" "$LINENO" "$again" "$N" >&2' ERR

# ask "question" "default": the answer ends up in REPLY
ask() {
    REPLY="$2"
    [ "$ASK" = 1 ] || return 0
    local hint=""; [ -n "$2" ] && hint=" [$2]"
    local a=""; IFS= read -r -p "   $1$hint: " a </dev/tty || true
    a="${a#"${a%%[![:space:]]*}"}"; a="${a%"${a##*[![:space:]]}"}"
    [ -z "$a" ] || REPLY="$a"
}
yes_to() { ask "$1 (y/n)" "$2"; case "$REPLY" in y|Y|yes|Yes|j|J|ja|Ja) return 0;; *) return 1;; esac; }

setting() { [ -f "$KEYS" ] && sed -n "s/^$1=//p" "$KEYS" | tail -1 || true; }
# put NAME value: sets one line of the settings file and keeps the rest
put() {
    mkdir -p "$CONFIG"; touch "$KEYS"; chmod 600 "$KEYS"
    local clean; clean="$(printf '%s' "$2" | tr -d '\r\n')"
    { grep -v "^$1=" "$KEYS" || true; printf '%s=%s\n' "$1" "$clean"; } > "$KEYS.new"
    chmod 600 "$KEYS.new"; mv "$KEYS.new" "$KEYS"
}

# fetch url file sha256: downloads once and refuses a file that isn't the one that was checked
fetch() {
    curl -fL --proto '=https' --retry 3 --connect-timeout 20 --progress-bar -o "$2.part" "$1" || stop "Couldn't download $(basename "$1"). $again"
    if [ -n "$3" ]; then
        [ "$(shasum -a 256 "$2.part" | cut -d' ' -f1)" = "$3" ] || { rm -f "$2.part"; stop "$(basename "$1") isn't the file that was checked, so I didn't use it."; }
    fi
    mv "$2.part" "$2"
}
models() { curl -fsS --max-time 5 http://127.0.0.1:11434/api/tags 2>/dev/null; }

# The files next to this script, or, when it was started with one line in Terminal, from the same place.
find_files() {
    HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || pwd)"
    if [ ! -f "$HERE/files/ultron-mac.patch" ]; then
        HERE="$ROOT/setup"; mkdir -p "$HERE/files"
        for f in install.sh files/ultron-mac.patch files/mac-parts.txt files/nl.json files/start.sh files/stop.sh files/Ultron.applescript; do
            curl -fsSL --proto '=https' --retry 3 -o "$HERE/$f" "$SELF/$f" || stop "Couldn't download the setup files. $again"
        done
    fi
}

check_mac() {
    step "1 of 7  Checking the Mac"
    [ "$(uname -s)" = Darwin ] || stop "This installer is for a Mac."
    [ "$(id -u)" != 0 ] || stop "Run this without sudo: it needs no password."
    local v; v="$(sw_vers -productVersion)"
    [ "${v%%.*}" -ge 14 ] || stop "Ultron needs macOS 14 (Sonoma) or newer; this Mac has $v."
    # Terminal under Rosetta says x86_64 on an Apple chip
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ]; then ARCH=arm64; else ARCH=x64; fi
    local ram free
    ram=$(( $(sysctl -n hw.memsize) / 1073741824 ))
    free=$(( $(df -k "$HOME" | awk 'NR==2 {print $4}') / 1048576 ))
    [ -x "$PY" ] || [ "$free" -ge 12 ] || stop "Ultron needs about 12 GB of free space; this Mac has $free GB."
    good "macOS $v, $ram GB memory, $free GB free"
    [ "$ram" -ge 8 ] || note "With less than 8 GB of memory, offline answers will be slow. Online answers are not affected."
}

get_tools() {
    step "2 of 7  The programs Ultron needs (only for Ultron, in its own folder)"
    mkdir -p "$ROOT/bin" "$ROOT/dl" "$ROOT/run" "$ROOT/logs"
    if [ "$("$ROOT/bin/uv" --version 2>/dev/null | cut -d' ' -f2)" != "$UV" ]; then
        if [ "$ARCH" = arm64 ]; then
            fetch "https://files.pythonhosted.org/packages/4f/b6/53273f03693939d28b735d44d37dadd578187efefab8f91e1b3fdfb5dbfe/uv-$UV-py3-none-macosx_11_0_arm64.whl" "$ROOT/dl/uv.zip" facb765f1064d5831935155ff350e181a691aeb57671edac3df03e4fc19c43ee
        else
            fetch "https://files.pythonhosted.org/packages/cc/44/25800c67dc2bfc113b878c51d46efb9de2db785315106197530caa393fdf/uv-$UV-py3-none-macosx_10_12_x86_64.whl" "$ROOT/dl/uv.zip" 278b26679b8213678e50c675d44fe374086ae4451c10503021fba1745af1317f
        fi
        unzip -p "$ROOT/dl/uv.zip" '*/scripts/uv' > "$ROOT/bin/uv"; chmod 755 "$ROOT/bin/uv"
    fi
    good "uv (gets Python)"
    if [ "$("$ROOT/node/bin/node" --version 2>/dev/null)" != "v$NODE" ]; then
        local sum=6c0bb15defe2f5ce840456c1fbb47a9e53a5783ae6a6da0014b73bb81f0d2d20
        [ "$ARCH" = arm64 ] || sum=ebe87985d5839d0a8e44eadaab59b7beb8c06e5f76edd492c3f00c4859311fc9
        fetch "https://nodejs.org/dist/v$NODE/node-v$NODE-darwin-$ARCH.tar.xz" "$ROOT/dl/node.tar.xz" "$sum"
        rm -rf "$ROOT/node"; mkdir -p "$ROOT/node"
        tar -xJf "$ROOT/dl/node.tar.xz" -C "$ROOT/node" --strip-components 1
    fi
    good "Node.js (shows the window)"
    if [ "$(cat "$ROOT/ollama/.version" 2>/dev/null)" != "$OLLAMA" ]; then
        fetch "https://github.com/ollama/ollama/releases/download/v$OLLAMA/ollama-darwin.tgz" "$ROOT/dl/ollama.tgz" 9398294c675959cbe0e01aa87682dc01efd36a38d307eaa7ce1ba4bae040ab3c
        rm -rf "$ROOT/ollama"; mkdir -p "$ROOT/ollama"
        tar -xzf "$ROOT/dl/ollama.tgz" -C "$ROOT/ollama"
        [ -x "$ROOT/ollama/ollama" ] || stop "The offline AI program didn't unpack. $again"
        echo "$OLLAMA" > "$ROOT/ollama/.version"
    fi
    good "Ollama (the offline AI)"
    rm -rf "$ROOT/dl"
}

get_ultron() {
    step "3 of 7  Downloading Ultron"
    MARK="$COMMIT $(cat "$HERE/files/ultron-mac.patch" "$HERE/files/mac-parts.txt" | shasum -a 256 | cut -d' ' -f1)"
    if [ "$(cat "$SRC/.mac-version" 2>/dev/null)" != "$MARK" ]; then
        rm -rf "$SRC.new"; mkdir -p "$SRC.new"
        curl -fsSL --proto '=https' --retry 3 "https://codeload.github.com/codeWithNitish01/OpenUltron/tar.gz/$COMMIT" | tar -xzf - -C "$SRC.new" --strip-components 1 || stop "Couldn't download Ultron. $again"
        (cd "$SRC.new" && patch -p1 -s -N < "$HERE/files/ultron-mac.patch") || stop "The Mac changes didn't fit. Nothing was installed."
        rm -rf "$SRC"; mv "$SRC.new" "$SRC"
        echo "$MARK" > "$SRC/.mac-version"
    fi
    good "Ultron, tested version ${COMMIT:0:7}, with the Mac parts"
}

get_parts() {
    step "4 of 7  Installing its parts (the longest step)"
    export UV_CACHE_DIR="$ROOT/cache" UV_PYTHON_INSTALL_DIR="$ROOT/python" UV_PYTHON_PREFERENCE=only-managed
    # The download has no git history to take the version number from.
    export SETUPTOOLS_SCM_PRETEND_VERSION=1.0.0
    export PATH="$ROOT/bin:$ROOT/node/bin:$PATH"
    (cd "$SRC" && "$ROOT/bin/uv" sync --locked --python 3.12 --extra desktop --extra ultron-desktop --extra browser) || stop "Installing the Python parts failed. $again"
    "$ROOT/bin/uv" pip install --quiet --python "$PY" --no-deps --require-hashes -r "$HERE/files/mac-parts.txt" || stop "Installing the Mac parts failed. $again"
    (cd "$SRC/frontend" && npx -y npm@11.19.0 ci --no-fund --no-audit --loglevel=error) || stop "Installing the window failed. $again"
    rm -rf "$ROOT/cache"
    good "All parts are installed"
}

get_model() {
    step "5 of 7  The offline AI (about 2.7 GB, once)"
    if ! models >/dev/null; then
        OLLAMA_MODELS="$ROOT/models" OLLAMA_HOST=127.0.0.1:11434 nohup "$ROOT/ollama/ollama" serve >"$ROOT/logs/ollama.log" 2>&1 </dev/null &
        echo $! > "$ROOT/run/ollama.pid"
        for _ in $(seq 30); do models >/dev/null && break; sleep 1; done
        models >/dev/null || stop "The offline AI didn't start. $ROOT/logs/ollama.log says why."
    fi
    case "$(models)" in *"\"$MODEL\""*) ;; *) "$ROOT/ollama/ollama" pull "$MODEL" || stop "Downloading the offline AI failed. $again";; esac
    good "$MODEL is ready"
}

choose_language() {
    local now=1 pack="$SRC/src/ultron/languages/nl.json" dutch=0
    [ "$(setting ULTRON_STT_LANGUAGE)" != nl ] || now=2
    note "Which language will you speak to Ultron?"
    note "  1) English"
    note "  2) Dutch"
    ask "Choose 1 or 2" "$now"
    if [ "$REPLY" = 2 ]; then
        note "Before Ultron sends or deletes something, it asks you. In Dutch these words will count:"
        note "  YES: ja, jazeker, zeker, doe maar, ga je gang, stuur maar, verstuur maar"
        note "  NO:  nee, neen, niet, annuleer, laat maar, wacht, hou op"
        if yes_to "Are these right?" y; then dutch=1; fi
    fi
    if [ "$dutch" = 1 ]; then
        cp "$HERE/files/nl.json" "$pack"
        put ULTRON_STT_LANGUAGE nl; put ULTRON_REPLY_LANGUAGE Dutch; put ULTRON_VOICE nl-NL-MaartenNeural; put ULTRON_DESKTOP_STT small
        put ULTRON_NEWS "nieuws Vlaanderen vandaag"
        good "Ultron will listen and answer in Dutch"
    else
        rm -f "$pack"
        put ULTRON_STT_LANGUAGE en; put ULTRON_REPLY_LANGUAGE ""; put ULTRON_VOICE ""; put ULTRON_DESKTOP_STT base
        put ULTRON_NEWS "Belgium news today"
        good "Ultron will listen and answer in English"
    fi
}

link_tv() {
    local now link; now="$(setting ULTRON_TV_LINK)"
    printf '\n'
    note "Your TV (PlaizierOS): with its link, Ultron can do on the TV what SPECTRE does."
    note "On the TV, open the phone remote's QR code and scan it. On the phone, copy the address"
    note "of the page that opens (it starts with http://192.168...) and send it to this Mac."
    while :; do
        if [ -n "$now" ]; then ask "Paste the link (Enter: keep the one you have, 'none': unlink)" ""
        else ask "Paste the link (Enter: later)" ""; fi
        [ -n "$REPLY" ] || return 0
        if [ "$REPLY" = none ]; then put ULTRON_TV_LINK ""; good "The TV is unlinked"; return 0; fi
        link="$REPLY"   # the next question changes REPLY
        case "$(ULTRON_TV_LINK="$link" "$PY" -c 'from ultron.server import tv_spectre as t; print("no" if not t.linked() else "ok" if t.reachable() else "silent")')" in
            ok) put ULTRON_TV_LINK "$link"; good "Ultron can reach your TV"; return 0;;
            silent) if yes_to "The TV doesn't answer now. Keep this link anyway?" y; then put ULTRON_TV_LINK "$link"; return 0; fi;;
            *) note "That isn't a phone remote link. It looks like http://192.168.1.20:8765/?k=...";;
        esac
    done
}

set_up() {
    step "6 of 7  Your settings"
    [ -f "$CONFIG/config.toml" ] || (cd "$SRC" && "$PY" -m ultron.cli init --engine ollama --no-download --no-analytics --no-scan --force >/dev/null) || stop "Making the settings failed."
    local first=0; [ -n "$(setting ULTRON_PROVIDER)" ] || first=1
    if [ "$first" = 1 ] || [ "${1:-}" = change ]; then
        ask "Your first name (Enter to skip; the online AI sees it when it answers)" "$(setting ULTRON_CREATOR)"; put ULTRON_CREATOR "$REPLY"
        ask "Your city, for the weather (Enter to skip)" "$(setting ULTRON_HOME_CITY)"; put ULTRON_HOME_CITY "$REPLY"
        choose_language
        link_tv
        printf '\n'
        note "Now Ultron's own questions. For the best result:"
        note "  - AI: choose 1 (NVIDIA, free). Pilot is tuned for it. Make a key at https://build.nvidia.com"
        note "  - Ollama and models: press Enter each time."
        note "  - Extras: type y to connect Gmail and Google Calendar, or Enter to do that later."
        note "  Paste your key only in this window, with Cmd+V. You won't see it appear. It stays on this Mac."
    elif [ "$(setting ULTRON_STT_LANGUAGE)" = nl ]; then
        cp "$HERE/files/nl.json" "$SRC/src/ultron/languages/nl.json"
    fi
    [ -n "$(setting OMNIROUTE_LOCAL_FALLBACK)" ] || put OMNIROUTE_LOCAL_FALLBACK "$MODEL"
    [ -n "$(setting ULTRON_VISION_MODEL)" ] || put ULTRON_VISION_MODEL "$MODEL"
    if [ "$ASK" = 1 ] && { [ "$first" = 1 ] || [ "${1:-}" = change ]; }; then
        (cd "$SRC" && "$PY" -m ultron.launcher --setup --no-start </dev/tty) || stop "Ultron's setup stopped. The lines above say why."
    fi
    local lang=en-GB; [ "$(setting ULTRON_STT_LANGUAGE)" != nl ] || lang=nl-NL
    printf 'VITE_ULTRON_LANG=%s\nVITE_ULTRON_CALL_ME=%s\n' "$lang" "$(setting ULTRON_CREATOR | tr -cd '[:alnum:][:space:]-' )" > "$SRC/frontend/.env.local"
    good "Your settings are saved"
}

make_app() {
    step "7 of 7  Making the Ultron app"
    mkdir -p "$HOME/Applications"
    cp "$HERE/files/start.sh" "$HERE/files/stop.sh" "$ROOT/bin/"; chmod 755 "$ROOT/bin/start.sh" "$ROOT/bin/stop.sh"
    if [ "$HERE" != "$ROOT/setup" ]; then mkdir -p "$ROOT/setup/files"; cp "$HERE/install.sh" "$ROOT/setup/"; cp "$HERE"/files/* "$ROOT/setup/files/"; fi
    # Only when it changed: macOS ties the permissions you gave to this very app.
    local mark; mark="$(cat "$HERE/files/Ultron.applescript" | shasum -a 256 | cut -d' ' -f1)"
    if [ ! -d "$APP" ] || [ "$(cat "$ROOT/run/app-version" 2>/dev/null)" != "$mark" ]; then
        rm -rf "$APP"
        sed "s|@ROOT@|$ROOT|g" "$HERE/files/Ultron.applescript" > "$ROOT/run/Ultron.applescript"
        osacompile -s -o "$APP" "$ROOT/run/Ultron.applescript"
        /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string be.plaizier.ultron" "$APP/Contents/Info.plist" 2>/dev/null \
            || /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier be.plaizier.ultron" "$APP/Contents/Info.plist"
        make_icon || true
        codesign --force --sign - "$APP" 2>/dev/null
        echo "$mark" > "$ROOT/run/app-version"
    fi
    good "Ultron is in your Applications folder ($HOME/Applications)"
}

make_icon() {
    local png="$SRC/frontend/public/pwa-512x512.png" set="$ROOT/run/Ultron.iconset" s
    [ -f "$png" ] || png="$(find "$SRC/frontend/public" "$SRC/assets" -name '*512*.png' 2>/dev/null | head -1)"
    [ -f "$png" ] || return 0
    rm -rf "$set"; mkdir -p "$set"
    for s in 16 32 128 256 512; do sips -z $s $s "$png" --out "$set/icon_${s}x${s}.png" >/dev/null; done
    iconutil -c icns "$set" -o "$APP/Contents/Resources/applet.icns"; rm -rf "$set"
    # newer macOS draws the icon from Assets.car when there is one
    rm -f "$APP/Contents/Resources/Assets.car"
    /usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$APP/Contents/Info.plist" 2>/dev/null || true
}

quit_ultron() {
    if [ -d "$APP" ] && pgrep -f "$APP/Contents/MacOS/" >/dev/null; then osascript -e 'tell application id "be.plaizier.ultron" to quit' 2>/dev/null || true; sleep 2; fi
    [ ! -x "$ROOT/bin/stop.sh" ] || "$ROOT/bin/stop.sh" || true
}

install_all() {
    check_mac; quit_ultron; mkdir -p "$ROOT"; find_files
    get_tools; get_ultron; get_parts; get_model; set_up; make_app
    printf '\n'
    good "Done. Start it with the Ultron app: Cmd+Space, type Ultron, press Enter."
    note "The first time, macOS asks a few things:"
    note "  - Your browser asks for the microphone: allow it, so Ultron can hear you."
    note "  - For Pilot (Ultron uses your mouse and keyboard) switch on Ultron in System Settings,"
    note "    Privacy & Security, under Accessibility and under Screen & System Audio Recording."
    note 'Try: "What is the weather?" and then "Pilot mode", "Open Calculator and add 12 and 30."'
    note "Stop Pilot at any time: press Esc twice, or move the mouse."
    if [ "$ASK" = 1 ] && yes_to "Start Ultron now?" y; then open "$APP"; fi
}

change_settings() {
    [ -x "$PY" ] || stop "Ultron isn't installed yet. Run the installer first."
    find_files; quit_ultron; get_model; set_up change
    good "Start Ultron again to use them."
}

remove_all() {
    [ -d "$ROOT" ] || [ -d "$APP" ] || note "Ultron is not installed."
    if [ -d "$ROOT" ] || [ -d "$APP" ]; then
        ask "Take Ultron and its offline AI off this Mac? Type y" "${ULTRON_REMOVE_YES:-}"
        case "$REPLY" in y|Y|yes|j|ja) ;; *) note "Nothing was removed."; return 0;; esac
        quit_ultron
        # Only a folder this installer made: a wrong ULTRON_HOME must not cost anyone their files.
        if [ -d "$ROOT" ]; then
            [ -f "$SRC/.mac-version" ] || [ -d "$ROOT/setup" ] || [ -x "$ROOT/bin/uv" ] || stop "$ROOT doesn't look like Ultron's folder, so I left it alone."
            rm -rf "$ROOT"
        fi
        rm -rf "$APP"
        tccutil reset Accessibility be.plaizier.ultron >/dev/null 2>&1 || true
        tccutil reset ScreenCapture be.plaizier.ultron >/dev/null 2>&1 || true
        good "Ultron is removed"
    fi
    if [ -d "$CONFIG" ]; then
        note "Your keys, chats and voiceprint are still in $CONFIG."
        ask "Delete those too? This cannot be undone. Type DELETE, or press Enter to keep them" ""
        if [ "$REPLY" = DELETE ]; then rm -rf "$CONFIG"; good "Your keys, chats and voiceprint are deleted"; fi
    fi
}

main() {
    case "${1:-install}" in
        install) install_all;;
        settings) change_settings;;
        remove) remove_all;;
        *) stop "I know: install, settings, remove.";;
    esac
}
main "$@"
exit 0

#!/bin/sh
set -eu
cd "$(/usr/bin/dirname "$0")"
export LC_ALL=C
case "${HOME:-}" in /*) ;; *) echo "HOME must be an absolute path." >&2; exit 64 ;; esac
if [ "${1:-}" != package ]; then
    account=$(unset HOME; printf '%s' ~)
    if [ ! -d "$account" ] || [ ! "$HOME" -ef "$account" ]; then
        echo "HOME must match the signed-in account's home directory." >&2
        exit 77
    fi
    HOME=$account
fi
umask 077
label=local.codex-computer-use-recovery
domain="gui/$(/usr/bin/id -u)"
job="$domain/$label"
dir="$HOME/Library/Application Support/CodexComputerUseRecovery"
bin="$dir/Codex Computer Use Recovery"
plist="$HOME/Library/LaunchAgents/$label.plist"
[ "$(/usr/bin/id -u)" != 0 ] || exit 77
loaded() { /bin/launchctl print "$job" >/dev/null 2>&1; }
unload() {
    if loaded; then /bin/launchctl bootout "$job"; fi
}
. ./launchagent.sh
case "${1:-}" in
    preflight)
        ./build.sh
        .build/recovery preflight
        ;;
    install|package)
        mode=$1
        shift
        if [ "$#" -eq 0 ]; then set -- 15 30 5; fi
        case "${CODEX_HOME-/}" in /*) ;; *) echo "CODEX_HOME must be an absolute directory path." >&2; exit 64 ;; esac
        ./build.sh
        .build/recovery validate "$@"
        if [ "$mode" = install ]; then .build/recovery preflight; fi
        make_plist ".build/$label.plist" "$@"
        if [ "$mode" = package ]; then exit 0; fi
        /bin/mkdir -p "$dir" "$HOME/Library/LaunchAgents"
        [ ! -L "$dir" ] && [ -O "$dir" ] || exit 77
        /bin/chmod 700 "$dir"
        /usr/bin/install -m 700 .build/recovery "$dir/recovery.new"
        unload
        /bin/mv -f "$dir/recovery.new" "$bin"
        /usr/bin/install -m 600 ".build/$label.plist" "$plist"
        /bin/launchctl bootstrap "$domain" "$plist"
        loaded
        # Retire the original short name only for an identical installed copy.
        if [ -f "$dir/recovery" ] && [ ! -L "$dir/recovery" ] &&
            /usr/bin/cmp -s "$dir/recovery" "$bin"; then
            /bin/rm "$dir/recovery"
        fi
        echo "Loaded $label"
        ;;
    status|check|--dry-run)
        if loaded; then echo loaded; else echo unloaded; fi
        if [ -x "$bin" ] && [ -f "$plist" ]; then
            threshold() { /usr/bin/plutil -extract "ProgramArguments.$1" raw "$plist"; }
            read_codex_home
            "$bin" check "$(threshold 2)" "$(threshold 3)" "$(threshold 4)"
            if [ -f "$dir/recovery.log" ]; then /usr/bin/tail -n 8 "$dir/recovery.log"; fi
        else
            .build/recovery check
        fi
        ;;
    uninstall)
        unload
        /bin/rm -f "$plist"
        if [ -d "$dir" ] && [ ! -L "$dir" ]; then
            /bin/rm -f "$bin" "$dir/recovery.log"
            /bin/rmdir "$dir" 2>/dev/null || true
        fi
        ;;
    *) echo "Usage: $0 install|package [routine priority pressureFloor] | preflight | status | check | uninstall" >&2; exit 64 ;;
esac

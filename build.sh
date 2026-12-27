#!/bin/sh
set -eu
cd "$(/usr/bin/dirname "$0")"
# A translated shell may be unable to load even xcrun's native libraries.
native=$(/usr/bin/uname -m)
if [ "$native" = x86_64 ] && [ "$(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null || :)" = 1 ]; then
    exec /usr/bin/arch -arm64 /bin/sh ./build.sh "$@"
fi
umask 077
export LC_ALL=C

fail() { echo "$*" >&2; exit 1; }
case "${1:-build}" in
    build|test|universal) ;;
    *) echo "Usage: $0 [build|test|universal]" >&2; exit 64 ;;
esac
# Never invoke the install-on-demand compiler shim on an unconfigured Mac.
[ -x /usr/bin/xcode-select ] && [ -x /usr/bin/xcrun ] &&
    developer=$(/usr/bin/xcode-select -p 2>/dev/null) && [ -d "$developer" ] ||
    fail "Select installed Xcode or Command Line Tools with Apple Swift 5.7 or later."
swiftc=$(/usr/bin/xcrun --sdk macosx --find swiftc) && [ -x "$swiftc" ] &&
    sdk=$(/usr/bin/xcrun --sdk macosx --show-sdk-path) && [ -d "$sdk" ] ||
    fail "The selected developer tools need Apple Swift and a macOS SDK."
version=$("$swiftc" --version 2>&1)
printf '%s\n' "$version" | /usr/bin/awk '/Apple Swift version/ {
    sub(/^.*Apple Swift version /, ""); split($1, v, "."); if (v[1]+0 > 5 || (v[1]+0 == 5 && v[2]+0 >= 7)) ok=1
} END {exit !ok}' || fail "This build needs Apple Swift 5.7 or later."
/bin/mkdir -p .build
compile() {
    architecture=$1
    shift
    "$swiftc" -sdk "$sdk" -swift-version 5 -target "$architecture-apple-macosx13.0" \
        -module-cache-path "$PWD/.build/modules" Core.swift System.swift Activity.swift "$@"
}
if [ "${1:-build}" = universal ]; then
    lipo=$(/usr/bin/xcrun --sdk macosx --find lipo) || fail "The selected developer tools need lipo."
    for arch in arm64 x86_64; do
        compile "$arch" -O Agent.swift -o ".build/recovery-$arch"
    done
    "$lipo" -create .build/recovery-arm64 .build/recovery-x86_64 -output .build/recovery-universal
    "$lipo" .build/recovery-universal -verify_arch arm64
    "$lipo" .build/recovery-universal -verify_arch x86_64
    "$lipo" -info .build/recovery-universal
    exit 0
fi

case "$native" in arm64|x86_64) ;; *) fail "Unsupported Mac architecture: $native" ;; esac
compile "$native" -O Agent.swift -o .build/recovery
if [ "${1:-build}" = test ]; then
    compile "$native" -D TEST Agent.swift Tests.swift -o .build/tests
    .build/tests
    .build/recovery validate 15 30 5
    if .build/recovery validate 30 15 5 >/dev/null; then exit 1; else [ "$?" -eq 64 ]; fi
    result=$(.build/recovery check)
    printf '%s\n' "$result" | /usr/bin/grep -q '^consoleReady='
    if CODEX_HOME=relative .build/recovery validate >/dev/null; then exit 1; else [ "$?" -eq 64 ]; fi
    if CODEX_HOME=relative ./manage.sh package 2>/dev/null; then exit 1; else [ "$?" -eq 64 ]; fi
    if HOME="$PWD/.build" ./manage.sh status >/dev/null 2>&1; then exit 1; else [ "$?" -eq 77 ]; fi
    echo "PASS optimized check, valid/invalid CLI configuration and mismatched account home"

    . ./launchagent.sh
    plist=$(/usr/bin/mktemp .build/package.XXXXXX)
    trap '/bin/rm -f "$plist"' EXIT
    label=local.fixture
    bin="/Volumes/Test Users/User Name/Library/Application Support/CodexComputerUseRecovery/Codex Computer Use Recovery"
    CODEX_HOME="/Volumes/External Drive/Codex & Tools"
    make_plist "$plist" 16 31 6
    [ "$(/usr/bin/plutil -extract ProgramArguments.0 raw "$plist")" = "$bin" ]
    [ "$(/usr/bin/plutil -extract ProgramArguments.4 raw "$plist")" = 6 ]
    CODEX_HOME=/unexpected
    read_codex_home
    [ "$CODEX_HOME" = "/Volumes/External Drive/Codex & Tools" ]
    unset CODEX_HOME
    make_plist "$plist" 15 30 5
    CODEX_HOME=/unexpected
    read_codex_home
    [ "${CODEX_HOME+x}" != x ]
    echo "PASS packaged paths, thresholds and installed CODEX_HOME selection"
fi

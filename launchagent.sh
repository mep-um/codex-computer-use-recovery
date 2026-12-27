# Shared by the installer and offline package tests.
make_plist() {
    file=$1
    shift
    /usr/bin/plutil -create xml1 "$file"
    /usr/bin/plutil -insert Label -string "$label" "$file"
    /usr/bin/plutil -insert ProgramArguments -array "$file"
    i=0
    for arg in "$bin" run "$@"; do
        /usr/bin/plutil -insert "ProgramArguments.$i" -string "$arg" "$file"
        i=$((i+1))
    done
    if [ "${CODEX_HOME+x}" = x ]; then
        /usr/bin/plutil -insert EnvironmentVariables -dictionary "$file"
        /usr/bin/plutil -insert EnvironmentVariables.CODEX_HOME -string "$CODEX_HOME" "$file"
    fi
    /usr/bin/plutil -insert RunAtLoad -bool YES "$file"
    /usr/bin/plutil -insert KeepAlive -dictionary "$file"
    /usr/bin/plutil -insert KeepAlive.SuccessfulExit -bool NO "$file"
    /usr/bin/plutil -insert ProcessType -string Background "$file"
    /usr/bin/plutil -lint "$file"
}

read_codex_home() {
    unset CODEX_HOME
    if configured=$(/usr/bin/plutil -extract EnvironmentVariables.CODEX_HOME raw "$plist" 2>/dev/null); then
        export CODEX_HOME="$configured"
    fi
}

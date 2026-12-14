#!/bin/zsh
set -eu
label=local.ssd-monitor
domain="gui/$UID"
plist="$HOME/Library/LaunchAgents/$label.plist"
app="$HOME/Applications/SSD Monitor.app"
binary="$app/Contents/MacOS/ssd-monitor"

stop_agent() {
    if launchctl print "$domain/$label" >/dev/null 2>&1; then
        launchctl bootout "$domain/$label"
    fi
}

if [[ -e "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$label" ]]; then
    echo "Another app occupies $app" >&2
    exit 1
fi

case "$1" in
install|prepare)
    .build/ssd-monitor check
    plutil -create xml1 .build/agent.plist
    file=.build/agent.plist
    plutil -insert Label -string "$label" "$file"
    plutil -insert ProgramArguments -array "$file"
    plutil -insert ProgramArguments.0 -string "$binary" "$file"
    plutil -insert KeepAlive -bool YES "$file"
    plutil -insert EnvironmentVariables -dictionary "$file"
    for key in SSD_RULES SSD_PROCESS_RULES; do
        if (( ${+parameters[$key]} )); then
            plutil -insert "EnvironmentVariables.$key" -string "${(P)key}" "$file"
        fi
    done
    if [[ "$1" == prepare ]]; then exit 0; fi
    mkdir -p "${app:h}" "${plist:h}"
    stop_agent
    ditto ".build/SSD Monitor.app" "$app"
    cp "$file" "$plist"
    launchctl bootstrap "$domain" "$plist"
    ;;
uninstall)
    stop_agent
    rm -f "$plist"
    rm -rf "$app"
    ;;
*) exit 2 ;;
esac

#!/bin/sh
set -eu
umask 077
if [ "$#" -gt 0 ] && [ "$1" != idle ]; then
    exec betterwright "$@"
fi
sleep_pid=
browser_work_remaining() {
    for f in /proc/[0-9]*/cmdline; do
        [ -r "$f" ] || continue
        cmd="$(tr '\000' ' ' < "$f" 2>/dev/null)" || continue
        case "$cmd" in
            *betterwright*__daemon*|/opt/betterchromium/*) return 0 ;;
        esac
    done
    return 1
}
stop() {
    trap '' TERM INT
    if [ -n "$sleep_pid" ]; then
        kill "$sleep_pid" 2>/dev/null || true
        wait "$sleep_pid" 2>/dev/null || true
    fi
    echo "Closing BetterWright sessions before shutdown" >&2
    if ! timeout --kill-after=3s 30s betterwright close --all; then
        echo "Warning: session shutdown command did not finish normally" >&2
        exit 1
    fi
    # Upstream's shutdown RPC acknowledges first and closes the persistent
    # browser asynchronously. Keep PID 1 alive until the processes exit, or
    # Docker would kill them before SQLite/profile writes finish.
    remaining=20
    while browser_work_remaining; do
        if [ "$remaining" -le 0 ]; then
            echo "Warning: browser shutdown did not finish normally" >&2
            exit 1
        fi
        sleep 1
        remaining=$((remaining - 1))
    done
    sync
    echo "BetterWright sessions closed" >&2
    exit 0
}
trap stop TERM INT
while :; do
    sleep 86400 &
    sleep_pid=$!
    wait "$sleep_pid" || true
done

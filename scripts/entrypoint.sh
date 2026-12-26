#!/bin/sh
set -eu
umask 077
if [ "$#" -gt 0 ] && [ "$1" != idle ]; then
    exec betterwright "$@"
fi
sleep_pid=
stop() {
    trap '' TERM INT
    if [ -n "$sleep_pid" ]; then
        kill "$sleep_pid" 2>/dev/null || true
        wait "$sleep_pid" 2>/dev/null || true
    fi
    echo "Closing BetterWright sessions before shutdown" >&2
    if ! timeout --kill-after=5s 40s betterwright close --all; then
        echo "Warning: session shutdown did not finish normally" >&2
        exit 1
    fi
    echo "BetterWright sessions closed" >&2
    exit 0
}
trap stop TERM INT
while :; do
    sleep 86400 &
    sleep_pid=$!
    wait "$sleep_pid" || true
done

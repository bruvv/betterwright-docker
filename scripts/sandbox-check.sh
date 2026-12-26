#!/bin/sh
# Runs INSIDE a running non-root container with a live Chromium session.
# Test browser-created namespace and seccomp restrictions over Docker's baseline.
set -eu
[ "$(id -u)" = 10000 ]
unshare -Ur true
baseline="$(awk '/^Seccomp_filters:/{print $2}' /proc/self/status)"
test -n "$baseline"
found=0
for f in /proc/[0-9]*/cmdline; do
    cmd="$(tr '\000' ' ' < "$f" 2>/dev/null)" || continue
    case "$cmd" in
      *betterchromium*|*"/opt/betterchromium/"*)
        case "$cmd" in
          *--no-sandbox*|*--disable-seccomp-filter-sandbox*|*--disable-namespace-sandbox*)
            echo "Unsafe Chromium launch flags detected" >&2
            exit 1
            ;;
        esac
        case "$cmd" in
          *--type=renderer*)
            status="${f%/cmdline}/status"
            if awk -v baseline="$baseline" '
                /^NoNewPrivs:/ { nnp=($2==1) }
                /^Seccomp:/ { sec=($2==2) }
                /^Seccomp_filters:/ { nested=($2>baseline) }
                /^NSpid:/ { pidns=(NF>=3) }
                END { exit !(nnp && sec && nested && pidns) }
              ' "$status"; then
                found=1
            fi
            ;;
        esac
        ;;
    esac
done
test "$found" = 1 || { echo "No renderer with nested PID and seccomp sandbox found" >&2; exit 1; }
echo "Chromium renderer: UID 10000, working user namespaces, nested PID namespace, additional seccomp filter, NoNewPrivs"

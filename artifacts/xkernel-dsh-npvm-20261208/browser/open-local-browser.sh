#!/system/bin/sh
set -eu

runtime=/data/local/tmp/xkernel-dsh-20261208/browser-live
entry=$(tr -d '\r' < "$runtime/console.log" | sed -n 's#^dsh web: \(http://127\.0\.0\.1:13080/?token=[A-Za-z0-9_-]*\)$#\1#p' | tail -n 1)
case "$entry" in
    'http://127.0.0.1:13080/?token='?*) ;;
    *) echo 'No valid DSH startup URL in the private console log' >&2; exit 1 ;;
esac

# Display only activity status; the launch URL contains an ephemeral credential.
result=$(am start -W --user 0 -a android.intent.action.VIEW -d "$entry" 2>&1) || {
    echo 'Android did not start the browser activity' >&2
    exit 1
}
printf '%s\n' "$result" | awk '/^Status:|^Activity:|^TotalTime:/'
printf '%s\n' "$result" | grep -q '^Status: ok$'

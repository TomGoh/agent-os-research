#!/bin/sh
set -u
tool=/bin/busybox
base=/mnt/hostshare
if [ "$("$tool" cat "$base/from-android.txt")" != android-host-to-xkernel ]; then
    echo AGENTOS_P9_HOST_READ_FAILED
    exit 1
fi
echo AGENTOS_P9_HOST_READ_OK
"$tool" mkdir -p /mnt/sl-shared
if "$tool" mount -o bind "$base" /mnt/sl-shared &&
    [ "$("$tool" cat /mnt/sl-shared/from-android.txt)" = android-host-to-xkernel ]; then
    base=/mnt/sl-shared
    echo AGENTOS_P9_ALIAS_OK
else
    echo AGENTOS_P9_ALIAS_FAILED
fi
if (printf '%s\n' xkernel-to-android > "$base/from-xkernel.txt"); then
    echo AGENTOS_P9_OVERWRITE_OK
else
    echo AGENTOS_P9_OVERWRITE_FAILED
fi
if (printf '%s\n' xkernel-new-workspace-file > "$base/new-workspace.tmp"); then
    echo AGENTOS_P9_CREATE_OK
    if "$tool" mv "$base/new-workspace.tmp" "$base/new-workspace.txt"; then
        echo AGENTOS_P9_RENAME_OK
    else
        echo AGENTOS_P9_RENAME_FAILED
    fi
else
    echo AGENTOS_P9_CREATE_FAILED
fi
echo AGENTOS_P9_PROBE_COMPLETE

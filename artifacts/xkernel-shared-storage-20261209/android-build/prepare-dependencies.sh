#!/usr/bin/env bash
set -euo pipefail

out=$(cd -- "$(dirname -- "$0")" && pwd)
service=${SERVICE_SRC:?Set SERVICE_SRC to the patched service source directory}
aosp=${AOSP_SRC:?Set AOSP_SRC to the ordinary Kylin 100 AOSP source directory}
cache=${AOSP_CACHED_OUT:?Set AOSP_CACHED_OUT to the matching pd2508 build cache}
intermediates="$cache/soong/.intermediates"
test "$(cat "$cache/.starkylin-product")" = pd2508
test -f "$service/src/avf.rs"
mkdir -p "$out"/{aidl,deps,syslibs}

"$cache/host/linux-x86/bin/aidl" --lang=rust --structured -I "$service/aidl" \
    -o "$out/aidl" "$service"/aidl/com/kylinos/xkernelvm/*.aidl
python3 "$aosp/system/tools/aidl/build/aidl_rust_glue.py" \
    "$out/com_kylinos_xkernelvm.rs" "$out/aidl" "$out"/aidl/com/kylinos/xkernelvm/*.rs

find "$intermediates"/{external/rust,frameworks/native,frameworks/base,packages/modules/Virtualization,system} \
    -type f -path '*android_arm64_armv8-a_rlib_rlib-std/lib*.rlib' -print0 |
    while IFS= read -r -d '' library; do
        link="$out/deps/$(basename -- "$library")"
        if [[ ! -e "$link" ]]; then
            ln -s -- "$library" "$link"
        elif [[ $(readlink -f -- "$link") != "$library" ]]; then
            printf 'Ambiguous dependency: %s\n' "$library" >&2
            exit 1
        fi
    done
for library in "$intermediates"/prebuilts/rust/lib*/android_arm64_armv8-a_rlib/lib*.rlib; do
    name=$(basename -- "$library")
    name=${name/.rust_sysroot.rlib/.rlib}
    ln -sfn -- "$library" "$out/syslibs/$name"
done
for library in "$intermediates"/external/rust/android-crates-io/crates/*/lib*/linux_glibc_x86_64*/lib*.so; do
    if [[ -s "$library" ]]; then
        ln -sfn -- "$library" "$out/deps/$(basename -- "$library")"
    fi
done

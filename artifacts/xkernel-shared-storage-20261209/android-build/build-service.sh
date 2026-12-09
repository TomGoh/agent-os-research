#!/usr/bin/env bash
set -euo pipefail
out=$(cd -- "$(dirname -- "$0")" && pwd)
service=${SERVICE_SRC:?Set SERVICE_SRC to the patched service source directory}
aosp=${AOSP_SRC:?Set AOSP_SRC to the ordinary Kylin 100 AOSP source directory}
cache=${AOSP_CACHED_OUT:?Set AOSP_CACHED_OUT to the matching pd2508 build cache}
rust="$aosp/prebuilts/rust/linux-x86/1.88.0/bin/rustc"
std="$out/syslibs"
export RUSTC_BOOTSTRAP=1

common=(--target aarch64-linux-android --edition=2021 --sysroot=/dev/null -C panic=abort
    -C symbol-mangling-version=v0 -Z 'crate-attr=feature(rustc_private)'
    --extern "std=$std/libstd.rlib" --extern "core=$std/libcore.rlib" --extern "alloc=$std/liballoc.rlib"
    --extern "panic_abort=$std/libpanic_abort.rlib"
    -L "dependency=$std" -L "dependency=$out/deps")
if [[ ! -s "$out/deps/libcom_kylinos_xkernelvm.rlib" ]]; then
    "$rust" "${common[@]}" --crate-name com_kylinos_xkernelvm --crate-type rlib \
        --extern "binder=$out/deps/libbinder_rs.rlib" --extern "async_trait=$out/deps/libasync_trait.so" \
        "$out/com_kylinos_xkernelvm.rs" -o "$out/deps/libcom_kylinos_xkernelvm.rlib"
fi
libs=()
for dep in android_os_permissions_aidl android_system_virtualizationservice com_kylinos_xkernelvm android_logger anyhow clap libc nix rustutils serde serde_json vmclient; do
    test -s "$out/deps/lib$dep.rlib"
    libs+=(--extern "$dep=$out/deps/lib$dep.rlib")
done
libs+=(--extern "binder=$out/deps/libbinder_rs.rlib" --extern "log=$out/deps/liblog_rust.rlib")

if [[ "${1:-}" == metadata ]]; then
    link=(--emit=metadata -o "$out/xkernel_vm_service.rmeta")
else
    clang="$aosp/prebuilts/clang/host/linux-x86/clang-r563880c"
    libc_objs="$cache/soong/.intermediates/bionic/libc"
    shared="$cache/target/product/pd2508/system/lib64"
    {
        printf '%s\n' "$libc_objs/crtbegin_dynamic/android_arm64_armv8-a/crtbegin_dynamic.o"
        printf '%s\n' -target aarch64-linux-android -fuse-ld=lld -nostdlib -pie
        printf '%s\n' -Wl,--gc-sections -Wl,-z,now -Wl,-z,relro -Wl,-z,max-page-size=16384
        printf '%s\n' -Wl,--no-undefined -Wl,--as-needed -Wl,--build-id=md5 -Wl,-dynamic-linker,/system/bin/linker64
        printf '%s\n' "$clang/lib/clang/21/lib/linux/libclang_rt.builtins-aarch64-android.a"
        for module in binder_ndk log base cutils utils; do
            test -s "$shared/lib$module.so"
            printf '%s\n' "$shared/lib$module.so"
        done
        runtime="$cache/target/product/pd2508/apex/com.android.runtime/lib64/bionic"
        for module in c m dl; do
            test -s "$runtime/lib$module.so"
            printf '%s\n' "$runtime/lib$module.so"
        done
        rpc="$cache/soong/.intermediates/frameworks/native/libs/binder/libbinder_rpc_unstable/android_arm64_armv8-a_shared/libbinder_rpc_unstable.so"
        test -s "$rpc"
        printf '%s\n' "$rpc"
        printf '%s\n' "$libc_objs/crtend_android/android_arm64_armv8-a/crtend_android.o"
    } >"$out/service.clang.rsp"
    link=(-C "linker=$cache/host/linux-x86/bin/rustc_linker"
          -C "link-args=--android-clang-bin=$clang/bin/clang++"
          -C "link-args=@$out/service.clang.rsp" -Z link-native-libraries=no
          -C opt-level=3 -C overflow-checks=yes -C force-unwind-tables=yes
          -o "$out/xkernel_vm_service")
fi
"$rust" "${common[@]}" "${libs[@]}" "${link[@]}" --cfg soong --crate-name xkernel_vm_service "$service/src/main.rs"

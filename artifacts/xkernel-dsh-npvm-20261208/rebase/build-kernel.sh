#!/usr/bin/env bash
set -euo pipefail
run_dir=/data3/ago/xkernel-dsh-npvm-20261208
repo="$run_dir/kernel-src"
export CARGO_HOME=/data3/ago/cache/cargo
export PATH="/root/.cargo/bin:$PATH"
export CARGO_BUILD_JOBS=96
export GIT_TERMINAL_PROMPT=0
cd "$repo"
test "$(git rev-parse HEAD)" = 7745e7a57ec23c1d0c957ace7dc4a6f7462b8ae9
test -z "$(git status --porcelain)"
rustc --version
date -u '+build start %Y-%m-%dT%H:%M:%SZ'
cp platforms/kplat-aarch64/gunyah_crosvm_defconfig .config
make defconfig
grep -E '^(ARCH_AARCH64|MACHINE_AARCH64_QEMU|KFEAT_DMA_SHARED_POOL|KFEAT_NET|KFEAT_ROOTFS_SECONDARY_BLOCK|KFEAT_KVM_MMIO_GUARD|KFEAT_KVM_GUEST_MEM_SHARE|KFEAT_DRIVER_VIRTIO|KFEAT.*EXT4)=' .config
grep -Fx 'KFEAT_DMA_SHARED_POOL=y' .config
grep -Fx 'KFEAT_NET=y' .config
grep -Fx 'KFEAT_ROOTFS_SECONDARY_BLOCK=y' .config
if grep -Eq '^KFEAT_KVM_(MMIO_GUARD|GUEST_MEM_SHARE)=y' .config; then
    exit 2
fi
make -j96 build
find target/xkmake -type f \( -name kernel.bin -o -name kernel.elf -o -name bundle.toml \) -print
date -u '+build end %Y-%m-%dT%H:%M:%SZ'

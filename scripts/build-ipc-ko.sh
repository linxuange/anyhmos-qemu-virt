#!/usr/bin/env bash
# 阶段 B：针对 virt 版 GKI 内核编译 sheng_hmos_ipc.ko（不改动内核 UAPI / 不注册第二个 binderfs）
# 直接复用上游 compat/ipc 源码，保证与真机同套 ABI。
set -euo pipefail
source "$(dirname "$0")/../config/build.env"

[ -s "$OUTDIR/Image" ] || die "请先运行 scripts/build-kernel-virt.sh"
[ -d "$UPSTREAM_REPO/compat/ipc" ] || die "找不到上游 compat/ipc: $UPSTREAM_REPO"
export PATH="$CLANG_DIR/bin:$PATH"
pahole="$WORKDIR/pahole-build/pahole"
opts=(ARCH=arm64 LLVM=1 LLVM_IAS=1 KERNELRELEASE="$KERNEL_RELEASE" PAHOLE="$pahole")

rm -rf "$IPC_SRC"
cp -a "$UPSTREAM_REPO/compat/ipc" "$IPC_SRC"
make -C "$KERNEL_SRC" O="$KERNEL_OUT" "${opts[@]}" M="$IPC_SRC" -j"$(nproc)" modules
ko="$IPC_SRC/sheng_hmos_ipc.ko"
[ -s "$ko" ] || die "未生成 sheng_hmos_ipc.ko"

# 与官方一致的 ELF/CFI/vermagic/符号版本审计
llvm-readelf -h -S -s -r "$ko" > "$OUTDIR/ipc-elf.txt"
llvm-nm --defined-only "$ko" > "$OUTDIR/ipc-symbols.txt"
grep -Eq '[[:space:]]__cfi_check$' "$OUTDIR/ipc-symbols.txt" || die "模块缺少 __cfi_check（CFI 未生效）"
vermagic=$(modinfo -F vermagic "$ko")
[ "$vermagic" = "$KERNEL_RELEASE SMP preempt mod_unload modversions aarch64" ] || \
    die "vermagic 不匹配: $vermagic"
modprobe --dump-modversions "$ko" > "$OUTDIR/ipc-modversions.txt"
python3 - "$OUTDIR/Module.symvers" "$OUTDIR/ipc-modversions.txt" <<'PY'
import pathlib, sys
expected = {f[1]: int(f[0], 16) for line in pathlib.Path(sys.argv[1]).read_text().splitlines()
            if (f := line.split())}
for line in pathlib.Path(sys.argv[2]).read_text().splitlines():
    crc, name = line.split()
    if expected.get(name) != int(crc, 16):
        raise SystemExit("模块符号版本不匹配: " + name)
PY
cp "$ko" "$OUTDIR/sheng_hmos_ipc.ko"
sha256sum "$OUTDIR/sheng_hmos_ipc.ko" > "$OUTDIR/ipc-sha256.txt"
log "IPC 模块通过 CFI/vermagic/符号版本审计: $OUTDIR/sheng_hmos_ipc.ko"

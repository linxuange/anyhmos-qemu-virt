#!/usr/bin/env bash
# 阶段 A：构建 QEMU virt 版 GKI 5.15.178 内核（含 sheng_hmos_ipc_api_v1 导出表）
# 对齐 anyhmos_xiaomi_sheng/tools/build_ipc_gki.sh 的固定 commit 与 CFI/BTF 工具链。
set -euo pipefail
source "$(dirname "$0")/../config/build.env"

stage=init
finish() {
    local rc=$?
    printf '{"stage":"%s","exit_code":%d}\n' "$stage" "$rc" > "$OUTDIR/kernel-build-result.json"
    exit "$rc"
}
trap finish EXIT
mkdir -p "$WORKDIR" "$OUTDIR"
cd "$WORKDIR"

stage=fetch-kernel
if [ ! -d "$KERNEL_SRC/.git" ]; then
    git init -q "$KERNEL_SRC"
    git -C "$KERNEL_SRC" remote add origin https://android.googlesource.com/kernel/common
fi
git -C "$KERNEL_SRC" fetch --depth=1 origin "$KERNEL_COMMIT"
git -C "$KERNEL_SRC" checkout -q --detach FETCH_HEAD
[ "$(git -C "$KERNEL_SRC" rev-parse HEAD)" = "$KERNEL_COMMIT" ] || die "内核 commit 不匹配"

stage=toolchain
if [ ! -x "$CLANG_DIR/bin/clang" ]; then
    mkdir -p "$WORKDIR/clang-prebuilt"
    git init -q "$WORKDIR/clang-prebuilt"
    git -C "$WORKDIR/clang-prebuilt" remote add origin \
        https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86
    git -C "$WORKDIR/clang-prebuilt" sparse-checkout init --cone
    git -C "$WORKDIR/clang-prebuilt" sparse-checkout set clang-r450784e
    git -C "$WORKDIR/clang-prebuilt" fetch --filter=blob:none --depth=1 origin "$CLANG_COMMIT"
    git -C "$WORKDIR/clang-prebuilt" checkout -q --detach FETCH_HEAD
fi
export PATH="$CLANG_DIR/bin:$PATH"
clang --version | head -1

# 官方 CI 的 headers / vmlinux.symvers 用于保证 BTF 与 KMI 一致（可选但强烈建议）
stage=official-inputs
CI=https://ci.android.com/builds/submitted/13729987/kernel_aarch64/latest/raw
mkdir -p "$WORKDIR/official-headers"
if [ ! -s "$WORKDIR/official-headers/vmlinux.symvers" ]; then
    curl --fail --location --retry 3 "$CI/vmlinux.symvers" -o "$WORKDIR/official-headers/vmlinux.symvers"
fi
if [ ! -s "$WORKDIR/official-headers/kernel-headers.tar.gz" ]; then
    curl --fail --location --retry 3 "$CI/kernel-headers.tar.gz" -o "$WORKDIR/official-headers/kernel-headers.tar.gz"
fi
printf '%s  %s\n' \
    bd974d513f43962cef02f7e8fe731df9c72c6911c3b9739324dbcf9583614c54 \
    "$WORKDIR/official-headers/vmlinux.symvers" \
    090310ee2208e53767ff7164d8e22288029937aa42eb0a52372548abb1129e15 \
    "$WORKDIR/official-headers/kernel-headers.tar.gz" | sha256sum -c -
tar -xzf "$WORKDIR/official-headers/kernel-headers.tar.gz" -C "$WORKDIR/official-headers"
release=$(sed -n 's/^#define UTS_RELEASE "\([^"]*\)"$/\1/p' \
    "$WORKDIR/official-headers/kernel-headers/include/generated/utsrelease.h")
[ "$release" = "$KERNEL_RELEASE" ] || die "UTS_RELEASE 不匹配: $release"

stage=pahole
if [ ! -x "$WORKDIR/pahole-build/pahole" ]; then
    git init -q "$WORKDIR/pahole"
    git -C "$WORKDIR/pahole" remote add origin https://git.kernel.org/pub/scm/devel/pahole/pahole.git
    git -C "$WORKDIR/pahole" fetch --depth=1 origin "$PAHOLE_COMMIT"
    git -C "$WORKDIR/pahole" checkout -q --detach FETCH_HEAD
    git -C "$WORKDIR/pahole" submodule update --init --depth=1 lib/bpf
    [ "$(git -C "$WORKDIR/pahole/lib/bpf" rev-parse HEAD)" = "$LIBBPF_COMMIT" ]
    cmake -S "$WORKDIR/pahole" -B "$WORKDIR/pahole-build" -DLIBBPF_EMBEDDED=ON \
        -DBUILD_SHARED_LIBS=OFF -D__LIB=lib -DCMAKE_BUILD_TYPE=Release
    cmake --build "$WORKDIR/pahole-build" --target pahole -j"$(nproc)"
fi
pahole="$WORKDIR/pahole-build/pahole"
[ "$("$pahole" --version)" = "v1.23" ] || die "pahole 版本不是 v1.23"

stage=apply-exports
cp "$QEMU_ROOT/kernel/sheng_hmos_exports.c" "$KERNEL_SRC/drivers/android/"
cp "$QEMU_ROOT/kernel/sheng_hmos_api_v1.h" "$KERNEL_SRC/drivers/android/"
if ! grep -q "sheng_hmos_exports.o" "$KERNEL_SRC/drivers/android/Makefile"; then
    patch -d "$KERNEL_SRC" -p1 < "$QEMU_ROOT/kernel/hmos-work--gki-sheng-exports.patch"
fi
grep -q "sheng_hmos_exports.o" "$KERNEL_SRC/drivers/android/Makefile" || die "导出补丁未生效"

stage=config
mkdir -p "$KERNEL_OUT"
cp "$QEMU_ROOT/config/virt.config" "$KERNEL_OUT/.config"
opts=(ARCH=arm64 LLVM=1 LLVM_IAS=1 KERNELRELEASE="$release" PAHOLE="$pahole")
make -C "$KERNEL_SRC" O="$KERNEL_OUT" "${opts[@]}" olddefconfig
# 严格校验 olddefconfig 后显式配置未漂移（对齐官方 build_ipc_gki.sh）
# 说明：olddefconfig 会按 Kconfig 依赖自动 select 补齐新 =y 项（如 VIRTIO_NET ->
# NET_FAILOVER / FAILOVER、VIRTIO_PCI -> VIRTIO_PCI_LEGACY / VIRTIO_PCI_LIB、
# BLK_DEV_NVME -> NVME_CORE），这类"新增"属正常，放行并打印供审查；
# 但任何显式要求的项被改值/关掉，或关键关闭项被重新打开，都判为漂移失败。
python3 - "$QEMU_ROOT/config/virt.config" "$KERNEL_OUT/.config" <<'PY'
import pathlib, sys
def values(p):
    return dict(l.split("=", 1) for l in pathlib.Path(p).read_text().splitlines()
                if l.startswith("CONFIG_") and "=" in l)
exp, act = map(values, sys.argv[1:])
changed = {k: (exp[k], act.get(k)) for k in exp if exp.get(k) != act.get(k)}
if changed:
    raise SystemExit("Kernel config drifted after olddefconfig: " + repr(changed))
for k in ("CONFIG_TRIM_UNUSED_KSYMS", "CONFIG_UNUSED_KSYMS_WHITELIST"):
    if k in act:
        raise SystemExit("关键关闭项被 olddefconfig 重新打开: " + k)
added = {k: v for k, v in act.items() if k not in exp}
if added:
    print("olddefconfig auto-selected (OK):", added)
PY
mkdir -p "$KERNEL_OUT/include/generated" "$KERNEL_OUT/arch/arm64/include/generated"
cp -a "$WORKDIR/official-headers/kernel-headers/include/generated/." "$KERNEL_OUT/include/generated/"
cp -a "$WORKDIR/official-headers/kernel-headers/arch/arm64/include/generated/." \
    "$KERNEL_OUT/arch/arm64/include/generated/"

stage=build
make -C "$KERNEL_SRC" O="$KERNEL_OUT" "${opts[@]}" -j"$(nproc)" Image dtbs modules
cp "$KERNEL_OUT/arch/arm64/boot/Image" "$OUTDIR/Image"
# GKI (android13-5.15) 内核树裁剪掉了板级 dts，make dtbs 可能不产出 virt.dtb。
# 回退到用同一 QEMU 的 -machine dumpdtb 导出内置 virt DTB，保证与运行时机模型
# （gic-version=3 / cpu max）100% 匹配，且无需内核源码携带 virt.dts。
if [ -f "$KERNEL_OUT/arch/arm64/boot/dts/arm/virt.dtb" ]; then
    cp "$KERNEL_OUT/arch/arm64/boot/dts/arm/virt.dtb" "$OUTDIR/virt.dtb"
elif [ -f "$KERNEL_OUT/arch/arm64/boot/dts/qemu/qemu-virt.dtb" ]; then
    cp "$KERNEL_OUT/arch/arm64/boot/dts/qemu/qemu-virt.dtb" "$OUTDIR/virt.dtb"
else
    log "内核树未产出 virt.dtb，改用 $QEMU_BIN 内置 virt DTB (dumpdtb)"
    # -cpu max 会触发 virtio-pci 加载 efi-virtio.rom（由 ipxe-qemu 提供）；
    # 缺 romfile 时降级为不生成 dtb 文件，冒烟启动让 QEMU 按机模型自动生成内置 DTB。
    if ! "$QEMU_BIN" -machine virt,gic-version=3,dumpdtb="$OUTDIR/virt.dtb" -cpu max \
            -display none 2>>"$OUTDIR/dumpdtb.err"; then
        log "dumpdtb -cpu max 失败（$(tail -1 "$OUTDIR/dumpdtb.err")），改用 cortex-a57 重试"
        rm -f "$OUTDIR/virt.dtb"
        if ! "$QEMU_BIN" -machine virt,gic-version=3,dumpdtb="$OUTDIR/virt.dtb" -cpu cortex-a57 \
                -display none 2>>"$OUTDIR/dumpdtb.err"; then
            log "dumpdtb 仍失败（$(tail -1 "$OUTDIR/dumpdtb.err")），跳过独立 dtb；运行时由 QEMU 自动生成"
            rm -f "$OUTDIR/virt.dtb"
        fi
    fi
fi
cp "$KERNEL_OUT/Module.symvers" "$OUTDIR/Module.symvers"
# 确认 22 个导出符号中的 API 表确实存在
grep -q "sheng_hmos_ipc_api_v1" "$OUTDIR/Module.symvers" || die "sheng_hmos_ipc_api_v1 未导出"
if [ -s "$OUTDIR/virt.dtb" ]; then
    sha256sum "$OUTDIR/Image" "$OUTDIR/virt.dtb" > "$OUTDIR/kernel-sha256.txt"
    log "内核构建完成: $OUTDIR/Image + $OUTDIR/virt.dtb"
else
    sha256sum "$OUTDIR/Image" > "$OUTDIR/kernel-sha256.txt"
    log "内核构建完成: $OUTDIR/Image（virt.dtb 由 QEMU 运行时内置生成）"
fi
stage=complete

#!/usr/bin/env bash
# 阶段 C：编译 virtio-gpu 版 display composer VDI（替换 sheng 的 DSI 双半屏后端）
# 依赖：AArch64 clang + libdrm 头/库 + Harmony native SDK 6.0.0.47（SHENG_SDK）
set -euo pipefail
source "$(dirname "$0")/../config/build.env"

python3 "$QEMU_ROOT/scripts/make-composer-virt.py" >/dev/null
SRC="$QEMU_ROOT/guest/composer_vdi_virt.cpp"
INC_DIR="$UPSTREAM_REPO/compat/display/include/vdi-only"

: "${SHENG_SDK:?请设置 SHENG_SDK 指向 native SDK（如 /root/hmos-work/sdk-6.0.0.47/installed/native）}"
: "${AARCH64_CC:=aarch64-linux-gnu-g++}"
command -v "$AARCH64_CC" >/dev/null || die "找不到交叉编译器: $AARCH64_CC"
[ -d "$INC_DIR" ] || die "找不到 VDI 头文件: $INC_DIR"

# 与上游 composer_vdi.cpp 相同的编译约定：C++17、隐藏符号、仅导出 VDI 入口
"$AARCH64_CC" -std=c++17 -O2 -fPIC -shared -fvisibility=hidden \
    -I"$INC_DIR" \
    -I"$UPSTREAM_REPO/compat/display" \
    -I"$SHENG_SDK/include" \
    -DACE5_VIRTIO_GPU=1 \
    "$SRC" -o "$OUTDIR/libcompat_composer_vdi_virt.z.so" \
    -ldrm -lpthread -ldl
"$AARCH64_CC" -std=c++17 -O2 -fPIC -shared -fvisibility=hidden \
    -I"$INC_DIR" -I"$SHENG_SDK/include" \
    "$UPSTREAM_REPO/compat/display/buffer_vdi.cpp" \
    -o "$OUTDIR/libcompat_buffer_vdi_virt.z.so" -ldrm -lpthread -ldl
sha256sum "$OUTDIR"/libcompat_*_vdi_virt.z.so > "$OUTDIR/composer-sha256.txt"
log "composer VDI 构建完成: $OUTDIR/libcompat_composer_vdi_virt.z.so"

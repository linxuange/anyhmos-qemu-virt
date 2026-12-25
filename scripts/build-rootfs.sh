#!/usr/bin/env bash
# 阶段 E：组装 initrd（含 PID1 + sheng_hmos_ipc.ko + compat 资产）与 super 磁盘镜像布局
set -euo pipefail
source "$(dirname "$0")/../config/build.env"

[ -s "$OUTDIR/sheng_hmos_ipc.ko" ] || die "请先运行 scripts/build-ipc-ko.sh"
[ -s "$DONOR_SUPER" ] || die "缺少 donor super 镜像：$DONOR_SUPER（需自行准备，见 README.md）"

stage="$WORKDIR/initrd-stage"
rm -rf "$stage"
mkdir -p "$stage/sheng-compat-v118" "$stage/etc/icd.d" "$stage/bin" "$stage/sbin"
cp "$QEMU_ROOT/initrd/init" "$stage/init"
chmod +x "$stage/init"
cp "$OUTDIR/sheng_hmos_ipc.ko" "$stage/hmos-ipc.ko"
# 兼容层资产（VDI .so + 启动脚本 + 覆盖配置）
cp -a "$QEMU_ROOT/guest/." "$stage/sheng-compat-v118/"
[ -s "$OUTDIR/libcompat_composer_vdi_virt.z.so" ] && \
    cp "$OUTDIR/libcompat_composer_vdi_virt.z.so" "$stage/sheng-compat-v118/libcompat_composer_vdi_virt.z.so"
[ -s "$OUTDIR/libcompat_buffer_vdi_virt.z.so" ] && \
    cp "$OUTDIR/libcompat_buffer_vdi_virt.z.so" "$stage/sheng-compat-v118/libcompat_buffer_vdi_virt.z.so"
# lavapipe Vulkan ICD（virtio-gpu 软件渲染路径）
cat > "$stage/sheng-compat-v118/etc/icd.d/lvp_icd.aarch64.json" <<'JSON'
{
  "file_format_version": "1.0.0",
  "ICD": {
    "library_path": "libvulkan_lvp.so",
    "api_version": "1.3.0"
  }
}
JSON
# busybox 静态二进制（宿主交叉编译或 WSL 安装 busybox-static 后拷入）
if [ -n "${BUSYBOX_BIN:-}" ] && [ -x "$BUSYBOX_BIN" ]; then
    cp "$BUSYBOX_BIN" "$stage/busybox"
else
    echo "[warn] BUSYBOX_BIN 未设置；initrd 内需要 /busybox（AArch64 静态版）"
fi

(cd "$stage" && find . | "${CPIO:-cpio}" -o -H newc -R 0:0 | gzip -9 > "$INITRD_IMG")
log "initrd 已生成: $INITRD_IMG"

# super 磁盘：QEMU 下直接用 raw；若 donor 是 sparse/erofs 按需转换
if [ "$DONOR_SUPER" != "$DISK_IMG" ]; then
    ln -sf "$DONOR_SUPER" "$DISK_IMG"
fi
log "super 磁盘指向: $DISK_IMG -> $DONOR_SUPER"

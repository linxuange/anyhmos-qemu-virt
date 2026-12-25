#!/usr/bin/env bash
# 云端冒烟启动：用最小 aarch64 静态 PID1 在 QEMU TCG 里启动编译好的 virt 内核，
# 验证 内核.boot -> virtio 枚举 -> sheng_hmos_ipc.ko 加载（CFI/KMI/导出表）。
# 不依赖 donor 镜像，故云端无需闭源资产即可实测到「内核起来 + IPC 模块加载」。
# 依赖：aarch64-linux-gnu-gcc、cpio、gzip、qemu-system-aarch64（qemu-system-arm 包）
set -euo pipefail
source "$(dirname "$0")/../config/build.env"

CC="${AARCH64_CC:-aarch64-linux-gnu-gcc}"
CPIO="${CPIO:-cpio}"
QEMU="${QEMU_BIN:-qemu-system-aarch64}"
TIMEOUT="${SMOKE_TIMEOUT:-120}"

for f in "$OUTDIR/Image" "$OUTDIR/sheng_hmos_ipc.ko"; do
    [ -s "$f" ] || die "缺少 $f（先跑 make kernel && make ipc）"
done
command -v "$CC" >/dev/null || die "找不到 $CC（apt install gcc-aarch64-linux-gnu）"
command -v "$QEMU" >/dev/null || die "找不到 $QEMU（apt install qemu-system-arm）"

stage="$WORKDIR/smoke-stage"
rm -rf "$stage"
mkdir -p "$stage"
log "交叉编译最小 PID1..."
"$CC" -static -O2 "$QEMU_ROOT/scripts/smoke-init.c" -o "$stage/init"
cp "$OUTDIR/sheng_hmos_ipc.ko" "$stage/hmos-ipc.ko"
(cd "$stage" && find . | "$CPIO" -o -H newc -R 0:0 | gzip -9 > "$OUTDIR/smoke-initrd.img")

serial="$OUTDIR/smoke-serial.log"
dtb_args=()
if [ -s "$OUTDIR/virt.dtb" ]; then
    dtb_args=(-dtb "$OUTDIR/virt.dtb")
else
    log "无独立 virt.dtb，QEMU 按机模型自动生成内置 DTB"
fi
cmd=(
    "$QEMU" -machine virt,accel=tcg,gic-version=3
    -cpu max -m 1G -smp 2
    -kernel "$OUTDIR/Image"
    "${dtb_args[@]}"
    -initrd "$OUTDIR/smoke-initrd.img"
    -append "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init kvm-arm.mode=normal"
    -display none -serial stdio -no-reboot
)
log "QEMU TCG 启动（超时 ${TIMEOUT}s，串口日志 $serial）..."
set +e
timeout "$TIMEOUT" "${cmd[@]}" > "$serial" 2>&1
rc=$?
set -e
# timeout 返回 124 是预期（PID1 进入 pause 循环，由超时收尾）
if [ "$rc" -ne 124 ] && [ "$rc" -ne 0 ]; then
    log "QEMU 异常退出 rc=$rc，查看 $serial"
fi

echo "=== 串口日志关键行 ==="
grep -E '\[virt-smoke\]|Linux version|Booting|panic|FATAL' "$serial" | head -40 || true

grep -q '\[virt-smoke\] BOOT: PID1 alive' "$serial" || die "内核未启动到 PID1"
grep -q 'VIRTIO: [1-9]' "$serial" || die "virtio 设备未枚举"
grep -q 'sheng_hmos_ipc.ko LOADED' "$serial" || die "sheng_hmos_ipc.ko 加载失败"
log "冒烟通过：内核 + virtio + IPC 模块全部 OK"

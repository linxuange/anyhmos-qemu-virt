#!/usr/bin/env bash
# 阶段 D：启动 QEMU virt， guest = GKI 5.15.178 + HarmonyOS NEXT 用户态
# 用法：
#   ./run/run-qemu.sh              # 正常启动
#   ./run/run-qemu.sh --dry-run    # 仅打印命令（无 QEMU 环境也能校验参数拼装）
set -euo pipefail
source "$(dirname "$0")/../config/build.env"

# Windows 原生 QEMU（MINGW/MSYS/CYGWIN）自动降级：无 KVM / GTK / ALSA / 9pfs
WIN_QEMU=0
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) WIN_QEMU=1 ;; esac
[ "${QEMU_WIN:-0}" = "1" ] && WIN_QEMU=1
if [ "$WIN_QEMU" -eq 1 ]; then
    QEMU_ACCEL="tcg"
    QEMU_DISPLAY="${QEMU_WIN_DISPLAY:-sdl,gl=on}"
fi

DRY_RUN=0
[ "${1:-}" = "--dry-run" ] && DRY_RUN=1

for f in "$OUTDIR/Image" "$OUTDIR/virt.dtb" "$INITRD_IMG" "$DISK_IMG"; do
    [ -s "$f" ] || die "缺少镜像: $f（先跑构建脚本，或检查 images/ 下的 donor 镜像）"
done

# 内核内置 CONFIG_CMDLINE 含 kvm-arm.mode=protected（真机用），此处用 append 覆盖为 virt 启动参数
CMDLINE="console=ttyAMA0 earlycon=pl011,0x09000000 \
root=/dev/vda ro init=/init \
androidboot.hardware=virt_hmos \
androidboot.selinux=permissive \
cgroup_disable=pressure \
kvm-arm.mode=normal \
stack_depot_disable=on \
render_service.enable_virtio_gpu=1"

cmd=(
    "$QEMU_BIN"
    -machine "virt,accel=$QEMU_ACCEL,gic-version=3"
    -cpu "$QEMU_CPU"
    -m "$QEMU_RAM" -smp "$QEMU_SMP"
    -kernel "$OUTDIR/Image"
    -dtb "$OUTDIR/virt.dtb"
    -initrd "$INITRD_IMG"
    -append "$CMDLINE"
    -display "$QEMU_DISPLAY"
    -serial stdio
    -monitor "telnet:127.0.0.1:5554,server,nowait"
    # 图形：virtio-gpu（EDID 提供动态分辨率，对应 composer_vdi_virt.cpp）
    -device "virtio-gpu-pci,edid=on"
    # 主盘：donor super（system/vendor/sys_prod 打包为 ext4/erofs）
    -drive "file=$DISK_IMG,if=none,id=super,format=raw,readonly=on"
    -device "virtio-blk-pci,drive=super,bootindex=1"
)
# 用户数据盘（可选）
if [ -s "$DONOR_USERDATA" ]; then
    cmd+=(-drive "file=$DONOR_USERDATA,if=none,id=userdata,format=raw"
          -device "virtio-blk-pci,drive=userdata")
fi
cmd+=(
    # 网络：virtio-net + 端口转发（供 hdc / COM probe 调试通道）
    -netdev "user,id=net0,hostfwd=tcp::5555-:5555,hostfwd=tcp::6666-:6666"
    -device "virtio-net-pci,netdev=net0"
    # 输入：virtio-tablet + virtio-keyboard（替代 nvt 触控）
    -device "virtio-tablet-pci"
    -device "virtio-keyboard-pci"
)
# 音频：virtio-sound（替代 qcom q6v5/pd-mapper）；Windows 无 ALSA，用 none 保住设备
if [ "$WIN_QEMU" -eq 1 ]; then
    cmd+=(-audiodev "none,id=a0" -device "virtio-sound-pci,audiodev=a0")
else
    cmd+=(-audiodev "alsa,id=a0" -device "virtio-sound-pci,audiodev=a0")
    # 9P：把 host 上的兼容层/调试目录共享进 guest（可选，挂载点 /compat-host）
    cmd+=(-fsdev "local,id=compat9p,path=$QEMU_ROOT/guest,security_model=none,readonly=on"
          -device "virtio-9p-pci,fsdev=compat9p,mount_tag=compat9p")
fi

if [ "$DRY_RUN" -eq 1 ]; then
    printf '%q ' "${cmd[@]}"
    echo
    exit 0
fi
exec "${cmd[@]}"

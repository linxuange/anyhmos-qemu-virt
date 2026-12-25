#!/usr/bin/env bash
# 云端一键构建入口（GitHub Actions / 任意 Ubuntu 22.04 云主机 / Docker 内执行）
# 完成本机 Windows 做不了的 ARM64 编译与实测：
#   make kernel -> make ipc -> cloud-smoke-boot（内核 + virtio + ipc.ko 真启动）
# 闭源资产（donor super / SHENG_SDK）不在云端，故 composer/rootfs 留待本地接入。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

log() { printf '[cloud-build] %s\n' "$*"; }

echo "=== 云端工具核对 ==="
missing=()
for t in git python3 curl make cmake gcc patch cpio gzip modinfo llvm-readelf llvm-nm \
         aarch64-linux-gnu-gcc qemu-system-aarch64; do
    if command -v "$t" >/dev/null 2>&1; then
        log "  [OK] $t"
    else
        log "  [MISS] $t"
        missing+=("$t")
    fi
done
if [ "${#missing[@]}" -gt 0 ]; then
    log "缺少工具: ${missing[*]}（Ubuntu 上 apt install llvm patch kmod qemu-system-arm gcc-aarch64-linux-gnu）"
    exit 1
fi
[ -d "$ROOT/../anyhmos_xiaomi_sheng/compat/ipc" ] || \
    { log "缺少上游 compat/ipc，请 checkout anyhmos_xiaomi_sheng 到 $ROOT/../anyhmos_xiaomi_sheng"; exit 1; }

log "阶段 A：编译 GKI 5.15.178 virt 内核"
bash scripts/build-kernel-virt.sh

log "阶段 B：编译并审计 sheng_hmos_ipc.ko"
bash scripts/build-ipc-ko.sh

log "阶段 C：QEMU TCG 冒烟启动"
bash scripts/cloud-smoke-boot.sh

log "全部完成。产物在 out/：Image, virt.dtb, Module.symvers, sheng_hmos_ipc.ko, smoke-serial.log"
log "下一步（本地接入闭源资产后）：SHENG_SDK=... BUSYBOX_BIN=... make composer && make rootfs"

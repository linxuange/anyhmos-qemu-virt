#!/usr/bin/env bash
# 环境与依赖预检：明确区分「本机能做的」与「需要 WSL/真机/镜像才能做的」
set -uo pipefail
source "$(dirname "$0")/../config/build.env"

echo "=== 1. 宿主工具 ==="
missing_host=()
for t in git python3 curl make bash; do
    if command -v "$t" >/dev/null 2>&1; then
        echo "  [OK] $t -> $(command -v "$t")"
    else
        echo "  [--] $t 缺失"
        missing_host+=("$t")
    fi
done
for t in qemu-system-aarch64 qemu-img clang aarch64-linux-gnu-gcc; do
    if command -v "$t" >/dev/null 2>&1; then
        echo "  [OK] $t -> $(command -v "$t")"
    else
        echo "  [--] $t 缺失（构建内核/运行 QEMU 需要）"
    fi
done

echo "=== 2. 脚手架自检（当前环境可执行）==="
python3 "$QEMU_ROOT/config/apply-virt-fragment.py" >/dev/null && echo "  [OK] virt.config 与基线一致且改动项齐全" || echo "  [FAIL] virt.config 生成失败"
python3 "$QEMU_ROOT/scripts/make-composer-virt.py" >/dev/null && echo "  [OK] composer_vdi_virt.cpp 8 处改造点唯一命中" || echo "  [FAIL] composer 改造失败"
bash -n "$QEMU_ROOT/run/run-qemu.sh" && echo "  [OK] run-qemu.sh 语法正确" || echo "  [FAIL] run-qemu.sh 语法错误"

echo "=== 3. 上游源码与导出表 ==="
for f in sheng_hmos_exports.c sheng_hmos_api_v1.h hmos-work--gki-sheng-exports.patch; do
    if [ -s "$QEMU_ROOT/kernel/$f" ]; then echo "  [OK] kernel/$f"; else echo "  [FAIL] kernel/$f 缺失"; fi
done
if [ -d "$UPSTREAM_REPO/compat/ipc" ]; then
    echo "  [OK] 上游 compat/ipc 存在（$(ls "$UPSTREAM_REPO"/compat/ipc/*.c | wc -l) 个 .c）"
else
    echo "  [--] 上游 anyhmos_xiaomi_sheng 未找到：$UPSTREAM_REPO"
fi

echo "=== 4. 外部输入（需自行准备，均不随仓库分发）==="
for pair in "super 镜像(含 system/vendor/sys_prod):$DONOR_SUPER" \
            "userdata ext4 镜像:$DONOR_USERDATA" \
            "GKI 5.15.178 官方 headers/symvers:$WORKDIR/official-headers"; do
    label="${pair%%:*}"; path="${pair#*:}"
    if [ -e "$path" ]; then echo "  [OK] $label -> $path"; else echo "  [--] $label 缺失 -> $path"; fi
done

echo
echo "说明：ARM64 编译工具链（clang/aarch64-gcc/pahole）需在 WSL2 Ubuntu 22.04+ 安装；"
echo "      启动阶段可用 Windows 原生 QEMU：run/run-qemu-win.bat（TCG+SDL，需先备齐镜像）。"

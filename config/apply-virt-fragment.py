#!/usr/bin/env python3
"""把 virt-fragment.config 严格叠加到 sheng 官方 kernel.config 上，生成 virt.config。

设计原则：
- 每个 fragment 里的 CONFIG_* 键必须在基线 config 中已存在（否则报错，防止拼错或 KMI 漂移）。
- 保留原文件中每一行的位置，只替换值行，不重排，便于与官方 kernel.config 做逐行 diff。
- 校验生成结果中 virt 必需项齐全，且 22 个 IPC 导出符号依赖的 CONFIG 均打开。
"""
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
BASE = HERE / "sheng-gki-5.15.178.config"
FRAG = HERE / "virt-fragment.config"
OUT = HERE / "virt.config"

KEY_RE = re.compile(r"^(?:#\s*)?(CONFIG_[A-Z0-9_]+)")


def parse_targets(text):
    """返回 {key: 目标整行}，以及有序 key 列表。"""
    targets = {}
    order = []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("# ---") or line.startswith("# QEMU") or line.startswith("# 生成"):
            continue
        if line.startswith("CONFIG_") or line.startswith("# CONFIG_"):
            m = KEY_RE.match(line)
            if not m:
                raise SystemExit(f"无法解析 fragment 行: {line!r}")
            key = m.group(1)
            if key in targets:
                raise SystemExit(f"fragment 中重复定义: {key}")
            targets[key] = line
            order.append(key)
    return targets, order


def main():
    base_lines = BASE.read_text(encoding="utf-8").splitlines()
    targets, order = parse_targets(FRAG.read_text(encoding="utf-8"))

    # 基线里 # CONFIG_DEVTMPFS is not set 时，依赖它的 CONFIG_DEVTMPFS_MOUNT 不会生成，
    # 因此显式允许这一项作为新增行追加（olddefconfig 会按依赖规范化）。
    allow_add = {"CONFIG_DEVTMPFS_MOUNT"}

    seen = {}
    out_lines = []
    for line in base_lines:
        m = KEY_RE.match(line)
        if m and m.group(1) in targets:
            key = m.group(1)
            if key in seen:
                raise SystemExit(f"基线 config 中重复定义 {key}，无法安全替换")
            seen[key] = True
            out_lines.append(targets[key])
        else:
            out_lines.append(line)

    missing = [k for k in order if k not in seen]
    if missing:
        illegal = [k for k in missing if k not in allow_add]
        if illegal:
            raise SystemExit("以下 fragment 键在基线 config 中不存在（请核对 KMI / 拼写）: " + ", ".join(illegal))
        out_lines.append("")
        out_lines.append("# added by virt fragment (依赖已开启项，由 olddefconfig 规范化)")
        for key in missing:
            out_lines.append(targets[key])
            seen[key] = True

    with OUT.open("w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(out_lines) + "\n")

    # 结果自检：必需 virt 项 + IPC 导出依赖
    values = {}
    for line in out_lines:
        m = KEY_RE.match(line)
        if m and line.startswith("CONFIG_") and "=" in line:
            values[m.group(1)] = line.split("=", 1)[1]
    required_on = [k for k in order if targets[k].startswith("CONFIG_") and "kvm-arm.mode" not in targets[k]]
    for key in required_on:
        if values.get(key) != "y":
            raise SystemExit(f"生成结果校验失败: {key} 期望 y，实际 {values.get(key)!r}")
    if "kvm-arm.mode=normal" not in values.get("CONFIG_CMDLINE", ""):
        raise SystemExit("生成结果校验失败: CONFIG_CMDLINE 未切到 kvm-arm.mode=normal")
    for key in ("# CONFIG_TRIM_UNUSED_KSYMS is not set", "# CONFIG_UNUSED_KSYMS_WHITELIST is not set"):
        if key not in out_lines:
            raise SystemExit(f"生成结果校验失败: 缺少 {key}")
    for key in ("CONFIG_ANDROID_BINDER_IPC", "CONFIG_SECURITY", "CONFIG_SECURITY_SELINUX",
                "CONFIG_KALLSYMS", "CONFIG_KALLSYMS_ALL", "CONFIG_MODULES", "CONFIG_CFI_CLANG",
                "CONFIG_EXT4_FS", "CONFIG_SERIAL_AMBA_PL011_CONSOLE", "CONFIG_DMA_SHARED_BUFFER"):
        if values.get(key) != "y":
            raise SystemExit(f"IPC/启动依赖缺失: {key}")

    print(f"OK: 生成 {OUT.name}（基线 {len(base_lines)} 行，改动 {len(order)} 项）")
    for key in order:
        print(f"  {key}: {targets[key]}")


if __name__ == "__main__":
    main()

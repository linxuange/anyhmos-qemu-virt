#!/usr/bin/env python3
"""基于 anyhmos_xiaomi_sheng 的 composer_vdi.cpp 生成 virtio-gpu 后端。

所有替换点都基于上游真实源码做精确匹配（每处必须唯一命中），并输出 unified diff
供审查。这样上游更新时可以重新运行本脚本并立刻发现不兼容的改动。
"""
import difflib
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
UPSTREAM = ROOT.parent / "anyhmos_xiaomi_sheng" / "compat" / "display" / "composer_vdi.cpp"
OUT_CPP = ROOT / "guest" / "composer_vdi_virt.cpp"
OUT_PATCH = ROOT / "guest" / "composer_vdi_virt.patch"

# (标签, 原片段, 新片段, 期望命中次数)
EDITS = [
    (
        "connector: 接受 VIRTUAL 并保留 DSI 兼容",
        "if (c->connection == DRM_MODE_CONNECTED && c->connector_type == DRM_MODE_CONNECTOR_DSI && c->count_modes) {",
        "if (c->connection == DRM_MODE_CONNECTED &&\n"
        "            (c->connector_type == DRM_MODE_CONNECTOR_VIRTUAL ||\n"
        "             c->connector_type == DRM_MODE_CONNECTOR_DSI) && c->count_modes) {",
        1,
    ),
    (
        "单平面与动态分辨率：去掉 secondPlane 与 3048x2032 硬编码",
        "if (!connector || !crtc || !plane || !secondPlane || mode.hdisplay != 3048 || mode.vdisplay != 2032 || drmModeCreatePropertyBlob(drm, &mode, sizeof(mode), &modeBlob)) {",
        "// virtio-gpu 通常只有 1 个 primary plane，且分辨率由 QEMU -device virtio-gpu-pci 决定\n"
        "    if (!connector || !crtc || !plane || mode.hdisplay < 640 || mode.vdisplay < 480 || drmModeCreatePropertyBlob(drm, &mode, sizeof(mode), &modeBlob)) {",
        1,
    ),
    (
        "vsync：virtio-gpu 下 monotonic 时间戳可能不可用，降级为软件周期",
        "if (drmGetCap(drm, DRM_CAP_TIMESTAMP_MONOTONIC, &monotonic) || !monotonic) {\n"
        "        Log(\"hardware vsync requires monotonic kernel timestamps\"); CleanupDrm(); return FAIL;\n"
        "    }",
        "if (drmGetCap(drm, DRM_CAP_TIMESTAMP_MONOTONIC, &monotonic) || !monotonic) {\n"
        "        Ace5Log(\"virtio-gpu monotonic timestamp unavailable; using software vsync period\");\n"
        "    }",
        1,
    ),
    (
        "扫描输出：单平面走全屏，双半屏保留给 DSI；fence/color_fill 属性可选",
        "#define PROP(object, type, name, value) valid &= Property(request, object, type, name, value) >= 0\n"
        "    PROP(connector, DRM_MODE_OBJECT_CONNECTOR, \"CRTC_ID\", crtc);\n"
        "    PROP(crtc, DRM_MODE_OBJECT_CRTC, \"MODE_ID\", modeBlob);\n"
        "    PROP(crtc, DRM_MODE_OBJECT_CRTC, \"ACTIVE\", 1);\n"
        "    if (retireFence) PROP(connector, DRM_MODE_OBJECT_CONNECTOR, \"RETIRE_FENCE\",\n"
        "        reinterpret_cast<uintptr_t>(retireFence));\n"
        "    // 层释放使用 CRTC 原生 fence，不复用连接器呈现 fence\n"
        "    if (releaseFence) PROP(crtc, DRM_MODE_OBJECT_CRTC, \"output_fence\",\n"
        "        reinterpret_cast<uintptr_t>(releaseFence));\n"
        "    // Partition the source exactly; no gap or duplicated column at the seam.\n"
        "    const int leftSourceWidth = crop.w / 2;\n"
        "    for (unsigned half = 0; half < 2; ++half) {\n"
        "        const uint32_t target = half ? secondPlane : plane;\n"
        "        const int sourceX = crop.x + (half ? leftSourceWidth : 0);\n"
        "        const int sourceWidth = half ? crop.w - leftSourceWidth : leftSourceWidth;\n"
        "        const uint32_t outputWidth = mode.hdisplay / 2;\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"FB_ID\", fb);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"CRTC_ID\", crtc);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"SRC_X\", uint64_t(sourceX) << 16);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"SRC_Y\", uint64_t(crop.y) << 16);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"SRC_W\", uint64_t(sourceWidth) << 16);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"SRC_H\", uint64_t(crop.h) << 16);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"CRTC_X\", half * outputWidth);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"CRTC_Y\", 0);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"CRTC_W\", outputWidth);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"CRTC_H\", mode.vdisplay);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"color_fill\", 0);\n"
        "        if (opaque || planeRulesApplied) valid &= PlaneBlendProperties(request, half, opaque);\n"
        "    }\n"
        "#undef PROP",
        "#define PROP(object, type, name, value) valid &= Property(request, object, type, name, value) >= 0\n"
        "    // virtio-gpu 不提供 RETIRE_FENCE / output_fence / color_fill，缺属性时跳过而非判失败\n"
        "    #define OPT(object, type, name, value) (void)Property(request, object, type, name, value)\n"
        "    PROP(connector, DRM_MODE_OBJECT_CONNECTOR, \"CRTC_ID\", crtc);\n"
        "    PROP(crtc, DRM_MODE_OBJECT_CRTC, \"MODE_ID\", modeBlob);\n"
        "    PROP(crtc, DRM_MODE_OBJECT_CRTC, \"ACTIVE\", 1);\n"
        "    if (retireFence) OPT(connector, DRM_MODE_OBJECT_CONNECTOR, \"RETIRE_FENCE\",\n"
        "        reinterpret_cast<uintptr_t>(retireFence));\n"
        "    if (releaseFence) OPT(crtc, DRM_MODE_OBJECT_CRTC, \"output_fence\",\n"
        "        reinterpret_cast<uintptr_t>(releaseFence));\n"
        "    // secondPlane==0 时走单平面全屏扫描；否则保持 sheng 双 DSI 半屏拆分\n"
        "    const unsigned halves = secondPlane ? 2 : 1;\n"
        "    const int leftSourceWidth = crop.w / 2;\n"
        "    for (unsigned half = 0; half < halves; ++half) {\n"
        "        const uint32_t target = half ? secondPlane : plane;\n"
        "        const int sourceX = halves == 1 ? crop.x : crop.x + (half ? leftSourceWidth : 0);\n"
        "        const int sourceWidth = halves == 1 ? crop.w : (half ? crop.w - leftSourceWidth : leftSourceWidth);\n"
        "        const uint32_t outputWidth = halves == 1 ? mode.hdisplay : mode.hdisplay / 2;\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"FB_ID\", fb);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"CRTC_ID\", crtc);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"SRC_X\", uint64_t(sourceX) << 16);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"SRC_Y\", uint64_t(crop.y) << 16);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"SRC_W\", uint64_t(sourceWidth) << 16);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"SRC_H\", uint64_t(crop.h) << 16);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"CRTC_X\", halves == 1 ? 0 : int(half * outputWidth));\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"CRTC_Y\", 0);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"CRTC_W\", outputWidth);\n"
        "        PROP(target, DRM_MODE_OBJECT_PLANE, \"CRTC_H\", mode.vdisplay);\n"
        "        OPT(target, DRM_MODE_OBJECT_PLANE, \"color_fill\", 0);\n"
        "        if (opaque || planeRulesApplied) valid &= PlaneBlendProperties(request, half, opaque);\n"
        "    }\n"
        "#undef OPT\n"
        "#undef PROP",
        1,
    ),
    (
        "单层判定：允许单平面，不要求偶数宽",
        "if (!plane || !secondPlane || plane == secondPlane || (mode.hdisplay & 1)) return \"planes\";",
        "if (!plane || (secondPlane && plane == secondPlane)) return \"planes\";",
        1,
    ),
    (
        "关屏：plane 列表跳过 0 值",
        "for (uint32_t target : {plane, secondPlane}) {\n"
        "            valid &= Property(request, target, DRM_MODE_OBJECT_PLANE, \"FB_ID\", 0) >= 0;\n"
        "            valid &= Property(request, target, DRM_MODE_OBJECT_PLANE, \"CRTC_ID\", 0) >= 0;\n"
        "        }",
        "for (uint32_t target : {plane, secondPlane}) {\n"
        "            if (!target) continue;\n"
        "            valid &= Property(request, target, DRM_MODE_OBJECT_PLANE, \"FB_ID\", 0) >= 0;\n"
        "            valid &= Property(request, target, DRM_MODE_OBJECT_PLANE, \"CRTC_ID\", 0) >= 0;\n"
        "        }",
        1,
    ),
    (
        "背光：virtio-gpu 无 panel0-backlight，改为虚拟亮度状态",
        "int ReadPanelValue(const char *name, uint32_t &value)\n"
        "{\n"
        "    char path[160]; snprintf(path,sizeof(path),\"/sys/class/backlight/panel0-backlight/%s\",name);\n"
        "    FILE *file=fopen(path,\"r\"); if(!file)return FAIL;\n"
        "    unsigned n=0; int result=fscanf(file,\"%u\",&n); fclose(file);\n"
        "    if(result!=1)return FAIL; value=n; return OK;\n"
        "}\n"
        "extern \"C\" int32_t GetDisplayBacklight(uint32_t id, uint32_t &level)\n"
        "{\n"
        "    DEVICE_LOCK(id); uint32_t maximum=0,native=0;\n"
        "    if(ReadPanelValue(\"max_brightness\",maximum)||!maximum||ReadPanelValue(\"brightness\",native)||native>maximum)return FAIL;\n"
        "    level=(uint64_t(native)*65535+maximum/2)/maximum; return OK;\n"
        "}\n"
        "extern \"C\" int32_t SetDisplayBacklight(uint32_t id, uint32_t level)\n"
        "{\n"
        "    DEVICE_LOCK(id);\n"
        "    Metric(\"BACKLIGHT_REQUEST raw=%u supported_max=65535\", level);\n"
        "    if(level>65535){Metric(\"BACKLIGHT_REJECT raw=%u\",level);return INVALID;}\n"
        "    uint32_t maximum=0;\n"
        "    if(ReadPanelValue(\"max_brightness\",maximum)||!maximum)return FAIL;\n"
        "    uint32_t native=(uint64_t(level)*maximum+32767)/65535;\n"
        "    int fd=open(\"/sys/class/backlight/panel0-backlight/brightness\",O_WRONLY|O_CLOEXEC);\n"
        "    if(fd<0)return FAIL; char text[32]; int length=snprintf(text,sizeof(text),\"%u\\n\",native);\n"
        "    ssize_t written; do{written=write(fd,text,length);}while(written<0&&errno==EINTR); int saved=errno;close(fd);errno=saved;\n"
        "    if(written!=length)return FAIL; uint32_t observed=0;\n"
        "    if(ReadPanelValue(\"brightness\",observed)||observed!=native)return FAIL;\n"
        "    Metric(\"BACKLIGHT_APPLIED raw=%u native=%u max=%u verified=%u\",level,native,maximum,observed);Ace5Log(\"backlight level=%u native=%u max=%u verified=%u\",level,native,maximum,observed);return OK;\n"
        "}",
        "// virtio-gpu 无物理背光节点：优先读 sysfs，缺失时维持内存虚拟亮度\n"
        "static uint32_t virtualBacklight = 65535;\n"
        "int ReadPanelValue(const char *name, uint32_t &value)\n"
        "{\n"
        "    char path[160]; snprintf(path,sizeof(path),\"/sys/class/backlight/panel0-backlight/%s\",name);\n"
        "    FILE *file=fopen(path,\"r\"); if(!file)return FAIL;\n"
        "    unsigned n=0; int result=fscanf(file,\"%u\",&n); fclose(file);\n"
        "    if(result!=1)return FAIL; value=n; return OK;\n"
        "}\n"
        "extern \"C\" int32_t GetDisplayBacklight(uint32_t id, uint32_t &level)\n"
        "{\n"
        "    DEVICE_LOCK(id); uint32_t maximum=0,native=0;\n"
        "    if(ReadPanelValue(\"max_brightness\",maximum)||!maximum||ReadPanelValue(\"brightness\",native)||native>maximum){\n"
        "        level = virtualBacklight; return OK;\n"
        "    }\n"
        "    level=(uint64_t(native)*65535+maximum/2)/maximum; virtualBacklight=level; return OK;\n"
        "}\n"
        "extern \"C\" int32_t SetDisplayBacklight(uint32_t id, uint32_t level)\n"
        "{\n"
        "    DEVICE_LOCK(id);\n"
        "    Metric(\"BACKLIGHT_REQUEST raw=%u supported_max=65535\", level);\n"
        "    if(level>65535){Metric(\"BACKLIGHT_REJECT raw=%u\",level);return INVALID;}\n"
        "    uint32_t maximum=0;\n"
        "    if(ReadPanelValue(\"max_brightness\",maximum)||!maximum){ virtualBacklight=level; return OK; }\n"
        "    uint32_t native=(uint64_t(level)*maximum+32767)/65535;\n"
        "    int fd=open(\"/sys/class/backlight/panel0-backlight/brightness\",O_WRONLY|O_CLOEXEC);\n"
        "    if(fd<0){ virtualBacklight=level; return OK; }\n"
        "    char text[32]; int length=snprintf(text,sizeof(text),\"%u\\n\",native);\n"
        "    ssize_t written; do{written=write(fd,text,length);}while(written<0&&errno==EINTR); int saved=errno;close(fd);errno=saved;\n"
        "    if(written!=length)return FAIL; uint32_t observed=0;\n"
        "    if(ReadPanelValue(\"brightness\",observed)||observed!=native)return FAIL;\n"
        "    virtualBacklight=level;\n"
        "    Metric(\"BACKLIGHT_APPLIED raw=%u native=%u max=%u verified=%u\",level,native,maximum,observed);Ace5Log(\"backlight level=%u native=%u max=%u verified=%u\",level,native,maximum,observed);return OK;\n"
        "}",
        1,
    ),
    (
        "设备能力名称",
        "DEVICE_LOCK(id); info = {}; info.name = \"Sheng DSI\";",
        "DEVICE_LOCK(id); info = {}; info.name = \"VirtIO GPU\";",
        1,
    ),
]


def main():
    if not UPSTREAM.is_file():
        raise SystemExit(f"找不到上游源码: {UPSTREAM}")
    src = UPSTREAM.read_text(encoding="utf-8")
    out = src
    for label, old, new, expected in EDITS:
        count = out.count(old)
        if count != expected:
            raise SystemExit(f"替换点未唯一命中[{label}]: 期望 {expected}，实际 {count}")
        out = out.replace(old, new, expected)
        print(f"  [OK] {label}")
    with OUT_CPP.open("w", encoding="utf-8", newline="\n") as fh:
        fh.write(out)
    diff = "".join(difflib.unified_diff(
        src.splitlines(keepends=True), out.splitlines(keepends=True),
        fromfile="a/compat/display/composer_vdi.cpp",
        tofile="b/guest/composer_vdi_virt.cpp",
    ))
    with OUT_PATCH.open("w", encoding="utf-8", newline="\n") as fh:
        fh.write(diff)
    print(f"生成 {OUT_CPP.name} ({len(out.splitlines())} 行) 与 {OUT_PATCH.name} ({len(diff.splitlines())} 行 diff)")


if __name__ == "__main__":
    main()

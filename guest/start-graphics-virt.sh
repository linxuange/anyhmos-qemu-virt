#!/busybox sh
# guest 内图形启动：替代上游 runtime/compat/graphics/start-graphics-v116.sh
# 差异：去掉 msm_kgsl / gpucc-kalama / /dev/kgsl-3d0；改用 virtio-gpu (/dev/dri/card0) + Mesa lavapipe。
set -eu
B=/busybox
R=/hmos-root
export PATH=/usr/bin:/bin:/sbin:$B

[ -c /dev/dri/card0 ] || { echo "[virt-gfx] /dev/dri/card0 缺失"; exit 1; }
[ -c /dev/dma_heap/system ] || echo "[virt-gfx] warn: /dev/dma_heap/system 缺失"

# virtio-gpu 用标准 DRM/KMS，无需 kgsl 节点与高通 GPU 调频驱动
# Mesa 侧选择 lavapipe（Vulkan 软件渲染）+ Zink（OpenGL over Vulkan），
# 与上游 Turnip(Adreno) 的差异只在 ICD/环境变量，见 virt-compat.env。
"$B" chroot "$R" /system/bin/param set sheng.debug.start.render true
"$B" chroot "$R" /system/bin/param set sheng.debug.start.installs true
"$B" sleep 2
"$B" ps | "$B" grep -E 'render_service|composer|access_token|installs' || :
echo "[virt-gfx] composer backend=virtio-gpu resolution=$(cat /sys/class/drm/card0-DRM-VIRTUAL/modes 2>/dev/null | head -1 || echo dynamic)"

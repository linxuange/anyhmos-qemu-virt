# 云端/本地 Docker 一键编译环境：ARM64 GKI 内核 + IPC 模块 + QEMU 冒烟
# 用法（在任意有 Docker 的 Linux 主机）：
#   docker build -t anyhmos-virt .
#   docker run --rm -v "$PWD/out:/work/out" anyhmos-virt
# 说明：需联网访问 android.googlesource.com / ci.android.com / git.kernel.org。
FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        git python3 curl make cmake gcc g++ bison flex bc libssl-dev \
        libelf-dev libdw-dev libncurses-dev pkg-config \
        kmod cpio gzip xz-utils ca-certificates \
        gcc-aarch64-linux-gnu g++-aarch64-linux-gnu \
        qemu-system-arm \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work
# 复制脚手架 + 上游 compat/ipc（构建 IPC 模块所需）
COPY anyhmos-qemu-virt/ /work/anyhmos-qemu-virt/
COPY anyhmos_xiaomi_sheng/compat/ipc/ /work/anyhmos_xiaomi_sheng/compat/ipc/

WORKDIR /work/anyhmos-qemu-virt
CMD ["bash", "scripts/cloud-build.sh"]

# anyhmos-qemu-virt · 第一阶段脚手架

把 `anyhmos_xiaomi_sheng`（小米平板 6S Pro / 骁龙 8 Gen2 上跑 HarmonyOS NEXT 用户态）这套
**「GKI 5.15.178 通用内核 + 鸿蒙用户态 + 独立 IPC 兼容层」** 路线搬进 QEMU virt 的第一阶段可执行脚手架。

> 目标不是「把闭源鸿蒙固件塞进 VM」，而是**换底座**：内核 / 图形 / 外设全换成通用件（virtio），
> 只保留上游可复用的用户态与 IPC 层。这是三个样本（闭源鸿蒙 7 PC / L410 / anyhmos_sheng）里离 QEMU 最近的一条。

## 结构

| 路径 | 作用 |
|---|---|
| `config/sheng-gki-5.15.178.config` | 从上游同步的官方 GKI 内核基线（6958 行） |
| `config/virt-fragment.config` | QEMU virt 差异项（23 项，逐条对照基线原文） |
| `config/apply-virt-fragment.py` | 严格叠加并校验，生成 `config/virt.config` |
| `config/build.env` | 钉死 commit / 路径 / QEMU 参数 |
| `kernel/sheng_hmos_exports.c` / `.h` / `.patch` | 22 个函数指针的 CFI 导出表（同步自上游 overlay） |
| `scripts/build-kernel-virt.sh` | 拉 GKI 5.15.178 + 打导出补丁 + 编译 `Image` / `virt.dtb` |
| `scripts/build-ipc-ko.sh` | 编译并审计 `sheng_hmos_ipc.ko`（CFI / vermagic / 符号版本） |
| `scripts/make-composer-virt.py` | 从上游 `composer_vdi.cpp` 生成 virtio-gpu 版（8 处精确改造） |
| `guest/composer_vdi_virt.cpp` / `.patch` | 生成结果 + 可审查 diff |
| `scripts/build-composer-virt.sh` | 交叉编译 composer VDI `.so` |
| `scripts/build-rootfs.sh` | 组装 initrd（PID1 + ipc.ko + compat 资产） |
| `initrd/init` | PID1：挂载 virtio → 加载 ipc.ko → 组装 `/compat` → 切鸿蒙 init |
| `guest/start-graphics-virt.sh` / `virt-compat.env` | guest 侧图形与外设覆盖配置 |
| `run/run-qemu.sh` | QEMU virt 启动脚本（Linux/WSL2；自动识别 Windows 降级，支持 `--dry-run`） |
| `run/run-qemu-win.bat` | Windows 原生 QEMU 启动脚本（TCG + SDL，双击可跑，支持 `--dry-run`） |
| `scripts/cloud-build.sh` | 云端一键构建入口（kernel → ipc → 冒烟启动） |
| `scripts/cloud-smoke-boot.sh` / `scripts/smoke-init.c` | QEMU TCG 冒烟启动（最小 aarch64 静态 PID1，验证内核+virtio+ipc.ko） |
| `.github/workflows/build-virt.yml` | GitHub Actions 免费云端 Ubuntu runner 自动编译并上传产物 |
| `Dockerfile` | 任意 Docker 主机的一键编译镜像 |
| `scripts/preflight.sh` | 环境与脚手架自检 |

## 关键改造（对照上游）

1. **内核**：`CONFIG_ARCH_VEXPRESS=y` + virtio-blk/net/console/input/gpu/sound/dma-buf +
   `CONFIG_DRM_VIRTIO_GPU=y` + `CONFIG_DMABUF_HEAPS_SYSTEM=y`；关闭 `TRIM_UNUSED_KSYMS`
   保证 22 个符号导出；保留 GKI KMI、CFI 与 SELinux。
2. **IPC**：`sheng_hmos_ipc.ko` 通过 `__symbol_get("sheng_hmos_ipc_api_v1")` 拿内核函数指针表，
   **不改内核 UAPI、不注册第二个 binderfs** —— 这是比 L410 kretprobe 干净一个量级的关键。
3. **图形**：`composer_vdi.cpp` 8 处改造 —— 接受 `DRM_MODE_CONNECTOR_VIRTUAL`、去掉 `3048x2032`
   与双半屏硬编码（单平面全屏扫描保留双 DSI 分支）、fence/`color_fill` 属性可选、vsync 降级、
   虚拟背光、能力名改 `VirtIO GPU`。Mesa 侧 Turnip(Adreno) → lavapipe + Zink。
4. **外设**：kgsl / nvt 触控 / qcom audio / qca Wi-Fi → virtio-input / virtio-sound / virtio-net + 打桩。
5. **安全链**：无 TEE，沿用软件 HUKS + 本机开发签名 + BMS token 提权（同 L410 那套「与驱动无关」的信任链）。

## 执行顺序（在 WSL2 Ubuntu 22.04+，需联网拉 AOSP）

```sh
cd anyhmos-qemu-virt
make check                 # 静态自检（当前 Windows 环境即可跑）
# 准备外部输入：images/donor_super.img、images/userdata.img、AArch64 busybox
make kernel                # 需要 clang-r450784e + pahole v1.23 + cmake
make ipc                   # 产出 out/sheng_hmos_ipc.ko
SHENG_SDK=/path/to/native AARCH64_CC=aarch64-linux-gnu-g++ make composer
BUSYBOX_BIN=/path/to/aarch64-busybox make rootfs
make dry-run               # 校验 QEMU 命令拼装
make run                   # 启动（需 qemu-system-aarch64）
```

## 外部输入清单（均不随仓库分发）

- **donor super 镜像**：MatePad Air HarmonyOS 的 `system/vendor/sys_prod`，打包为 QEMU 可挂的 raw/ext4 盘（`images/donor_super.img`）。
- **userdata ext4 镜像**：全新格式化为 ext4 即可。
- **AArch64 静态 busybox**（放 `initrd` 的 `/busybox`）。
- **Harmony native SDK 6.0.0.47** + AArch64 交叉工具链 + libdrm 头/库。
- 宿主机：`qemu-system-aarch64`（>= 8.0）、`clang-r450784e`、`pahole v1.23`、`cmake`、`cpio`。

## Windows 原生 QEMU：能用，但只覆盖「运行」阶段

关键是把 **build（编译）** 和 **run（启动）** 分开看：

| 阶段 | Windows 原生能做吗 | 原因 |
|---|---|---|
| **编译内核 / ipc.ko / composer.so** | ❌ 不行 | Linux 内核 Kbuild 依赖 GNU make / bash / perl / pahole / dtc / clang 交叉工具链，需在 WSL2 或 Linux 主机完成 |
| **启动 QEMU virt 跑起 guest** | ✅ **可以** | 官方 Windows 构建 `qemu-system-aarch64.exe` 支持 `virt` + TCG 软件模拟 aarch64，不需 KVM / WSL / Hyper-V |

Windows 相对 Linux 的自动降级（脚本已处理）：
- `accel=tcg`（无 KVM）、`-display sdl,gl=on`（无 GTK）、`-audiodev none`（无 ALSA）、去掉 9p 共享盘（Windows QEMU 一般未编 9pfs）。
- 装好 Windows 版 QEMU（如 `scoop install qemu` / `choco install qemu`，确保 PATH 里有 `qemu-system-aarch64.exe`）后：
  ```bat
  run\run-qemu-win.bat --dry-run   :: 校验命令拼装，无需 QEMU
  run\run-qemu-win.bat             :: 正常启动（默认 2G/2 核 TCG，调试引导用）
  ```
  或用 Git Bash：`bash run/run-qemu.sh --dry-run`（会自动识别 Windows 并套用降级参数）。
- TCG 纯软件模拟较慢（首次引导到桌面可能数分钟到十几分钟），能跑通 ≠ 流畅；要加速只能上 Linux/KVM 宿主。
- 若 QEMU 提示缺 SDL2 或想关 GL，设 `set QEMU_WIN_DISPLAY=sdl`。

## 云端构建（本机 Windows 无工具链时的正解）

**推仓库 + 触发的完整命令见 [CLOUD-QUICKSTART.md](CLOUD-QUICKSTART.md)。** 摘要：只需推本目录，
workflow 自动 checkout 上游 `compat/ipc`；push 到 `main` 即触发，或在 Actions 手动 Run workflow。

编译阶段要的是 Linux + AOSP 工具链，放云端最省事，且**不花本机空间**：

- **GitHub Actions（零成本，推荐）**：把脚手架 + 上游 `anyhmos_xiaomi_sheng` 推到自己的 GitHub 仓库，
  workflow 会在免费的 `ubuntu-22.04` runner 上跑 `cloud-build.sh`，编译内核与 IPC 模块、完成 QEMU TCG
  冒烟启动，并把 `Image / virt.dtb / sheng_hmos_ipc.ko / smoke-serial.log` 打包成 artifact 供下载。
  也可本地装 `gh` 后 `gh workflow run build-virt`。
- **Docker（任意有 Docker 的云主机 / 本机）**：在 `D:\WorkBuddy\harmony-qemu\` 下执行
  `docker build -f anyhmos-qemu-virt/Dockerfile -t anyhmos-virt .`，
  再 `docker run --rm -v "$PWD/anyhmos-qemu-virt/out:/work/out" anyhmos-virt`。
- **云端能实测到的最深程度**：内核编译通过 + `sheng_hmos_ipc.ko` 通过 CFI/vermagic/符号版本审计 +
  QEMU 里内核真正 boot 到 PID1、枚举 virtio、加载 ipc.ko（即 KMI 与 22 符号导出表验证通过）。
- **云端做不到的**：composer 需要闭源 `SHENG_SDK`、rootfs 需要 donor `super` 镜像——这两样下载产物
  回到本地后，用 Windows QEMU 或 WSL2 接上闭源资产才能继续到鸿蒙桌面。

## 当前环境状态

项目已迁至 `D:\WorkBuddy\harmony-qemu\`（C 盘空间紧张，四个仓库共 ~12MB 全量搬移并校验）。
当前 Windows 工作区可完成**全部静态校验**（配置一致性、8 处源码改造、脚本语法、QEMU 命令拼装）；
因无 ARM64 交叉工具链 / WSL 执行权限 / donor 镜像，**无法在本机产出可启动镜像**——但装上 Windows 版 QEMU
后，`run-qemu-win.bat` 可直接用于启动阶段；编译阶段仍需 WSL2/Linux 主机 + 上述外部输入。

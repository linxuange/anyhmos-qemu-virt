@echo off
rem ============================================================================
rem Stage D (Windows native QEMU): boot QEMU virt
rem   guest = GKI 5.15.178 + HarmonyOS NEXT userspace
rem
rem Windows vs Linux automatic downgrades (prevents QEMU from aborting):
rem   - accel  : no KVM, force tcg (pure software aarch64, no WSL/Hyper-V needed)
rem   - display: no GTK, use sdl (Windows QEMU builds ship SDL2)
rem   - audio  : no ALSA, use audiodev=none (guest still sees virtio-sound)
rem   - 9p     : Windows QEMU usually lacks 9pfs, drop the shared dir;
rem              to pass files into guest, pack them into initrd/rootfs instead
rem
rem Usage:
rem   run-qemu-win.bat             normal boot
rem   run-qemu-win.bat --dry-run   print assembled command only (no QEMU needed)
rem
rem Defaults to 2G/2cpu for TCG boot debugging; raise via env vars:
rem   set QEMU_WIN_RAM=4G & set QEMU_WIN_SMP=4 & run-qemu-win.bat
rem ============================================================================
setlocal enabledelayedexpansion

set "ROOT=%~dp0.."
if not defined OUTDIR set "OUTDIR=%ROOT%\out"
if not defined INITRD_IMG set "INITRD_IMG=%OUTDIR%\initrd.img"
if not defined DISK_IMG set "DISK_IMG=%OUTDIR%\harmony-virt.img"
if not defined DONOR_USERDATA set "DONOR_USERDATA=%ROOT%\images\userdata.img"

if not defined QEMU_BIN set "QEMU_BIN=qemu-system-aarch64.exe"
if not defined QEMU_WIN_RAM set "QEMU_WIN_RAM=2G"
if not defined QEMU_WIN_SMP set "QEMU_WIN_SMP=2"
if not defined QEMU_WIN_DISPLAY set "QEMU_WIN_DISPLAY=sdl,gl=on"
set "QEMU_RAM=%QEMU_WIN_RAM%"
set "QEMU_SMP=%QEMU_WIN_SMP%"
set "QEMU_CPU=max"
set "QEMU_DISPLAY=%QEMU_WIN_DISPLAY%"

set "DRY_RUN=0"
if /i "%~1"=="--dry-run" set "DRY_RUN=1"

rem --- image presence check ---
for %%F in ("%OUTDIR%\Image" "%OUTDIR%\virt.dtb" "%INITRD_IMG%" "%DISK_IMG%") do (
    if not exist "%%~F" (
        echo [virt-port] ERROR: missing image: %%~F
        echo [virt-port]        finish the build stage first on Linux/WSL2, or check images dir
        exit /b 1
    )
)

rem --- kernel cmdline (override built-in CONFIG_CMDLINE kvm-arm.mode=protected) ---
set "CMDLINE=console=ttyAMA0 earlycon=pl011,0x09000000 root=/dev/vda ro init=/init androidboot.hardware=virt_hmos androidboot.selinux=permissive cgroup_disable=pressure kvm-arm.mode=normal stack_depot_disable=on render_service.enable_virtio_gpu=1"

set "CMD="
set "CMD=!CMD! "%QEMU_BIN%""
set "CMD=!CMD! -machine virt,accel=tcg,gic-version=3"
set "CMD=!CMD! -cpu %QEMU_CPU% -m %QEMU_RAM% -smp %QEMU_SMP%"
set "CMD=!CMD! -kernel "%OUTDIR%\Image""
set "CMD=!CMD! -dtb "%OUTDIR%\virt.dtb""
set "CMD=!CMD! -initrd "%INITRD_IMG%""
set "CMD=!CMD! -append "%CMDLINE%""
set "CMD=!CMD! -display %QEMU_DISPLAY%"
set "CMD=!CMD! -serial stdio"
set "CMD=!CMD! -monitor telnet:127.0.0.1:5554,server,nowait"
rem graphics: virtio-gpu (EDID dynamic resolution, matches composer_vdi_virt.cpp)
set "CMD=!CMD! -device virtio-gpu-pci,edid=on"
rem main disk: donor super (system/vendor/sys_prod packed as raw)
set "CMD=!CMD! -drive "file=%DISK_IMG%,if=none,id=super,format=raw,readonly=on""
set "CMD=!CMD! -device virtio-blk-pci,drive=super,bootindex=1"

if exist "%DONOR_USERDATA%" (
    set "CMD=!CMD! -drive "file=%DONOR_USERDATA%,if=none,id=userdata,format=raw""
    set "CMD=!CMD! -device virtio-blk-pci,drive=userdata"
)

rem network: virtio-net + port forward (hdc / COM probe debug channel)
set "CMD=!CMD! -netdev "user,id=net0,hostfwd=tcp::5555-:5555,hostfwd=tcp::6666-:6666""
set "CMD=!CMD! -device virtio-net-pci,netdev=net0"
rem input: virtio-tablet + virtio-keyboard (replaces nvt touch)
set "CMD=!CMD! -device virtio-tablet-pci"
set "CMD=!CMD! -device virtio-keyboard-pci"
rem audio: Windows has no ALSA, use none backend to keep virtio-sound device
set "CMD=!CMD! -audiodev none,id=a0"
set "CMD=!CMD! -device virtio-sound-pci,audiodev=a0"

if "%DRY_RUN%"=="1" (
    echo %CMD%
    exit /b 0
)

echo [virt-port] Starting Windows QEMU (TCG software emulation, first boot may take minutes)...
%CMD%

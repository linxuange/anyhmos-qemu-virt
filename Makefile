# 第一阶段脚手架总入口；真正的 ARM64 编译/仿真在 WSL2 Ubuntu 22.04+ 中执行
.PHONY: check preflight kernel ipc composer rootfs run dry-run clean

check: preflight

preflight:
	bash scripts/preflight.sh

kernel:
	bash scripts/build-kernel-virt.sh

ipc:
	bash scripts/build-ipc-ko.sh

composer:
	bash scripts/build-composer-virt.sh

rootfs:
	bash scripts/build-rootfs.sh

run:
	bash run/run-qemu.sh

dry-run:
	bash run/run-qemu.sh --dry-run

clean:
	rm -rf work out

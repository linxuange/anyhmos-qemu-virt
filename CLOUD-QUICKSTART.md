# 云端编译速通：推仓库 + 触发

只需推 `anyhmos-qemu-virt/` 这一个目录。workflow 会自动 checkout 上游
`AnyHarmonyOSNext/anyhmos_xiaomi_sheng` 的 `compat/ipc`，不用手动带上游。

## 0. 前置（一次）

在 GitHub 新建一个**空仓库**（例如 `anyhmos-qemu-virt`），**不要**勾选
Add a README / license / .gitignore，否则首次 push 会因历史不一致被拒。
若用 HTTPS 推送，准备一个 Personal Access Token（fine-grained，勾 `Contents: Read/Write`；
或 classic 勾 `repo`），代替下面 `<TOKEN>`。

## 1. 本地初始化并推送（Git Bash / 本项目目录）

```bash
cd "D:/WorkBuddy/harmony-qemu/anyhmos-qemu-virt"

git init -b main
git config user.name "linxuange"
git config user.email "2674294860@qq.com"

git add .
git commit -m "anyhmos-qemu-virt: phase-1 scaffold + cloud build"
git remote add origin https://github.com/linxuange/anyhmos-qemu-virt.git
git push -u origin main
```

> 如果提示 `Authentication failed`，用带 token 的 URL：
> `git remote set-url origin https://<TOKEN>@github.com/linxuange/anyhmos-qemu-virt.git`
> 然后重新 `git push -u origin main`。
> 如果 `.gitattributes` 生效前已有 CRLF 文件，可先 `git add --renormalize .` 再 commit。

## 2. 触发云端构建（二选一）

- **自动**：上一步 `git push` 到 `main` 会立刻触发（`on: push: branches: [main, master]`）。
- **手动**：进仓库 → **Actions** 标签 → 左侧选 **build-virt (cloud)** → 右上 **Run workflow** → **Run**。
  （装有 `gh` 时可 `gh workflow run build-virt`）

## 3. 看日志与取产物

1. Actions 里点开这次运行 → `build` 任务，实时看 `cloud-build.sh` 输出；
   冒烟成功会在日志里看到：
   `[virt-smoke] IPCPROBE: sheng_hmos_ipc.ko LOADED (CFI/KMI/export-table OK)`
   `[virt-smoke] RESULT: SMOKE COMPLETE`
2. 运行结束，页面底部 **Artifacts** → 下载 `virt-build-out`，含：
   - `Image`、`virt.dtb`、`Module.symvers`
   - `sheng_hmos_ipc.ko`（已过 CFI/vermagic/符号版本审计）
   - `smoke-initrd.img`、`smoke-serial.log`（QEMU 串口日志，证明内核真起来了）
   - `*-sha256.txt` 等审计文件

## 4. 产物拿回本地后

把 `Image` / `virt.dtb` 放进 `out/`，再按 README 接上闭源
`SHENG_SDK` 与 donor `super` 镜像完成 `make composer && make rootfs`，
最后 `run-qemu-win.bat` 启动。

## 常见坑

| 现象 | 处理 |
|---|---|
| push 被拒 `fetch first` | 建仓库时勾了初始文件；删掉仓库重建为空仓库，或先 `git pull --rebase` |
| 认证失败 | 用 `<TOKEN>` 形式 URL，或改配 SSH key |
| Actions 卡在拉 AOSP | 首次拉 `kernel/common` + clang 约几分钟，属正常；180 分钟超时足够 |
| 想重跑 | Actions → 对应运行 → **Re-run all jobs**，或手动 **Run workflow** |

# RDK X5 桌面加速配置记录

日期：2026-08-25

## 配置前状态

- 系统：RDKOS 3.5.0 / Ubuntu 22.04.5 / Linux 6.1.83 / aarch64。
- GPU 节点：`card0` 使用 `galcore`，`card1` 使用 `vs-drm`。
- Xorg：已加载 `modesetting`，`kmsdev=/dev/dri/card1`，`AccelMethod=glamor`。
- Xorg 日志：`glamor X acceleration enabled on Vivante GC8000L`。
- EGL：`EGL vendor string: Vivante Corporation`。
- HDMI：最初为 `1920x1080@60.00Hz`，后因桌面和浏览器软件渲染负载较高，默认改为 `1280x720@60.00Hz`。
- EDID 显示设备名称：`HD TO USB`。
- Xfce：合成器开启，RDK 厂商配置将 `vblank_mode` 设为 `off`。
- GLX：Mesa 尝试加载不存在的 `vs-drm_dri.so` 后回退到 `llvmpipe`；本项目以厂商 EGL 与 Xorg glamor 作为桌面 GPU 验收依据。

## 一键脚本执行内容

1. 启用 RDK 官方 GPU 桌面 Xorg 配置。
2. 固定 HDMI 输出与 1280x720 首选分辨率。
3. 当前会话和后续 Xfce 登录均强制设置 720p60。
4. 确保用户拥有 DRM 设备组权限。
5. 保持 Xfce 合成器开启，避免窗口拖动时出现残影。
6. 在 `/var/backups/rdk-x5-desktop-*` 备份系统配置。
7. 在 `records/` 保存执行和验收日志。

## 重要结论

RDK HDMI 输出模式和采集预览帧率是两件事。`xrandr` 已确认 RDK 输出 60Hz；如果 HDMI 转 USB 采集端仍显示或感知为 24/30fps，需要调整采集卡格式/预览软件，或使用直连显示器验证。

## 配置后状态

- RDK 官方 GPU 桌面配置保持启用，Vivante EGL 与 Xorg glamor 验收通过。
- Xfce 合成器保持开启；曾尝试关闭，但会导致窗口拖动残影，因此已撤销该项修改。
- 已写入 `/etc/X11/xorg.conf.d/1-resolution.conf`，首选模式为 1280x720。
- 已安装 `/usr/local/bin/rdk-x5-force-720p60`，并由 Xfce 自动启动为 HDMI 热插拔监视器。
- 重新连接 HDMI 采集设备后，监视器会自动选择 1280x720@60Hz。
- 2026-08-25 已在实机应用 720p60，实时 `xrandr` 验收通过；迁移前配置备份在 `/var/backups/rdk-x5-desktop-20260825-044250`。
- 系统备份：`/var/backups/rdk-x5-desktop-20260825-032620` 和 `/var/backups/rdk-x5-desktop-20260825-032717`。
- 完整执行验收日志位于 `records/`。

## GPU 与 Firefox 性能复核

- Firefox 141 的所有进程均未打开 `/dev/dri/*`，实际使用软件 WebRender/`llvmpipe`。
- 强制 Firefox 使用 EGL/WebRender 的隔离测试失败：Firefox 无法按其预期方式创建 Vivante EGL 上下文，因此没有写入用户 Firefox 配置。
- 原生 `glmark2-es2` 成功识别 `Vivante GC8000L`。
- 1920x1080 离屏结果：desktop blur 48fps、build 750fps、texture 607fps，综合分数 468。
- 结论：20fps 主要是 Firefox 与 RDK Vivante 用户态驱动不兼容造成的软件渲染，不代表 HDMI 信号频率或 GPU 原生 GLES 性能只有 20fps。

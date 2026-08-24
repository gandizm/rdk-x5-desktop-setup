# RDK X5 GPU 桌面与 HDMI 720p60 一键配置

适用于 D-Robotics RDK X5、RDKOS 3.x、Ubuntu 22.04、Xfce/X11。

## 一键执行

```bash
chmod +x setup-rdk-x5-desktop.sh
./setup-rdk-x5-desktop.sh
```

脚本会自动调用 `sudo`，完成以下配置：

- 启用 RDK 官方 `/etc/X11/xorg.conf.d/2-dr-accel.conf`，使用 `modesetting + glamor`。
- 确保 HDMI 而不是 DSI 为桌面输出。
- 将 Xorg 首选分辨率设置为 `1280x720`，降低桌面和软件渲染负载。
- 当前会话立即切换为 `1280x720@60Hz`，并安装 HDMI 热插拔监视器；采集卡重连后也会自动恢复 60Hz。
- 确保桌面用户属于 `video`、`render`、`graphics` 组。
- 保持 Xfce 合成器开启，避免 RDK GPU 桌面在窗口拖动时出现残影。
- 自动备份被修改的系统配置，并在 `records/` 保存执行日志。

只检查、不修改：

```bash
./setup-rdk-x5-desktop.sh --verify
```

应用并自动重启：

```bash
./setup-rdk-x5-desktop.sh --reboot
```

## 如何判断 GPU 是否生效

RDK X5 的厂商图形栈主要提供 EGL/OpenGL ES，因此不能只看 `glxinfo`。正确的验收信号是：

```text
EGL vendor string: Vivante Corporation
glamor X acceleration enabled on Vivante GC8000L
card0 -> galcore
card1 -> vs-drm
```

`glxinfo` 仍可能显示 `llvmpipe`，这表示桌面 OpenGL/GLX 应用没有厂商硬件实现，不等于 Xorg 的 EGL/glamor 桌面加速没有启用。

### Firefox 的限制

Ubuntu 22.04 当前的 Firefox 141 无法使用 RDK X5 的 Vivante EGL：Firefox 的 `glxtest` 与 WebRender 创建上下文流程和厂商驱动不兼容，因此 Firefox 回退到软件 WebRender/`llvmpipe`。在 1080p 动画或跳帧测试中出现约 20fps，主要是浏览器软件渲染限制，不是 HDMI 只有 20Hz，也不是 Vivante GPU 本身只有 20fps。

作为性能对照，本机曾使用原生 `glmark2-es2` 在 1920x1080 离屏测试得到：

```text
GL_RENDERER: Vivante GC8000L
desktop blur: 48 FPS
build: 750 FPS
texture: 607 FPS
```

原始结果保存在 `records/glmark2-es2-1080p-20260825.log`。浏览器是否能使用 GPU，取决于浏览器与 Vivante EGL 的兼容性，不能只由 Xorg 配置解决。

## 关于“系统显示 60Hz，但看起来只有 24Hz”

先运行：

```bash
xrandr --current
```

如果当前模式有 `1280x720 60.00*+`，RDK 的 HDMI 信号源就是 60Hz。本机检测到的 EDID 名称为 `HD TO USB`，这通常是 HDMI 转 USB 采集设备。采集卡可能接受 60Hz 输入，但 USB 视频流或预览软件只输出 24/30fps；这种限制不能由 RDK 上的 `xrandr` 改掉，需要在采集端选择 MJPEG 720p60，或直接连接支持 60Hz 的显示器验证。

## 改动与备份

每次执行前，系统配置会备份到：

```text
/var/backups/rdk-x5-desktop-YYYYMMDD-HHMMSS/
```

执行记录会保存到仓库的 `records/` 目录，便于审阅后提交 GitHub。日志不记录密码。

## 官方资料

- [RDK X5 Display Usage](https://d-robotics.github.io/rdk_doc/en/Advanced_development/hardware_development/rdk_x5/display/)
- [RDK X Series Release History](https://d-robotics.github.io/rdk_doc/en/Release_Note/release_note/)

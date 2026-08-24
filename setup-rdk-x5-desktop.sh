#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ACTION="${1:---apply}"
RUN_STAMP="$(date +%Y%m%d-%H%M%S)"
RECORD_DIR="${SCRIPT_DIR}/records"
RUN_LOG="${RECORD_DIR}/rdk-x5-desktop-${RUN_STAMP}.log"
BACKUP_DIR="/var/backups/rdk-x5-desktop-${RUN_STAMP}"

if [[ "${EUID}" -eq 0 && -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
  TARGET_USER="${SUDO_USER}"
else
  TARGET_USER="$(id -un)"
fi

TARGET_HOME="$(getent passwd "${TARGET_USER}" | cut -d: -f6)"
ACTIVE_DISPLAY="${DISPLAY:-:0}"
ACTIVE_XAUTHORITY="${XAUTHORITY:-${TARGET_HOME}/.Xauthority}"

mkdir -p "${RECORD_DIR}"
exec > >(tee -a "${RUN_LOG}") 2>&1

on_error() {
  local exit_code=$?
  printf '\n[ERROR] 第 %s 行执行失败，退出码 %s。\n' "${BASH_LINENO[0]}" "${exit_code}"
  printf '[ERROR] 日志：%s\n' "${RUN_LOG}"
  exit "${exit_code}"
}
trap on_error ERR

usage() {
  cat <<'EOF'
RDK X5 GPU 桌面与 HDMI 720p60 一键配置

用法：
  ./setup-rdk-x5-desktop.sh             # 应用配置（默认）
  ./setup-rdk-x5-desktop.sh --apply     # 应用配置
  ./setup-rdk-x5-desktop.sh --verify    # 只检测，不修改
  ./setup-rdk-x5-desktop.sh --reboot    # 应用配置后重启
  ./setup-rdk-x5-desktop.sh --help

说明：
  RDK X5 的桌面 GPU 验收以 Vivante EGL 和 Xorg glamor 为准。
  glxinfo 仍可能显示 llvmpipe，因为厂商栈主要提供 EGL/OpenGL ES。
EOF
}

log_step() {
  printf '\n[%s] %s\n' "$(date --iso-8601=seconds)" "$*"
}

need_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf '[ERROR] 缺少命令：%s\n' "$1" >&2
    return 1
  fi
}

as_root() {
  if [[ "${EUID}" -eq 0 ]]; then
    "$@"
  else
    sudo "$@"
  fi
}

as_desktop_user() {
  if [[ "$(id -un)" == "${TARGET_USER}" ]]; then
    env DISPLAY="${ACTIVE_DISPLAY}" XAUTHORITY="${ACTIVE_XAUTHORITY}" "$@"
  else
    sudo -u "${TARGET_USER}" env DISPLAY="${ACTIVE_DISPLAY}" XAUTHORITY="${ACTIVE_XAUTHORITY}" "$@"
  fi
}

backup_path() {
  local source_path="$1"
  if [[ -e "${source_path}" || -L "${source_path}" ]]; then
    as_root mkdir -p "${BACKUP_DIR}$(dirname "${source_path}")"
    as_root cp -a "${source_path}" "${BACKUP_DIR}${source_path}"
  fi
}

write_root_file() {
  local destination="$1"
  local mode="$2"
  local temp_file
  temp_file="$(mktemp)"
  tee "${temp_file}" >/dev/null
  as_root install -D -m "${mode}" "${temp_file}" "${destination}"
  rm -f "${temp_file}"
}

detect_hdmi_output() {
  as_desktop_user xrandr --query 2>/dev/null |
    awk '$2 == "connected" && $1 ~ /^HDMI/ {print $1; exit}'
}

collect_state() {
  log_step "系统与图形状态"
  printf 'user=%s display=%s xauthority=%s\n' "${TARGET_USER}" "${ACTIVE_DISPLAY}" "${ACTIVE_XAUTHORITY}"
  uname -a
  printf 'RDKOS='; cat /etc/version 2>/dev/null || printf 'unknown\n'

  printf '\nDRM devices:\n'
  ls -l /dev/dri 2>&1 || true
  for driver_path in /sys/class/drm/card*/device/driver; do
    [[ -e "${driver_path}" ]] || continue
    printf '%s -> %s\n' "${driver_path}" "$(readlink -f "${driver_path}")"
  done

  printf '\nRDK packages:\n'
  dpkg-query -W -f='${binary:Package}\t${Version}\n' \
    hobot-boot hobot-configs hobot-multimedia 2>&1 || true

  printf '\nActive display mode:\n'
  as_desktop_user xrandr --current 2>&1 | sed -n '1,25p' || true

  printf '\nEGL vendor:\n'
  if command -v eglinfo >/dev/null 2>&1; then
    timeout 12s eglinfo 2>&1 | grep -m3 'EGL vendor string' || true
  else
    printf 'eglinfo not installed\n'
  fi

  printf '\nXorg acceleration:\n'
  grep -E 'using drv|glamor X acceleration|DRI driver|AIGLX error' \
    /var/log/Xorg.0.log 2>/dev/null | tail -20 || true

  printf '\nXFCE compositor:\n'
  as_desktop_user xfconf-query -c xfwm4 -p /general/use_compositing 2>&1 || true
}

verify_state() {
  local failed=0
  local hdmi_pending=0
  local hdmi_output=""
  local egl_output=""

  log_step "验收"

  if [[ -e /etc/X11/xorg.conf.d/2-dr-accel.conf ]] &&
     grep -q 'AccelMethod.*glamor' /etc/X11/xorg.conf.d/2-dr-accel.conf; then
    printf '[PASS] RDK GPU 桌面配置已启用：modesetting + glamor\n'
  else
    printf '[FAIL] RDK GPU 桌面配置未启用\n'
    failed=1
  fi

  if [[ "$(readlink -f /sys/class/drm/card0/device/driver 2>/dev/null || true)" == */galcore ]] &&
     [[ "$(readlink -f /sys/class/drm/card1/device/driver 2>/dev/null || true)" == */vs-drm ]]; then
    printf '[PASS] GPU/显示内核驱动：card0=galcore，card1=vs-drm\n'
  else
    printf '[FAIL] RDK X5 DRM 驱动节点不完整\n'
    failed=1
  fi

  if command -v eglinfo >/dev/null 2>&1; then
    egl_output="$(timeout 12s eglinfo 2>&1 || true)"
  fi
  if grep -q 'EGL vendor string: Vivante Corporation' <<<"${egl_output}"; then
    printf '[PASS] 硬件 EGL：Vivante Corporation\n'
  else
    printf '[FAIL] 未检测到 Vivante 硬件 EGL\n'
    failed=1
  fi

  if grep -q 'glamor X acceleration enabled on Vivante GC8000L' /var/log/Xorg.0.log 2>/dev/null; then
    printf '[PASS] Xorg 2D/桌面加速：Vivante GC8000L glamor\n'
  else
    printf '[WARN] 当前 Xorg 日志尚未出现 Vivante glamor；若刚启用配置，请重启后再验收\n'
  fi

  hdmi_output="$(detect_hdmi_output || true)"
  if [[ -z "${hdmi_output}" ]]; then
    printf '[WARN] 当前 HDMI 处于断开状态；已写入持久化 720p60 配置，连接恢复后会自动应用\n'
    hdmi_pending=1
  elif as_desktop_user xrandr --current 2>/dev/null |
       awk -v output="${hdmi_output}" '
         $1 == output && $2 == "connected" {inside=1; next}
         inside && /^[^ ]/ {inside=0}
         inside && $1 == "1280x720" && $0 ~ /60\.00\*/ {found=1}
         END {exit !found}
       '; then
    printf '[PASS] HDMI 输出：1280x720@60.00Hz\n'
  else
    printf '[FAIL] 当前 HDMI 输出不是 1280x720@60.00Hz\n'
    failed=1
  fi

  if grep -q 'Monitor name: HD TO USB' /var/log/Xorg.0.log 2>/dev/null; then
    printf '[WARN] EDID 名称为 “HD TO USB”：RDK 输出端是 60Hz，但采集卡/USB 预览可能只有 24/30fps\n'
  fi

  printf '[INFO] glxinfo 的 llvmpipe 不作为 RDK X5 GPU 桌面失败判据；本机厂商接口是 EGL/OpenGL ES。\n'

  if [[ "${failed}" -ne 0 ]]; then
    printf '[RESULT] 验收存在失败项，详情见 %s\n' "${RUN_LOG}"
    return 1
  fi

  if [[ "${hdmi_pending}" -eq 1 ]]; then
    printf '[RESULT] RDK X5 GPU 桌面验收通过；HDMI 720p60 已持久化，等待连接后实时验收。\n'
  else
    printf '[RESULT] RDK X5 GPU 桌面与 HDMI 720p60 验收通过。\n'
  fi
}

apply_config() {
  local hdmi_output=""
  local missing_packages=()

  log_step "前置检查"
  [[ "$(uname -m)" == "aarch64" ]] || { printf '[ERROR] 仅支持 RDK X5 aarch64。\n'; return 1; }
  [[ -e /dev/dri/card0 && -e /dev/dri/card1 ]] || { printf '[ERROR] 缺少 /dev/dri/card0 或 card1。\n'; return 1; }
  need_command xrandr
  need_command xfconf-query

  for package_name in hobot-boot hobot-configs hobot-multimedia mesa-utils glmark2-es2; do
    if ! dpkg-query -W -f='${Status}' "${package_name}" 2>/dev/null | grep -q 'install ok installed'; then
      missing_packages+=("${package_name}")
    fi
  done

  if (( ${#missing_packages[@]} > 0 )); then
    log_step "安装缺少的 RDK/检测包：${missing_packages[*]}"
    as_root apt-get update
    as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing_packages[@]}"
  fi

  as_root mkdir -p "${BACKUP_DIR}"
  printf '[INFO] 配置备份目录：%s\n' "${BACKUP_DIR}"

  for config_path in \
    /etc/X11/xorg.conf.d/1-resolution.conf \
    /etc/X11/xorg.conf.d/1-resolution.conf.disable \
    /etc/X11/xorg.conf.d/2-dr-accel.conf \
    /etc/X11/xorg.conf.d/2-dr-accel.conf.disable \
    /etc/X11/xorg.conf.d/xorg_dsi_ignore.conf \
    /etc/X11/xorg.conf.d/xorg_dsi_ignore.conf.disable \
    /etc/X11/xorg.conf.d/xorg_hdmi_ignore.conf \
    /etc/X11/xorg.conf.d/xorg_hdmi_ignore.conf.disable \
    /usr/local/bin/rdk-x5-force-720p60 \
    /etc/xdg/autostart/rdk-x5-force-720p60.desktop \
    /usr/local/bin/rdk-x5-force-1080p60 \
    /etc/xdg/autostart/rdk-x5-force-1080p60.desktop; do
    backup_path "${config_path}"
  done

  log_step "启用 RDK 官方 GPU 桌面配置"
  if [[ ! -e /etc/X11/xorg.conf.d/2-dr-accel.conf ]]; then
    if [[ -e /etc/X11/xorg.conf.d/2-dr-accel.conf.disable ]]; then
      as_root mv /etc/X11/xorg.conf.d/2-dr-accel.conf.disable \
        /etc/X11/xorg.conf.d/2-dr-accel.conf
    else
      printf '[ERROR] 找不到 RDK 官方 2-dr-accel.conf 配置。\n'
      return 1
    fi
  fi

  grep -q 'kmsdev.*card1' /etc/X11/xorg.conf.d/2-dr-accel.conf || {
    printf '[ERROR] GPU 配置未指向 /dev/dri/card1，停止修改。\n'
    return 1
  }
  grep -q 'AccelMethod.*glamor' /etc/X11/xorg.conf.d/2-dr-accel.conf || {
    printf '[ERROR] GPU 配置未启用 glamor，停止修改。\n'
    return 1
  }

  log_step "确保使用 HDMI 输出"
  if [[ -e /etc/X11/xorg.conf.d/xorg_hdmi_ignore.conf ]]; then
    as_root mv -f /etc/X11/xorg.conf.d/xorg_hdmi_ignore.conf \
      /etc/X11/xorg.conf.d/xorg_hdmi_ignore.conf.disable
  fi
  if [[ -e /etc/X11/xorg.conf.d/xorg_dsi_ignore.conf.disable ]]; then
    as_root mv -f /etc/X11/xorg.conf.d/xorg_dsi_ignore.conf.disable \
      /etc/X11/xorg.conf.d/xorg_dsi_ignore.conf
  fi

  log_step "写入 Xorg 1280x720 首选模式"
  write_root_file /etc/X11/xorg.conf.d/1-resolution.conf 0644 <<'EOF'
# Managed by setup-rdk-x5-desktop.sh
Section "Monitor"
    Identifier "Monitor0"
    Option "PreferredMode" "1280x720"
EndSection

Section "Screen"
    Identifier "Screen0"
    Device "Device0"
    Monitor "Monitor0"
    DefaultDepth 24
    SubSection "Display"
        Depth 24
        Modes "1280x720"
    EndSubSection
EndSection
EOF

  log_step "迁移并安装 HDMI 热插拔监视器，自动强制 720p60"
  pkill -f '^bash /usr/local/bin/rdk-x5-force-1080p60 --watch$' 2>/dev/null || true
  as_root rm -f /usr/local/bin/rdk-x5-force-1080p60 \
    /etc/xdg/autostart/rdk-x5-force-1080p60.desktop

  write_root_file /usr/local/bin/rdk-x5-force-720p60 0755 <<'EOF'
#!/usr/bin/env bash
set -u

apply_720p60() {
  local hdmi_output=""
  hdmi_output="$(xrandr --query 2>/dev/null | awk '$2 == "connected" && $1 ~ /^HDMI/ {print $1; exit}')"
  [[ -n "${hdmi_output}" ]] || return 1

  if ! xrandr --query 2>/dev/null | awk -v output="${hdmi_output}" '
      $1 == output && $2 == "connected" {inside=1; next}
      inside && /^[^ ]/ {inside=0}
      inside && $1 == "1280x720" && $0 ~ /60\.00/ {found=1}
      END {exit !found}
  '; then
    return 1
  fi

  if xrandr --current 2>/dev/null | awk -v output="${hdmi_output}" '
    $1 == output && $2 == "connected" {inside=1; next}
    inside && /^[^ ]/ {inside=0}
    inside && $1 == "1280x720" && $0 ~ /60\.00\*/ {found=1}
    END {exit !found}
  '; then
    return 0
  fi

  xrandr --output "${hdmi_output}" --mode 1280x720 --rate 60 --primary
}

if [[ "${1:-}" == "--watch" ]]; then
  runtime_dir="${XDG_RUNTIME_DIR:-/tmp}"
  exec 9>"${runtime_dir}/rdk-x5-display-watch-${UID}.lock"
  flock -n 9 || exit 0
  while true; do
    apply_720p60 || true
    sleep 3
  done
fi

for attempt in $(seq 1 15); do
  apply_720p60 && exit 0
  sleep 1
done

printf 'No connected HDMI output with 1280x720@60 mode was found.\n' >&2
exit 1
EOF

  write_root_file /etc/xdg/autostart/rdk-x5-force-720p60.desktop 0644 <<'EOF'
[Desktop Entry]
Type=Application
Name=RDK X5 HDMI 720p60
Comment=Force the connected RDK X5 HDMI output to 1280x720 at 60 Hz
Exec=/usr/local/bin/rdk-x5-force-720p60 --watch
OnlyShowIn=XFCE;
X-GNOME-Autostart-enabled=true
Terminal=false
EOF

  log_step "确保桌面用户拥有 GPU 设备权限"
  for group_name in video render graphics; do
    if getent group "${group_name}" >/dev/null 2>&1 && ! id -nG "${TARGET_USER}" | tr ' ' '\n' | grep -qx "${group_name}"; then
      as_root usermod -aG "${group_name}" "${TARGET_USER}"
    fi
  done

  log_step "保持 Xfce 合成器开启，避免窗口拖动残影"
  as_desktop_user xfconf-query -c xfwm4 -p /general/use_compositing -s true 2>/dev/null ||
    as_desktop_user xfconf-query -c xfwm4 -p /general/use_compositing -n -t bool -s true

  log_step "立即切换当前 HDMI 会话到 1280x720@60Hz"
  hdmi_output="$(detect_hdmi_output || true)"
  if [[ -n "${hdmi_output}" ]]; then
    as_desktop_user xrandr --output "${hdmi_output}" --mode 1280x720 --rate 60 --primary
  else
    printf '[WARN] 当前会话未发现 HDMI 输出；热插拔监视器会在重新连接后自动设置。\n'
  fi

  if command -v setsid >/dev/null 2>&1; then
    as_desktop_user setsid -f /usr/local/bin/rdk-x5-force-720p60 --watch \
      >/dev/null 2>&1 </dev/null || true
  fi

  printf '[INFO] 配置已应用；如果本次启动前 GPU 配置处于关闭状态，需要重启后 Xorg 才会加载。\n'
}

case "${ACTION}" in
  --apply)
    collect_state
    apply_config
    collect_state
    verify_state
    ;;
  --verify)
    collect_state
    verify_state
    ;;
  --reboot)
    collect_state
    apply_config
    collect_state
    verify_state
    log_step "5 秒后重启"
    sleep 5
    as_root systemctl reboot
    ;;
  --help|-h)
    usage
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

printf '\n完成。日志：%s\n' "${RUN_LOG}"

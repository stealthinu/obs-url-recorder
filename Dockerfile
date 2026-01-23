# GPU対応版 OBS URL Recorder
# Xorg 統一版（GPU有無で自動切替）
# - GPU あり: nvidia ドライバ + VirtualGL
# - GPU なし: dummy ドライバ + Mesa llvmpipe (CPU)

FROM nvidia/cuda:12.2.0-runtime-ubuntu22.04

ENV DEBIAN_FRONTEND=noninteractive \
    TZ=Asia/Tokyo \
    DISPLAY=:0 \
    PULSE_SERVER=unix:/tmp/pulseaudio.socket \
    HOME=/home/obsuser \
    XDG_RUNTIME_DIR=/home/obsuser/xdg \
    # NVIDIA Container Runtime 用環境変数
    NVIDIA_VISIBLE_DEVICES=all \
    NVIDIA_DRIVER_CAPABILITIES=all

# NOTE:
# AWS Batch/ECS GPU environments sometimes mount NVIDIA user-space libs (libEGL_nvidia / libGLX_nvidia)
# but DO NOT provide the Xorg NVIDIA driver modules (nvidia_drv.so / libglxserver_nvidia.so),
# causing Xorg to fall back to VESA+DRISWRAST (CPU rendering) even when a GPU is present.
#
# To make "GPU rendering is required" enforceable, we bundle the NVIDIA Xorg modules by extracting
# the official NVIDIA driver runfile for the matching driver version used on the host.
ARG NVIDIA_DRIVER_VERSION=550.163.01

# 必要なパッケージのインストール
RUN apt-get update && apt-get install -y \
    # X Server (Xorg)
    xserver-xorg-core \
    xserver-xorg-video-dummy \
    xinit \
    x11-xserver-utils \
    # VirtualGL
    wget \
    # VNC
    x11vnc \
    # ウィンドウマネージャ
    fluxbox \
    # その他
    dbus-x11 \
    fonts-noto-cjk \
    software-properties-common \
    ffmpeg \
    # Mesa (CPU ソフトウェアレンダリング用)
    libgl1-mesa-glx \
    libgl1-mesa-dri \
    libegl1-mesa \
    libgles2-mesa \
    mesa-utils \
    # X11 関連
    libxcb1 \
    libx11-6 \
    libxext6 \
    libxrender1 \
    libxtst6 \
    libxi6 \
    && rm -rf /var/lib/apt/lists/*

# NVIDIA Xorg driver modules + GLVND vendor JSON (GLX)
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates xz-utils; \
    rm -rf /var/lib/apt/lists/*; \
    rm -rf /tmp/nvidia-extract; \
    mkdir -p /usr/share/glvnd/glx_vendor.d; \
    wget -q -O /tmp/NVIDIA.run "https://us.download.nvidia.com/XFree86/Linux-x86_64/${NVIDIA_DRIVER_VERSION}/NVIDIA-Linux-x86_64-${NVIDIA_DRIVER_VERSION}.run"; \
    sh /tmp/NVIDIA.run --extract-only --target /tmp/nvidia-extract; \
    # Xorg driver module
    install -Dm755 /tmp/nvidia-extract/nvidia_drv.so /usr/lib/xorg/modules/drivers/nvidia_drv.so; \
    # Server-side GLX vendor library (GLVND)
    install -Dm755 /tmp/nvidia-extract/libglxserver_nvidia.so.${NVIDIA_DRIVER_VERSION} /usr/lib/xorg/modules/extensions/libglxserver_nvidia.so.${NVIDIA_DRIVER_VERSION}; \
    ln -sf "libglxserver_nvidia.so.${NVIDIA_DRIVER_VERSION}" /usr/lib/xorg/modules/extensions/libglxserver_nvidia.so.0; \
    ln -sf "libglxserver_nvidia.so.${NVIDIA_DRIVER_VERSION}" /usr/lib/xorg/modules/extensions/libglxserver_nvidia.so; \
    ln -sf "libglxserver_nvidia.so.${NVIDIA_DRIVER_VERSION}" /usr/lib/xorg/modules/extensions/glxserver_nvidia.so; \
    # Provide GLX vendor JSON so Xorg libglx can pick NVIDIA vendor instead of swrast
    printf '%s\n' \
      '{' \
      '  "file_format_version": "1.0.0",' \
      '  "ICD": { "library_path": "/usr/lib/xorg/modules/extensions/libglxserver_nvidia.so.0" }' \
      '}' \
      > /usr/share/glvnd/glx_vendor.d/10_nvidia.json; \
    rm -rf /tmp/NVIDIA.run /tmp/nvidia-extract

# VirtualGL のインストール（GPU使用時のみ有効）
RUN wget -q https://github.com/VirtualGL/virtualgl/releases/download/3.1.1/virtualgl_3.1.1_amd64.deb \
    && dpkg -i virtualgl_3.1.1_amd64.deb || apt-get install -f -y \
    && rm virtualgl_3.1.1_amd64.deb

# OBS Studio のインストール
RUN apt-get update \
    && add-apt-repository ppa:obsproject/obs-studio \
    && apt-get update \
    && apt-get install -y obs-studio \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# ユーザー作成
RUN useradd -m -d /home/obsuser obsuser \
    && chown -R obsuser:obsuser /home/obsuser \
    && usermod -aG video obsuser

# Xorg設定ファイル（GPU用とCPU用の両方）
# NOTE: リポジトリ上のファイル名はドット区切り（xorg.nvidia.conf / xorg.dummy.conf）
COPY xorg.nvidia.conf /etc/X11/xorg-nvidia.conf
COPY xorg.dummy.conf /etc/X11/xorg-dummy.conf

# OBS設定テンプレート（起動時にユーザー領域へ展開して環境変数を反映）
COPY obs-studio /opt/obs-config-template
RUN mkdir -p /home/obsuser/.config \
    && chown -R obsuser:obsuser /home/obsuser/.config /opt/obs-config-template

COPY start.sh /start.sh
RUN chmod +x /start.sh

CMD ["/start.sh"]

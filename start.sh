#!/bin/bash

# ========================================
# OBS URL Recorder 起動スクリプト
# Xorg 統一版（GPU/CPU 自動切替）
# ========================================

set -e

echo "========================================"
echo " OBS URL Recorder - Xorg Unified"
echo "========================================"

# クリーンアップ処理
rm -f /tmp/.X0-lock
rm -f /tmp/.X11-unix/X0

# XDG_RUNTIME_DIRの作成（OBS 実行ユーザーに合わせる）
mkdir -p "${XDG_RUNTIME_DIR}"
chown -R obsuser:obsuser "${XDG_RUNTIME_DIR}"
chmod 700 "${XDG_RUNTIME_DIR}"

# 画面解像度設定（デフォルト：1280x720）
SCREEN_WIDTH=${SCREEN_WIDTH:-1280}
SCREEN_HEIGHT=${SCREEN_HEIGHT:-720}
# フレームレート設定（デフォルト：30fps）
SCREEN_FPS=${SCREEN_FPS:-30}

# 録画フォーマット設定（デフォルト：mp4）
REC_FORMAT=${REC_FORMAT:-mp4}

# テスト用：指定秒数で自動終了（AWS Batch での動作確認など）
EXIT_AFTER_SECONDS=${EXIT_AFTER_SECONDS:-""}

# GPU使用モード（デフォルト：auto）
# auto: GPUがあれば nvidia、なければ dummy ドライバ
# gpu:  nvidia ドライバ必須（GPUがないとエラー）
# cpu:  dummy ドライバ強制（GPU無視）
GPU_MODE=${GPU_MODE:-auto}

# 環境変数の設定
OBS_BROWSER_URL=${OBS_BROWSER_URL:-"https://obsproject.com/browser-source"}
OBS_WEBSOCKET_PORT=${OBS_WEBSOCKET_PORT:-"4455"}
OBS_WEBSOCKET_PASSWORD=${OBS_WEBSOCKET_PASSWORD:-"obswebsocket"}

# 設定ファイルのパス
CONFIG_DIR="/home/obsuser/.config/obs-studio"
SCENE_FILE="${CONFIG_DIR}/basic/scenes/Untitled.json"
WEBSOCKET_CONFIG_FILE="${CONFIG_DIR}/plugin_config/obs-websocket/config.json"
BASIC_INI_FILE="${CONFIG_DIR}/basic/profiles/Untitled/basic.ini"

# OBS 設定の展開（毎回テンプレから復元して、環境変数変更が必ず反映されるようにする）
if [ -d "/opt/obs-config-template" ]; then
    rm -rf "${CONFIG_DIR}"
    mkdir -p "$(dirname "${CONFIG_DIR}")"
    cp -a /opt/obs-config-template "${CONFIG_DIR}"
    chown -R obsuser:obsuser "/home/obsuser/.config"
fi

# 設定ファイルの存在確認
if [ ! -f "${SCENE_FILE}" ]; then
    echo "[ERROR] Scene configuration file not found at ${SCENE_FILE}"
    exit 1
fi

if [ ! -f "${WEBSOCKET_CONFIG_FILE}" ]; then
    echo "[ERROR] WebSocket configuration file not found at ${WEBSOCKET_CONFIG_FILE}"
    exit 1
fi

if [ ! -f "${BASIC_INI_FILE}" ]; then
    echo "[ERROR] Video profile file not found at ${BASIC_INI_FILE}"
    exit 1
fi

# URLの特殊文字をエスケープ
ESCAPED_URL=$(echo "${OBS_BROWSER_URL}" | sed 's/[?&]/\\&/g')

# 設定ファイルの更新（所有者が obsuser のままになるように obsuser 権限で実行）
su - obsuser -c "sed -i \"s|{OBS_BROWSER_URL}|${ESCAPED_URL}|g\" \"${SCENE_FILE}\""
su - obsuser -c "sed -i \"s|\\\"{SCREEN_WIDTH}\\\"|${SCREEN_WIDTH}|g\" \"${SCENE_FILE}\""
su - obsuser -c "sed -i \"s|\\\"{SCREEN_HEIGHT}\\\"|${SCREEN_HEIGHT}|g\" \"${SCENE_FILE}\""
su - obsuser -c "sed -i \"s|\\\"{SCREEN_FPS}\\\"|${SCREEN_FPS}|g\" \"${SCENE_FILE}\""

su - obsuser -c "sed -i \"s|{SCREEN_WIDTH}|${SCREEN_WIDTH}|g\" \"${BASIC_INI_FILE}\""
su - obsuser -c "sed -i \"s|{SCREEN_HEIGHT}|${SCREEN_HEIGHT}|g\" \"${BASIC_INI_FILE}\""
su - obsuser -c "sed -i \"s|{SCREEN_FPS}|${SCREEN_FPS}|g\" \"${BASIC_INI_FILE}\""
su - obsuser -c "sed -i \"s|{REC_FORMAT}|${REC_FORMAT}|g\" \"${BASIC_INI_FILE}\""
su - obsuser -c "sed -i \"s|{OBS_WEBSOCKET_PORT}|${OBS_WEBSOCKET_PORT}|g\" \"${WEBSOCKET_CONFIG_FILE}\""
su - obsuser -c "sed -i \"s|{OBS_WEBSOCKET_PASSWORD}|${OBS_WEBSOCKET_PASSWORD}|g\" \"${WEBSOCKET_CONFIG_FILE}\""

# DBUS
dbus-daemon --session --address=unix:path=/tmp/dbus.sock &
export DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/dbus.sock

# ========================================
# GPU検出
# ========================================

check_nvidia_gpu() {
    if command -v nvidia-smi &> /dev/null && nvidia-smi &> /dev/null; then
        echo "[INFO] NVIDIA GPU detected:"
        nvidia-smi --query-gpu=name,memory.total --format=csv,noheader
        return 0
    else
        echo "[INFO] No NVIDIA GPU detected"
        return 1
    fi
}

# ========================================
# Xorg 起動（GPU/CPU自動選択）
# ========================================

USE_GPU=false
XORG_CONFIG=""

select_xorg_driver() {
    case "$GPU_MODE" in
        "gpu")
            echo "[INFO] GPU mode: forced GPU (nvidia driver)"
            if ! check_nvidia_gpu; then
                echo "[ERROR] GPU mode specified but no GPU found"
                exit 1
            fi
            XORG_CONFIG="/etc/X11/xorg-nvidia.conf"
            USE_GPU=true
            ;;
        "cpu")
            echo "[INFO] GPU mode: forced CPU (dummy driver)"
            XORG_CONFIG="/etc/X11/xorg-dummy.conf"
            USE_GPU=false
            ;;
        "auto"|*)
            echo "[INFO] GPU mode: auto-detect"
            if check_nvidia_gpu; then
                echo "[INFO] → Using nvidia driver (GPU)"
                XORG_CONFIG="/etc/X11/xorg-nvidia.conf"
                USE_GPU=true
            else
                echo "[INFO] → Using dummy driver (CPU)"
                XORG_CONFIG="/etc/X11/xorg-dummy.conf"
                USE_GPU=false
            fi
            ;;
    esac
}

update_xorg_resolution() {
    local config_file=$1
    # 解像度を動的に更新
    sed -i "s/Virtual.*/Virtual     ${SCREEN_WIDTH} ${SCREEN_HEIGHT}/" "$config_file"
}

debug_nvidia_xorg_modules() {
    echo "[INFO] Checking for NVIDIA Xorg modules (nvidia_drv.so / libglxserver_nvidia.so)..."
    for d in \
        /usr/local/nvidia/lib/xorg/modules \
        /usr/local/nvidia/lib64/xorg/modules \
        /usr/local/nvidia/xorg \
        /usr/lib/x86_64-linux-gnu/nvidia/xorg \
        /usr/lib/nvidia/xorg \
        /usr/lib64/nvidia/xorg \
        /usr/lib/xorg/modules; do
        if [ -d "$d" ]; then
            echo "[INFO] ModulePath candidate exists: $d"
            ls -la "$d" | head -n 50 || true
        fi
    done

    # Try to locate key files (may be mounted at runtime)
    find /usr -maxdepth 6 -type f \( -name 'nvidia_drv.so' -o -name 'libglxserver_nvidia.so*' \) 2>/dev/null | head -n 50 || true
}

start_xorg() {
    echo "[INFO] Starting Xorg with config: ${XORG_CONFIG}"
    
    # 解像度更新
    update_xorg_resolution "$XORG_CONFIG"

    if [ "$GPU_MODE" = "gpu" ]; then
        debug_nvidia_xorg_modules
    fi
    
    # Xorg 起動
    Xorg :0 -config "$XORG_CONFIG" -noreset +extension GLX &
    XORG_PID=$!
    
    sleep 3
    
    # 起動確認
    if ! kill -0 $XORG_PID 2>/dev/null; then
        echo "[ERROR] Xorg failed to start"
        echo "[ERROR] Log output:"
        cat /var/log/Xorg.0.log 2>/dev/null | tail -50 || true
        exit 1
    fi
    
    export DISPLAY=:0
    echo "[INFO] Xorg started successfully on DISPLAY=$DISPLAY"
    
    # OpenGL 情報表示
    sleep 1
    if command -v glxinfo &> /dev/null; then
        echo "[INFO] OpenGL Information (default):"
        glxinfo 2>/dev/null | grep -E "OpenGL (vendor|renderer|version)" || echo "[WARN] glxinfo failed"
        echo "[INFO] OpenGL Information (forced NVIDIA GLX vendor):"
        __GLX_VENDOR_LIBRARY_NAME=nvidia glxinfo 2>/dev/null | grep -E "OpenGL (vendor|renderer|version)" || echo "[WARN] glxinfo (forced nvidia) failed"
    fi
}

# ドライバ選択 & Xorg 起動
select_xorg_driver
start_xorg

# ========================================
# GPUレンダリング必須チェック
# ========================================
if [ "$GPU_MODE" = "gpu" ]; then
    # GPU必須モードでは「GPUが見える」だけでなく「Xorg/GLXがNVIDIAでレンダリングできる」ことを要求する
    echo "[INFO] Verifying NVIDIA GPU rendering is available..."

    # XorgログにDRISWRASTが出ている = サーバ側GLXがMesaに落ちている可能性が高い
    if grep -Eiq "GLX: Initialized DRISWRAST|Loaded and initialized swrast|Screen 0 is not DRI2 capable" /var/log/Xorg.0.log 2>/dev/null; then
        echo "[ERROR] Xorg/GLX is using software rasterizer (Mesa/DRISWRAST). GPU rendering is required."
        echo "[ERROR] Hint: NVIDIA Xorg GLX server module is not being used. Check ModulePath and driver mounts."
        tail -n 120 /var/log/Xorg.0.log 2>/dev/null || true
        exit 1
    fi

    # クライアント側GLXがNVIDIAを選べるか
    if command -v glxinfo &>/dev/null; then
        if ! __GLX_VENDOR_LIBRARY_NAME=nvidia glxinfo 2>/dev/null | grep -q "OpenGL vendor string: NVIDIA"; then
            echo "[ERROR] glxinfo does not report NVIDIA vendor. GPU rendering is required."
            __GLX_VENDOR_LIBRARY_NAME=nvidia glxinfo 2>/dev/null | head -n 120 || true
            exit 1
        fi
    else
        echo "[WARN] glxinfo not found; cannot verify GPU rendering. GPU_MODE=gpu requires glxinfo."
        exit 1
    fi
fi

# エンコーダ設定（GPU時はNVENCを優先）
if [ "$GPU_MODE" = "gpu" ] || [ "$GPU_MODE" = "auto" ]; then
    if check_nvidia_gpu; then
        echo "[INFO] Setting encoder to NVENC (ffmpeg_nvenc) for GPU mode"
        su - obsuser -c "sed -i \"s/^StreamEncoder=.*/StreamEncoder=ffmpeg_nvenc/\" \"${BASIC_INI_FILE}\""
        su - obsuser -c "sed -i \"s/^RecEncoder=.*/RecEncoder=ffmpeg_nvenc/\" \"${BASIC_INI_FILE}\""
    fi
fi

# ========================================
# ウィンドウマネージャ & VNC
# ========================================

# ~/.fluxbox ディレクトリ作成
mkdir -p /home/obsuser/.fluxbox
chown -R obsuser:obsuser /home/obsuser/.fluxbox

# OBS を自動最大化させるルール
cat >/home/obsuser/.fluxbox/apps <<'EOF'
[app] (name=obs)
  [Maximized] {yes}
[end]
EOF
chown obsuser:obsuser /home/obsuser/.fluxbox/apps

# Fluxbox 起動
fluxbox &
sleep 1

# VNC Server 起動
x11vnc -display $DISPLAY -forever -nopw -shared &
sleep 1

# ========================================
# OBS Studio 起動
# ========================================

sleep 2
echo ""
echo "========================================"
echo " OBS URL Recorder Starting"
echo "========================================"
echo " Mode:       $([ "$USE_GPU" = true ] && echo "GPU (nvidia)" || echo "CPU (dummy)")"
echo " Display:    $DISPLAY"
echo " Resolution: ${SCREEN_WIDTH}x${SCREEN_HEIGHT}"
echo " FPS:        ${SCREEN_FPS}"
echo " VNC:        Port 5900"
echo " WebSocket:  Port ${OBS_WEBSOCKET_PORT}"
echo " URL:        ${OBS_BROWSER_URL}"
echo "========================================"
echo ""

echo "[INFO] Starting OBS Studio..."

RUN_PREFIX=""
if [ "$USE_GPU" = true ] && command -v vglrun &> /dev/null; then
    RUN_PREFIX="vglrun"
fi

echo "[INFO] vglrun: $(command -v vglrun 2>/dev/null || echo 'not found')"
echo "[INFO] LD_LIBRARY_PATH: ${LD_LIBRARY_PATH:-<empty>}"

# NOTE:
# - AWS Batch/ECS ではコンテナがrootで起動しやすく、`su ... &` の PID は obs本体ではなく `su` になります。
# - set -e のまま wait でシグナル終了するとジョブが FAILED 扱いになりやすいので、ここは明示的に終了コードを吸収します。
OBS_CMD="obs --disable-shutdown-check"
OBS_GL_ENV=""
if [ "$USE_GPU" = true ]; then
    # OBS（Qt）がEGLを選んでMesaへ落ちるのを避け、GLX + NVIDIA vendor を優先させる
    OBS_GL_ENV="QT_XCB_GL_INTEGRATION=xcb_glx QT_OPENGL=desktop __GLX_VENDOR_LIBRARY_NAME=nvidia"
fi

set +e
if [ -n "$EXIT_AFTER_SECONDS" ]; then
    echo "[INFO] EXIT_AFTER_SECONDS is set: ${EXIT_AFTER_SECONDS}s (run OBS with timeout)"
    timeout --signal=TERM --kill-after=10s "${EXIT_AFTER_SECONDS}s" \
      su - obsuser -c "DISPLAY=$DISPLAY $OBS_GL_ENV $RUN_PREFIX $OBS_CMD"
    rc=$?
    # timeout(124) / SIGTERM(143) / SIGKILL(137) はテスト成功として扱う
    if [ "$rc" = "124" ] || [ "$rc" = "143" ] || [ "$rc" = "137" ]; then
        rc=0
    fi
else
    echo "[INFO] Running OBS..."
    su - obsuser -c "DISPLAY=$DISPLAY $OBS_GL_ENV $RUN_PREFIX $OBS_CMD"
    rc=$?
fi
set -e

if [ "$USE_GPU" = true ]; then
    echo "[INFO] GPU Status (after OBS run):"
    nvidia-smi --query-gpu=utilization.gpu,utilization.memory,memory.used,memory.total --format=csv 2>/dev/null || true
fi

# ========================================
# シグナルハンドリング
# ========================================

cleanup() {
    echo "[INFO] Shutting down..."
    pkill -TERM -f x11vnc 2>/dev/null || true
    pkill -TERM -f fluxbox 2>/dev/null || true
    pkill -TERM -f "Xorg :0" 2>/dev/null || true
    
    echo "[INFO] Cleanup complete"
}

trap 'cleanup; exit 0' SIGTERM SIGINT

cleanup
exit "$rc"

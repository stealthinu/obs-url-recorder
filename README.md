# OBS URL Recorder

Docker コンテナ上で OBS Studio を実行し、指定した URL の画面を録画するためのツールです。

## 概要

OBS Studio を Docker コンテナ内で動作させ、Docker起動時に指定したURLをブラウザで表示して録画できます。  
クラウドサーバ上のように、ヘッドレス環境での録画が可能です。  
OBS Studio への録画操作は OBS の WebSocket インターフェイスを利用することを想定しています。  
VNC を介して OBS の GUI にアクセスし、操作することも可能です。  

## 機能

- Docker コンテナ内での OBS Studio の実行
- 環境変数による URL の指定
- Web コンテンツのキャプチャと録画
- WebSocket経由での録画操作
- VNC を介した OBS Studio の GUI へのアクセス

## 使い方

### セットアップと実行

1. リポジトリをクローン:

```bash
git clone https://github.com/yourusername/obs-url-recorder.git
cd obs-url-recorder
```

2. Docker イメージをビルド:

```bash
docker compose build
```

3. コンテナを起動:

```bash
docker compose up
```

### dockerの設定

`docker-compose.yml` ファイルで以下の変数でカスタマイズできます:

#### OBS_BROWSER_URL

録画する Web ページの URL を指定します。

例:

```yaml
environment:
  - OBS_BROWSER_URL=https://example.com
```

#### SCREEN_WIDTH, SCREEN_HEIGHT, SCREEN_FPS, ReC_FORMAT

録画・表示する仮想画面の解像度やフレームレートを環境変数で指定できます。

- `SCREEN_WIDTH` : 画面の横幅（ピクセル）デフォルト `1280`
- `SCREEN_HEIGHT`: 画面の縦幅（ピクセル）デフォルト `720`
- `SCREEN_FPS`   : フレームレート（fps）デフォルト `30`
- `REC_FORMAT`   : 録画ファイルのフォーマット デフォルト `mp4`



例:

```yaml
environment:
  - SCREEN_WIDTH=1920
  - SCREEN_HEIGHT=1080
  - SCREEN_FPS=60
  - REC_FORMAT=mkv
```

#### shm_size

録画する対象に動画が含まれている場合など、shm_sizeを大きく設定しておく必要があります。

例:

```yaml
shm_size: 2gb
```

#### docker-compose 設定例

```yaml
  obs:
    image: ghcr.io/stealthinu/obs-url-recorder:master
    environment:
      OBS_BROWSER_URL: http://aituber:3000/?slide=demo&autoplay=true
      SCREEN_WIDTH: 1024
      SCREEN_HEIGHT: 720
      SCREEN_FPS: 20
      REC_FORMAT: mp4
    shm_size: 2gb
    ports:
      - "5900:5900"  # VNC port
      - "4455:4455"  # OBS websocket port
    volumes:
      - ./data:/data
      - ./output:/home/obsuser/output
```

### VNC 接続

コンテナ起動後、VNC クライアントを使用して OBS の GUI にアクセスできます:

```
localhost:5900
```

## ファイル構成

- `Dockerfile`: Docker イメージの構築定義
- `docker-compose.yml`: Docker Compose の設定
- `start.sh`: コンテナ起動時に実行されるスクリプト
- `obs-studio/`: OBS Studio の設定ファイル
- `output`: 動画が出力されるディレクトリ 

## ライセンス

このプロジェクトは [MIT ライセンス](LICENSE) の下で配布されています。

## 謝辞

このプロジェクトは以下のオープンソースソフトウェアを使用しています:

- [OBS Studio](https://obsproject.com/)
- [Xvfb](https://www.x.org/releases/X11R7.6/doc/man/man1/Xvfb.1.xhtml)
- [Fluxbox](http://fluxbox.org/)
- [x11vnc](http://www.karlrunge.com/x11vnc/) Updated on: Fri 28 Mar 2025 04:26:57 AM JST



# OBS URL Recorder - Xorg 統一版（GPU/CPU対応）

オリジナル版を改良し、**Xorg 統一** で GPU/CPU 両対応にしたバージョンです。

## 主な変更点

| 項目 | オリジナル版 | Xorg統一版 |
|------|-------------|------------|
| ベースイメージ | `ubuntu:22.04` | `nvidia/cuda:12.2.0-runtime-ubuntu22.04` |
| X Server | Xvfb | **Xorg** (GPU/CPU両対応) |
| GPU時 | - | nvidia ドライバ + VirtualGL |
| CPU時 | Xvfb | dummy ドライバ + Mesa |
| エンコード | CPU (x264) | GPU (NVENC) 可能 |

## なぜ Xorg 統一なのか

```
┌─────────────────────────────────────────────────────────────┐
│  オリジナル版 (Xvfb)                                        │
│  - GPU が見えていても絶対に使われない                        │
│  - Xvfb は GPU アクセス機能を持っていない                    │
├─────────────────────────────────────────────────────────────┤
│  Xorg 統一版                                                │
│  - GPU あり → nvidia ドライバ（ハードウェア）               │
│  - GPU なし → dummy ドライバ（ソフトウェア）                │
│  - 同じ Xorg で GPU 有無を吸収                              │
│  - テスト環境と本番環境の差が小さい                          │
└─────────────────────────────────────────────────────────────┘
```

## 必要環境

### ローカル環境

- Docker 19.03 以上
- NVIDIA Container Toolkit (nvidia-docker2)
- NVIDIA GPU ドライバ

```bash
# NVIDIA Container Toolkit のインストール (Ubuntu)
distribution=$(. /etc/os-release;echo $ID$VERSION_ID)
curl -s -L https://nvidia.github.io/nvidia-docker/gpgkey | sudo apt-key add -
curl -s -L https://nvidia.github.io/nvidia-docker/$distribution/nvidia-docker.list | \
  sudo tee /etc/apt/sources.list.d/nvidia-docker.list
sudo apt-get update
sudo apt-get install -y nvidia-container-toolkit
sudo systemctl restart docker

# 確認
docker run --rm --gpus all nvidia/cuda:12.2.0-base-ubuntu22.04 nvidia-smi
```

### AWS Batch

- GPU対応インスタンスタイプ（g4dn, g5, p3, p4d など）
- ECS GPU-optimized AMI（自動選択される）
- Job Definition で GPU リソースを指定

## 使い方

### ローカル実行

```bash
# ビルド
docker compose build

# 起動
docker compose up

# VNC接続: localhost:5900
```

### 環境変数

| 変数名 | デフォルト | 説明 |
|--------|-----------|------|
| `GPU_MODE` | `auto` | `auto`/`gpu`/`cpu` |
| `SCREEN_WIDTH` | `1280` | 画面幅 |
| `SCREEN_HEIGHT` | `720` | 画面高さ |
| `SCREEN_FPS` | `30` | フレームレート |
| `REC_FORMAT` | `mp4` | 録画フォーマット |
| `OBS_BROWSER_URL` | - | 録画するURL |
| `OBS_WEBSOCKET_PORT` | `4455` | WebSocketポート |
| `OBS_WEBSOCKET_PASSWORD` | `obswebsocket` | WebSocketパスワード |

### GPU_MODE の動作

| 値 | 動作 | Xorg ドライバ |
|----|------|---------------|
| `auto` | GPUを自動検出して切り替え | nvidia or dummy |
| `gpu` | GPU必須。GPUがなければエラー終了 | nvidia |
| `cpu` | GPUを無視 | dummy |

すべてのモードで **Xorg を使用** します（Xvfb は使いません）。

## AWS Batch での設定

### Compute Environment

```json
{
  "computeEnvironmentName": "obs-gpu-env",
  "type": "MANAGED",
  "computeResources": {
    "type": "EC2",
    "allocationStrategy": "BEST_FIT_PROGRESSIVE",
    "instanceTypes": ["g4dn.xlarge", "g4dn.2xlarge"],
    "minvCpus": 0,
    "maxvCpus": 16
  }
}
```

### Job Definition

```json
{
  "jobDefinitionName": "obs-recorder-gpu",
  "type": "container",
  "containerProperties": {
    "image": "your-account.dkr.ecr.region.amazonaws.com/obs-url-recorder-gpu:latest",
    "resourceRequirements": [
      {"type": "GPU", "value": "1"},
      {"type": "VCPU", "value": "4"},
      {"type": "MEMORY", "value": "8192"}
    ],
    "environment": [
      {"name": "GPU_MODE", "value": "gpu"},
      {"name": "NVIDIA_DRIVER_CAPABILITIES", "value": "all"},
      {"name": "OBS_BROWSER_URL", "value": "https://example.com"},
      {"name": "SCREEN_WIDTH", "value": "1920"},
      {"name": "SCREEN_HEIGHT", "value": "1080"},
      {"name": "SCREEN_FPS", "value": "30"}
    ],
    "linuxParameters": {
      "sharedMemorySize": 2048
    },
    "privileged": true,
    "mountPoints": [
      {
        "sourceVolume": "output",
        "containerPath": "/home/obsuser/output"
      }
    ]
  }
}
```

## トラブルシューティング

### GPU が認識されない

```bash
# コンテナ内で確認
nvidia-smi
# → 表示されない場合は nvidia-container-toolkit の設定を確認

# OpenGL 確認
glxinfo | grep -E "OpenGL (vendor|renderer|version)"
# → "NVIDIA" が含まれていれば OK
```

### Xorg が起動しない

```bash
# ログ確認
cat /var/log/Xorg.0.log | tail -100

# よくある原因:
# - GPU BusID が間違っている → xorg.conf で BusID をコメントアウト
# - 権限不足 → privileged: true が必要
```

### OBS がクラッシュする

```bash
# shm_size を増やす
shm_size: 4gb

# または、ブラウザソースの --disable-gpu オプションを試す
```

## ファイル構成

```
obs-url-recorder-gpu/
├── Dockerfile           # nvidia/cuda ベースイメージ
├── docker-compose.yml   # ローカル実行用
├── start.sh             # 起動スクリプト（GPU/CPU自動切替）
├── xorg.nvidia.conf     # GPU用 Xorg 設定
├── xorg.dummy.conf      # CPU用 Xorg 設定
├── obs-studio/          # OBS設定ファイル（オリジナルからコピー）
└── README.md            # このファイル
```

## 注意事項

- `privileged: true` はセキュリティリスクがあります。本番環境では必要最小限のデバイスアクセスに限定することを推奨します。
- AWS Batch では、GPU リソースを Job Definition で明示的に指定する必要があります。
- NVENC エンコードを使用する場合は、OBS の設定で「NVIDIA NVENC H.264」を選択してください。

## ライセンス

MIT License（オリジナル版に準拠）
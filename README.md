# 局部重绘

基于 **Qwen-Image-Edit-2511、ComfyUI、Gradio 和 AMD ROCm** 的图像局部编辑 Workshop 项目。

用户上传原图后，可以通过画笔标记需要修改的区域，再结合文字提示和可选参考图完成物品消除、衣物替换、风格化重绘和文本引导生成。

## Workshop 实战目标

完成本项目后，学员将掌握：

1. 在 Radeon Cloud 中部署 ComfyUI 和 Gradio。
2. 加载 Qwen-Image-Edit FP8、Lightning LoRA、VAE 和文本编码器。
3. 安装并校验 ComfyUI 自定义节点。
4. 使用遮罩、提示词和参考图完成局部编辑。
5. 使用 AMD ROCm GPU 加速 BEN2 抠图和 Qwen 图像生成。
6. 使用 `rc-tunnel` 将 Gradio 页面暴露到公网。
7. 排查模型下载、节点缺失、代理和 GPU 算子兼容问题。

## 实测性能

测试日期：**2026 年 10 月 30 日**

测试环境：48 GB AMD Radeon GPU、ROCm 7.2、4 步 Lightning LoRA。

| 场景 | 耗时 |
|---|---:|
| 原 RMBG-2.0 CPU 前处理 | 约 7.5–8 分钟 |
| BEN2 GPU 冷启动完整流程 | 约 72–75 秒 |
| 模型已加载后的完整流程 | 约 30–33 秒 |

GPU 生成阶段实测利用率可达到 100%，显存占用约 61%。

## 一键启动

### 环境要求

- Radeon Cloud ROCm 基础镜像
- `/opt/venv` 中已提供 ROCm 版 PyTorch
- AMD GPU 显存建议 48 GB
- 可用磁盘空间建议 45 GB 以上
- 创建公网地址时，需要 Radeon Cloud 提供的 `/var/run/secrets/frp-self-service`

### 从零部署

```bash
git clone https://github.com/Kaihui-AMD/local-inpainting-workshop.git
cd local-inpainting-workshop
./one_click_start.sh
```

脚本会自动完成：

1. 检查 ROCm PyTorch 和 GPU。
2. 安装 ComfyUI v0.29.0。
3. 安装并固定经过验证的自定义节点版本。
4. 下载约 32 GB 的 Qwen、LoRA、VAE、文本编码器和 BEN2 模型。
5. 启动 ComfyUI `8188` 后端。
6. 启动“局部重绘”Gradio `7860` 页面。
7. 安装并启动 Radeon Cloud `rc-tunnel`。
8. 输出可直接访问的公网 URL。

第一次执行需要下载大模型，具体时间取决于网络速度。安装和下载步骤是幂等的，已存在的插件和模型会被跳过。

### 已安装环境快速启动

```bash
./one_click_start.sh --skip-install
```

ComfyUI 已经在其他终端运行时（例如按 Workshop Notebook 操作），只启动 WebUI 和公网地址：

```bash
./one_click_start.sh --webui-only
```

### 只在本机启动

```bash
./one_click_start.sh --skip-install --no-tunnel
```

本地访问地址：

```text
http://127.0.0.1:7860
```

### 停止服务

```bash
./stop.sh
```

运行日志保存在：

```text
.runtime/logs/app.log
.runtime/logs/comfyui.log
```

## Docker 镜像与 Workshop Notebook

`Dockerfile` 把 ROCm PyTorch、ComfyUI v0.29.0、7 个固定版本的自定义节点、Gradio 和 JupyterLab 装进一个镜像：项目代码位于 `/opt/local-inpainting`，ComfyUI 位于 `/opt/ComfyUI`。模型权重（约 32 GB）不打进镜像，运行时挂载。

配套的动手教程是 [local-inpainting-radeon-workshop.ipynb](local-inpainting-radeon-workshop.ipynb)，内容包括环境检查、准备模型、启动 ComfyUI、用 API 完成四种局部重绘、观察 GPU，以及启动 WebUI 并分享公网地址。

在 W7900D 48 GB 上用该镜像完整执行一遍 Notebook（约 10 次生成）耗时约 3.5 分钟：第一次生成（包含模型加载）约 30 秒，之后每次 10–35 秒，GPU 利用率峰值 100%，显存占用约 30 GB。

### 构建镜像

```bash
docker build -t local-inpainting-workshop:rocm7.2.1-v20261201 .
```

构建参数：

- `BASE_IMAGE`：默认 `docker.m.daocloud.io/rocm/pytorch:rocm7.2.1_ubuntu24.04_py3.12_pytorch_release_2.9.1`。有 Radeon Cloud 镜像仓库权限时，可以换成 `radeon-cloud-registry.cn-shanghai.cr.aliyuncs.com/admin/amd-oneclick-base:rocm7.2.1-py3.12-v20260416`，与平台环境完全一致。
- `APT_MIRROR`、`PIP_INDEX_URL`：构建时使用的软件源，默认分别是阿里云和清华镜像；留空则使用基础镜像自带的源。

构建时需要从 GitHub 拉取 ComfyUI 和自定义节点，网络不稳定时会自动重试。GitHub 经常超时的话，可以先在网络好的机器上用 `scripts/fetch_sources.sh` 下载源码，再作为构建上下文传入，构建过程就不再访问 GitHub：

```bash
COMFYUI_DIR=/tmp/comfyui-src ./scripts/fetch_sources.sh
docker build --build-context comfyui-src=/tmp/comfyui-src \
  -t local-inpainting-workshop:rocm7.2.1-v20261201 .
```

Docker 数据目录所在分区空间不够时，可以用 Docker-in-Docker 把镜像存储放到数据盘（下面以 `/disk/ssd2` 为例，源码放在 `/disk/ssd2/local-inpainting/src`）：

```bash
docker run -d --name li-dind --privileged \
  -v /disk/ssd2/local-inpainting/dind:/var/lib/docker \
  -v /disk/ssd2/local-inpainting:/work \
  docker.m.daocloud.io/library/docker:29-dind \
  dockerd --host=unix:///var/run/docker.sock --registry-mirror=https://docker.m.daocloud.io

docker exec li-dind docker build \
  --build-context comfyui-src=/work/prefetch/ComfyUI \
  -t local-inpainting-workshop:rocm7.2.1-v20261201 /work/src
```

### 准备模型

`scripts/prepare_models.sh` 负责下载、校验模型，并把模型链接进 ComfyUI。在宿主机上下载一次，之后只读挂载给所有容器：

```bash
MODELS_DIR=/disk/ssd2/local-inpainting/models ./scripts/prepare_models.sh --download --no-link
MODELS_DIR=/disk/ssd2/local-inpainting/models ./scripts/prepare_models.sh --verify --no-link
```

在容器内运行时不需要设置 `MODELS_DIR`：脚本会依次查找 `/opt/ComfyUI/models`、`/models`、`/workspace/models`、`~/models` 中已经完整的一个；都不完整时，`--download` 会下载到 `/workspace/models`。

### 运行容器

```bash
docker run -d --name local-inpainting \
  --device /dev/kfd --device /dev/dri/renderD128 \
  --security-opt seccomp=unconfined --shm-size 16g \
  -v /disk/ssd2/local-inpainting/models:/models:ro \
  -p 127.0.0.1:8888:8888 -p 127.0.0.1:7860:7860 \
  -e JUPYTER_TOKEN=change-me \
  local-inpainting-workshop:rocm7.2.1-v20261201
```

- 打开 `http://127.0.0.1:8888/lab?token=change-me`，按 Notebook 操作。
- `--device /dev/dri/renderD128` 只把一张 GPU 交给容器，多卡机器上按需更换。
- 不使用 Notebook、直接启动服务：

```bash
docker exec local-inpainting bash -c \
  "cd /opt/local-inpainting && scripts/prepare_models.sh && ./one_click_start.sh --skip-install --no-tunnel"
```

### Radeon Cloud 模板

把镜像推送到 Radeon Cloud 可以拉取的仓库并登记到 Container Image 列表后，按下面填写模板：

- **Container Image**：`local-inpainting-workshop:rocm7.2.1-v20261201`
- **Deploy Type**：Notebook (Jupyter / OpenCode)
- **GitHub Repo URL**：`https://github.com/Kaihui-AMD/local-inpainting-workshop`
- **Notebook Path**：`local-inpainting-radeon-workshop.ipynb`
- **Storage**：建议选择 Persistent (PVC)

模型目录最好由平台挂载到 `/models`。没有挂载时，Notebook 第 2 节会把模型下载到 `/workspace/models`，每个实例约 32 GB。

## 使用方法

1. 上传需要编辑的主图。
2. 使用白色画笔涂抹需要修改的区域。
3. 衣物或主体替换时上传参考图；物品消除时可不上传。
4. 选择提示词模板或输入自定义描述。
5. 点击“开始生成”。

默认使用 4 步 Lightning LoRA。模型热启动后，一次生成通常 10–30 秒，图片尺寸越大，处理时间越长。

## 功能模式

| 模式 | 参考图 | 用途 |
|---|---:|---|
| 风格化局部重绘 | 可选 | 将遮罩区域替换为油画、水彩等风格 |
| 衣物替换 | 需要 | 使用参考图中的服装替换主图服装 |
| 文本引导局部生成 | 不需要 | 根据提示词生成遮罩区域内容 |
| 物品消除 | 不需要 | 移除遮罩中的物体或文字 |

## 技术架构

```text
浏览器
  |
  v
Gradio WebUI :7860
  |
  v
ComfyUI API :8188
  |
  +-- BEN2 GPU 前处理
  +-- Qwen-Image-Edit-2511 FP8
  +-- Lightning 4-step LoRA
  +-- AMD ROCm / Radeon GPU
```

工作流中的主要模型：

- `Qwen-Image-Edit-2511-FP8_e4m3fn.safetensors`
- `qwen_2.5_vl_7b_fp8_scaled.safetensors`
- `Qwen-Image-Edit-2511-Lightning-4steps-V1.0-bf16.safetensors`
- `qwen_image_vae.safetensors`
- `BEN2_Base.pth`

模型权重不会提交到 GitHub，由 `install.sh` 在首次运行时下载。

## 项目结构

```text
local-inpainting/
├── app.py                     # Gradio WebUI 与业务逻辑
├── workflow.json              # ComfyUI 工作流，默认使用 BEN2 GPU
├── one_click_start.sh         # 一键安装、启动和公网暴露
├── install.sh                 # 幂等环境与模型安装
├── tunnel.sh                  # Radeon Cloud rc-tunnel
├── stop.sh                    # 停止服务
├── Dockerfile                 # Workshop 镜像（不含模型）
├── local-inpainting-radeon-workshop.ipynb  # 动手 Workshop Notebook
├── requirements-workshop.txt  # Workshop Python 依赖
├── scripts/
│   ├── fetch_sources.sh       # 获取 ComfyUI 和固定版本的自定义节点
│   ├── prepare_models.sh      # 下载、校验并链接模型
│   ├── models.sha256          # 模型 SHA-256 校验值
│   └── validate_setup.py      # 校验 ComfyUI 节点
├── image/                     # 示例图片
└── docs/                      # 项目资料
```

## 常见问题

### 页面显示连接中断

Gradio 在反向代理后需要正确的公网根地址。一键脚本会获取隧道 URL，并使用 `GRADIO_ROOT_PATH` 自动重启 Gradio。

### `rc-tunnel` 一直处于 pending

FRPC 不能通过 Notebook HTTP 代理连接端口 `7000`。`tunnel.sh` 会仅对 FRPC 启动过程移除代理变量。

### 生成任务超过 10 分钟

项目已将工作流等待上限提高到 20 分钟。切换为 BEN2 GPU 后，正常热启动任务约 30 秒。

### `torchvision::deform_conv2d` 缺少 ROCm 内核

RMBG-2.0 依赖的 deformable convolution 在部分 Radeon Cloud `torchvision` 构建中没有 HIP 内核。项目因此默认使用兼容 ROCm 的 BEN2 GPU 模型。

## 来源与许可说明

本项目基于以下原始项目整理并加入 Radeon Cloud 一键复现、BEN2 GPU 优化和 Workshop 文档：

- 原项目：`gao-jie-ai/Track-1-gaojie-AMD-Optimized-Qwen-VL-PartialInpainting`
- ComfyUI：Comfy-Org/ComfyUI
- Qwen Image Edit 与相关模型请遵循各自模型许可
- BEN2 与各 ComfyUI 自定义节点请遵循其上游仓库许可

进行二次开发和分发时，请保留原作者及上游项目署名。

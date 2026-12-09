ARG BASE_IMAGE=docker.m.daocloud.io/rocm/pytorch:rocm7.2.1_ubuntu24.04_py3.12_pytorch_release_2.9.1

# 默认为空，构建时从 GitHub 拉取源码。GitHub 不稳定时，可以先用 scripts/fetch_sources.sh
# 在别处下载好，再通过 --build-context comfyui-src=<目录> 传入
FROM scratch AS comfyui-src

FROM ${BASE_IMAGE}

# 镜像源只在构建时生效；留空则使用基础镜像自带的源
ARG APT_MIRROR=mirrors.aliyun.com
ARG PIP_INDEX_URL=https://mirrors.tuna.tsinghua.edu.cn/pypi/web/simple

LABEL org.opencontainers.image.title="local-inpainting-workshop" \
      org.opencontainers.image.description="Qwen-Image-Edit-2511 + ComfyUI + Gradio local inpainting on AMD ROCm; model weights are mounted at runtime" \
      org.opencontainers.image.source="https://github.com/Kaihui-AMD/local-inpainting-workshop"

ENV DEBIAN_FRONTEND=noninteractive \
    VENV_DIR=/opt/venv \
    PATH=/opt/venv/bin:${PATH} \
    COMFYUI_DIR=/opt/ComfyUI \
    HF_ENDPOINT=https://hf-mirror.com \
    GRADIO_ANALYTICS_ENABLED=False \
    PYTHONUNBUFFERED=1

RUN set -eux; \
    if [ -n "${APT_MIRROR}" ]; then \
        for f in /etc/apt/sources.list /etc/apt/sources.list.d/ubuntu.sources; do \
            if [ -f "$f" ]; then \
                sed -i -E "s#https?://(archive|security)\.ubuntu\.com#http://${APT_MIRROR}#g" "$f"; \
            fi; \
        done; \
    fi; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        aria2 ca-certificates curl git libgl1 libglib2.0-0 wget; \
    rm -rf /var/lib/apt/lists/*

WORKDIR /opt/local-inpainting

# 先只拷贝安装所需文件，修改 notebook 或 app.py 时不必重装依赖
COPY --from=comfyui-src / /opt/ComfyUI/
COPY install.sh requirements-workshop.txt ./
COPY scripts/fetch_sources.sh scripts/
RUN set -eux; \
    if [ -z "${PIP_INDEX_URL}" ]; then unset PIP_INDEX_URL; fi; \
    PIP_NO_CACHE_DIR=1 SKIP_MODELS=1 ./install.sh; \
    PIP_NO_CACHE_DIR=1 python -m pip install jupyterlab ipywidgets; \
    python -c "import torch; assert torch.version.hip, torch.__version__; print('torch', torch.__version__, 'hip', torch.version.hip)"; \
    if python -m pip list --format=freeze | grep -iE '^nvidia-'; then \
        echo 'CUDA wheels were pulled in; the ROCm PyTorch stack is broken' >&2; \
        exit 1; \
    fi; \
    rm -rf .runtime

COPY . .
RUN chmod +x install.sh one_click_start.sh stop.sh tunnel.sh scripts/fetch_sources.sh scripts/prepare_models.sh

EXPOSE 8888 8188 7860

CMD ["bash", "-c", "exec jupyter lab --ip=0.0.0.0 --port=${JUPYTER_PORT:-8888} --no-browser --allow-root --ServerApp.root_dir=${JUPYTER_ROOT:-/opt/local-inpainting} --IdentityProvider.token=${JUPYTER_TOKEN:-}"]

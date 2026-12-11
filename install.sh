#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-/workspace}"
VENV_DIR="${VENV_DIR:-/opt/venv}"
if [[ -z "${COMFYUI_DIR:-}" ]]; then
    if [[ -f /opt/ComfyUI/main.py ]]; then COMFYUI_DIR=/opt/ComfyUI; else COMFYUI_DIR="${WORKSPACE}/ComfyUI"; fi
fi
HF_ENDPOINT="${HF_ENDPOINT:-https://hf-mirror.com}"
SKIP_MODELS="${SKIP_MODELS:-0}"
PYTHON="${VENV_DIR}/bin/python"
PIP=("$PYTHON" -m pip)
TORCH_CONSTRAINTS="$(mktemp)"
trap 'rm -f "$TORCH_CONSTRAINTS"' EXIT

log() {
    printf '\n[%s] %s\n' "$(date '+%H:%M:%S')" "$*"
}

die() {
    printf '[error] %s\n' "$*" >&2
    exit 1
}

command -v git >/dev/null 2>&1 || die "缺少 git"
command -v python3 >/dev/null 2>&1 || die "缺少 python3"

log "1/4 准备 Radeon ROCm Python 环境"
if [[ ! -x "$PYTHON" ]]; then
    mkdir -p "$VENV_DIR"
    python3 -m venv "$VENV_DIR"
fi

"$PYTHON" - <<'PY'
try:
    import torch
except ImportError as exc:
    raise SystemExit(
        "当前环境没有 PyTorch。请使用 Radeon Cloud ROCm 基础镜像，"
        "或先在 /opt/venv 中安装对应 ROCm 版本的 PyTorch。"
    ) from exc

if not torch.version.hip:
    raise SystemExit(
        f"检测到的 PyTorch 不是 ROCm 构建: {torch.__version__}。"
        "请切换到 Radeon Cloud ROCm 基础镜像。"
    )

print(f"PyTorch: {torch.__version__}")
print(f"ROCm/HIP: {torch.version.hip}")
print(f"GPU available: {torch.cuda.is_available()}")
PY

"${PIP[@]}" install --upgrade pip setuptools wheel

# ComfyUI 的 requirements 不固定 torch 版本，不加约束时 pip 可能装入 PyPI 的 CUDA 构建
"${PIP[@]}" list --format=freeze |
    grep -iE '^(torch|torchvision|torchaudio|triton|pytorch-triton-rocm)==' \
    > "$TORCH_CONSTRAINTS" || true
printf '[pin] 保持当前 ROCm 构建:\n'
sed 's/^/  /' "$TORCH_CONSTRAINTS"

log "2/4 获取 ComfyUI v0.29.0 和工作流自定义节点"
COMFYUI_DIR="$COMFYUI_DIR" "${PROJECT_DIR}/scripts/fetch_sources.sh"

log "3/4 安装 Python 依赖"
"${PIP[@]}" install -c "$TORCH_CONSTRAINTS" -r "${COMFYUI_DIR}/requirements.txt"
"${PIP[@]}" install -c "$TORCH_CONSTRAINTS" -r "${PROJECT_DIR}/requirements-workshop.txt"

if [[ "$SKIP_MODELS" == "1" ]]; then
    log "4/4 跳过模型下载 (SKIP_MODELS=1)"
else
    log "4/4 下载 Qwen Image Edit、LoRA、VAE、文本编码器和 BEN2 模型"
    MODELS_DIR="${MODELS_DIR:-${COMFYUI_DIR}/models}" \
    COMFYUI_DIR="$COMFYUI_DIR" \
    HF_ENDPOINT="$HF_ENDPOINT" \
        "${PROJECT_DIR}/scripts/prepare_models.sh" --download
fi

mkdir -p "${PROJECT_DIR}/.runtime"
printf '%s\n' "$(date -Iseconds)" > "${PROJECT_DIR}/.runtime/setup.complete"

log "安装完成"
printf 'ComfyUI: %s\n' "$COMFYUI_DIR"
printf 'Python:  %s\n' "$PYTHON"
printf '下一步:  ./one_click_start.sh --skip-install\n'

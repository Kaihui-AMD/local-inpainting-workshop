#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# 镜像里的 ComfyUI 在 /opt/ComfyUI；SSH 会话可能不带 COMFYUI_DIR，所以优先用它
if [[ -z "${COMFYUI_DIR:-}" ]]; then
    if [[ -f /opt/ComfyUI/main.py ]]; then COMFYUI_DIR=/opt/ComfyUI; else COMFYUI_DIR=/workspace/ComfyUI; fi
fi
HF_ENDPOINT="${HF_ENDPOINT:-https://hf-mirror.com}"
HF_ENDPOINT="${HF_ENDPOINT%/}"
MODELSCOPE_ENDPOINT="${MODELSCOPE_ENDPOINT:-https://www.modelscope.cn}"
MODELSCOPE_ENDPOINT="${MODELSCOPE_ENDPOINT%/}"
ARIA2_CONNECTIONS="${ARIA2_CONNECTIONS:-16}"
SHA256_FILE="${PROJECT_DIR}/scripts/models.sha256"

DOWNLOAD=0
LINK=1
VERIFY=0
WRITE_SHA256=0

# 相对路径与 ComfyUI/models 下的目录结构一致。每个文件固定到上游仓库的一个 commit，
# 内容再由 scripts/models.sha256 校验
MODELS=(
    "diffusion_models/Qwen-Image-Edit-2511-FP8_e4m3fn.safetensors|${MODELSCOPE_ENDPOINT}/models/1038lab/Qwen-Image-Edit-2511-FP8/resolve/f06b43fe21ee8a1ec3f072ad671db3bea70888e2/Qwen-Image-Edit-2511-FP8_e4m3fn.safetensors"
    "text_encoders/qwen_2.5_vl_7b_fp8_scaled.safetensors|${HF_ENDPOINT}/Comfy-Org/HunyuanVideo_1.5_repackaged/resolve/1405a2b738c29b890cf6d03fc038d8d3e92eeed7/split_files/text_encoders/qwen_2.5_vl_7b_fp8_scaled.safetensors"
    "loras/Qwen-Image-Edit-2511-Lightning-4steps-V1.0-bf16.safetensors|${HF_ENDPOINT}/lightx2v/Qwen-Image-Edit-2511-Lightning/resolve/107d238d68b8387e32843d0b4a2e24ceb0d3ad86/Qwen-Image-Edit-2511-Lightning-4steps-V1.0-bf16.safetensors"
    "vae/qwen_image_vae.safetensors|${HF_ENDPOINT}/Comfy-Org/Qwen-Image_ComfyUI/resolve/1f12b17be14c89b026c51a91d67c32f84bb047bc/split_files/vae/qwen_image_vae.safetensors"
    "RMBG/BEN2/BEN2_Base.pth|${HF_ENDPOINT}/1038lab/BEN2/resolve/7e1bfdf0b53c9d93d82ed2bccf240ba33b3aed38/BEN2_Base.pth"
    "RMBG/BEN2/BEN2.py|${HF_ENDPOINT}/1038lab/BEN2/resolve/7e1bfdf0b53c9d93d82ed2bccf240ba33b3aed38/BEN2.py"
)
MODEL_FILES=()
for entry in "${MODELS[@]}"; do
    MODEL_FILES+=("${entry%%|*}")
done

usage() {
    cat <<'EOF'
用法: scripts/prepare_models.sh [选项]

准备局部重绘工作流需要的模型（约 32 GB），并链接到 ComfyUI/models。

选项:
  --download      下载缺失的模型到 MODELS_DIR（已存在的文件会跳过，支持断点续传）
  --no-link       只准备 MODELS_DIR，不链接到 ComfyUI
  --verify        按 scripts/models.sha256 校验完整性（约 1-2 分钟）
  --write-sha256  根据 MODELS_DIR 中的文件重新生成 scripts/models.sha256
  -h, --help      显示帮助

环境变量:
  MODELS_DIR           模型目录。未设置时依次查找 ComfyUI/models、/models/local-inpainting、
                       /models、/workspace/models、~/models 中已完整的一个；都不完整时
                       下载到 /workspace/models（不存在则 ~/models）
  COMFYUI_DIR          ComfyUI 安装目录（默认 /opt/ComfyUI，不存在时 /workspace/ComfyUI）
  HF_ENDPOINT          Hugging Face 镜像（默认 https://hf-mirror.com）
  MODELSCOPE_ENDPOINT  ModelScope 地址（默认 https://www.modelscope.cn）
  ARIA2_CONNECTIONS    aria2c 单文件连接数（默认 16）
EOF
}

die() {
    printf '[error] %s\n' "$*" >&2
    exit 1
}

retry() {
    local attempts="$1"
    shift
    local n=1

    until "$@"; do
        if (( n >= attempts )); then
            return 1
        fi
        printf '[retry] 第 %d/%d 次失败，5 秒后重试...\n' "$n" "$attempts" >&2
        sleep 5
        ((n += 1))
    done
}

for arg in "$@"; do
    case "$arg" in
        --download) DOWNLOAD=1 ;;
        --no-link) LINK=0 ;;
        --verify) VERIFY=1 ;;
        --write-sha256) WRITE_SHA256=1 ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf '[error] 未知参数: %s\n' "$arg" >&2
            usage >&2
            exit 2
            ;;
    esac
done

all_present() {
    local dir="$1" rel

    for rel in "${MODEL_FILES[@]}"; do
        [[ -s "${dir}/${rel}" ]] || return 1
    done
}

can_create() {
    local dir="$1"

    while [[ ! -e "$dir" ]]; do
        dir="$(dirname "$dir")"
    done
    [[ -d "$dir" && -w "$dir" ]]
}

resolve_models_dir() {
    local dir

    [[ -n "${MODELS_DIR:-}" ]] && return

    for dir in "${COMFYUI_DIR}/models" /models/local-inpainting /models /workspace/models "${HOME}/models"; do
        if all_present "$dir"; then
            MODELS_DIR="$dir"
            return
        fi
    done

    # 优先放到 /workspace（Radeon Cloud 的持久化存储），避免写满容器层
    for dir in /workspace/models "${HOME}/models" /models; do
        if [[ "$dir" == /workspace/* && ! -d /workspace ]]; then
            continue
        fi
        if can_create "$dir"; then
            MODELS_DIR="$dir"
            return
        fi
    done
    die "找不到可写的模型目录，请通过 MODELS_DIR 指定"
}

download_file() {
    local url="$1"
    local target="$2"
    local part="${target}.part"

    local -a progress_opts=()

    mkdir -p "$(dirname "$target")"
    printf '[download] %s\n' "$target"
    if command -v aria2c >/dev/null 2>&1; then
        if [[ -t 1 ]]; then
            progress_opts=(--summary-interval=0)
        else
            progress_opts=(--show-console-readout=false --summary-interval=15)
        fi
        retry 5 aria2c \
            --continue=true \
            --max-connection-per-server="$ARIA2_CONNECTIONS" \
            --split="$ARIA2_CONNECTIONS" \
            --min-split-size=1M \
            --file-allocation=none \
            --auto-file-renaming=false \
            --allow-overwrite=true \
            --max-tries=5 \
            --retry-wait=5 \
            --console-log-level=warn \
            --download-result=hide \
            "${progress_opts[@]}" \
            --dir="$(dirname "$part")" \
            --out="$(basename "$part")" \
            "$url"
    else
        retry 5 wget \
            --continue \
            --retry-connrefused \
            --timeout=30 \
            --tries=5 \
            --quiet \
            --show-progress \
            --progress=bar:force:noscroll \
            --output-document="$part" \
            "$url"
    fi
    mv "$part" "$target"
}

human_size() {
    numfmt --to=iec-i --suffix=B --format='%.1f' "$(stat -Lc %s "$1")"
}

link_models() {
    local target_root="${COMFYUI_DIR}/models"
    local rel src dst

    [[ -f "${COMFYUI_DIR}/main.py" ]] ||
        die "ComfyUI 未安装: ${COMFYUI_DIR}（只准备模型请加 --no-link）"

    if [[ "$(realpath -m "$MODELS_DIR")" == "$(realpath -m "$target_root")" ]]; then
        printf '[skip] 模型已在 ComfyUI 目录中: %s\n' "$target_root"
        return
    fi

    for rel in "${MODEL_FILES[@]}"; do
        src="${MODELS_DIR}/${rel}"
        dst="${target_root}/${rel}"
        mkdir -p "$(dirname "$dst")"
        if [[ -e "$dst" && ! -L "$dst" ]]; then
            printf '[skip] ComfyUI 中已有同名文件: %s\n' "$dst"
            continue
        fi
        ln -sfn "$src" "$dst"
    done
    printf '[link] 已链接到 %s\n' "$target_root"
}

resolve_models_dir

if (( DOWNLOAD )); then
    if ! command -v aria2c >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
        die "下载需要 aria2c 或 wget"
    fi
    mkdir -p "$MODELS_DIR"
    for entry in "${MODELS[@]}"; do
        rel="${entry%%|*}"
        if [[ -s "${MODELS_DIR}/${rel}" ]]; then
            printf '[skip] 已存在: %s\n' "${MODELS_DIR}/${rel}"
            continue
        fi
        download_file "${entry#*|}" "${MODELS_DIR}/${rel}"
    done
fi

printf '\n模型目录: %s\n' "$MODELS_DIR"
missing=0
for rel in "${MODEL_FILES[@]}"; do
    file="${MODELS_DIR}/${rel}"
    if [[ -s "$file" ]]; then
        printf '  [ok]      %9s  %s\n' "$(human_size "$file")" "$rel"
    else
        printf '  [missing] %9s  %s\n' "-" "$rel"
        ((missing += 1))
    fi
done

if (( missing )); then
    printf '\n缺少 %d 个模型文件。下载请运行:\n  %s --download\n' \
        "$missing" "${BASH_SOURCE[0]}" >&2
    exit 1
fi

if (( WRITE_SHA256 )); then
    printf '[sha256] 生成 %s ...\n' "$SHA256_FILE"
    (cd "$MODELS_DIR" && sha256sum "${MODEL_FILES[@]}") > "$SHA256_FILE"
fi

if (( VERIFY )); then
    [[ -f "$SHA256_FILE" ]] || die "缺少校验文件: $SHA256_FILE"
    printf '[verify] 校验 SHA-256（约 1-2 分钟）...\n'
    (cd "$MODELS_DIR" && sha256sum --check --strict "$SHA256_FILE")
fi

if (( LINK )); then
    link_models
fi

printf '模型已就绪。\n'

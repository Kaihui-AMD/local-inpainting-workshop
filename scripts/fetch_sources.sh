#!/usr/bin/env bash
set -Eeuo pipefail

if [[ -z "${COMFYUI_DIR:-}" ]]; then
    if [[ -f /opt/ComfyUI/main.py ]]; then COMFYUI_DIR=/opt/ComfyUI; else COMFYUI_DIR=/workspace/ComfyUI; fi
fi
CUSTOM_NODES_DIR="${COMFYUI_DIR}/custom_nodes"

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

clone_plugin() {
    local name="$1"
    local repo="$2"
    local commit="$3"
    local target="${CUSTOM_NODES_DIR}/${name}"

    if [[ -d "$target" ]]; then
        printf '[skip] 插件已存在: %s\n' "$name"
        return
    fi

    printf '[plugin] 安装 %s\n' "$name"
    for attempt in {1..5}; do
        rm -rf "$target"
        if git clone --filter=blob:none --no-checkout "$repo" "$target"; then
            break
        fi
        if (( attempt == 5 )); then
            die "插件克隆失败: $name"
        fi
        printf '[retry] %s 克隆失败，5 秒后重试...\n' "$name" >&2
        sleep 5
    done
    retry 5 git -C "$target" fetch --depth 1 origin "$commit"
    git -C "$target" checkout --detach "$commit"
}

command -v git >/dev/null 2>&1 || die "缺少 git"

if [[ ! -f "${COMFYUI_DIR}/main.py" ]]; then
    printf '[clone] ComfyUI v0.29.0 -> %s\n' "$COMFYUI_DIR"
    retry 5 git clone \
        --branch v0.29.0 \
        --depth 1 \
        https://github.com/Comfy-Org/ComfyUI.git \
        "$COMFYUI_DIR"
else
    printf '[skip] ComfyUI 已存在: %s\n' "$COMFYUI_DIR"
fi

mkdir -p "$CUSTOM_NODES_DIR"

clone_plugin \
    "ComfyUI-EditUtils" \
    "https://github.com/lrzjason/ComfyUI-EditUtils.git" \
    "fd87e4c5fdb36032ff129c9d78ee5c1cd6ff30d9"
clone_plugin \
    "Comfyui-QwenEditUtils" \
    "https://github.com/lrzjason/Comfyui-QwenEditUtils.git" \
    "cdd4d028c6491d27a40092d7795158668cec9189"
clone_plugin \
    "ComfyUI_LayerStyle" \
    "https://github.com/chflame163/ComfyUI_LayerStyle.git" \
    "51977b27869af9369e3d11a75d6fe8eb706f9821"
clone_plugin \
    "comfy_mtb" \
    "https://github.com/melMass/comfy_mtb.git" \
    "b35b5d8a17c0d59e80a8b3627b679c2c1003d04f"
clone_plugin \
    "Comfyui_TTP_Toolset" \
    "https://github.com/TTPlanetPig/Comfyui_TTP_Toolset.git" \
    "c8889e40e90e293226cc6810c7d27b9c17300da6"
clone_plugin \
    "ComfyUI-KJNodes" \
    "https://github.com/kijai/ComfyUI-KJNodes.git" \
    "ab72eda7ffad6280422d71ab7d54d3fb87c0ba18"
clone_plugin \
    "ComfyUI-RMBG" \
    "https://github.com/1038lab/ComfyUI-RMBG.git" \
    "a66a5e641a54988d80ed6aad18946081c85f309e"

printf '源码已就绪: %s\n' "$COMFYUI_DIR"

#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-/workspace}"
VENV_DIR="${VENV_DIR:-/opt/venv}"
if [[ -z "${COMFYUI_DIR:-}" ]]; then
    if [[ -f /opt/ComfyUI/main.py ]]; then COMFYUI_DIR=/opt/ComfyUI; else COMFYUI_DIR="${WORKSPACE}/ComfyUI"; fi
fi
COMFYUI_PORT="${COMFYUI_PORT:-8188}"
GRADIO_PORT="${GRADIO_PORT:-7860}"
WORKFLOW_TIMEOUT="${WORKFLOW_TIMEOUT:-1200}"
PYTHON="${VENV_DIR}/bin/python"
RUNTIME_DIR="${PROJECT_DIR}/.runtime"
LOG_DIR="${RUNTIME_DIR}/logs"
SKIP_INSTALL=0
NO_TUNNEL=0
WEBUI_ONLY=0

usage() {
    cat <<'EOF'
用法: ./one_click_start.sh [选项]

选项:
  --skip-install  跳过幂等安装检查，直接启动
  --webui-only    ComfyUI 已在运行时只启动 WebUI（隐含 --skip-install）
  --no-tunnel     只启动本地服务，不创建公网地址
  -h, --help      显示帮助
EOF
}

for arg in "$@"; do
    case "$arg" in
        --skip-install) SKIP_INSTALL=1 ;;
        --webui-only)
            WEBUI_ONLY=1
            SKIP_INSTALL=1
            ;;
        --no-tunnel) NO_TUNNEL=1 ;;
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

mkdir -p "$LOG_DIR"

stop_pid_file() {
    local pid_file="$1"
    local pid

    [[ -f "$pid_file" ]] || return 0
    pid="$(cat "$pid_file" 2>/dev/null || true)"
    if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
        for _ in {1..20}; do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.25
        done
        kill -9 "$pid" 2>/dev/null || true
    fi
    rm -f "$pid_file"
}

wait_for_url() {
    local url="$1"
    local timeout="$2"
    local log_file="$3"

    for ((i = 1; i <= timeout; i++)); do
        if curl -fsS --max-time 2 "$url" >/dev/null 2>&1; then
            return
        fi
        sleep 1
    done

    printf '[error] 服务未在 %s 秒内就绪: %s\n' "$timeout" "$url" >&2
    tail -n 80 "$log_file" >&2 || true
    exit 1
}

start_comfyui() {
    stop_pid_file "${RUNTIME_DIR}/comfyui.pid"
    printf '[start] ComfyUI: http://127.0.0.1:%s\n' "$COMFYUI_PORT"
    (
        cd "$COMFYUI_DIR"
        nohup env \
            RMBG_DEVICE=cuda \
            "$PYTHON" main.py \
            --port "$COMFYUI_PORT" \
            --listen 0.0.0.0 \
            > "${LOG_DIR}/comfyui.log" 2>&1 &
        printf '%s\n' "$!" > "${RUNTIME_DIR}/comfyui.pid"
    )
    wait_for_url "http://127.0.0.1:${COMFYUI_PORT}/system_stats" 300 "${LOG_DIR}/comfyui.log"
}

start_gradio() {
    local public_root="${1:-}"
    local -a app_env=(
        "SKIP_COMFYUI=1"
        "SKIP_WARMUP=1"
        "COMFYUI_DIR=${COMFYUI_DIR}"
        "COMFYUI_PYTHON=${PYTHON}"
        "COMFYUI_PORT=${COMFYUI_PORT}"
        "GRADIO_PORT=${GRADIO_PORT}"
        "WORKFLOW_TIMEOUT=${WORKFLOW_TIMEOUT}"
    )

    if [[ -n "$public_root" ]]; then
        app_env+=("GRADIO_ROOT_PATH=${public_root}")
    fi

    stop_pid_file "${RUNTIME_DIR}/gradio.pid"
    printf '[start] 局部重绘 WebUI: http://127.0.0.1:%s\n' "$GRADIO_PORT"
    (
        cd "$PROJECT_DIR"
        nohup env "${app_env[@]}" \
            "$PYTHON" app.py \
            > "${LOG_DIR}/app.log" 2>&1 &
        printf '%s\n' "$!" > "${RUNTIME_DIR}/gradio.pid"
    )
    wait_for_url "http://127.0.0.1:${GRADIO_PORT}/" 60 "${LOG_DIR}/app.log"
}

if (( ! SKIP_INSTALL )); then
    "${PROJECT_DIR}/install.sh"
fi

[[ -x "$PYTHON" ]] || {
    printf '[error] Python 环境不存在: %s\n' "$PYTHON" >&2
    exit 1
}
[[ -f "${COMFYUI_DIR}/main.py" ]] || {
    printf '[error] ComfyUI 未安装: %s\n' "$COMFYUI_DIR" >&2
    exit 1
}

if (( WEBUI_ONLY )); then
    curl -fsS --max-time 5 "http://127.0.0.1:${COMFYUI_PORT}/system_stats" >/dev/null 2>&1 || {
        printf '[error] ComfyUI 没有在 %s 端口运行，请先启动 ComfyUI，或去掉 --webui-only\n' \
            "$COMFYUI_PORT" >&2
        exit 1
    }
    printf '[skip] 使用已在运行的 ComfyUI: http://127.0.0.1:%s\n' "$COMFYUI_PORT"
else
    start_comfyui
fi
"$PYTHON" "${PROJECT_DIR}/scripts/validate_setup.py" \
    --base-url "http://127.0.0.1:${COMFYUI_PORT}" \
    --workflow "${PROJECT_DIR}/workflow.json"
start_gradio

if (( NO_TUNNEL )); then
    printf '\n局部重绘已启动: http://127.0.0.1:%s\n' "$GRADIO_PORT"
else
    if ! tunnel_output="$(
        EXPOSE_PORT="$GRADIO_PORT" \
        TUNNEL_URL_FILE="${RUNTIME_DIR}/public_url" \
        "${PROJECT_DIR}/tunnel.sh" 2>&1
    )"; then
        printf '%s\n' "$tunnel_output" >&2
        printf '[error] 公网隧道启动失败，本地 WebUI 仍可使用。\n' >&2
        exit 1
    fi
    printf '%s\n' "$tunnel_output"
    public_url="$(sed -n 's/^PUBLIC_URL=//p' <<<"$tunnel_output" | tail -1)"
    [[ -n "$public_url" ]] || {
        printf '[error] 隧道已启动，但没有获取到公网地址\n' >&2
        exit 1
    }

    # Gradio 需要完整公网根地址生成 API/SSE 路径。快速重启不会触发隧道回收。
    start_gradio "$public_url"
    printf '\n========================================\n'
    printf '局部重绘公网地址: %s\n' "$public_url"
    printf '========================================\n'
fi

printf '应用日志: %s\n' "${LOG_DIR}/app.log"
if (( ! WEBUI_ONLY )); then
    printf '后端日志: %s\n' "${LOG_DIR}/comfyui.log"
fi
printf '停止服务: ./stop.sh\n'

#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNTIME_DIR="${PROJECT_DIR}/.runtime"
TUNNEL_BIN="${TUNNEL_BIN:-${HOME}/.local/bin/rc-tunnel}"

load_platform_env() {
    local key value

    for key in FRP_BROKER_URL FRP_BROKER_TLS_SERVER_NAME; do
        if [[ -z "${!key:-}" ]] && [[ -r /proc/1/environ ]]; then
            value="$(
                tr '\0' '\n' < /proc/1/environ |
                    sed -n "s/^${key}=//p" |
                    head -1
            )"
            if [[ -n "$value" ]]; then
                export "${key}=${value}"
            fi
        fi
    done
}

stop_pid_file() {
    local name="$1"
    local pid_file="$2"
    local pid

    [[ -f "$pid_file" ]] || return 0
    pid="$(cat "$pid_file" 2>/dev/null || true)"
    if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
        printf '[stop] %s (PID %s)\n' "$name" "$pid"
        kill "$pid" 2>/dev/null || true
    fi
    rm -f "$pid_file"
}

stop_pid_file "Gradio" "${RUNTIME_DIR}/gradio.pid"
stop_pid_file "ComfyUI" "${RUNTIME_DIR}/comfyui.pid"

if [[ -x "$TUNNEL_BIN" ]]; then
    load_platform_env
    "$TUNNEL_BIN" stop >/dev/null 2>&1 || true
fi

rm -f "${RUNTIME_DIR}/public_url"
printf '局部重绘服务已停止。\n'

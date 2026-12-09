#!/usr/bin/env bash
set -Eeuo pipefail

EXPOSE_PORT="${EXPOSE_PORT:-7860}"
TUNNEL_BIN="${TUNNEL_BIN:-${HOME}/.local/bin/rc-tunnel}"
TUNNEL_URL_FILE="${TUNNEL_URL_FILE:-}"
TUNNEL_WAIT_SECONDS="${TUNNEL_WAIT_SECONDS:-60}"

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

    export TMPDIR="${TMPDIR:-/tmp}"
}

install_tunnel() {
    if [[ -x "$TUNNEL_BIN" ]]; then
        return
    fi

    local installer="/var/run/secrets/frp-self-service/install"
    [[ -x "$installer" ]] || {
        printf '[error] 找不到 Radeon Cloud rc-tunnel 安装器: %s\n' "$installer" >&2
        exit 1
    }

    load_platform_env
    "$installer"
}

install_tunnel

load_platform_env
"$TUNNEL_BIN" stop >/dev/null 2>&1 || true

output="$(
    env \
        -u HTTP_PROXY \
        -u HTTPS_PROXY \
        -u ALL_PROXY \
        -u http_proxy \
        -u https_proxy \
        -u all_proxy \
        "$TUNNEL_BIN" expose --port "$EXPOSE_PORT" 2>&1
)"
printf '%s\n' "$output"

public_url="$(printf '%s\n' "$output" | sed -n 's/^Tunnel starting: //p' | tail -1)"
[[ -n "$public_url" ]] || {
    printf '[error] 未能从 rc-tunnel 输出中获取公网地址\n' >&2
    exit 1
}

for ((i = 1; i <= TUNNEL_WAIT_SECONDS; i++)); do
    status="$("$TUNNEL_BIN" status 2>&1 || true)"
    if grep -q 'Status:[[:space:]]*active' <<<"$status"; then
        if [[ -n "$TUNNEL_URL_FILE" ]]; then
            mkdir -p "$(dirname "$TUNNEL_URL_FILE")"
            printf '%s\n' "$public_url" > "$TUNNEL_URL_FILE"
        fi
        printf 'PUBLIC_URL=%s\n' "$public_url"
        exit 0
    fi
    sleep 1
done

printf '[error] 隧道在 %s 秒内未进入 active 状态\n' "$TUNNEL_WAIT_SECONDS" >&2
"$TUNNEL_BIN" status >&2 || true
exit 1

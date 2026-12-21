#!/bin/bash
# UI image hook, run by /start.sh before ComfyUI starts:
#   - PINNED_LATEST=1 moves the Manager to its latest release (node packs are handled by /start.sh)
#   - starts FileBrowser (127.0.0.1:18080), Jupyter (127.0.0.1:18888) and Caddy, which puts basic auth
#     (user UI_USER, default admin; password UI_PASSWORD) in front of ComfyUI :8188, files :8080
#     (UI_FILES_PORT) and terminals :8888 (on vast.ai and RunPod the link token passes too, see the
#     Caddyfile). Without a UI_PASSWORD of 12+ characters nothing is exposed; SSH still works.
#     UI_AUTH=off (local development, with the ports published on 127.0.0.1 only) exposes them with no
#     password.
#   - logs the public addresses, which Caddy also gives the frontend's File manager and Terminal
#     buttons (/opt/comfyui_docker/web/links.js)
set -uo pipefail
shopt -s nullglob

log() { echo "[ui] $*"; }

# Public address of a service port: RunPod's proxy, vast.ai's mapped port, or ":port" on the host the
# browser already uses.
public_url() {
    local port=$1 mapped=VAST_TCP_PORT_$1
    if [[ -n ${RUNPOD_POD_ID:-} ]]; then
        echo "https://${RUNPOD_POD_ID}-${port}.proxy.runpod.net"
    elif [[ -n ${!mapped:-} && -n ${PUBLIC_IPADDR:-} ]]; then
        echo "http://${PUBLIC_IPADDR}:${!mapped}"
    else
        echo ":${port}"
    fi
}

if [[ ${PINNED_LATEST:-0} == 1 ]]; then
    log "PINNED_LATEST=1: moving the Manager to its latest release"
    uv pip install --upgrade comfyui-manager || log "WARNING: Manager update failed; the installed version stays"
fi

password=${UI_PASSWORD:-}
if [[ ${UI_AUTH:-on} == off ]]; then
    log "UI_AUTH=off: ComfyUI, the file manager and the terminals have no password; publish their ports on 127.0.0.1 only"
    # basic_auth still needs a hash to parse; with UI_AUTH=off it is never asked for.
    password=$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')
elif ((${#password} < 12)); then
    log "UI_PASSWORD is not set or shorter than 12 characters: ComfyUI, the file manager and the terminals are not exposed"
    exit 0
fi

# The file manager's port. dev/compose.yaml moves it above 8188 so that ComfyUI's is the lowest port and
# Docker Desktop shows it first.
# A port Caddy could not serve, or one the image uses itself (sshd, ComfyUI, the terminals and their
# loopback services), would stop Caddy and with it all three services.
files_port=${UI_FILES_PORT:-8080}
if ! [[ $files_port =~ ^[1-9][0-9]{0,4}$ ]] || ((files_port > 65535)) ||
    [[ " 22 8188 8888 18080 18188 18888 " == *" $files_port "* ]]; then
    log "UI_FILES_PORT=$files_port is not a free port number: ComfyUI, the file manager and the terminals are not exposed"
    exit 0
fi

mkdir -p /workspace/.filebrowser /tmp/filebrowser
nohup filebrowser -c /etc/filebrowser/config.yaml >>/var/log/filebrowser.log 2>&1 &

# RunPod's proxy hands Jupyter an internal Host, so its origin check needs the pod's public origins: the
# terminal pages' (8888) and ComfyUI's bottom panel's (8188). One pattern, as allow_origin (one origin)
# would switch any pattern off.
# Language servers off: Jupyter serves terminals only (the frontend side is off in
# /opt/jupyter/etc/jupyter/labconfig/page_config.json).
# Jupyter's CSP without its report-uri: a CSP report carries no password and Caddy answers it 401, so
# every refused frame would also log a failed report in the browser.
# Its anonymous-user cookie is named after the public host and port, so on vast.ai each instance ever
# opened on an IP leaves two (8888, and 8188's terminal route): they live a day instead of tornado's 30.
# A command started with & in a script ignores SIGINT and SIGQUIT, and the terminals' shells would
# inherit that (Ctrl+C would do nothing): env puts both back to their defaults.
origin=()
[[ -n ${RUNPOD_POD_ID:-} ]] && origin=(--ServerApp.allow_origin_pat="https://${RUNPOD_POD_ID}-(8188|8888)\.proxy\.runpod\.net")
nohup env --default-signal=INT,QUIT /opt/jupyter/bin/jupyter-notebook --no-browser --allow-root "${origin[@]}" \
    --ServerApp.ip=127.0.0.1 --ServerApp.port=18888 --ServerApp.allow_remote_access=True \
    --ServerApp.trust_xheaders=True --ServerApp.root_dir=/workspace \
    --IdentityProvider.token= --JupyterNotebookApp.default_url=/terminals/1 \
    --IdentityProvider.cookie_options='{"expires_days": 1}' \
    --ServerApp.terminado_settings='{"shell_command": ["/bin/bash"]}' \
    --ServerApp.jpserver_extensions=jupyter_lsp=False \
    --ServerApp.tornado_settings='{"headers": {"Content-Security-Policy": "frame-ancestors '"'"'self'"'"'"}}' \
    >>/var/log/jupyter.log 2>&1 &

comfyui_url=$(public_url 8188)
files_url=$(public_url "$files_port")
terminal_url=$(public_url 8888)
# The link token (see the Caddyfile): vast.ai's Open-button token; on RunPod, where every service has
# its own proxy host and so its own cookies, a random one per start; elsewhere none, since a cookie set
# on a bare host would reach every port of it (the buttons then open without it and ask for the password).
link_token=${OPEN_BUTTON_TOKEN:-}
[[ -z $link_token && -n ${RUNPOD_POD_ID:-} ]] && link_token=$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')
UI_USER=${UI_USER:-admin} UI_AUTH=${UI_AUTH:-on} \
    UI_PASSWORD_HASH=$(printf '%s' "$password" | caddy hash-password --algorithm argon2id) \
    UI_FILES_PORT=$files_port UI_FILES_URL=$files_url UI_TERMINAL_URL=$terminal_url UI_LINK_TOKEN=$link_token \
    nohup caddy run --config /etc/caddy/Caddyfile --adapter caddyfile >>/var/log/caddy.log 2>&1 &

log "ComfyUI $comfyui_url, files $files_url, terminals $terminal_url (user ${UI_USER:-admin})"

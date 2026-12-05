#!/bin/bash
# UI image hook, run by /start.sh before ComfyUI starts:
#   - PINNED_LATEST=1 moves the Manager to its latest release (node packs are handled by /start.sh)
#   - starts FileBrowser (127.0.0.1:18080), Jupyter (127.0.0.1:18888) and Caddy, which puts basic auth
#     (user UI_USER, default admin; password UI_PASSWORD) in front of ComfyUI :8188, files :8080 and
#     terminals :8888 (on vast.ai the Open button's token passes too, see the Caddyfile). Without a
#     UI_PASSWORD of 12+ characters nothing is exposed; SSH still works.
set -uo pipefail
shopt -s nullglob

log() { echo "[ui] $*"; }

if [[ ${PINNED_LATEST:-0} == 1 ]]; then
    log "PINNED_LATEST=1: moving the Manager to its latest release"
    uv pip install --upgrade comfyui-manager || log "WARNING: Manager update failed; the installed version stays"
fi

password=${UI_PASSWORD:-}
if ((${#password} < 12)); then
    log "UI_PASSWORD is not set or shorter than 12 characters: ComfyUI, the file manager and the terminals are not exposed"
    exit 0
fi

mkdir -p /workspace/.filebrowser /tmp/filebrowser
nohup filebrowser -c /etc/filebrowser/config.yaml >>/var/log/filebrowser.log 2>&1 &

# RunPod's proxy hands Jupyter an internal Host, so its origin check needs the pod's public origin.
origin=()
[[ -n ${RUNPOD_POD_ID:-} ]] && origin=(--ServerApp.allow_origin="https://${RUNPOD_POD_ID}-8888.proxy.runpod.net")
nohup /opt/jupyter/bin/jupyter-notebook --no-browser --allow-root "${origin[@]}" \
    --ServerApp.ip=127.0.0.1 --ServerApp.port=18888 --ServerApp.allow_remote_access=True \
    --ServerApp.trust_xheaders=True --ServerApp.root_dir=/workspace \
    --IdentityProvider.token= --JupyterNotebookApp.default_url=/terminals/1 \
    --ServerApp.terminado_settings='{"shell_command": ["/bin/bash"]}' \
    >>/var/log/jupyter.log 2>&1 &

UI_USER=${UI_USER:-admin} \
    UI_PASSWORD_HASH=$(printf '%s' "$password" | caddy hash-password --algorithm argon2id) \
    nohup caddy run --config /etc/caddy/Caddyfile --adapter caddyfile >>/var/log/caddy.log 2>&1 &

log "ComfyUI :8188, files :8080, terminals :8888 (user ${UI_USER:-admin})"

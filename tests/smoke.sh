#!/bin/bash
# Build-time smoke test, run inside the image by the api-test and ui-test targets, and mac-test (the
# ui-test target on linux/arm64) (CPU only: there is no GPU at build time). Usage: smoke.sh api|ui
set -euo pipefail
flavor=$1

echo "== torch and PyAV are the pinned builds"
python - <<'EOF'
import av, torch, torchvision
pins = dict(line.strip().split("==") for line in open("/etc/comfyui-docker/constraints.txt") if line.strip())
assert torch.__version__ == pins["torch"], (torch.__version__, pins["torch"])
assert torchvision.__version__ == pins["torchvision"], (torchvision.__version__, pins["torchvision"])
assert av.__version__ == pins["av"], (av.__version__, pins["av"])
print("torch", torch.__version__, "torchvision", torchvision.__version__, "CUDA", torch.version.cuda, "av", av.__version__)
EOF

echo "== CUDA torch: curand and the venv's CUDA and cuDNN libraries on the loader path (onnxruntime-gpu)"
python - <<'PY'
import subprocess
import torch
if torch.version.cuda is None:
    print("CPU torch: no CUDA libraries")
else:
    major = torch.version.cuda.split(".")[0]
    cache = subprocess.run(["ldconfig", "-p"], capture_output=True, text=True, check=True).stdout.splitlines()
    for lib in ("libcurand.so.10", f"libcublas.so.{major}", f"libcublasLt.so.{major}", f"libcudart.so.{major}",
                "libcudnn.so.9"):
        line = next((entry.strip() for entry in cache if entry.strip().startswith(lib + " ")), None)
        assert line and "/opt/venv/" in line, (lib, line)
        print(line)
PY

echo "== download tools for a pod's shell"
curl --version | head -n 1
wget --version | head -n 1
aria2c --version | head -n 1

echo "== scripts parse"
bash -n /start.sh
bash -n /usr/local/bin/comfyui
python -m py_compile /usr/local/bin/node-install

echo "== node packs recorded by node-install"
for pack in comfyui-bcnodes comfyui-bcvideonodes comfyui-convrot-controlnet; do
    cat "/opt/ComfyUI/custom_nodes/$pack/.node-install.json"; echo
done

echo "== SageAttention (CUDA torch: installed by BCNodes from its wheel manifest), and --cpu with a CPU torch"
python - <<'PY'
import importlib.metadata
import os
import torch
args = os.environ["COMFYUI_IMAGE_ARGS"].split()
if torch.version.cuda is None:
    # The mac image: no SageAttention wheel exists for a CPU torch, and ComfyUI needs --cpu (it does not
    # fall back to the CPU on its own).
    assert "--cpu" in args, args
    print("CPU torch: no SageAttention; COMFYUI_IMAGE_ARGS has --cpu")
else:
    assert "--cpu" not in args, args
    version = importlib.metadata.version("sageattention")
    torch_base, cuda = torch.__version__.split("+")
    want = f"+{cuda}torch{'.'.join(torch_base.split('.')[:2])}"
    assert version.endswith(want), (version, want)
    print("sageattention", version)
PY

if [[ $flavor == ui ]]; then
    echo "== UI services"
    # The Manager imports comfy.* at import time, so only its install is checked here; the ComfyUI
    # startup check below loads it for real (--enable-manager).
    python -c 'import importlib.metadata as m; print("frontend", m.version("comfyui-frontend-package"), "manager", m.version("comfyui-manager"))'
    cat /opt/ComfyUI/custom_nodes/comfyui-resolution-master/.node-install.json; echo
    filebrowser version
    caddy version
    UI_USER=admin UI_PASSWORD_HASH=$(printf 'smoke-test-password' | caddy hash-password) \
        caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
    # 50-ui.sh always sets the link token and the public addresses: that form must parse too.
    UI_USER=admin UI_PASSWORD_HASH=$(printf 'smoke-test-password' | caddy hash-password) UI_LINK_TOKEN=smoke-test-token CONTAINER_ID=1 \
        UI_FILES_URL=:8080 UI_TERMINAL_URL=:8888 \
        caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
    # UI_AUTH=off (local development): the config parses and the password matcher carries the switch.
    adapted=$(UI_USER=admin UI_PASSWORD_HASH=$(printf 'smoke-test-password' | caddy hash-password) UI_AUTH=off \
        UI_FILES_URL=:8080 UI_TERMINAL_URL=:8888 \
        caddy adapt --config /etc/caddy/Caddyfile --adapter caddyfile)
    grep -qF '\"off\" != \"off\"' <<<"$adapted"
    grep -qF '":8080"' <<<"$adapted"
    # UI_FILES_PORT (dev/compose.yaml) moves the file manager off 8080.
    adapted=$(UI_USER=admin UI_PASSWORD_HASH=$(printf 'smoke-test-password' | caddy hash-password) UI_FILES_PORT=8189 \
        UI_FILES_URL=:8189 UI_TERMINAL_URL=:8888 \
        caddy adapt --config /etc/caddy/Caddyfile --adapter caddyfile)
    grep -qF '":8189"' <<<"$adapted"
    if grep -qF '":8080"' <<<"$adapted"; then
        echo "FAIL: UI_FILES_PORT=8189 still listens on 8080"
        exit 1
    fi
    echo "== Caddy: ComfyUI gets no Cookie header (aiohttp refuses one over 8190 bytes); the link cookie lives a day"
    # An aiohttp server in ComfyUI's place answers with the Cookie header it received.
    python - <<'PY' &
from aiohttp import web


async def echo(request):
    return web.Response(text=request.headers.get("Cookie", "no cookie"))


app = web.Application()
app.router.add_get("/{tail:.*}", echo)
web.run_app(app, host="127.0.0.1", port=18188, print=None)
PY
    backend=$!
    UI_USER=admin UI_PASSWORD_HASH=$(printf 'smoke-test-password' | caddy hash-password) UI_LINK_TOKEN=smoke-test-token CONTAINER_ID=1 \
        UI_FILES_URL=:8080 UI_TERMINAL_URL=:8888 \
        caddy run --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 &
    proxy=$!
    # The cookies 200 other instances on one vast.ai IP leave: about 18 KB.
    jar=$(python -c 'print("; ".join(f"comfyui_docker_auth_{i}={i:064x}" for i in range(2, 202)))')
    headers=$(mktemp)
    for auth in '?token=smoke-test-token' 'cookie'; do
        cookie=$jar
        url=http://127.0.0.1:8188/
        if [[ $auth == cookie ]]; then cookie="comfyui_docker_auth_1=smoke-test-token; $jar"; else url+=$auth; fi
        body=$(curl -sS --retry 30 --retry-connrefused --retry-delay 1 -D "$headers" -H "Cookie: $cookie" "$url")
        if [[ $body != "no cookie" ]] || ! grep -qiF 'set-cookie: comfyui_docker_auth_1=smoke-test-token; Path=/; Max-Age=86400;' "$headers"; then
            cat "$headers"; echo "$body" | head -c 300; echo
            echo "FAIL: link auth by $auth: ComfyUI got a Cookie header, or the cookie has no Max-Age"
            exit 1
        fi
    done
    kill "$proxy" "$backend"
    wait "$proxy" "$backend" || true
    rm -f "$headers"
    /opt/jupyter/bin/jupyter-notebook --version
    bash -n /start.d/50-ui.sh
    echo "== default frontend settings: written where the user has no value, a user's own choice kept"
    settings_base=$(mktemp -d)
    settings=$settings_base/user/default/comfy.settings.json
    COMFYUI_BASE=$settings_base bash /start.d/40-ui-settings.sh
    python -c "import json, sys; assert json.load(open(sys.argv[1]))['pysssss.SnapToGrid'] is True" "$settings"
    echo '{"pysssss.SnapToGrid": false}' >"$settings"
    COMFYUI_BASE=$settings_base bash /start.d/40-ui-settings.sh
    python -c "import json, sys; assert json.load(open(sys.argv[1]))['pysssss.SnapToGrid'] is False" "$settings"
    rm -rf "$settings_base"
    echo "== xterm.js for the bottom panel's terminals, with no *.js name (ComfyUI would import it)"
    vendor=/opt/comfyui_docker/web/vendor
    test -f "$vendor/xterm/lib/xterm.mjs"
    test -f "$vendor/xterm/css/xterm.css"
    test -f "$vendor/xterm-addon-fit/lib/addon-fit.mjs"
    test -z "$(find "$vendor" -name '*.js')"
    echo "== Jupyter's LSP frontend is off (its server side is off in /start.d/50-ui.sh)"
    /opt/jupyter/bin/jupyter labextension list 2>&1 | grep -F '@jupyterlab/lsp-extension (all plugins)'
fi

echo "== the shell shortcuts load in an interactive bash"
# (bash -i without a terminal prints two job-control notices first)
if ! bash -ic 'type cdc cdmd cdml xcdml xcdn cdw wr logs gpu dus comfy-restart nup stats q startup aliases >/dev/null'; then
    echo "FAIL: a shell shortcut is missing"
    exit 1
fi

echo "== the image's own pack is a link (ComfyUI-Manager leaves linked packs alone)"
test -L /opt/ComfyUI/custom_nodes/comfyui_docker
test -f /opt/ComfyUI/custom_nodes/comfyui_docker/prestartup_script.py
test -f /opt/ComfyUI/custom_nodes/comfyui_docker/web/links.js
test -f /opt/ComfyUI/custom_nodes/comfyui_docker/web/terminal.js

echo "== ComfyUI startup check (imports every node, registers every route, exits before binding)"
base=$(mktemp -d)
# /start.sh creates these on every start; the Manager fails without custom_nodes.
mkdir -p "$base"/{custom_nodes,input,output,user}
cd /opt/ComfyUI
# shellcheck disable=SC2086  # COMFYUI_IMAGE_ARGS is a space-separated word list
if ! out=$(python main.py --quick-test-for-ci --cpu --base-directory "$base" $COMFYUI_IMAGE_ARGS 2>&1); then
    echo "$out"
    echo "FAIL: ComfyUI did not start"
    exit 1
fi
echo "$out"
if grep -q "IMPORT FAILED" <<<"$out"; then
    echo "FAIL: a node pack failed to import"
    exit 1
fi

echo "== COMFYUI_EXTRAS_ALLOW loads only the listed built-in extra file"
# shellcheck disable=SC2086
if ! out=$(COMFYUI_EXTRAS_ALLOW=nodes_post_processing.py python main.py --quick-test-for-ci --cpu --base-directory "$base" $COMFYUI_IMAGE_ARGS 2>&1); then
    echo "$out"
    echo "FAIL: ComfyUI did not start with COMFYUI_EXTRAS_ALLOW"
    exit 1
fi
grep "COMFYUI_EXTRAS_ALLOW" <<<"$out"
if ! grep -q "COMFYUI_EXTRAS_ALLOW: loaded 1 built-in extra files" <<<"$out"; then
    echo "FAIL: the allow-list did not apply"
    exit 1
fi
rm -rf "$base"
echo "== smoke test passed ($flavor)"

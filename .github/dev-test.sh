#!/bin/bash
# Tests dev/, the node pack development environment, on a mac or ui image: .github/workflows/dev.yml runs it on
# mac-rc. Usage: .github/dev-test.sh [BASE_IMAGE] (default beycanai/comfyui:mac-rc).
#
# It builds dev/ on the image, starts it the way dev/compose.yaml does with three made-up packs in PACKS_DIR, and
# checks that:
#   - Node, pnpm, pytest and pytest-testmon are the versions dev/Dockerfile pins;
#   - link-packs.sh linked every pack, installed the dependencies of a uv.lock and of a requirements.txt, and put a
#     working copy in the place of the pack the image bakes under the same name;
#   - ComfyUI starts with the packs' nodes and no pack fails to import.
# A compose project of its own, with no port on the host: it runs beside the dev service and removes what it made.
set -euo pipefail
cd "$(dirname "$0")/.."
base=${1:-beycanai/comfyui:mac-rc}

tmp=$(mktemp -d)
export PACKS_DIR=$tmp/packs
cat > "$tmp/no-ports.yaml" <<'EOF'
services:
  comfyui:
    ports: !reset []
EOF
compose=(docker compose --env-file /dev/null -p comfyui-dev-test -f dev/compose.yaml -f "$tmp/no-ports.yaml")

finish() {
    local status=$?
    if [[ $status -ne 0 ]]; then
        echo "== the container's log"
        "${compose[@]}" logs --no-log-prefix comfyui || true
        echo "FAIL: dev/ on $base"
    fi
    "${compose[@]}" down --volumes --rmi local --timeout 5 >/dev/null 2>&1 || true
    rm -rf "$tmp"
    exit "$status"
}
trap finish EXIT

# pack FOLDER NODE MODULE: a pack with one node, whose import needs MODULE
pack() {
    mkdir -p "$PACKS_DIR/$1"
    cat > "$PACKS_DIR/$1/__init__.py" <<EOF
import $3


class Node:
    @classmethod
    def INPUT_TYPES(cls):
        return {"required": {}}

    RETURN_TYPES = ("INT",)
    FUNCTION = "run"
    CATEGORY = "dev-test"

    def run(self):
        return (1,)


NODE_CLASS_MAPPINGS = {"$2": Node}
EOF
}

echo "== the packs"
# two small packages the image does not have, one through each way a pack states its dependencies
pack DevTest-Lock DevTestLock cowsay
cat > "$PACKS_DIR/DevTest-Lock/pyproject.toml" <<'EOF'
[project]
name = "devtest-lock"
version = "1.0.0"
requires-python = ">=3.11"
dependencies = ["cowsay==6.1"]
EOF
pack DevTest-Requirements DevTestRequirements pyfiglet
echo "pyfiglet==1.0.4" > "$PACKS_DIR/DevTest-Requirements/requirements.txt"
pack ComfyUI-BCNodes DevTestReplaced json  # the image bakes comfyui-bcnodes
docker run --rm --entrypoint python "$base" -c '
import importlib.util
have = [name for name in ("cowsay", "pyfiglet") if importlib.util.find_spec(name)]
assert not have, f"the image already has {have}: the test needs packages it lacks"'
docker run --rm --entrypoint uv --user "$(id -u):$(id -g)" -e HOME=/tmp -e UV_CACHE_DIR=/tmp/uv \
    -v "$PACKS_DIR/DevTest-Lock:/pack" "$base" lock --quiet --project /pack

echo "== build dev/ on $base"
"${compose[@]}" build --build-arg "BASE_IMAGE=$base"

echo "== start"
"${compose[@]}" up -d
in_container() { "${compose[@]}" exec -T comfyui "$@"; }
info=$tmp/object_info.json
for ((i = 0; ; i++)); do
    if in_container curl -fsS --max-time 20 http://127.0.0.1:8188/object_info > "$info" 2>/dev/null; then break; fi
    [[ -n $("${compose[@]}" ps --status running --quiet) ]] || { echo "the container stopped"; exit 1; }
    ((i < 150)) || { echo "ComfyUI did not answer in 5 minutes"; exit 1; }
    sleep 2
done

echo "== the tools are the pinned versions"
pin() { sed -n "s/^ARG $1=//p" dev/Dockerfile; }
same() {
    echo "$1 $2"
    [[ -n $3 && $2 == "$3" ]] || { echo "$1 is $2, dev/Dockerfile pins '$3'"; exit 1; }
}
version_of() { in_container /opt/venv/bin/python -c "import importlib.metadata as m; print(m.version('$1'))"; }
same node "$(in_container node --version)" "v$(pin NODE_VERSION)"
same pnpm "$(in_container pnpm --version)" "$(pin PNPM_VERSION)"
same pytest "$(version_of pytest)" "$(pin PYTEST_VERSION)"
same pytest-testmon "$(version_of pytest-testmon)" "$(pin PYTEST_TESTMON_VERSION)"

echo "== the packs are linked, the baked one replaced"
for folder in DevTest-Lock DevTest-Requirements ComfyUI-BCNodes; do
    name=$(tr '[:upper:]' '[:lower:]' <<<"$folder")
    target=$(in_container readlink "/opt/ComfyUI/custom_nodes/$name")
    echo "$name -> $target"
    [[ $target == "/work/$folder" ]]
done
in_container test -d /opt/ComfyUI/custom_nodes.baked/comfyui-bcnodes

echo "== ComfyUI has their nodes, and not the baked pack's"
in_container /opt/venv/bin/python -c '
import json, sys
nodes = json.load(sys.stdin)
missing = [name for name in ("DevTestLock", "DevTestRequirements", "DevTestReplaced") if name not in nodes]
assert not missing, f"missing: {missing}"
assert "BC_SAM3Detect" not in nodes, "the baked comfyui-bcnodes is still loaded"
print(len(nodes), "nodes")' < "$info"
log=$("${compose[@]}" logs --no-log-prefix comfyui 2>&1)
if grep -E "IMPORT FAILED|\[dev\] WARNING" <<<"$log"; then exit 1; fi
echo "== dev/ works on $base"

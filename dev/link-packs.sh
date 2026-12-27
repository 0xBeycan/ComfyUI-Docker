#!/bin/bash
# Start hook of the node pack development image (dev/Dockerfile): loads every pack repo under /work into ComfyUI.
#
# A folder of /work with an __init__.py at its root is a ComfyUI node pack. It is linked as
# /opt/ComfyUI/custom_nodes/<its name in lower case> (ComfyUI-Manager leaves a linked pack alone). A pack the image
# bakes under that name is moved to /opt/ComfyUI/custom_nodes.baked first, inside this container only, so ComfyUI
# loads the working copy.
#
# Then the packs' Python dependencies go into ComfyUI's venv, on every start. A pack with a uv.lock: at the versions
# it pins, as its CI installs them (uv export --locked), with its extras and uv's default dev group, its test
# dependencies. A pack without one, or whose uv.lock is out of step with its pyproject.toml: its requirements.txt.
# Every pack's go in one install, so two packs that pin one package at different versions fail it with uv's message
# instead of the later one winning unseen; then each pack's is installed on its own, in folder order, and the last
# pack's versions stay. Nothing is written into /work. Last, the bytecode of temporary folders (uv's source-build
# environments, /tmp) is removed from the cache volume (below).
set -u
shopt -s nullglob

# pytest-testmon opens TESTMON_DATAFILE with sqlite, which does not create the folder (README: one file per pack).
mkdir -p /cache/testmon

nodes=/opt/ComfyUI/custom_nodes
baked=/opt/ComfyUI/custom_nodes.baked
exports=$(mktemp -d)
trap 'rm -rf "$exports"' EXIT

found=0
reqs=()
for init in /work/*/__init__.py; do
    src=${init%/__init__.py}
    name=${src##*/}
    name=${name,,}
    dest=$nodes/$name
    found=$((found + 1))
    if [[ ! -L $dest || $(readlink "$dest") != "$src" ]]; then
        if [[ -e $dest || -L $dest ]]; then
            mkdir -p "$baked"
            rm -rf "${baked:?}/$name"
            mv "$dest" "$baked/$name"
            echo "[dev] $name: the image's copy moved to $baked"
        fi
        ln -s "$src" "$dest"
    fi
    echo "[dev] $name: loaded from $src"
    if [[ -f $src/uv.lock ]]; then
        if uv export --project "$src" --locked --no-emit-project --all-extras --quiet > "$exports/$name.txt"; then
            reqs+=("$exports/$name.txt")
            echo "[dev] $name: dependencies from its uv.lock"
            continue
        fi
        echo "[dev] WARNING: $name: uv.lock is out of step with pyproject.toml (run uv lock in the pack); its requirements.txt instead"
    fi
    if [[ -f $src/requirements.txt ]]; then
        reqs+=("$src/requirements.txt")
        echo "[dev] $name: dependencies from its requirements.txt"
    fi
done
echo "[dev] $found pack(s) linked from /work"

if [[ ${#reqs[@]} -gt 0 ]]; then
    args=()
    for req in "${reqs[@]}"; do
        args+=(-r "$req")
    done
    if ! uv pip install -q "${args[@]}"; then
        echo "[dev] WARNING: the packs' dependencies do not install together (uv's message above); each pack's on its own, the last pack's versions stay"
        for req in "${reqs[@]}"; do
            uv pip install -q -r "$req" || echo "[dev] WARNING: could not install $req"
        done
    fi
fi

# PYTHONPYCACHEPREFIX (dev/compose.yaml) mirrors the bytecode of every path Python runs, temporary ones included:
# uv deletes a source build's environment (UV_CACHE_DIR/builds-v0) and /tmp's folders go, but their bytecode stayed
# in the cache volume, a few hundred MB more for every container that built a package from source. Bytecode is a
# cache, so a process running in another container only compiles again.
if [[ -n ${PYTHONPYCACHEPREFIX:-} ]]; then
    rm -rf "$PYTHONPYCACHEPREFIX${UV_CACHE_DIR:-/root/.cache/uv}/builds-v0" "$PYTHONPYCACHEPREFIX/tmp"
fi

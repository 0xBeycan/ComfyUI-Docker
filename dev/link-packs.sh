#!/bin/bash
# Start hook of the node pack development image (dev/Dockerfile): loads every pack repo under /work into ComfyUI.
#
# A folder of /work with an __init__.py at its root is a ComfyUI node pack. It is linked as
# /opt/ComfyUI/custom_nodes/<its name in lower case> (ComfyUI-Manager leaves a linked pack alone). A pack the image
# bakes under that name is moved to /opt/ComfyUI/custom_nodes.baked first, inside this container only, so ComfyUI
# loads the working copy. Each working copy's requirements.txt is installed into ComfyUI's venv on every start.
# Nothing is written into /work.
set -u
shopt -s nullglob

# pytest-testmon opens TESTMON_DATAFILE with sqlite, which does not create the folder (README: one file per pack).
mkdir -p /cache/testmon

nodes=/opt/ComfyUI/custom_nodes
baked=/opt/ComfyUI/custom_nodes.baked

found=0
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
    if [[ -f $src/requirements.txt ]]; then
        uv pip install -q -r "$src/requirements.txt" || echo "[dev] WARNING: could not install $src/requirements.txt"
    fi
done
echo "[dev] $found pack(s) linked from /work"

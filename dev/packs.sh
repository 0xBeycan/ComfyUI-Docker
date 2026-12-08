#!/bin/bash
# Writes dev/compose.packs.yaml (git-ignored): a node_modules volume for every pack with JavaScript tooling, so the
# dev service, VS Code attached to it and one-off `docker compose run` containers all see the pack's node_modules,
# and nothing lands in the pack folder on the host. Runs on the host (macOS's bash 3.2 too); VS Code runs it before
# every start of the dev container (.devcontainer/devcontainer.json), compose users once before `up`.
#
# A pack is a folder of PACKS_DIR (read as compose.yaml reads it: the environment, then .env, then ../..) with an
# __init__.py at its root, as in link-packs.sh. One with a package.json at its root gets the volume
# <name>-node-modules, <name> being its folder name in lower case without a leading "comfyui-" or "comfyui_"
# (ComfyUI-MyPack: mypack-node-modules), mounted at /work/<folder>/node_modules. A pack added later reaches a running
# container only when it is created again (VS Code: Rebuild Container; compose: docker compose up -d).
set -e
cd "$(dirname "$0")"

packs_dir=${PACKS_DIR:-}
if [[ -z $packs_dir && -f .env ]]; then
    packs_dir=$(sed -n 's/^PACKS_DIR=//p' .env | tail -n 1)
    packs_dir=${packs_dir%[\"\']}
    packs_dir=${packs_dir#[\"\']}
fi
packs_dir=${packs_dir:-../..}

mounts=""
volumes=""
count=0
shopt -s nullglob
for init in "$packs_dir"/*/__init__.py; do
    src=${init%/__init__.py}
    folder=${src##*/}
    [[ -f $src/package.json ]] || continue
    if [[ $folder == *[!A-Za-z0-9_.-]* ]]; then
        echo "[packs] $folder: skipped, a folder name with characters other than letters, digits, _ . -" >&2
        continue
    fi
    name=$(printf '%s' "$folder" | tr '[:upper:]' '[:lower:]')
    name=${name#comfyui-}
    name=${name#comfyui_}
    volume=$name-node-modules
    mounts="$mounts      - $volume:/work/$folder/node_modules
"
    volumes="$volumes  $volume:
    name: $volume
"
    count=$((count + 1))
    echo "[packs] $folder: $volume"
done

out=compose.packs.yaml
{
    echo "# Written by packs.sh, git-ignored: the packs' node_modules volumes. Edit packs.sh, not this file."
    echo "services:"
    if [[ $count -eq 0 ]]; then
        echo "  comfyui: {}"
    else
        echo "  comfyui:"
        echo "    volumes:"
        printf '%s' "$mounts"
        echo "volumes:"
        printf '%s' "$volumes"
    fi
} > "$out.tmp"
mv "$out.tmp" "$out"
echo "[packs] $count pack(s) with JavaScript tooling in $packs_dir: dev/$out"

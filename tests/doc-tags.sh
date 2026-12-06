#!/bin/bash
# Every image tag the docs and dev/ name is a tag of this VERSION (docker-bake.hcl): a version bump updates
# them in the same commit, and a release never goes out with docs that name another version. CI runs it in
# the lint job and in the release job before any tag is added. Usage, from the repo root: tests/doc-tags.sh
set -euo pipefail

files=(README.md dev/Dockerfile dev/compose.yaml dev/compose.nvidia.yaml)
want=$(docker buildx bake --print release mac | jq -r '[.target[].tags[] | sub("^[^:]*:"; "")]
    | if length == 3 then join(" ") else error("expected the 3 version tags, got \(.)") end')

status=0
count=0
while IFS=: read -r file tag; do
    count=$((count + 1))
    if [[ " $want " != *" $tag "* ]]; then
        echo "FAIL: $file names $tag, not a tag of this version ($want)"
        status=1
    fi
done < <(grep -HoE '(api|ui|mac)-[0-9]+\.[0-9]+\.[0-9]+-comfyui[0-9a-z.-]*[0-9a-z]' "${files[@]}")

if ((count == 0)); then
    echo "FAIL: no image tag found in ${files[*]}"
    exit 1
fi
if ((status == 0)); then
    echo "$count tags in ${files[*]}: all of this version ($want)"
fi
exit "$status"

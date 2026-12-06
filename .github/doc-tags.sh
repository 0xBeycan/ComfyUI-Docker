#!/bin/bash
# Every image tag README.md and dev/ name is a tag of this VERSION (docker-bake.hcl), so a release never
# goes out with docs that name another version. CI runs it in the docs job and in the release job before
# any tag is added. Usage, from the repo root: .github/doc-tags.sh
set -euo pipefail

want=$(docker buildx bake --print release mac | jq -r '[.target[].tags[] | sub("^[^:]*:"; "")]
    | if length == 3 then join(" ") else error("expected the 3 version tags, got \(.)") end')

found=0
matches=$(grep -rHoE '(api|ui|mac)-[0-9]+\.[0-9]+\.[0-9]+-comfyui[0-9a-z.-]*[0-9a-z]' README.md dev) || found=$?
if ((found > 1)); then
    echo "FAIL: grep could not read README.md or dev/"
    exit 1
fi
if [[ -z $matches ]]; then
    echo "FAIL: no image tag found in README.md or dev/"
    exit 1
fi

status=0
count=0
while IFS=: read -r file tag; do
    count=$((count + 1))
    if [[ " $want " != *" $tag "* ]]; then
        echo "FAIL: $file names $tag, not a tag of this version ($want)"
        status=1
    fi
done <<<"$matches"

if ((status == 0)); then
    echo "$count tags in README.md and dev/: all of this version ($want)"
fi
exit "$status"

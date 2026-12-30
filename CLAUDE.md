# ComfyUI-Docker

The ComfyUI base images (`api`, `ui`) for RunPod and vast.ai, and `mac`, the `ui` image for local development
on Apple Silicon. README.md describes what is in them and the contract child images rely on (paths, env, hooks,
`node-install`); keep it in step with any change.

## Development and test environment

- One `Dockerfile` with the targets `base`, `api`, `ui`, `api-test`, `ui-test`. Every version is pinned in
  `docker-bake.hcl` (a downloaded binary has a checksum per architecture). The bake targets `mac` and
  `mac-test` are `ui` and `ui-test` for linux/arm64 with torch's CPU build (`TORCH_CUDA=cpu`) and `--cpu`
  (`CPU_ONLY`).
- `api` and `ui` are linux/amd64, `mac` is linux/arm64. GitHub Actions (`.github/workflows/build.yml`)
  builds each on a runner of its own architecture, with no emulation, only when the images' own files
  change (the `paths` in `build.yml`; `dev/` and the docs build nothing). A build of main that passes its
  smoke tests pushes the test images `api-rc`, `ui-rc` and `mac-rc` (`RC=1`), labelled with their commit
  (`REVISION`); the next build of main overwrites them. Test on them. The node packs' CI runs in `ui-rc`, so a
  build of main reaches their tests at once (their `docs/process/commands.md`, A ComfyUI upgrade). Build locally only with the owner's
  approval (on Apple Silicon `api` and `ui` build under emulation).
- A release comes last. The commit that bumps `VERSION`, or any pin that is part of the image tag
  (`COMFYUI_VERSION`, `PYTHON_VERSION`'s minor, `TORCH_VERSION`, `TORCH_CUDA`), also brings everything that
  names or describes the version up to date: README.md (its example tags, every changed env, port or
  behaviour), `dev/` (its base tags), `templates/ui.md` and `templates/api.md` (what they say of the image),
  this file. The template names in `templates/templates.json` and the READMEs in `templates/` name the ComfyUI,
  Python, torch and CUDA versions only through the placeholders `{comfyui}`, `{python}` (the minor), `{torch}`
  and `{cuda}`, which the release fills in (below). `.github/doc-tags.sh` checks that every tag README.md and
  `dev/` name is this version's and that `templates/*.md` write none of those four versions out (placeholders
  only): it is in the Checks below, CI's `docs` job runs it when the image files change (a README.md, `dev/`
  or `templates/` edit alone does not start it), and the release job runs it again and refuses before adding
  any tag. Then a GitHub release `vX.Y.Z` (equal to `VERSION`), published once main's build of
  that commit is green (it tests the three images): `gh release create vX.Y.Z --target main`. It builds
  nothing: it checks that the three rc images come from the release's commit, or from an earlier one with the same image files, adds the version tags to them
  as unchanged copies, and puts that commit's README.md on the Docker Hub page; a README change after the
  release reaches Docker Hub only with the next one. Pre-releases are not used; a bare tag push builds
  nothing. Right after the release, the RunPod and vast.ai templates move to its tags (they cannot before:
  the tags do not exist yet), on their own, so the release is the only manual step:
  `.github/workflows/templates.yml` runs when the release's build run succeeds and runs `.github/templates.py`
  from main as it is then. It takes the tags and the four versions from `docker-bake.hcl` at the release tag,
  checks the tags are on Docker Hub, and takes `templates/templates.json` and the READMEs from the release tag
  too (from the checked-out tree for a tag that predates `templates/`), so a README change after the release
  reaches the templates only with the next one. It refuses before reading any template if a name or README
  writes a version out or has an unknown placeholder, reads every template in `templates/templates.json` (the
  public ones, "ComfyUI {comfyui} UI by beycanai" and "ComfyUI {comfyui} API by beycanai", on each platform; a
  name has no `/` or parentheses, which RunPod refuses when a template is duplicated; a template listed there
  that no longer exists fails the run before any template changes), and moves them, changing only the name, the
  image tag, the README and, on RunPod, the port labels its `port_labels` give (RunPod's `saveTemplate` replaces
  the whole template, so every other field is read and sent back as it is). Everything else (ports, env, vast.ai's
  search filters) is set once on the template and kept. A template already there is left alone, and so is one on a newer version in a release's run (a manual
  run may move it back). vast.ai finds a template by its name on any version; an edit makes a new template with
  a new id, so the old one is deleted once the new one reads back with its name on the tag; a name a failed run
  left with two, one made from the other, loses the older before the newer moves. A manual run is the
  workflow's workflow_dispatch (a version; `dry_run`, on by default, only prints what would change; `data_ref`
  reads templates.json and the READMEs at that ref instead of the release tag, when the list changed after the
  release; it never cancels a release's run), taking the script from the ref it is started on; locally `.github/templates.py
  X.Y.Z` prints it too (`--apply` changes) with `RUNPOD_API_KEY` and `VAST_API_KEY` set, the repo secrets CI
  uses. The keys never follow a redirect, and an error prints only its HTTP status, never a response. Public
  templates carry no secret.
- Scripts in the image: bash (`rootfs/**/*.sh`, `rootfs/api/usr/local/bin/comfyui`) and Python 3.14
  stdlib only (`rootfs/api/usr/local/bin/node-install`).
- `dev/` is the node pack development environment (README, "Developing node packs"): a thin image `FROM` the
  `mac` or `ui` tag of this `VERSION`, built locally by compose and never pushed. Its base tags move in the
  commit that bumps `VERSION` (above), so from that commit until the release they name tags that do not exist
  yet: in that window build it on the rc image,
  `docker compose build --build-arg BASE_IMAGE=beycanai/comfyui:mac-rc && docker compose up -d`.
  CI tests it (`.github/workflows/dev.yml`, `.github/dev-test.sh`): built on `mac-rc` and started with made-up
  packs, after every build of main that pushed a new `mac-rc` and on a change to `dev/`. A release does not wait
  for it.
- VS Code's configuration for the dev service is `.devcontainer/devcontainer.json`: it runs `dev/packs.sh` on the
  host before every start, which writes the packs' `node_modules` volumes into the git-ignored
  `dev/compose.packs.yaml` (README, "Developing node packs"). It names no pack and carries only the image's tooling;
  a user's own extensions belong in their VS Code settings. `dev/packs.sh` runs on the host, macOS's bash 3.2 too.

## Checks

Run from the repo root before every commit. Every tool is at an exact version, here and in `.github/workflows/`
(ruff 0.17.6 and shellcheck 0.12.0 in both; CI's uv is `UV_VERSION`'s, its hadolint the one
`hadolint/hadolint-action@v3.5.0` carries), and
runs in a container deleted when it ends, so nothing lands on the host or in the repo (ruff with `--no-cache`). Only
Docker's own CLI, `dev/packs.sh` (VS Code runs it on the host) and `.github/doc-tags.sh` (bash, grep and jq; it
writes nothing) run on the host. A newer version of a tool is a change of its own.

```sh
docker run --rm -v "$PWD:/mnt" -w /mnt koalaman/shellcheck:v0.12.0 rootfs/api/start.sh rootfs/api/usr/local/bin/comfyui rootfs/api/etc/comfyui-docker/bashrc rootfs/ui/start.d/*.sh tests/*.sh dev/link-packs.sh dev/packs.sh .github/doc-tags.sh .github/dev-test.sh
docker run --rm -i -v "$PWD/.hadolint.yaml:/.config/hadolint.yaml" hadolint/hadolint:v2.16.1 < Dockerfile
docker run --rm -i -v "$PWD/.hadolint.yaml:/.config/hadolint.yaml" hadolint/hadolint:v2.16.1 < dev/Dockerfile
/bin/bash dev/packs.sh
docker compose -f dev/compose.yaml config -q
docker compose -f dev/compose.yaml -f dev/compose.nvidia.yaml config -q
docker compose -f dev/compose.yaml -f dev/compose.packs.yaml config -q
docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint:1.7.12 -color
docker run --rm -v "$PWD:/io:ro" -w /io ghcr.io/astral-sh/ruff:0.17.6 check --no-cache --target-version py314 rootfs/api/usr/local/bin/node-install rootfs/api/usr/local/bin/comfyui-extras-for rootfs/api/opt/comfyui_docker .github/templates.py
docker buildx bake --print >/dev/null
docker buildx bake --print mac mac-test >/dev/null
.github/doc-tags.sh
```

The image smoke tests (`tests/smoke.sh`, run by the `api-test`, `ui-test` and `mac-test` targets) run in CI.
A GPU test needs a pod and the owner's approval.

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
  (`REVISION`); the next build of main overwrites them. Test on them. Build locally only with the owner's
  approval (on Apple Silicon `api` and `ui` build under emulation).
- A release comes last. The commit that bumps `VERSION`, or any pin that is part of the image tag
  (`COMFYUI_VERSION`, `PYTHON_VERSION`'s minor, `TORCH_VERSION`, `TORCH_CUDA`), also brings everything that
  names or describes the version up to date: README.md (its example tags, every changed env, port or
  behaviour), `dev/` (its base tags), this file. `.github/doc-tags.sh` checks that every tag README.md and
  `dev/` name is this version's: it is in the Checks below, CI's `docs` job runs it when the image files
  change (a README.md or `dev/` edit alone starts no workflow), and the release job runs it again and refuses
  before adding any tag. Then a GitHub release `vX.Y.Z` (equal to `VERSION`), published once main's build of
  that commit is green and the rc images are tested (`dev/` on `mac-rc`, below):
  `gh release create vX.Y.Z --target main`. It builds nothing: it checks that the three rc images come
  from the release's commit, or from an earlier one with the same image files, adds the version tags to them
  as unchanged copies, and puts that commit's README.md on the Docker Hub page; a README change after the
  release reaches Docker Hub only with the next one. Pre-releases are not used; a bare tag push builds
  nothing. Right after the release, the RunPod and vast.ai templates move to its tags (they cannot before:
  the tags do not exist yet): the owner's private ones and the public ones ("ComfyUI 0.47.0 (beycanai/comfyui
  UI)", "ComfyUI API 0.47.0 (beycanai/comfyui API)"). The public templates' README is `templates/ui.md` and
  `templates/api.md`, kept true for the release: vast.ai takes it with `--readme` (every edit gives the template
  a new id; delete the old one), RunPod's is pasted in its console. Public templates carry no secret.
- Scripts in the image: bash (`rootfs/**/*.sh`, `rootfs/api/usr/local/bin/comfyui`) and Python 3.14
  stdlib only (`rootfs/api/usr/local/bin/node-install`).
- `dev/` is the node pack development environment (README, "Developing node packs"): a thin image `FROM` the
  `mac` or `ui` tag of this `VERSION`, built locally by compose and never pushed. Its base tags move in the
  commit that bumps `VERSION` (above), so from that commit until the release they name tags that do not exist
  yet: in that window build it on the rc image,
  `docker compose build --build-arg BASE_IMAGE=beycanai/comfyui:mac-rc && docker compose up -d`.

## Checks

Run from the repo root before every commit:

```sh
docker run --rm -v "$PWD:/mnt" -w /mnt koalaman/shellcheck:stable rootfs/api/start.sh rootfs/api/usr/local/bin/comfyui rootfs/api/etc/comfyui-docker/bashrc rootfs/ui/start.d/*.sh tests/*.sh dev/link-packs.sh .github/doc-tags.sh
docker run --rm -i -v "$PWD/.hadolint.yaml:/.config/hadolint.yaml" hadolint/hadolint < Dockerfile
docker run --rm -i -v "$PWD/.hadolint.yaml:/.config/hadolint.yaml" hadolint/hadolint < dev/Dockerfile
docker compose -f dev/compose.yaml config -q
docker compose -f dev/compose.yaml -f dev/compose.nvidia.yaml config -q
uvx ruff check --target-version py314 rootfs/api/usr/local/bin/node-install rootfs/api/usr/local/bin/comfyui-extras-for rootfs/api/opt/comfyui_docker
docker buildx bake --print >/dev/null
docker buildx bake --print mac mac-test >/dev/null
.github/doc-tags.sh
```

The image smoke tests (`tests/smoke.sh`, run by the `api-test`, `ui-test` and `mac-test` targets) run in CI.
A GPU test needs a pod and the owner's approval.

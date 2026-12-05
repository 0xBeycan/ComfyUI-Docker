# ComfyUI-Docker

The ComfyUI base images (`api`, `ui`) for RunPod and vast.ai. README.md describes what is in them and the
contract child images rely on (paths, env, hooks, `node-install`); keep it in step with any change.

## Development and test environment

- One `Dockerfile` with the targets `base`, `api`, `ui`, `api-test`, `ui-test`. Every version is pinned in
  `docker-bake.hcl`; a version bump is a change there only.
- Images are linux/amd64 only. They are built by GitHub Actions (`.github/workflows/build.yml`), which
  pushes to Docker Hub when a GitHub release is published; the release creates its tag. Release `vX.Y.Z`
  (equal to `VERSION`) is a version; test images are a pre-release `vX.Y.Z-rc.N`. Publish with
  `gh release create vX.Y.Z --target main` (add `--prerelease` for an rc); a bare tag push builds nothing.
  A local build on Apple Silicon runs under emulation and is slow: build locally only with the owner's
  approval.
- Scripts in the image: bash (`rootfs/**/*.sh`, `rootfs/api/usr/local/bin/comfyui`) and Python 3.14
  stdlib only (`rootfs/api/usr/local/bin/node-install`).

## Checks

Run from the repo root before every commit:

```sh
docker run --rm -v "$PWD:/mnt" -w /mnt koalaman/shellcheck:stable rootfs/api/start.sh rootfs/api/usr/local/bin/comfyui rootfs/api/etc/comfyui-docker/bashrc rootfs/ui/start.d/*.sh tests/*.sh
docker run --rm -i -v "$PWD/.hadolint.yaml:/.config/hadolint.yaml" hadolint/hadolint < Dockerfile
uvx ruff check --target-version py314 rootfs/api/usr/local/bin/node-install rootfs/api/usr/local/bin/comfyui-extras-for rootfs/api/opt/comfyui_docker
docker buildx bake --print >/dev/null
```

The image smoke tests (`tests/smoke.sh`, run by the `api-test` and `ui-test` targets) run in CI. A GPU
test needs a pod and the owner's approval.

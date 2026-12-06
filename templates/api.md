# ComfyUI API (beycanai/comfyui, API)

ComfyUI core for API use: no frontend, no Manager, SSH only. Meant for running workflows over the API and as
a base image for your own apps.
Source, full documentation and issues: https://github.com/0xBeycan/ComfyUI-Docker

This template moves to every new release; to stay on a version, copy the template to your own account or pin
the image tag (tags are permanent on Docker Hub).

## What is inside

- ComfyUI {comfyui}, Python {python}, torch {torch} on CUDA {cuda}, one venv in `/opt/venv`.
- SageAttention 2.2 built for this stack: kernels for compute capability 8.0, 8.6, 8.9 and 12.0 (Ampere, Ada,
  RTX 50 and RTX PRO Blackwell); not 9.0 (H100, H200) or 10.0 (B200, B300).
- Node packs: ComfyUI-BCNodes, ComfyUI-BCVideoNodes, ComfyUI-ConvRot-ControlNet.
- Needs an NVIDIA driver of 580 or newer (CUDA 13.x) and a Turing or newer GPU.

## Reaching ComfyUI

ComfyUI listens on port 8188 with no authentication, and the template publishes only SSH (22, key-only, your
account's SSH keys). Reach ComfyUI through an SSH tunnel:

```
ssh -L 8188:localhost:8188 root@<host> -p <ssh port>
```

then use `http://localhost:8188`. Do not publish 8188.

## Storage

Everything you add lives under `/workspace/ComfyUI`: `models`, `custom_nodes`, `input`, `output`, `user`.
Mount your volume on `/workspace` (RunPod does by default) to keep it across restarts.

## Useful settings

| Variable | Default | What |
|---|---|---|
| `NODES_AUTO_UPDATE` | `1` | At start, move the baked node packs to their latest Comfy Registry release. `0` keeps the baked versions. |
| `COMFYUI_ARGS` | empty | Extra ComfyUI arguments, space separated. |
| `COMFYUI_EXTRAS_ALLOW` | empty | Space-separated built-in extra node files (`comfy_extras/*.py`) to load; empty loads all. `comfyui-extras-for WORKFLOW.json` prints what a workflow needs. |
| `COMFYUI_METRICS` | `0` | `1` writes the start timeline to `/workspace/ComfyUI/user/comfyui-docker/startup.json` and turns BCNodes' Process Monitor on. |

Type `aliases` in a terminal for the shell shortcuts (`cdc`, `cdm`, `cdml`, `logs`, `gpu`, `comfy-restart`, ...).

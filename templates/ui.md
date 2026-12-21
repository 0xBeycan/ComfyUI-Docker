# ComfyUI (beycanai/comfyui, UI)

ComfyUI with its frontend, ComfyUI-Manager, a file manager and web terminals, behind one password.
Source, full documentation and issues: https://github.com/0xBeycan/ComfyUI-Docker

This template moves to every new release; to stay on a version, copy the template to your own account or pin
the image tag (tags are permanent on Docker Hub).

## Before you deploy

Set `UI_PASSWORD` to a password of 12 or more characters. Without it ComfyUI, the file manager and the
terminals are not exposed (SSH still works). The user name is `admin` (`UI_USER` changes it).

- RunPod: add the environment variable `UI_PASSWORD` when you deploy (Edit Template), with the password or
  one of your secrets: `{{ RUNPOD_SECRET_<name> }}`.
- vast.ai: add `UI_PASSWORD` to your account's environment variables (it then reaches every instance), or add
  `-e UI_PASSWORD=...` to the Docker options when you rent.

## What is inside

- ComfyUI {comfyui}, Python {python}, torch {torch} on CUDA {cuda}, one venv in `/opt/venv`.
- SageAttention 2.2 built for this stack: kernels for compute capability 8.0, 8.6, 8.9 and 12.0 (Ampere, Ada,
  RTX 50 and RTX PRO Blackwell); not 9.0 (H100, H200) or 10.0 (B200, B300).
- Node packs: ComfyUI-BCNodes, ComfyUI-BCVideoNodes, ComfyUI-ConvRot-ControlNet, Resolution Master.
- Needs an NVIDIA driver of 580 or newer (CUDA 13.x) and a Turing or newer GPU.

## Ports

| Port | What |
|---|---|
| 8188 | ComfyUI. Its action bar has File manager and Terminal buttons; the bottom panel has a Terminal tab. |
| 8080 | File manager (FileBrowser Quantum) |
| 8888 | Web terminals: `/terminals/1`, `/terminals/2`, ... |
| 22 | SSH, key-only (your account's SSH keys) |

On vast.ai the Open button opens ComfyUI already logged in, and the File manager and Terminal buttons carry
the same login. The login cookie then reaches every port on the instance's IP, other renters' services on
the same machine included; it lives a day, renewed while you use the pod.

## Storage

Everything you add lives under `/workspace/ComfyUI`: `models`, `custom_nodes`, `input`, `output`, `user`.
Mount your volume on `/workspace` (RunPod does by default) to keep it across restarts.

## Useful settings

| Variable | Default | What |
|---|---|---|
| `NODES_AUTO_UPDATE` | `1` | At start, move the baked node packs to their latest Comfy Registry release. `0` keeps the baked versions. |
| `COMFYUI_ARGS` | empty | Extra ComfyUI arguments, space separated. |
| `COMFYUI_METRICS` | `1` | Write the start timeline to `/workspace/ComfyUI/user/comfyui-docker/startup.json` and turn BCNodes' Process Monitor on. `0` turns both off. |

Type `aliases` in a terminal for the shell shortcuts (`cdc`, `cdm`, `cdml`, `logs`, `gpu`, `comfy-restart`, ...).

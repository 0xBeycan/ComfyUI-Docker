# syntax=docker/dockerfile:1
# Two images from one file: api (ComfyUI core, API only) and ui (FROM api, plus the frontend, Manager,
# a file manager and web terminals). Versions come from docker-bake.hcl; build with `docker buildx bake`.
# The mac image is the ui target again, for linux/arm64 with torch's CPU build (docker-bake.hcl).
# Layers go from the heaviest and most stable (OS, Python, torch) to the most frequently changed.

ARG UBUNTU_IMAGE=ubuntu:24.04

# ---------------------------------------------------------------------------------------------------
FROM ${UBUNTU_IMAGE} AS base

# Each ARG sits right above the first step that uses it, so a version bump rebuilds from there down.
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# gcc and libc6-dev: Triton compiles its launcher at runtime. libgl1 and libglib2.0-0t64: opencv-python.
# wget and aria2 (aria2c, parallel and resumable): fetching a model by hand from a pod's shell.
# The rest is what an SSH session on a dev pod needs.
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates curl git openssh-server \
        gcc libc6-dev \
        libgl1 libglib2.0-0t64 \
        wget aria2 \
        ffmpeg rsync tmux less nano htop unzip \
    && rm -rf /var/lib/apt/lists/* \
    && rm -f /etc/ssh/ssh_host_* \
    && mkdir -p /run/sshd

# uv: the release tarball from GitHub for the target architecture, pinned by sha256.
# TARGETARCH (amd64, arm64) is set by BuildKit for the platform being built.
ARG TARGETARCH
ARG UV_VERSION
ARG UV_SHA256_AMD64
ARG UV_SHA256_ARM64
RUN case "${TARGETARCH}" in \
        amd64) uv_arch=x86_64 uv_sha256="${UV_SHA256_AMD64}" ;; \
        arm64) uv_arch=aarch64 uv_sha256="${UV_SHA256_ARM64}" ;; \
        *) echo "unsupported architecture: ${TARGETARCH}"; exit 1 ;; \
    esac \
    && curl -fsSL -o /tmp/uv.tar.gz \
        "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-${uv_arch}-unknown-linux-gnu.tar.gz" \
    && echo "${uv_sha256}  /tmp/uv.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/uv.tar.gz -C /usr/local/bin --strip-components=1 \
        "uv-${uv_arch}-unknown-linux-gnu/uv" "uv-${uv_arch}-unknown-linux-gnu/uvx" \
    && rm /tmp/uv.tar.gz

# The image does not start FROM nvidia/cuda: the torch CUDA wheels bring the CUDA runtime, and the
# host driver comes in through the NVIDIA container runtime, which reads these two variables.
ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    PYTHONUNBUFFERED=1 \
    NVIDIA_VISIBLE_DEVICES=all \
    NVIDIA_DRIVER_CAPABILITIES=compute,utility,video \
    UV_PYTHON_INSTALL_DIR=/opt/uv/python \
    UV_LINK_MODE=copy \
    VIRTUAL_ENV=/opt/venv \
    PATH=/opt/venv/bin:$PATH

# Triton 3.9's default, stated: FP fusion on. Unset, Triton warns once per process (core's int8 ConvRot
# kernels compile at the first such model) that 3.10 turns it off. 1 keeps today's numbers and speed;
# when the pinned Triton reaches 3.10, decide whether to follow its new default (0) or keep this.
ENV TRITON_DEFAULT_FP_FUSION=1

# One venv for ComfyUI, its requirements and every node pack. --seed adds pip for node packs that
# call `python -m pip` themselves.
ARG PYTHON_VERSION
RUN --mount=type=cache,target=/root/.cache/uv \
    UV_CACHE_DIR=/root/.cache/uv uv python install "${PYTHON_VERSION}" \
    && UV_CACHE_DIR=/root/.cache/uv uv venv --seed --python "${PYTHON_VERSION}" /opt/venv

ARG TORCH_VERSION
ARG TORCHVISION_VERSION
ARG TORCH_CUDA
RUN --mount=type=cache,target=/root/.cache/uv \
    UV_CACHE_DIR=/root/.cache/uv uv pip install --compile-bytecode \
        --index "https://download.pytorch.org/whl/${TORCH_CUDA}" \
        "torch==${TORCH_VERSION}+${TORCH_CUDA}" "torchvision==${TORCHVISION_VERSION}+${TORCH_CUDA}"

# Every later install, at build time or at runtime, by uv or pip, keeps this torch, this uv
# (a package that depends on uv, such as the Manager, would otherwise put another one on PATH) and this
# PyAV (ComfyUI asks only for a lower bound; video nodes depend on its API).
ARG AV_VERSION
ARG CURAND_VERSION
RUN mkdir -p /etc/comfyui-docker \
    && printf 'torch==%s\ntorchvision==%s\nuv==%s\nav==%s\nnvidia-curand==%s\n' "${TORCH_VERSION}+${TORCH_CUDA}" \
        "${TORCHVISION_VERSION}+${TORCH_CUDA}" "${UV_VERSION}" "${AV_VERSION}" "${CURAND_VERSION}" \
        > /etc/comfyui-docker/constraints.txt
ENV UV_CONSTRAINT=/etc/comfyui-docker/constraints.txt \
    PIP_CONSTRAINT=/etc/comfyui-docker/constraints.txt

# onnxruntime-gpu, which a node pack or a tool installs itself, links curand, which the torch CUDA wheels
# do not bring, and looks for its CUDA and cuDNN libraries on the loader path, where the venv's are not:
# without both its CUDA provider falls back to the CPU with only a warning. The CUDA images add curand at
# the pinned version and put the venv's CUDA and cuDNN library folders on the loader path.
RUN --mount=type=cache,target=/root/.cache/uv \
    if [ "${TORCH_CUDA}" != cpu ]; then \
        UV_CACHE_DIR=/root/.cache/uv uv pip install --compile-bytecode "nvidia-curand==${CURAND_VERSION}" \
        && nvidia="$(python -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')/nvidia" \
        && cuda_major="${TORCH_CUDA#cu}" && cuda_major="${cuda_major%?}" \
        && printf '%s\n' "${nvidia}/cu${cuda_major}/lib" "${nvidia}/cudnn/lib" \
            > /etc/ld.so.conf.d/comfyui-docker-nvidia.conf \
        && ldconfig; \
    fi

# ---------------------------------------------------------------------------------------------------
FROM base AS api

ARG COMFYUI_VERSION

RUN git clone --depth 1 --branch "${COMFYUI_VERSION}" https://github.com/Comfy-Org/ComfyUI.git /opt/ComfyUI

# The three frontend packages stay out: ComfyUI starts without them when --front-end-root names an
# existing directory (/opt/comfyui-no-frontend, empty on purpose: everything in it is served over HTTP).
RUN --mount=type=cache,target=/root/.cache/uv \
    grep -v -E '^comfyui-(frontend-package|workflow-templates|embedded-docs)\b' /opt/ComfyUI/requirements.txt \
        > /tmp/requirements-api.txt \
    && UV_CACHE_DIR=/root/.cache/uv uv pip install --compile-bytecode -r /tmp/requirements-api.txt \
    && rm /tmp/requirements-api.txt \
    && mkdir -p /opt/comfyui-no-frontend

COPY rootfs/api/usr/local/bin/node-install /usr/local/bin/node-install

# Our node packs, at their latest Comfy Registry release (NODES_REFRESH changes to refresh this layer).
ARG NODES_REFRESH
RUN --mount=type=cache,target=/root/.cache/uv \
    echo "nodes refresh: ${NODES_REFRESH}" \
    && UV_CACHE_DIR=/root/.cache/uv node-install comfyui-bcnodes comfyui-bcvideonodes comfyui-convrot-controlnet

COPY rootfs/api/ /
# The image's own pack, linked: ComfyUI-Manager leaves a linked pack alone (no invalid-install notice,
# no reinstall or uninstall).
# .hushlogin: Ubuntu's bash.bashrc runs `groups` for its sudo hint, which prints "cannot find name for
# group ID ..." for the unnamed supplementary group the host gives the container.
# The shell shortcuts (/etc/comfyui-docker/bashrc) load in every interactive bash, through bash.bashrc.
RUN ln -s /opt/comfyui_docker /opt/ComfyUI/custom_nodes/comfyui_docker \
    && touch /root/.hushlogin \
    && echo '[ -r /etc/comfyui-docker/bashrc ] && . /etc/comfyui-docker/bashrc' >> /etc/bash.bashrc

# CPU_ONLY=1 (the Mac image, whose torch is the CPU build) adds --cpu: ComfyUI does not fall back to
# the CPU on its own, it stops at startup when torch has no CUDA.
ARG CPU_ONLY
ENV COMFYUI_DIR=/opt/ComfyUI \
    COMFYUI_BASE=/workspace/ComfyUI \
    COMFYUI_LISTEN=0.0.0.0 \
    COMFYUI_PORT=8188 \
    COMFYUI_IMAGE_ARGS="--front-end-root /opt/comfyui-no-frontend --disable-xformers${CPU_ONLY:+ --cpu}" \
    COMFYUI_ARGS="" \
    NODES_AUTO_UPDATE=1 \
    PINNED_LATEST=0 \
    COMFYUI_METRICS=0 \
    COMFYUI_DISABLE_PRODUCT_TIPS=1

WORKDIR /workspace
ENTRYPOINT ["/start.sh"]

# ---------------------------------------------------------------------------------------------------
FROM api AS ui

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# The frontend packages at the versions this ComfyUI release pins, and the Manager it pins, with
# matrix-nio, the Manager's optional dependency for sharing to Matrix (it warns at every start without it).
ARG MATRIX_NIO_VERSION
RUN --mount=type=cache,target=/root/.cache/uv \
    grep -E '^comfyui-(frontend-package|workflow-templates|embedded-docs)\b' /opt/ComfyUI/requirements.txt \
        > /tmp/requirements-ui.txt \
    && UV_CACHE_DIR=/root/.cache/uv uv pip install --compile-bytecode \
        -r /tmp/requirements-ui.txt -r /opt/ComfyUI/manager_requirements.txt "matrix-nio==${MATRIX_NIO_VERSION}" \
    && rm /tmp/requirements-ui.txt

ARG RESOLUTION_MASTER_VERSION
RUN --mount=type=cache,target=/root/.cache/uv \
    UV_CACHE_DIR=/root/.cache/uv node-install "Comfyui-Resolution-Master==${RESOLUTION_MASTER_VERSION}"

# File manager: FileBrowser Quantum, static binary for the target architecture, pinned by sha256.
# Its release and Caddy's name the architectures as TARGETARCH does (amd64, arm64).
ARG TARGETARCH
ARG FILEBROWSER_VERSION
ARG FILEBROWSER_SHA256_AMD64
ARG FILEBROWSER_SHA256_ARM64
RUN case "${TARGETARCH}" in \
        amd64) sha256="${FILEBROWSER_SHA256_AMD64}" ;; \
        arm64) sha256="${FILEBROWSER_SHA256_ARM64}" ;; \
        *) echo "unsupported architecture: ${TARGETARCH}"; exit 1 ;; \
    esac \
    && curl -fsSL -o /usr/local/bin/filebrowser \
        "https://github.com/gtsteffaniak/filebrowser/releases/download/${FILEBROWSER_VERSION}/linux-${TARGETARCH}-filebrowser" \
    && echo "${sha256}  /usr/local/bin/filebrowser" | sha256sum -c - \
    && chmod 755 /usr/local/bin/filebrowser

# Caddy: basic auth in front of ComfyUI, the file manager and Jupyter.
ARG CADDY_VERSION
ARG CADDY_SHA512_AMD64
ARG CADDY_SHA512_ARM64
RUN case "${TARGETARCH}" in \
        amd64) sha512="${CADDY_SHA512_AMD64}" ;; \
        arm64) sha512="${CADDY_SHA512_ARM64}" ;; \
        *) echo "unsupported architecture: ${TARGETARCH}"; exit 1 ;; \
    esac \
    && curl -fsSL -o /tmp/caddy.tar.gz \
        "https://github.com/caddyserver/caddy/releases/download/v${CADDY_VERSION}/caddy_${CADDY_VERSION}_linux_${TARGETARCH}.tar.gz" \
    && echo "${sha512}  /tmp/caddy.tar.gz" | sha512sum -c - \
    && tar -xzf /tmp/caddy.tar.gz -C /usr/local/bin caddy \
    && rm /tmp/caddy.tar.gz

# Web terminals: Jupyter Notebook 7 (/terminals/<name>) in its own venv, apart from ComfyUI's.
ARG PYTHON_VERSION
ARG NOTEBOOK_VERSION
RUN --mount=type=cache,target=/root/.cache/uv \
    UV_CACHE_DIR=/root/.cache/uv uv venv --python "${PYTHON_VERSION}" /opt/jupyter \
    && UV_CACHE_DIR=/root/.cache/uv uv pip install --compile-bytecode --python /opt/jupyter/bin/python \
        "notebook==${NOTEBOOK_VERSION}"

# xterm.js for the bottom panel's terminals (/opt/comfyui_docker/web/terminal.js): the npm tarballs,
# pinned by sha512; only the ES modules, the stylesheet and the licences, unchanged. The .mjs names keep
# them out of ComfyUI's /extensions list, which imports every *.js under a pack's web directory.
# --touch: npm dates every file 1985, which browsers would take as a reason to cache them for years.
ARG XTERM_VERSION
ARG XTERM_SHA512
ARG XTERM_ADDON_FIT_VERSION
ARG XTERM_ADDON_FIT_SHA512
RUN curl -fsSL -o /tmp/xterm.tgz "https://registry.npmjs.org/@xterm/xterm/-/xterm-${XTERM_VERSION}.tgz" \
    && echo "${XTERM_SHA512}  /tmp/xterm.tgz" | sha512sum -c - \
    && curl -fsSL -o /tmp/xterm-addon-fit.tgz \
        "https://registry.npmjs.org/@xterm/addon-fit/-/addon-fit-${XTERM_ADDON_FIT_VERSION}.tgz" \
    && echo "${XTERM_ADDON_FIT_SHA512}  /tmp/xterm-addon-fit.tgz" | sha512sum -c - \
    && mkdir -p /opt/comfyui_docker/web/vendor/xterm /opt/comfyui_docker/web/vendor/xterm-addon-fit \
    && tar -xzf /tmp/xterm.tgz -C /opt/comfyui_docker/web/vendor/xterm --strip-components=1 --touch \
        package/lib/xterm.mjs package/css/xterm.css package/LICENSE \
    && tar -xzf /tmp/xterm-addon-fit.tgz -C /opt/comfyui_docker/web/vendor/xterm-addon-fit \
        --strip-components=1 --touch package/lib/addon-fit.mjs package/LICENSE \
    && rm /tmp/xterm.tgz /tmp/xterm-addon-fit.tgz

COPY rootfs/ui/ /

ARG CPU_ONLY
ENV COMFYUI_LISTEN=127.0.0.1 \
    COMFYUI_PORT=18188 \
    COMFYUI_IMAGE_ARGS="--enable-manager --disable-xformers${CPU_ONLY:+ --cpu}" \
    COMFYUI_METRICS=1

# ---------------------------------------------------------------------------------------------------
# Smoke tests, never pushed: ComfyUI's own startup check (imports every node, registers every route,
# exits before binding the port) on CPU, plus the image's own checks.
FROM api AS api-test
COPY tests/smoke.sh /tmp/smoke.sh
RUN bash /tmp/smoke.sh api

FROM ui AS ui-test
COPY tests/smoke.sh /tmp/smoke.sh
RUN bash /tmp/smoke.sh ui

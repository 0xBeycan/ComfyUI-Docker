# The node pack development image: the ComfyUI image plus what a pack's checks need.
# Built by dev/compose.yaml; README.md, "Developing node packs".
ARG BASE_IMAGE=beycanai/comfyui:mac-1.3.2-comfyui0.47.0-py3.14-torch2.15.0-cpu
FROM ${BASE_IMAGE}

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Node 26 (packs' JavaScript tests): the official tarball for the target architecture, pinned by sha256.
ARG TARGETARCH
ARG NODE_VERSION=26.14.0
ARG NODE_SHA256_ARM64=206121672327663b8b41d73a3a72bd412f4e5d336aad55cbdb3abe4af06787c7
ARG NODE_SHA256_AMD64=a7fa9204c3f21869de0e3e6658ad8fbd119ade99de373d5791c3b72a7f34341c
RUN case "$TARGETARCH" in \
        arm64) arch=arm64; sha=$NODE_SHA256_ARM64 ;; \
        amd64) arch=x64; sha=$NODE_SHA256_AMD64 ;; \
        *) echo "unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac \
    && curl -fsSL -o /tmp/node.tar.gz "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${arch}.tar.gz" \
    && echo "$sha  /tmp/node.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/node.tar.gz -C /usr/local --strip-components=1 --no-same-owner \
    && rm /tmp/node.tar.gz

# pnpm (packs' JavaScript tooling: TypeScript, Vitest, Playwright, each pinned in the pack's own lockfile): the
# official standalone build for the target architecture, pinned by sha256. Its package store and Playwright's
# browsers live in the cache volume, downloaded once for every pack; a pack's node_modules lives in a volume of its
# own, never in the pack folder (README.md, "Developing node packs").
ARG PNPM_VERSION=12.26.0
ARG PNPM_SHA256_ARM64=321767eb7939c3d09577fed77d1c0c1b0802b690000f301382ea0b9297e01c2e
ARG PNPM_SHA256_AMD64=1b27412c9d86763b5722a6e563c34f894e9ddcfa8f613d8778a476633b4e4402
RUN case "$TARGETARCH" in \
        arm64) arch=arm64; sha=$PNPM_SHA256_ARM64 ;; \
        amd64) arch=x64; sha=$PNPM_SHA256_AMD64 ;; \
        *) echo "unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac \
    && curl -fsSL -o /tmp/pnpm.tar.gz "https://github.com/pnpm/pnpm/releases/download/v${PNPM_VERSION}/pnpm-linux-${arch}.tar.gz" \
    && echo "$sha  /tmp/pnpm.tar.gz" | sha256sum -c - \
    && mkdir /opt/pnpm \
    && tar -xzf /tmp/pnpm.tar.gz -C /opt/pnpm --no-same-owner \
    && ln -s /opt/pnpm/pnpm /usr/local/bin/pnpm \
    && rm /tmp/pnpm.tar.gz
ENV pnpm_config_store_dir=/cache/pnpm-store \
    PLAYWRIGHT_BROWSERS_PATH=/cache/ms-playwright

# The system libraries the Chromium of a pack's Playwright loads that the image lacks, and a font; the browser itself
# comes with the pack's Playwright version (`pnpm exec playwright install chromium`).
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        libnss3 libnspr4 libatk1.0-0t64 libxcomposite1 libxdamage1 libatspi2.0-0t64 fonts-liberation \
    && rm -rf /var/lib/apt/lists/*

# pytest and pytest-testmon in ComfyUI's venv (/opt/venv), under the image's constraints.
ARG PYTEST_VERSION=9.2.0
ARG PYTEST_TESTMON_VERSION=2.4.1
RUN uv pip install --no-cache "pytest==${PYTEST_VERSION}" "pytest-testmon==${PYTEST_TESTMON_VERSION}"

COPY link-packs.sh /start.d/20-link-packs.sh

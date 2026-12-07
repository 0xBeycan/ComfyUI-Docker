# The node pack development image: the ComfyUI image plus what a pack's checks need.
# Built by dev/compose.yaml; README.md, "Developing node packs".
ARG BASE_IMAGE=beycanai/comfyui:mac-1.3.1-comfyui0.47.0-py3.14-torch2.15.0-cpu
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

# chrome-headless-shell (packs' UI tests, run against this ComfyUI's real frontend): Chrome for Testing's build for the
# target architecture, pinned by sha256, with the system libraries it loads that the image lacks and a font.
ARG CHROME_VERSION=158.0.8127.107
ARG CHROME_SHA256_ARM64=efa5fb5763113b9ef27ca815ec53550e20626c033681a59a7f00bbbde7a59bcd
ARG CHROME_SHA256_AMD64=a471489f6d63a8bf235009d2a74f4465e9adff3c79eb8620602775a284b999af
RUN case "$TARGETARCH" in \
        arm64) platform=linux-arm64; sha=$CHROME_SHA256_ARM64 ;; \
        amd64) platform=linux64; sha=$CHROME_SHA256_AMD64 ;; \
        *) echo "unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac \
    && apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        libnss3 libnspr4 libatk1.0-0t64 libxcomposite1 libxdamage1 libatspi2.0-0t64 fonts-liberation \
    && rm -rf /var/lib/apt/lists/* \
    && curl -fsSL -o /tmp/chrome.zip \
        "https://storage.googleapis.com/chrome-for-testing-public/${CHROME_VERSION}/${platform}/chrome-headless-shell-${platform}.zip" \
    && echo "$sha  /tmp/chrome.zip" | sha256sum -c - \
    && python3 -m zipfile -e /tmp/chrome.zip /opt \
    && mv "/opt/chrome-headless-shell-${platform}" /opt/chrome-headless-shell \
    && chmod +x /opt/chrome-headless-shell/chrome-headless-shell \
    && ln -s /opt/chrome-headless-shell/chrome-headless-shell /usr/local/bin/chrome-headless-shell \
    && rm /tmp/chrome.zip

# pytest and pytest-testmon in ComfyUI's venv (/opt/venv), under the image's constraints.
ARG PYTEST_VERSION=9.2.0
ARG PYTEST_TESTMON_VERSION=2.4.1
RUN uv pip install --no-cache "pytest==${PYTEST_VERSION}" "pytest-testmon==${PYTEST_TESTMON_VERSION}"

COPY link-packs.sh /start.d/20-link-packs.sh

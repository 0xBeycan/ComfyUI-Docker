# Every pinned version of the images lives here. A bump is a one-line change (a downloaded binary also
# changes its checksum for each architecture), except a pin that is part of the image tag (VERSION,
# COMFYUI_VERSION, PYTHON_VERSION's minor, TORCH_VERSION, TORCH_CUDA): its commit also updates the tags
# README.md and dev/ name (.github/doc-tags.sh).
# Build both images and their smoke tests: docker buildx bake
# The Mac image (linux/arm64), on an arm64 machine: docker buildx bake mac-test
# CI on main pushes the tested images as api-rc, ui-rc and mac-rc: RC=1 docker buildx bake --push release (mac)

variable "IMAGE" {
  default = "beycanai/comfyui"
}

# The images' own semver: major = the extension contract changes (paths, hook dir, env names),
# minor = ComfyUI / torch / Python bump or a new feature, patch = fixes.
variable "VERSION" {
  default = "1.6.0"
}

# The commit an image is built from, for its revision label (CI sets it; a release checks it).
variable "REVISION" {
  default = ""
}

# RC=1 (CI on main) tags the images with the moving test tags api-rc, ui-rc and mac-rc instead of their
# version tags; a release then adds the version tags to those tested images.
variable "RC" {
  default = ""
}

variable "UBUNTU_IMAGE" {
  default = "ubuntu:24.04"
}

variable "UV_VERSION" {
  default = "0.13.13"
}

variable "UV_SHA256_AMD64" {
  default = "f5721ccf97321af0b405ca7d615a830a332848e3dfb293bcd93e95c829ab37a9"
}

variable "UV_SHA256_ARM64" {
  default = "0fde2c32458c8679c6abfd391a99a3c313527d777859ac2331aa9882bff0aa9e"
}

variable "PYTHON_VERSION" {
  default = "3.14.10"
}

variable "TORCH_VERSION" {
  default = "2.15.0"
}

variable "TORCHVISION_VERSION" {
  default = "0.29.2"
}

# The newest CUDA build torch publishes for TORCH_VERSION (download.pytorch.org/whl/<TORCH_CUDA>).
variable "TORCH_CUDA" {
  default = "cu134"
}

# PyAV, ComfyUI's video and audio I/O (its requirements give only a lower bound). Pinned in the constraint
# file with torch, so a build or a node pack never moves it: video nodes depend on its API.
variable "AV_VERSION" {
  default = "19.1.0"
}

# curand for onnxruntime-gpu's CUDA provider (the torch CUDA wheels do not bring it): the newest build for
# TORCH_CUDA's CUDA major, pinned in the constraint file too. The CUDA images only.
variable "CURAND_VERSION" {
  default = "10.4.5.76"
}

variable "COMFYUI_VERSION" {
  default = "v0.50.0"
}

# UI image, third party, pinned and bumped on purpose.
variable "RESOLUTION_MASTER_VERSION" {
  default = "2.0.3"
}

variable "MATRIX_NIO_VERSION" {
  default = "0.26.0"
}

variable "FILEBROWSER_VERSION" {
  default = "v2.1.0-stable"
}

variable "FILEBROWSER_SHA256_AMD64" {
  default = "d63373fdb96c0b466f28a06a87bf4694c78c59cbe1830f8b36b091c9e367687a"
}

variable "FILEBROWSER_SHA256_ARM64" {
  default = "069259f5b8e2f01c721bbe24a49286866c35d4f3868389a491d73b991d2edffa"
}

variable "CADDY_VERSION" {
  default = "2.11.9"
}

variable "CADDY_SHA512_AMD64" {
  default = "0e85544340290a16ce4bfb76fe7d65e9de1bf3a6e67f5ccfff30b30d27ea4c73e078077b7bf3e58ae60b6b12e44327705287059c775bca5782e8ee85ea7edd75"
}

variable "CADDY_SHA512_ARM64" {
  default = "9e5e76d7888542924de2c25353ae87c5f77e2a22c5b1198633cae13688922282e05383d142599205c88d8d80eee5e967d291214d7abce4835329a191b20dd6e0"
}

variable "NOTEBOOK_VERSION" {
  default = "7.6.6"
}

# xterm.js and its fit addon (the bottom panel's terminals): npm tarballs, sha512 in hex (the registry's
# dist.integrity is the same digest in base64). One monorepo release: bump both together.
variable "XTERM_VERSION" {
  default = "6.0.0"
}

variable "XTERM_SHA512" {
  default = "4d0c037501adc300edfb67202832e7d0845a4b162ed6d4948e029aad20e450cd193624915c5a63c44b2f73f66073992ae68989f95d1af3f908336583dec30e62"
}

variable "XTERM_ADDON_FIT_VERSION" {
  default = "0.11.0"
}

variable "XTERM_ADDON_FIT_SHA512" {
  default = "8d87204fac6d558867860c61dd08180e79cd3184dc7fc1256f1c45cd7d08668faf69b42a48f0230b7735c09aca079135f55c107a2f3d40289964ff3a0c23c5ee"
}

# Changing it rebuilds the node-pack layers only, so a build picks up our packs' latest releases.
variable "NODES_REFRESH" {
  default = "0"
}

# build: the torch build, TORCH_CUDA for api and ui, cpu for mac.
function "tag" {
  params = [flavor, build]
  result = RC != "" ? "${IMAGE}:${flavor}-rc" : "${IMAGE}:${flavor}-${VERSION}-comfyui${trimprefix(COMFYUI_VERSION, "v")}-py${join(".", slice(split(".", PYTHON_VERSION), 0, 2))}-torch${TORCH_VERSION}-${build}"
}

target "_common" {
  dockerfile = "Dockerfile"
  platforms  = ["linux/amd64"]
  args = {
    UBUNTU_IMAGE              = UBUNTU_IMAGE
    UV_VERSION                = UV_VERSION
    UV_SHA256_AMD64           = UV_SHA256_AMD64
    UV_SHA256_ARM64           = UV_SHA256_ARM64
    PYTHON_VERSION            = PYTHON_VERSION
    TORCH_VERSION             = TORCH_VERSION
    TORCHVISION_VERSION       = TORCHVISION_VERSION
    TORCH_CUDA                = TORCH_CUDA
    AV_VERSION                = AV_VERSION
    CURAND_VERSION            = CURAND_VERSION
    COMFYUI_VERSION           = COMFYUI_VERSION
    RESOLUTION_MASTER_VERSION = RESOLUTION_MASTER_VERSION
    MATRIX_NIO_VERSION        = MATRIX_NIO_VERSION
    FILEBROWSER_VERSION       = FILEBROWSER_VERSION
    FILEBROWSER_SHA256_AMD64  = FILEBROWSER_SHA256_AMD64
    FILEBROWSER_SHA256_ARM64  = FILEBROWSER_SHA256_ARM64
    CADDY_VERSION             = CADDY_VERSION
    CADDY_SHA512_AMD64        = CADDY_SHA512_AMD64
    CADDY_SHA512_ARM64        = CADDY_SHA512_ARM64
    NOTEBOOK_VERSION          = NOTEBOOK_VERSION
    XTERM_VERSION             = XTERM_VERSION
    XTERM_SHA512              = XTERM_SHA512
    XTERM_ADDON_FIT_VERSION   = XTERM_ADDON_FIT_VERSION
    XTERM_ADDON_FIT_SHA512    = XTERM_ADDON_FIT_SHA512
    NODES_REFRESH             = NODES_REFRESH
  }
  labels = {
    "org.opencontainers.image.source"   = "https://github.com/0xBeycan/ComfyUI-Docker"
    "org.opencontainers.image.version"  = VERSION
    "org.opencontainers.image.revision" = REVISION
    "org.opencontainers.image.licenses" = "MIT"
    "org.opencontainers.image.base.name" = "docker.io/library/${UBUNTU_IMAGE}"
    "python.version"                     = PYTHON_VERSION
  }
}

target "api" {
  inherits = ["_common"]
  target   = "api"
  tags     = [tag("api", TORCH_CUDA)]
  labels = {
    "org.opencontainers.image.title"       = "ComfyUI API"
    "org.opencontainers.image.description" = "ComfyUI core, API only, with our node packs. Runs on RunPod and vast.ai."
  }
}

target "ui" {
  inherits = ["_common"]
  target   = "ui"
  tags     = [tag("ui", TORCH_CUDA)]
  labels = {
    "org.opencontainers.image.title"       = "ComfyUI UI"
    "org.opencontainers.image.description" = "The API image plus the ComfyUI frontend, Manager, a file manager and web terminals. Runs on RunPod and vast.ai."
  }
}

# Smoke tests: ComfyUI's own startup check runs inside each image; nothing is pushed.
target "api-test" {
  inherits = ["_common"]
  target   = "api-test"
  output   = ["type=cacheonly"]
}

target "ui-test" {
  inherits = ["_common"]
  target   = "ui-test"
  output   = ["type=cacheonly"]
}

# The Mac image: the ui target for Apple Silicon (linux/arm64, no emulation) with torch's CPU build, since
# Docker on a Mac reaches no GPU. Same Dockerfile and pins as ui; mac-X.Y.Z and ui-X.Y.Z are one release.
target "_mac" {
  platforms = ["linux/arm64"]
  args = {
    TORCH_CUDA = "cpu"
    CPU_ONLY   = "1"
  }
}

target "mac" {
  inherits = ["ui", "_mac"]
  tags     = [tag("mac", "cpu")]
  labels = {
    "org.opencontainers.image.title"       = "ComfyUI Mac"
    "org.opencontainers.image.description" = "The UI image for local development on Apple Silicon: linux/arm64, torch on the CPU."
  }
}

target "mac-test" {
  inherits = ["ui-test", "_mac"]
}

group "default" {
  targets = ["api-test", "ui-test"]
}

group "release" {
  targets = ["api", "ui"]
}

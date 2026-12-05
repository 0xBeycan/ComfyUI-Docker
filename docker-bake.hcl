# Every pinned version of the images lives here. A bump is a one-line change.
# Build both images and their smoke tests: docker buildx bake
# Build and push (CI): docker buildx bake --push release

variable "IMAGE" {
  default = "beycanai/comfyui"
}

# The images' own semver: major = the extension contract changes (paths, hook dir, env names),
# minor = ComfyUI / torch / Python bump or a new feature, patch = fixes.
variable "VERSION" {
  default = "1.0.0"
}

variable "UBUNTU_IMAGE" {
  default = "ubuntu:24.04"
}

variable "UV_VERSION" {
  default = "0.13.13"
}

variable "UV_SHA256" {
  default = "f5721ccf97321af0b405ca7d615a830a332848e3dfb293bcd93e95c829ab37a9"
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

variable "COMFYUI_VERSION" {
  default = "v0.47.0"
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

variable "FILEBROWSER_SHA256" {
  default = "d63373fdb96c0b466f28a06a87bf4694c78c59cbe1830f8b36b091c9e367687a"
}

variable "CADDY_VERSION" {
  default = "2.11.9"
}

variable "CADDY_SHA512" {
  default = "0e85544340290a16ce4bfb76fe7d65e9de1bf3a6e67f5ccfff30b30d27ea4c73e078077b7bf3e58ae60b6b12e44327705287059c775bca5782e8ee85ea7edd75"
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

function "tag" {
  params = [flavor]
  result = "${IMAGE}:${flavor}-${VERSION}-comfyui${trimprefix(COMFYUI_VERSION, "v")}-py${join(".", slice(split(".", PYTHON_VERSION), 0, 2))}-torch${TORCH_VERSION}-${TORCH_CUDA}"
}

target "_common" {
  dockerfile = "Dockerfile"
  platforms  = ["linux/amd64"]
  args = {
    UBUNTU_IMAGE              = UBUNTU_IMAGE
    UV_VERSION                = UV_VERSION
    UV_SHA256                 = UV_SHA256
    PYTHON_VERSION            = PYTHON_VERSION
    TORCH_VERSION             = TORCH_VERSION
    TORCHVISION_VERSION       = TORCHVISION_VERSION
    TORCH_CUDA                = TORCH_CUDA
    COMFYUI_VERSION           = COMFYUI_VERSION
    RESOLUTION_MASTER_VERSION = RESOLUTION_MASTER_VERSION
    MATRIX_NIO_VERSION        = MATRIX_NIO_VERSION
    FILEBROWSER_VERSION       = FILEBROWSER_VERSION
    FILEBROWSER_SHA256        = FILEBROWSER_SHA256
    CADDY_VERSION             = CADDY_VERSION
    CADDY_SHA512              = CADDY_SHA512
    NOTEBOOK_VERSION          = NOTEBOOK_VERSION
    XTERM_VERSION             = XTERM_VERSION
    XTERM_SHA512              = XTERM_SHA512
    XTERM_ADDON_FIT_VERSION   = XTERM_ADDON_FIT_VERSION
    XTERM_ADDON_FIT_SHA512    = XTERM_ADDON_FIT_SHA512
    NODES_REFRESH             = NODES_REFRESH
    IMAGE_VERSION             = VERSION
  }
  labels = {
    "org.opencontainers.image.source"   = "https://github.com/0xBeycan/ComfyUI-Docker"
    "org.opencontainers.image.version"  = VERSION
    "org.opencontainers.image.licenses" = "MIT"
    "org.opencontainers.image.base.name" = "docker.io/library/${UBUNTU_IMAGE}"
    "python.version"                     = PYTHON_VERSION
  }
}

target "api" {
  inherits = ["_common"]
  target   = "api"
  tags     = [tag("api")]
  labels = {
    "org.opencontainers.image.title"       = "ComfyUI API"
    "org.opencontainers.image.description" = "ComfyUI core, API only, with our node packs. Runs on RunPod and vast.ai."
  }
}

target "ui" {
  inherits = ["_common"]
  target   = "ui"
  tags     = [tag("ui")]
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

group "default" {
  targets = ["api-test", "ui-test"]
}

group "release" {
  targets = ["api", "ui"]
}

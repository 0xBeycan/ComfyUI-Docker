#!/bin/bash
# Entrypoint of the ComfyUI images, the same on RunPod and vast.ai:
#   1. SSH: keys from PUBLIC_KEY (RunPod) and SSH_PUBLIC_KEY (vast.ai), key-only root login.
#   2. Runtime caches on /workspace, and the container env for SSH sessions (both platforms give
#      it to PID 1 only).
#   3. /workspace layout, node pack updates, the requirements of node packs on the volume, then
#      every /start.d/*.sh hook in order.
#   4. With a command (docker run IMAGE CMD..., or a child image's CMD), exec it; otherwise run
#      ComfyUI and restart it whenever it exits, so `pkill -f main.py` restarts it.
# It never exits on a failed step: the pod stays reachable over SSH to look at what went wrong.
#
# COMFYUI_METRICS=1 measures: the start timeline (each step, then ComfyUI ready) is written to
# $COMFYUI_BASE/user/comfyui-docker/startup.json, and BCNodes' Process Monitor is turned on.
# COMFYUI_METRICS=0 measures nothing: the monitor is turned off (no thread, no hook).
set -uo pipefail
shopt -s nullglob

log() { echo "[start] $*"; }

started=$EPOCHREALTIME
marks=()
mark() { marks+=("$1=$EPOCHREALTIME"); }

setup_ssh() {
    if pgrep -x sshd >/dev/null; then
        log "sshd is already running (vast.ai SSH launch mode): not starting another"
        return
    fi
    mkdir -p /root/.ssh /run/sshd
    chmod 700 /root/.ssh
    touch /root/.ssh/authorized_keys
    chmod 600 /root/.ssh/authorized_keys
    local key
    while IFS= read -r key; do
        [[ -n ${key// /} ]] || continue
        grep -qxF -- "$key" /root/.ssh/authorized_keys || echo "$key" >>/root/.ssh/authorized_keys
    done <<<"${PUBLIC_KEY:-}"$'\n'"${SSH_PUBLIC_KEY:-}"
    # sshd starts even without a key: RunPod org pods get their keys a minute after start. Login is
    # key-only, so an empty authorized_keys lets nobody in.
    [[ -s /root/.ssh/authorized_keys ]] || log "no SSH key in PUBLIC_KEY or SSH_PUBLIC_KEY yet"
    ssh-keygen -A >/dev/null
    if /usr/sbin/sshd; then log "sshd started on port 22"; else log "WARNING: sshd failed to start"; fi
}

# Caches live on the volume at runtime. They are not image ENV, so a child image's build does not
# write them into /workspace inside its layers (a volume mounted there would hide them).
# The torch.compile (Inductor) and Triton caches too; an app image that bakes its own warmed caches
# sets these two in its Dockerfile (ENV) and they are kept.
export UV_CACHE_DIR="${UV_CACHE_DIR:-/workspace/.cache/uv}" \
    PIP_CACHE_DIR="${PIP_CACHE_DIR:-/workspace/.cache/pip}" \
    HF_HOME="${HF_HOME:-/workspace/.cache/huggingface}" \
    TORCHINDUCTOR_CACHE_DIR="${TORCHINDUCTOR_CACHE_DIR:-/workspace/.cache/torchinductor}" \
    TRITON_CACHE_DIR="${TRITON_CACHE_DIR:-/workspace/.cache/triton}"

# Rented containers show every host core while their CPU quota is smaller; an OpenMP pool sized
# to the host oversubscribes the quota. Use the quota (cgroup v2, then v1) unless the user set it.
set_omp_threads() {
    local quota period
    [[ -n ${OMP_NUM_THREADS:-} ]] && return
    if [[ -r /sys/fs/cgroup/cpu.max ]]; then
        read -r quota period </sys/fs/cgroup/cpu.max
    elif [[ -r /sys/fs/cgroup/cpu/cpu.cfs_quota_us ]]; then
        read -r quota </sys/fs/cgroup/cpu/cpu.cfs_quota_us
        read -r period </sys/fs/cgroup/cpu/cpu.cfs_period_us
    fi
    [[ ${quota:-max} =~ ^[0-9]+$ && ${period:-0} =~ ^[0-9]+$ && $period -gt 0 ]] || return
    export OMP_NUM_THREADS=$(((quota + period - 1) / period))
    log "OMP_NUM_THREADS=$OMP_NUM_THREADS (container CPU quota)"
}

# pam_env reads /etc/environment for every SSH session. Only an allowlist goes there: no secrets
# (tokens stay in PID 1's env, readable from /proc/1/environ by root).
export_env() {
    local allow='^(PATH|VIRTUAL_ENV|LANG|LC_ALL|TZ|PYTHONUNBUFFERED|HF_HOME|TORCHINDUCTOR_[A-Z_]+|TRITON_[A-Z_]+|UV_[A-Z_]+|PIP_[A-Z_]+|NVIDIA_[A-Z_]+|CUDA_[A-Z_]+|LD_LIBRARY_PATH|COMFYUI_[A-Z_]+|OMP_NUM_THREADS|NODES_AUTO_UPDATE|PINNED_LATEST|RUNPOD_[A-Z0-9_]+|VAST_[A-Z0-9_]+|CONTAINER_ID|PUBLIC_IPADDR|GPU_COUNT)$'
    local name value
    : >/etc/environment
    while IFS='=' read -r -d '' name value; do
        [[ $name =~ $allow && $name != RUNPOD_API_KEY ]] || continue
        [[ $value == *$'\n'* || $value == *'"'* ]] && continue
        printf '%s="%s"\n' "$name" "$value" >>/etc/environment
    done < <(env -0)
}

# The data side of ComfyUI (--base-directory): models, nodes installed by hand or by the Manager,
# input, output, user. Created on every start so an empty volume works. The frontend lists the
# workflow and subgraph folders on every page load, and logs a 404 for each one that is missing.
setup_workspace() {
    local dir
    mkdir -p "$COMFYUI_BASE"/{custom_nodes,input,output} "$COMFYUI_BASE"/user/default/{workflows,subgraphs} \
        /workspace/.cache
    for dir in "$COMFYUI_DIR"/models/*/; do
        mkdir -p "$COMFYUI_BASE/models/$(basename "$dir")"
    done
}

# NODES_AUTO_UPDATE=1: unpinned packs (ours) move to their latest release. PINNED_LATEST=1: pinned
# packs move too, to try a new release before its pin is bumped in the repo.
update_nodes() {
    local flags=()
    [[ ${NODES_AUTO_UPDATE:-1} == 1 ]] && flags+=(--update)
    [[ ${PINNED_LATEST:-0} == 1 ]] && flags+=(--update-pinned)
    ((${#flags[@]})) || return 0
    node-install "${flags[@]}" || log "WARNING: node update failed; the installed versions stay"
}

# Packs on the volume (installed by hand or by the Manager) keep their files, but their Python
# packages live in /opt/venv on the container disk, which RunPod clears on every stop.
install_volume_node_requirements() {
    local requirements
    for requirements in "$COMFYUI_BASE"/custom_nodes/*/requirements.txt; do
        uv pip install -q -r "$requirements" || log "WARNING: could not install $requirements"
    done
}

run_hooks() {
    local hook
    for hook in /start.d/*.sh; do
        log "hook $hook"
        bash "$hook" || log "WARNING: hook $hook exited with $?"
    done
}

# Turn BCNodes' Process Monitor on or off to match COMFYUI_METRICS, through its own route.
set_process_monitor() {
    local enabled=false
    [[ ${COMFYUI_METRICS:-0} == 1 ]] && enabled=true
    if curl -fs -o /dev/null -X POST -H 'Content-Type: application/json' -d "{\"enabled\": $enabled}" \
        "http://127.0.0.1:${COMFYUI_PORT}/bcnodes/monitor/enable"; then
        log "BCNodes Process Monitor: enabled=$enabled"
    else
        log "BCNodes Process Monitor: no route to set it (BCNodes not loaded?)"
    fi
}

# Seconds (3 decimals) from the start of this script to an $EPOCHREALTIME value.
since_start() {
    local us=$((${1/./} - ${started/./}))
    printf '%d.%03d' $((us / 1000000)) $((us % 1000000 / 1000))
}

# The start timeline: when each step finished, in seconds since this script started.
write_startup_metrics() {
    local ready=$1 dir="$COMFYUI_BASE/user/comfyui-docker" entry sep=""
    mkdir -p "$dir"
    {
        printf '{"image_version": "%s", "steps": {' "${COMFYUI_DOCKER_VERSION:-}"
        for entry in "${marks[@]}" "comfyui_ready=$ready"; do
            printf '%s"%s": %s' "$sep" "${entry%%=*}" "$(since_start "${entry#*=}")"
            sep=", "
        done
        printf '}}\n'
    } >"$dir/startup.json"
}

announce_ready() {
    until curl -fs -o /dev/null "http://127.0.0.1:${COMFYUI_PORT}/system_stats"; do sleep 1; done
    local ready=$EPOCHREALTIME
    log "ComfyUI is ready on ${COMFYUI_LISTEN}:${COMFYUI_PORT}, ${SECONDS} s after the container started"
    set_process_monitor
    if [[ ${COMFYUI_METRICS:-0} == 1 ]]; then
        write_startup_metrics "$ready" && log "start timeline: $COMFYUI_BASE/user/comfyui-docker/startup.json"
    fi
}

setup_ssh
mark ssh
set_omp_threads
export_env
setup_workspace
mark workspace
update_nodes
mark node_updates
install_volume_node_requirements
mark volume_node_requirements
run_hooks
mark hooks

if (($# > 0)); then
    log "exec $*"
    exec "$@"
fi

mark comfyui_started
announce_ready &
ready_pid=$!
comfy_pid=""
trap 'log "stopping"; kill -TERM $comfy_pid $ready_pid 2>/dev/null; [[ -n $comfy_pid ]] && wait "$comfy_pid"; exit 0' TERM INT
while true; do
    comfyui > >(tee -a /var/log/comfyui.log) 2>&1 &
    comfy_pid=$!
    wait "$comfy_pid"
    log "ComfyUI exited with $?; starting it again in 5 s"
    sleep 5 &
    wait $!
done

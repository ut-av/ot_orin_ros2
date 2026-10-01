# Stage "docker": the container engine airfield runs every ROS package in.
# Sourced by bootstrap.sh.

stage_docker() {
    docker_install
    docker_nvidia_runtime
    docker_group
}

docker_install() {
    step "Docker"
    if command -v docker >/dev/null; then
        ok "$(docker --version)"
    else
        # Docker's official install script: adds Docker's apt source and
        # installs docker-ce. (Ubuntu's own apt sources don't carry docker-ce.)
        run sh -c 'curl -fsSL https://get.docker.com | sh'
    fi
}

docker_nvidia_runtime() {
    step "Let Docker use the GPU and cameras"
    # airfield starts every container with NVIDIA's container runtime, which
    # passes the Jetson's GPU and camera libraries through. This registers
    # that runtime with Docker (in /etc/docker/daemon.json).
    if ! command -v docker >/dev/null; then
        run nvidia-ctk runtime configure --runtime=docker
        run systemctl restart docker
        return 0
    fi
    if grep -q '"nvidia"' <<<"$(docker info --format '{{json .Runtimes}}' 2>/dev/null)"; then
        ok "Docker has the nvidia runtime"
    else
        run nvidia-ctk runtime configure --runtime=docker
        run systemctl restart docker
    fi
}

docker_group() {
    step "Use Docker without sudo"
    add_to_group docker
    if [ "$CHECK_ONLY" = 0 ]; then
        if as_user docker info >/dev/null 2>&1; then
            ok "$TARGET_USER can run docker"
        else
            warn "$TARGET_USER still can't run docker"
        fi
    fi
}

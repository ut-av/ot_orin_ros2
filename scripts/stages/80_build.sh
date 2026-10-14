# Stage "build": the base image and the ROS packages. Sourced by bootstrap.sh.
#
# The slow part: the first run takes an hour or more, mostly downloading and
# installing software into container images. Later runs reuse all of that.
# Run bootstrap.sh inside tmux so a dropped SSH connection doesn't stop it.

stage_build() {
    if [ ! -f "$WS_DIR/airfield.yaml" ]; then
        info "runs once the workspace stage has cloned ~/$WS_NAME"
        return 0
    fi
    build_base_image
    if [ "$BASE_IMAGE_OK" = 1 ]; then
        build_packages
        build_image_only_packages
    fi
}

build_base_image() {
    step "Base image"
    # Every package container starts from this image. It carries the Jetson's
    # own camera and GPU libraries at exactly the version this car runs, so it
    # has to be built on the car; it can't be downloaded. airfield.yaml names
    # the image the project wants (base_image:).
    local want mine
    BASE_IMAGE_OK=1
    want=$(sed -n 's/^base_image:[[:space:]]*//p' "$WS_DIR/airfield.yaml" | head -1)
    if as_user docker image inspect "$want" >/dev/null 2>&1; then
        ok "$want is built"
        return 0
    fi
    # build.sh names the image after this car's own L4T version. That's only
    # what the project asks for when the car is on the fleet's JetPack.
    mine="${want%:*}:r$L4T_RELEASE"
    if [ "$mine" != "$want" ]; then
        BASE_IMAGE_OK=0
        warn "the project wants $want, but this car is on L4T $L4T_RELEASE and can only build $mine; skipping the build"
        todo "This car is on L4T $L4T_RELEASE, not the fleet's $FLEET_L4T_RELEASE, so it can't build the base image the project uses. Reflash it to the fleet's JetPack, or see $DOCS_URL/tools/airfield/#the-base-image-and-jetpack"
        return 0
    fi
    run_as_user "$WS_DIR/dependencies/arm64/l4t-jazzy/build.sh"
}

build_packages() {
    step "ROS packages (scripts/build)"
    # roboracer_ws's scripts/build makes a container image for each package the
    # navigation stack uses, then compiles the code once, one package at a time
    # so the Orin doesn't run out of memory. The result lands in
    # ~/roboracer_ws/.airfield/workspace/install.
    local p missing=() pkgs
    for p in "${REQUIRED_PACKAGES[@]}"; do
        [ -f "$WS_DIR/packages/$p/airfield.yaml" ] || missing+=("$p")
    done
    if [ ${#missing[@]} -gt 0 ] && [ "$CHECK_ONLY" = 0 ]; then
        warn "can't build yet: ${missing[*]} have no airfield.yaml (see the workspace stage)"
        return 0
    fi

    # Already built? scripts/build lists what it builds in DEFAULT_PKGS. colcon
    # makes a package's install folder as soon as it starts on it, so airfield
    # marks a build that hasn't finished yet (install/.airfield-unfinished/).
    local install="$WS_DIR/.airfield/workspace/install"
    pkgs=$(sed -n 's/^DEFAULT_PKGS=(\(.*\))/\1/p' "$WS_DIR/scripts/build")
    missing=()
    for p in $pkgs; do
        if [ ! -e "$install/$p" ] || [ -e "$install/.airfield-unfinished/$p" ]; then
            missing+=("$p")
        fi
    done
    if [ -n "$pkgs" ] && [ ${#missing[@]} -eq 0 ] && [ "$UPDATE" = 0 ]; then
        ok "built: $pkgs (after changing code, run scripts/build again)"
    else
        run_as_user env -C "$WS_DIR" scripts/build
    fi
}

build_image_only_packages() {
    step "Remote desktop images (${IMAGE_ONLY_PACKAGES[*]})"
    # The plans show RViz on a VNC desktop. Those two images have no code to
    # compile, so scripts/build skips them, and the first plan that uses them
    # would otherwise stop for minutes to download and install them (the
    # desktop image alone is several GB). airfield tags each image :latest
    # when it builds it; a no-op rebuild of an up-to-date image takes a second.
    local p missing=()
    for p in "${IMAGE_ONLY_PACKAGES[@]}"; do
        as_user docker image inspect "airfield-pkg-$p:latest" >/dev/null 2>&1 || missing+=("$p")
    done
    if [ ${#missing[@]} -eq 0 ] && [ "$UPDATE" = 0 ]; then
        ok "built: ${IMAGE_ONLY_PACKAGES[*]}"
        return 0
    fi
    for p in "${IMAGE_ONLY_PACKAGES[@]}"; do
        run_as_user env -C "$WS_DIR" airfield package build "$p"
    done
}

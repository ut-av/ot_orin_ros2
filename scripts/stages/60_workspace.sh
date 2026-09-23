# Stage "workspace": the roboracer_ws code and its ROS package repos.
# Sourced by bootstrap.sh.
#
# Only ever adds what's missing. A repo that already exists is never switched
# to another branch or pulled, because someone's work might be on it; the
# stage prints what's out of step and the command to fix it instead.

stage_workspace() {
    workspace_clone
    if [ ! -d "$WS_DIR/.git" ]; then
        info "the rest of this stage runs once $WS_DIR exists"
        return 0
    fi
    workspace_subpackages
    workspace_submodules
    workspace_jacob_branches      # TRANSITIONAL, see below
    workspace_check_packages
    workspace_air
}

workspace_clone() {
    step "roboracer_ws at ~/$WS_NAME"
    # Directly in the home folder: the plans refer to $HOME/roboracer_ws.
    if [ ! -e "$WS_DIR" ]; then
        run_as_user git clone -b "$ROBORACER_WS_REF" "$ROBORACER_WS_REPO" "$WS_DIR"
        return 0
    fi
    [ -d "$WS_DIR/.git" ] || die "$WS_DIR exists but isn't a git repo; move it aside and re-run"
    local branch
    branch=$(as_user git -C "$WS_DIR" rev-parse --abbrev-ref HEAD)
    if [ "$branch" = "$ROBORACER_WS_REF" ]; then
        ok "on $branch"
    else
        warn "on branch $branch, not $ROBORACER_WS_REF. Leaving it. To switch: git -C ~/$WS_NAME switch $ROBORACER_WS_REF"
    fi
}

# Subpackage names: the keys under `subprojects:` in airfield.yaml.
_subpackages() {
    awk '/^subprojects:/ { in_list = 1; next }
         in_list && /^[^ #]/ { in_list = 0 }
         in_list && /^  [A-Za-z0-9_.-]+:[[:space:]]*$/ { sub(/:.*/, ""); gsub(/ /, ""); print }' \
        "$WS_DIR/airfield.yaml"
}

workspace_subpackages() {
    step "ROS package repos (airfield subpackages checkout)"
    # airfield.yaml lists the package repos; this clones each missing one into
    # packages/ at the branch airfield.yaml gives, and skips folders that exist.
    if [ "$SKIP_SIMULATOR" = 1 ] && [ ! -e "$WS_DIR/packages/simulator" ]; then
        # An empty folder is enough to make the checkout skip the simulator.
        run_as_user mkdir -p "$WS_DIR/packages/simulator"
    fi
    local p missing=()
    for p in $(_subpackages); do
        [ -e "$WS_DIR/packages/$p" ] || [ -e "$WS_DIR/src/$p" ] || missing+=("$p")
    done
    if [ ${#missing[@]} -eq 0 ]; then
        ok "all $(_subpackages | wc -l) are there"
    else
        info "missing: ${missing[*]}"
        run_as_user env -C "$WS_DIR" airfield subpackages checkout
    fi
}

workspace_submodules() {
    step "Git submodules inside the package repos"
    # The checkout doesn't fetch submodules. ut_automata needs its src/shared
    # library (amrl_shared_lib) to compile.
    local d status
    for d in "$WS_DIR"/packages/*/; do
        d=${d%/}
        [ -f "$d/.gitmodules" ] || continue
        status=$(as_user git -C "$d" submodule status 2>/dev/null || true)
        if grep -q '^-' <<<"$status"; then
            run_as_user git -C "$d" submodule update --init --recursive
        else
            ok "${d##*/}: submodules present"
        fi
    done
}

# ---------------------------------------------------------------------------
# TRANSITIONAL: delete this function (and its call in stage_workspace, and the
# JACOB_* settings in config.sh) once each package's `jacob` work is merged
# into the branch roboracer_ws/airfield.yaml lists for it.
#
# Until then, the branches the checkout gets mostly lack the package's
# airfield.yaml, plus some fixes for ROS 2 Jazzy and Ubuntu 24.04, and nothing
# builds without them. Those live on a `jacob` branch in each repo.
# ---------------------------------------------------------------------------
workspace_jacob_branches() {
    step "Package branches: jacob (until the package PRs are merged)"
    local p dir branch

    # The seven ut-av repos: `jacob` is on GitHub.
    for p in "${JACOB_ON_GITHUB[@]}"; do
        dir="$WS_DIR/packages/$p"
        [ -d "$dir/.git" ] || continue
        branch=$(as_user git -C "$dir" rev-parse --abbrev-ref HEAD)
        if [ "$branch" = jacob ]; then
            ok "$p: on jacob"
        elif git_clean "$dir"; then
            run_as_user git -C "$dir" switch jacob
        else
            warn "$p: on $branch with uncommitted changes; not switching it to jacob"
        fi
    done

    # amrl_maps, amrl_msgs (ut-amrl) and mpu6050driver (nathantsoi): nobody
    # here can push to those repos, so their `jacob` branch only exists on
    # utav19. Copy it from there, over SSH.
    local need=()
    for p in "${JACOB_ON_UTAV19[@]}"; do
        dir="$WS_DIR/packages/$p"
        [ -d "$dir/.git" ] || continue
        if as_user git -C "$dir" rev-parse -q --verify refs/heads/jacob >/dev/null; then
            branch=$(as_user git -C "$dir" rev-parse --abbrev-ref HEAD)
            if [ "$branch" = jacob ]; then
                ok "$p: on jacob"
            elif git_clean "$dir"; then
                run_as_user git -C "$dir" switch jacob
            else
                warn "$p: on $branch with uncommitted changes; not switching it to jacob"
            fi
        else
            need+=("$p")
        fi
    done
    [ ${#need[@]} -gt 0 ] || return 0

    local host=${UTAV19_SSH#*@}
    if ! timeout 5 bash -c "</dev/tcp/$host/22" 2>/dev/null; then
        warn "can't reach utav19 ($UTAV19_SSH) to copy ${need[*]}"
        todo "Copy the jacob branches of ${need[*]} from utav19 (it has to be on and reachable), by re-running: sudo $0 --only workspace,build"
        return 0
    fi
    # One SSH connection for all three, so utav19's password is asked once.
    local ssh_cmd="ssh -o ControlMaster=auto -o ControlPath=/tmp/ot-orin-utav19-%C -o ControlPersist=60 -o StrictHostKeyChecking=accept-new"
    info "copying ${need[*]} from utav19; it may ask for utav19's password"
    for p in "${need[@]}"; do
        if run_as_user env GIT_SSH_COMMAND="$ssh_cmd" \
               git -C "$WS_DIR/packages/$p" fetch "$UTAV19_SSH:roboracer_ws/packages/$p" jacob; then
            run_as_user git -C "$WS_DIR/packages/$p" switch -c jacob FETCH_HEAD
        else
            warn "couldn't copy $p's jacob branch from utav19"
            todo "Copy the jacob branch of $p from utav19, by re-running: sudo $0 --only workspace,build"
        fi
    done
}

workspace_check_packages() {
    step "Every package the build needs has an airfield.yaml"
    local p missing=()
    for p in "${REQUIRED_PACKAGES[@]}"; do
        [ -f "$WS_DIR/packages/$p/airfield.yaml" ] || missing+=("$p")
    done
    if [ ${#missing[@]} -eq 0 ]; then
        ok "${REQUIRED_PACKAGES[*]}"
    elif [ "$CHECK_ONLY" = 1 ]; then
        info "not yet: ${missing[*]} (the steps above add them)"
    else
        warn "missing: ${missing[*]}. The build stage can't run until they have one."
    fi
}

workspace_air() {
    step "Per-car airfield settings (~/$WS_NAME/.air)"
    # .air lists folders on this car that airfield shares into every container.
    # It's per machine, so it isn't in git. These let the Qt windows (the
    # ut_automata gui, rviz2) draw on the touchscreen (:0) or on the VNC
    # display (:9). $UID stays literal: airfield fills it in.
    local air="$WS_DIR/.air"
    if [ -f "$air" ]; then
        if grep -qF '/tmp/.X11-unix' "$air" && grep -qF '/run/user/$UID/gdm' "$air"; then
            ok "$air shares the display"
        else
            warn "$air doesn't share /tmp/.X11-unix and /run/user/\$UID/gdm, so the gui can't draw on the touchscreen. It's yours to edit; see roboracer_ws docs/AIRFIELD.md section 4g."
        fi
        return 0
    fi
    write_file "$air" 644 "$TARGET_USER:$TARGET_GROUP" <<'EOF'
mounts:
  - ~/.bash_history
  - ~/.ssh/authorized_keys
  # let Qt windows (ut_automata gui, rviz2) reach the touchscreen (:0) or the VNC display (:9)
  - /tmp/.X11-unix
  - /run/user/$UID/gdm
EOF
}

# Stage "workspace": the roboracer_ws code and its ROS package repos.
# Sourced by bootstrap.sh.
#
# Adds what's missing. A repo that already exists is never switched to another
# branch, because someone's work might be on it; the stage prints what's out
# of step and the command to fix it instead. It does check each repo against
# GitHub: code that's behind builds with old Dockerfiles and recipes, which
# can fail. --update moves such a repo forward, as long as nothing in it can
# be lost (no uncommitted changes, no commits of its own).

STALE=()    # repos with newer commits on GitHub, left as they are

stage_workspace() {
    workspace_clone
    if [ ! -d "$WS_DIR/.git" ]; then
        info "the rest of this stage runs once $WS_DIR exists"
        return 0
    fi
    workspace_up_to_date          # first: a newer airfield.yaml can list more repos
    workspace_subpackages
    workspace_submodules
    workspace_jacob_branches      # TRANSITIONAL, see below
    workspace_packages_up_to_date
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

# _up_to_date DIR NAME: compare a repo with the newest commit of the GitHub
# branch it tracks. If GitHub is ahead, --update fast-forwards the repo, but
# only when it has no uncommitted changes and no commits of its own, so
# nothing can be lost. Without --update the repo goes on the STALE list.
_up_to_date() {
    local dir=$1 name=$2 upstream remote branch url out tip
    upstream=$(as_user git -C "$dir" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)
    if [ -z "$upstream" ]; then
        # For example the jacob branches copied from utav19.
        ok "$name: tracks no GitHub branch, so there's nothing to compare"
        return 0
    fi
    remote=${upstream%%/*}
    branch=${upstream#*/}
    # Talk to GitHub over HTTPS even when the repo uses an SSH address
    # (git@github.com:...), as developers' copies do: sudo leaves your SSH key
    # behind, and these repos are public. Never stop to ask for a password.
    url=$(as_user git -C "$dir" remote get-url "$remote" 2>/dev/null || true)
    case "$url" in
        git@github.com:*)         url="https://github.com/${url#git@github.com:}" ;;
        ssh://git@github.com/*)   url="https://github.com/${url#ssh://git@github.com/}" ;;
    esac
    local git_env=(env GIT_TERMINAL_PROMPT=0 "GIT_SSH_COMMAND=ssh -o BatchMode=yes")
    if ! out=$(as_user "${git_env[@]}" git -C "$dir" ls-remote "$url" "refs/heads/$branch" 2>/dev/null); then
        warn "$name: couldn't reach $url to look for newer commits"
        return 0
    fi
    tip=$(cut -f1 <<<"$out")
    if [ -z "$tip" ]; then
        warn "$name: $upstream doesn't exist on $remote any more"
    elif [ "$tip" = "$(as_user git -C "$dir" rev-parse HEAD)" ]; then
        ok "$name: up to date with $upstream"
    elif as_user git -C "$dir" merge-base --is-ancestor "$tip" HEAD 2>/dev/null; then
        ok "$name: has commits that aren't on $upstream yet"
    elif [ "$UPDATE" != 1 ]; then
        warn "$name: $upstream has newer commits"
        STALE+=("$name")
    elif ! git_clean "$dir"; then
        warn "$name: $upstream has newer commits, but this copy has uncommitted changes; leaving it"
    elif run_as_user "${git_env[@]}" git -C "$dir" fetch --quiet "$url" "+refs/heads/$branch:refs/remotes/$upstream" &&
         run_as_user git -C "$dir" merge --ff-only --quiet "$upstream"; then
        if [ "$CHECK_ONLY" = 0 ]; then
            info "$name is now at $(as_user git -C "$dir" log -1 --format='%h %s')"
        fi
        if [ -f "$dir/.gitmodules" ]; then
            run_as_user "${git_env[@]}" git -C "$dir" submodule update --init --recursive ||
                warn "$name: couldn't update its submodules"
        fi
    else
        warn "$name: git couldn't move it forward (its message is above), so it's left as it is"
    fi
}

workspace_up_to_date() {
    step "roboracer_ws matches GitHub"
    # The build uses this repo's Dockerfiles and dependency recipes. A copy
    # that's behind builds with old ones: on utav01, a stale rplidar recipe
    # broke ROS inside the images ("ROS_VERSION is not defined").
    _up_to_date "$WS_DIR" roboracer_ws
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

    # The ut-av repos whose `jacob` is on GitHub and not merged yet.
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

workspace_packages_up_to_date() {
    step "ROS package repos match GitHub"
    local p
    for p in $(_subpackages); do
        [ -e "$WS_DIR/packages/$p/.git" ] || continue
        _up_to_date "$WS_DIR/packages/$p" "$p"
    done
    if [ ${#STALE[@]} -gt 0 ]; then
        todo "Bring ${STALE[*]} up to date with GitHub, by re-running with --update: sudo $0 --update (it only moves repos without uncommitted changes or commits of their own)."
    fi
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
    # It's per machine, so it isn't in git. The X11 and gdm folders let the Qt
    # windows (the ut_automata gui, rviz2) draw on the touchscreen (:0) or on
    # the VNC display (:9). The data folder is where av_recorder saves bags and
    # av_imitation keeps datasets and models: each container is deleted when
    # its pane exits, so anything they write outside a shared folder is lost.
    # $UID stays literal: airfield fills it in.
    local air="$WS_DIR/.air"
    if [ -f "$air" ]; then
        if grep -qF '/tmp/.X11-unix' "$air" && grep -qF '/run/user/$UID/gdm' "$air"; then
            ok "$air shares the display"
        else
            warn "$air doesn't share /tmp/.X11-unix and /run/user/\$UID/gdm, so the gui can't draw on the touchscreen. It's yours to edit; see $DOCS_URL/tools/airfield/#the-air-file"
        fi
        if grep -qE "^[[:space:]]*-[[:space:]]*[^#[:space:]]*roboracer_ws/data/?[[:space:]]*\$" "$air"; then
            ok "$air shares ~/$WS_NAME/data"
        else
            warn "$air doesn't share ~/$WS_NAME/data, so rosbags recorded on this car are deleted when the recorder's container exits"
            todo "Add '  - ~/$WS_NAME/data' under mounts: in $air, so recordings are kept; see $DOCS_URL/tools/airfield/#the-air-file"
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
  # keep rosbags, datasets and models: containers are deleted when their pane exits
  - ~/roboracer_ws/data
EOF
}

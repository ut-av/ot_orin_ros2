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
    workspace_package_sources
    workspace_packages_up_to_date
    workspace_check_packages
    workspace_air
    workspace_update_check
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
        # For example a branch made on the car itself.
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
# _subpackage_sources: "<name> <url> <version>" for each repo airfield.yaml lists.
_subpackage_sources() {
    awk '/^subprojects:/ { in_list = 1; next }
         in_list && /^[^ #]/ { in_list = 0 }
         !in_list { next }
         /^  [A-Za-z0-9_.-]+:[[:space:]]*$/ {
             if (name != "") print name, url, version
             name = $1; sub(/:$/, "", name); url = ""; version = ""; next }
         /^    url:/ { url = $2 }
         /^    version:/ { version = $2 }
         END { if (name != "") print name, url, version }' "$WS_DIR/airfield.yaml"
}

# _repo_id URL: the same string for every way of writing one GitHub repo.
_repo_id() {
    local u=${1%.git}
    u=${u#https://}; u=${u#http://}; u=${u#ssh://}; u=${u#git@}
    u=${u/github.com:/github.com/}
    echo "${u,,}"
}

workspace_package_sources() {
    step "Package repos come from where airfield.yaml says"
    # A car set up earlier can have a package from another repository (amrl_msgs
    # moved from ut-amrl to ut-av) or on another branch (the jacob branches used
    # until the package PRs were merged). As everywhere in this stage, an
    # existing repo is never switched: this prints the commands instead.
    local name url version dir have branch git_c wrong=()
    while read -r name url version; do
        dir="$WS_DIR/packages/$name"
        [ -d "$dir/.git" ] || continue
        have=$(as_user git -C "$dir" remote get-url origin 2>/dev/null || true)
        branch=$(as_user git -C "$dir" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
        git_c="git -C ~/$WS_NAME/packages/$name"
        if [ -n "$url" ] && [ "$(_repo_id "$have")" != "$(_repo_id "$url")" ]; then
            warn "$name comes from $have, but airfield.yaml lists $url. To switch: $git_c remote set-url origin $url && $git_c fetch origin && $git_c switch $version && $git_c pull --ff-only"
            wrong+=("$name")
        elif [ -n "$version" ] && [ "$branch" != HEAD ] && [ "$branch" != "$version" ]; then
            # (HEAD means a tag is checked out, as airfield.yaml asks for librealsense.)
            warn "$name is on branch $branch, but airfield.yaml lists $version. To switch: $git_c fetch origin && $git_c switch $version && $git_c pull --ff-only"
            wrong+=("$name")
        fi
    done < <(_subpackage_sources)
    if [ ${#wrong[@]} -eq 0 ]; then
        ok "all of them"
    else
        todo "Move ${wrong[*]} to the repo and branch roboracer_ws's airfield.yaml lists, with the commands printed by the workspace stage (also in $LOG)"
    fi
}

workspace_packages_up_to_date() {
    step "ROS package repos match GitHub"
    local p
    for p in $(_subpackages); do
        [ -e "$WS_DIR/packages/$p/.git" ] || continue
        _up_to_date "$WS_DIR/packages/$p" "$p"
    done
    if [ ${#STALE[@]} -gt 0 ]; then
        todo "Bring ${STALE[*]} up to date with GitHub, by re-running with --update: $0 --only airfield,workspace,build --update (it only moves repos without uncommitted changes or commits of their own)."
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
    # The params folder holds each camera's calibration.txt, which the camera
    # node (orin_rp2_csi) reads from ~/roboracer_ws/params inside its container.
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
        if grep -qE "^[[:space:]]*-[[:space:]]*[^#[:space:]]*roboracer_ws/params/?[[:space:]]*\$" "$air"; then
            ok "$air shares ~/$WS_NAME/params"
        else
            warn "$air doesn't share ~/$WS_NAME/params, so the camera node can't read its calibration and /camera_0/image_rect never publishes"
            todo "Add '  - ~/$WS_NAME/params' under mounts: in $air, so the camera finds its calibration; see $DOCS_URL/tools/airfield/#the-air-file"
        fi
        if grep -qE "^[[:space:]]*-[[:space:]]*[^#[:space:]]*roboracer_ws/plans/?[[:space:]]*\$" "$air"; then
            ok "$air shares ~/$WS_NAME/plans"
        else
            warn "$air doesn't share ~/$WS_NAME/plans, so the GUI can't list Airfield plans"
            todo "Add '  - ~/$WS_NAME/plans' under mounts: in $air, so the GUI lists plans; see $DOCS_URL/tools/airfield/#the-air-file"
        fi
        if grep -qF '/run/user/$UID/roboracer-plan-control' "$air"; then
            ok "$air shares /run/user/\$UID/roboracer-plan-control"
        else
            warn "$air doesn't share /run/user/\$UID/roboracer-plan-control, so the GUI can't control plans from inside the container"
            todo "Add '  - /run/user/\$UID/roboracer-plan-control' under mounts: in $air; see $DOCS_URL/tools/airfield/#the-air-file"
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
  # camera calibration files (params/cameras/<id>/calibration.txt)
  - ~/roboracer_ws/params
  # Airfield plan YAMLs and host plan-controller Unix socket
  - ~/roboracer_ws/plans
  - /run/user/$UID/roboracer-plan-control
EOF
}

workspace_update_check() {
    step "Workspace update notice (bash startup)"
    # Show upstream status at interactive bash startup and keep the helper
    # shared with Conky installed even when only the workspace stage runs.
    write_file "$TARGET_HOME/.local/bin/check_updates.sh" 755 "$TARGET_USER:$TARGET_GROUP" <"$THIS_DIR/check_updates.sh"
    if grep -qs 'check_updates\.sh' "$TARGET_HOME/.bashrc"; then
        ok "$TARGET_HOME/.bashrc checks for workspace updates"
    else
        run_as_user sh -c "cat >> '$TARGET_HOME/.bashrc'" <<'EOF'

# Show workspace upstream update status on interactive shells (ot_orin_ros2)
if [[ $- == *i* ]] && [ -x "$HOME/.local/bin/check_updates.sh" ]; then
    "$HOME/.local/bin/check_updates.sh" --bash
fi
EOF
    fi
}

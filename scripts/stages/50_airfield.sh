# Stage "airfield": the tool that builds and launches roboracer_ws's ROS
# packages in containers. Sourced by bootstrap.sh.
#
# Installed the way a user installs it (with pipx, from GitHub), not as a
# developer checkout. utav19 is the exception: it runs airfield from
# ~/src/airfield, and this stage leaves such an install alone.

stage_airfield() {
    airfield_install
    airfield_recipes
    airfield_completion
    airfield_doctor
}

AIRFIELD_SPEC="git+$AIRFIELD_REPO@$AIRFIELD_REF"
RECIPES_DIR_REL=".cache/airfield/packages"
AIRFIELD_DEV=0

airfield_install() {
    step "airfield from $AIRFIELD_REPO @ $AIRFIELD_REF"
    # pipx gives airfield its own Python environment in
    # ~/.local/share/pipx/venvs/airfield and puts the command in ~/.local/bin.
    # Ubuntu's ~/.profile already adds ~/.local/bin to the PATH at login.
    if grep -qs '\.local/bin' "$TARGET_HOME/.profile" "$TARGET_HOME/.bashrc"; then
        ok "\$HOME/.local/bin is on the PATH"
    else
        # (pipx only edits ~/.bashrc if ~/.local/bin isn't already on its own PATH.)
        run_as_user env PATH=/usr/bin:/bin pipx ensurepath
    fi

    # What's installed, according to pipx: "<source> <editable?>", or nothing.
    local installed source editable
    installed=$(as_user pipx list --json 2>/dev/null | python3 -c '
import json, sys
try:
    v = json.load(sys.stdin)["venvs"]["airfield"]["metadata"]["main_package"]
except Exception:
    sys.exit(0)
print(v["package_or_url"], "--editable" in (v.get("pip_args") or []))
' || true)
    read -r source editable <<<"$installed"

    if [ -z "$installed" ]; then
        run_as_user pipx install "$AIRFIELD_SPEC"
    elif [ "$editable" = True ]; then
        AIRFIELD_DEV=1
        ok "developer install from $source; leaving it alone (update it with git there)"
    elif [ "$source" != "$AIRFIELD_SPEC" ]; then
        # A different branch, e.g. after config.sh moves from jacob to master.
        info "installed from $source"
        run_as_user pipx install --force "$AIRFIELD_SPEC"
    else
        # Same branch: which commit? pip records it as "airfield @ git+...@<commit>".
        local have latest
        have=$(as_user pipx runpip airfield freeze 2>/dev/null | sed -n 's/^airfield @ .*@\([0-9a-f]\{40\}\)$/\1/p' || true)
        latest=$(git ls-remote "$AIRFIELD_REPO" "refs/heads/$AIRFIELD_REF" 2>/dev/null | cut -f1 || true)
        if [ -z "$latest" ] || [ "$have" = "$latest" ]; then
            ok "installed from $AIRFIELD_REF (${have:0:7})"
        elif [ "$UPDATE" = 1 ]; then
            run_as_user pipx install --force "$AIRFIELD_SPEC"
        else
            ok "installed from $AIRFIELD_REF (${have:0:7}); ${latest:0:7} is newer (--update installs it)"
        fi
    fi
}

airfield_recipes() {
    step "airfield's dependency recipes from $AIRFIELD_RECIPES_REPO @ $AIRFIELD_RECIPES_REF"
    # airfield installs each package's system software (ROS libraries, OpenCV,
    # ...) from small recipe files kept in a separate repo. A user install keeps
    # them in ~/.cache/airfield/packages, and if that folder doesn't exist,
    # airfield quietly downloads `master`. Cloning it ourselves picks the branch.
    if [ "$AIRFIELD_DEV" = 1 ]; then
        ok "the developer install uses the recipes next to its source; skipping"
        return 0
    fi
    local dir="$TARGET_HOME/$RECIPES_DIR_REL" branch
    if [ ! -d "$dir/.git" ]; then
        [ ! -e "$dir" ] || run rm -rf "$dir"
        run_as_user git clone -b "$AIRFIELD_RECIPES_REF" "$AIRFIELD_RECIPES_REPO" "$dir"
        return 0
    fi
    branch=$(as_user git -C "$dir" rev-parse --abbrev-ref HEAD)
    if ! git_clean "$dir"; then
        warn "$dir has uncommitted changes; leaving it on $branch"
    elif [ "$branch" != "$AIRFIELD_RECIPES_REF" ]; then
        # It's a download cache, so starting over is the simple way to switch.
        info "on $branch"
        run rm -rf "$dir"
        run_as_user git clone -b "$AIRFIELD_RECIPES_REF" "$AIRFIELD_RECIPES_REPO" "$dir"
    elif [ "$UPDATE" = 1 ]; then
        # Fast-forwards the recipes, and refreshes the table airfield uses to
        # translate dependency names that have no recipe (it never refreshes
        # that table on its own).
        if ! run_as_user airfield package dependencies pull; then
            # A rewritten branch can't fast-forward. It's only a download
            # cache, so start it over.
            warn "couldn't fast-forward $dir; downloading it again"
            run rm -rf "$dir"
            run_as_user git clone -b "$AIRFIELD_RECIPES_REF" "$AIRFIELD_RECIPES_REPO" "$dir"
        fi
    else
        ok "on $branch ($(as_user git -C "$dir" log -1 --format=%h))"
    fi
}

airfield_completion() {
    step "Tab-completion for airfield"
    if grep -qs 'bash_completions/airfield.sh\|_AIRFIELD_COMPLETE' "$TARGET_HOME/.bashrc"; then
        ok "set up in ~/.bashrc"
    else
        run_as_user airfield system install-completion bash
    fi
}

airfield_doctor() {
    step "airfield doctor"
    # airfield's own check of Docker, git, tmux, the GPU and shell completion.
    if [ "$CHECK_ONLY" = 1 ] && ! as_user sh -c 'command -v airfield' >/dev/null; then
        info "would run once airfield is installed"
        return 0
    fi
    if as_user airfield doctor; then
        ok "all checks pass"
    else
        warn "airfield doctor found a problem (above); later stages may fail because of it"
    fi
}

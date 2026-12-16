# Helpers shared by bootstrap.sh and the stage scripts. Sourced, not run.
#
# Every step in the stages follows the same pattern:
#
#   1. CHECK: a read-only command that shows whether the step is already done.
#   2. ACT:   only if it isn't, the command(s) that do it, wrapped in `run`,
#             `run_as_user` or `write_file`.
#
# That's what makes the whole setup safe to re-run, and it's all --check mode
# needs: the checks still run, but every ACT is printed instead of executed.

CHECK_ONLY=${CHECK_ONLY:-0}
CURRENT_STEP=""
CHANGED_STEPS=()     # steps that changed something (or would, with --check)
REBOOT_REASONS=()
TODO=()              # things a person has to do by hand, printed at the end
REMINDERS=()         # per-car things only a person can check, printed at the end

section() { printf '\n\033[1m=== %s\033[0m\n' "$*"; }
step()    { CURRENT_STEP="$*"; printf '\n\033[1m-- %s\033[0m\n' "$*"; }
ok()      { printf '   ok: %s\n' "$*"; }
info()    { printf '   %s\n' "$*"; }
warn()    { printf '   \033[33mWARN: %s\033[0m\n' "$*" >&2; }
die()     { printf '\n\033[31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }
todo()    { TODO+=("$*"); }
remind()  { REMINDERS+=("$*"); }
needs_reboot() { REBOOT_REASONS+=("$*"); }

_mark_changed() {
    local s
    for s in "${CHANGED_STEPS[@]}"; do [ "$s" = "$CURRENT_STEP" ] && return 0; done
    CHANGED_STEPS+=("$CURRENT_STEP")
}

# run CMD...: run a command as root (bootstrap.sh already is root). With --check,
# print it instead.
run() {
    _mark_changed
    if [ "$CHECK_ONLY" = 1 ]; then
        printf '   would run: %s\n' "$*"
        return 0
    fi
    printf '   + %s\n' "$*"
    "$@"
}

# as_user CMD...: run a command as the car's login user, from their home folder,
# with ~/.local/bin (pipx, airfield) on the PATH. Runs even with --check, so use
# it only for read-only checks; changes go through run_as_user.
#
# sudo re-reads /etc/group, so a group added earlier in this same run (docker)
# already applies here, with no logout needed.
#
# PYTHONUNBUFFERED: airfield is written in Python, which holds back its own
# messages while the output goes into the log's pipe. They'd come out after
# the docker and colcon output they introduce, and a failed build would look
# like it printed nothing.
as_user() {
    if [ "$(id -u)" != 0 ] && [ "$(id -un)" = "$TARGET_USER" ]; then
        env -C "$TARGET_HOME" HOME="$TARGET_HOME" \
            PATH="$TARGET_HOME/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
            PYTHONUNBUFFERED=1 \
            "$@"
        return
    fi
    sudo -u "$TARGET_USER" -H -- env -C "$TARGET_HOME" \
        PATH="$TARGET_HOME/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
        PYTHONUNBUFFERED=1 \
        "$@"
}

run_as_user() {
    _mark_changed
    if [ "$CHECK_ONLY" = 1 ]; then
        printf '   would run (as %s): %s\n' "$TARGET_USER" "$*"
        return 0
    fi
    printf '   + (as %s) %s\n' "$TARGET_USER" "$*"
    as_user "$@"
}

# write_file PATH MODE [OWNER:GROUP] < CONTENT
# Writes stdin to PATH, but only if the content differs. The first time it
# replaces an existing file, it keeps the original as PATH.bak. Sets WROTE=1
# when the file changed (or would, with --check), so callers can restart a
# service only when needed.
write_file() {
    local path=$1 mode=$2 owner=${3:-root:root} tmp
    tmp=$(mktemp)
    cat >"$tmp"
    WROTE=0
    if [ -f "$path" ] && cmp -s "$tmp" "$path"; then
        rm -f "$tmp"
        ok "$path is up to date"
        return 0
    fi
    WROTE=1
    _mark_changed
    if [ "$CHECK_ONLY" = 1 ]; then
        rm -f "$tmp"
        if [ -f "$path" ]; then info "would update $path"; else info "would create $path"; fi
        return 0
    fi
    local install_opts=(-m "$mode")
    if [ "$(id -u)" != 0 ]; then
        local target_owner=${owner%%:*}
        [ "$target_owner" = "$(id -un)" ] || die "Writing $path as $owner requires sudo"
        mkdir -p "$(dirname "$path")"
    else
        install_opts+=(-o "${owner%%:*}" -g "${owner##*:}")
        if [ "$owner" = root:root ]; then
            mkdir -p "$(dirname "$path")"
        else
            sudo -u "${owner%%:*}" mkdir -p "$(dirname "$path")"
        fi
    fi
    if [ -f "$path" ] && [ ! -e "$path.bak" ]; then
        cp -a "$path" "$path.bak"
    fi
    install "${install_opts[@]}" "$tmp" "$path"
    rm -f "$tmp"
    info "wrote $path"
}

# write_config PATH MODE [OWNER:GROUP] < CONTENT
# Like write_file, but a file that differs only in comments and blank lines
# counts as up to date. Older versions of this script (or a person) wrote some
# of these files with other comments, and rewriting them would restart
# services for nothing.
write_config() {
    local content
    content=$(cat)
    if [ -f "$1" ] && [ "$(_strip_comments <"$1")" = "$(_strip_comments <<<"$content")" ]; then
        WROTE=0
        ok "$1 is up to date"
        return 0
    fi
    write_file "$@" <<<"$content"
}
_strip_comments() { sed -e 's/[[:space:]]*#.*//' -e 's/[[:space:]]*$//' -e '/^$/d'; }

# add_to_group GROUP: add the car's user to GROUP.
add_to_group() {
    local group=$1
    if ! getent group "$group" >/dev/null; then
        warn "group $group doesn't exist on this system; skipping"
        return 0
    fi
    if [[ " $(id -nG "$TARGET_USER") " == *" $group "* ]]; then
        ok "$TARGET_USER is in $group"
    else
        run usermod -aG "$group" "$TARGET_USER"
        needs_reboot "$TARGET_USER was added to the $group group (applies to new logins)"
    fi
}

# is_installed PKG: true if the apt package is installed.
is_installed() {
    [[ "$(dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null)" == ii* ]]
}

# git_clean DIR: true if the repo in DIR has no uncommitted changes.
git_clean() {
    [ -z "$(as_user git -C "$1" status --porcelain --untracked-files=no)" ]
}

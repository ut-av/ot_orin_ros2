#!/bin/bash
# Check whether ~/roboracer_ws and its package repos have upstream commits
# waiting to be pulled on GitHub.
#
# Modes:
#   --refresh   Query GitHub in parallel and update ~/.cache/utav-update-status
#   --conky     Print a concise status block for the Conky desktop widget
#   --bash      Print upstream status (and update command) on shell startup

set -u

WS_DIR="${ROBORACER_WS_DIR:-$HOME/roboracer_ws}"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}"
CACHE_FILE="$CACHE_DIR/utav-update-status"
LOCK_FILE="$CACHE_DIR/utav-update-status.lock"
MAX_AGE="${UTAV_UPDATE_CACHE_TTL:-300}"
UPDATE_CMD="sudo ~/ot_orin_ros2/scripts/bootstrap.sh --update"

MODE=""
case "${1:-}" in
    --bash|--conky|--refresh) MODE=${1#--} ;;
    *)
        echo "Usage: $0 {--bash|--conky|--refresh}" >&2
        exit 1
        ;;
esac

[ -d "$WS_DIR/.git" ] || exit 0

_github_https_url() {
    local url=$1
    case "$url" in
        git@github.com:*)       printf 'https://github.com/%s\n' "${url#git@github.com:}" ;;
        ssh://git@github.com/*) printf 'https://github.com/%s\n' "${url#ssh://git@github.com/}" ;;
        *)                      printf '%s\n' "$url" ;;
    esac
}

_refresh_cache() {
    local timeout_sec=${1:-3}
    mkdir -p "$CACHE_DIR" || return 0
    if command -v flock >/dev/null 2>&1; then
        exec 9>"$LOCK_FILE"
        flock -n 9 || return 0
    fi

    local tmpdir
    tmpdir=$(mktemp -d) || return 0

    local dirs=("$WS_DIR")
    local names=("roboracer_ws")
    local d
    for d in "$WS_DIR"/packages/*; do
        [ -e "$d/.git" ] || continue
        dirs+=("$d")
        names+=("${d##*/}")
    done

    local i
    for ((i = 0; i < ${#dirs[@]}; i++)); do
        (
            local dir=${dirs[$i]} name=${names[$i]}
            local upstream remote branch url out tip
            upstream=$(git -C "$dir" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)
            [ -n "$upstream" ] || exit 0
            remote=${upstream%%/*}
            branch=${upstream#*/}
            url=$(git -C "$dir" remote get-url "$remote" 2>/dev/null || true)
            [ -n "$url" ] || exit 0
            url=$(_github_https_url "$url")

            out=$(GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes" \
                timeout "$timeout_sec" git -C "$dir" ls-remote "$url" "refs/heads/$branch" 2>/dev/null || true)
            tip=$(printf '%s\n' "$out" | head -n 1 | cut -f1)
            if [ -n "$tip" ]; then
                printf 'ENTRY|%s|%s|%s\n' "$name" "$dir" "$tip" >"$tmpdir/$i"
            else
                printf 'FAIL|%s\n' "$name" >"$tmpdir/$i"
            fi
        ) &
    done
    wait

    local reached=0 unreachable=0 line
    local entries=()
    for ((i = 0; i < ${#dirs[@]}; i++)); do
        [ -f "$tmpdir/$i" ] || continue
        line=$(<"$tmpdir/$i")
        case "$line" in
            ENTRY\|*)
                entries+=("$line")
                reached=$((reached + 1))
                ;;
            FAIL\|*)
                unreachable=$((unreachable + 1))
                ;;
        esac
    done
    rm -rf "$tmpdir"

    local now tmpfile
    now=$(date +%s)
    tmpfile=$(mktemp "$CACHE_DIR/.utav-update-status.XXXXXX") || return 0
    {
        printf 'CHECKED_AT=%s\n' "$now"
        printf 'REACHED=%s\n' "$reached"
        printf 'UNREACHABLE=%s\n' "$unreachable"
        if [ ${#entries[@]} -gt 0 ]; then
            printf '%s\n' "${entries[@]}"
        fi
    } >"$tmpfile" && mv -f "$tmpfile" "$CACHE_FILE" || rm -f "$tmpfile"
}

_cache_checked_at=0
_cache_reached=0
_cache_unreachable=0
OUTDATED=()

_read_cache_meta() {
    _cache_checked_at=0
    _cache_reached=0
    _cache_unreachable=0
    [ -f "$CACHE_FILE" ] || return 1
    local line
    while IFS= read -r line; do
        case "$line" in
            CHECKED_AT=*)  _cache_checked_at=${line#CHECKED_AT=} ;;
            REACHED=*)     _cache_reached=${line#REACHED=} ;;
            UNREACHABLE=*) _cache_unreachable=${line#UNREACHABLE=} ;;
        esac
    done <"$CACHE_FILE"
    case "$_cache_checked_at" in
        ''|*[!0-9]*) _cache_checked_at=0 ;;
    esac
    return 0
}

_cache_is_stale() {
    _read_cache_meta || return 0
    local now age
    now=$(date +%s)
    age=$((now - _cache_checked_at))
    [ "$age" -lt 0 ] || [ "$age" -ge "$MAX_AGE" ]
}

_evaluate_cache() {
    OUTDATED=()
    [ -f "$CACHE_FILE" ] || return 1
    local line kind name dir tip head
    while IFS='|' read -r kind name dir tip; do
        [ "$kind" = "ENTRY" ] || continue
        [ -e "$dir/.git" ] || continue
        [ -n "$tip" ] || continue
        head=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
        [ -n "$head" ] || continue
        if [ "$tip" != "$head" ] && ! git -C "$dir" merge-base --is-ancestor "$tip" HEAD 2>/dev/null; then
            OUTDATED+=("$name")
        fi
    done <"$CACHE_FILE"
}

_join_outdated() {
    local joined
    printf -v joined '%s, ' "${OUTDATED[@]}"
    printf '%s' "${joined%, }"
}

case "$MODE" in
    refresh)
        _refresh_cache 4
        ;;
    conky)
        if _cache_is_stale; then
            (nohup "$0" --refresh </dev/null >/dev/null 2>&1 &)
        fi
        if ! _read_cache_meta; then
            printf '${color grey}Updates: ${color white}checking...\n'
            exit 0
        fi
        _evaluate_cache
        count=${#OUTDATED[@]}
        if [ "$count" -gt 0 ]; then
            repos=$(_join_outdated)
            if [ ${#repos} -gt 42 ]; then
                repos="${repos:0:39}..."
            fi
            label="repos"
            [ "$count" -eq 1 ] && label="repo"
            printf '${color grey}Updates: ${color yellow}%d %s behind (pull)\n' "$count" "$label"
            printf '${font Ubuntu Mono:size=13}${color orange}  %s${font}\n' "$repos"
        elif [ "$_cache_reached" -eq 0 ] && [ "$_cache_unreachable" -gt 0 ]; then
            printf '${color grey}Updates: ${color white}offline\n'
        else
            printf '${color grey}Updates: ${color green}up to date\n'
        fi
        ;;
    bash)
        if _cache_is_stale; then
            _refresh_cache 2
        fi
        _read_cache_meta || exit 0
        _evaluate_cache
        count=${#OUTDATED[@]}
        c_yellow="" c_green="" c_dim="" c_bold="" c_reset=""
        if [ -t 1 ]; then
            c_yellow='\033[33m'
            c_green='\033[32m'
            c_dim='\033[2m'
            c_bold='\033[1m'
            c_reset='\033[0m'
        fi
        if [ "$count" -gt 0 ]; then
            repos=$(_join_outdated)
            printf "${c_yellow}${c_bold}[UT-AV] Upstream changes available (pull needed):${c_reset} %s\n" "$repos"
            printf "        Update workspace and all repos:\n"
            printf "          ${c_bold}%s${c_reset}\n" "$UPDATE_CMD"
        elif [ "$_cache_reached" -eq 0 ] && [ "$_cache_unreachable" -gt 0 ]; then
            printf "${c_dim}[UT-AV] Workspace updates: offline (could not reach GitHub)${c_reset}\n"
        else
            printf "${c_green}[UT-AV] Workspace and all repos are up to date.${c_reset}\n"
        fi
        ;;
esac

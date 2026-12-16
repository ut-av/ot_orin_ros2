#!/bin/bash
# Check whether ~/roboracer_ws, its package repos, and Airfield have upstream
# updates waiting on GitHub.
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
UPDATE_CMD="~/ot_orin_ros2/scripts/bootstrap.sh --only airfield,workspace,build --update"
AIRFIELD_UPDATE_CMD="airfield system update"

MODE=""
case "${1:-}" in
    --bash|--conky|--refresh) MODE=${1#--} ;;
    *)
        echo "Usage: $0 {--bash|--conky|--refresh}" >&2
        exit 1
        ;;
esac

_github_https_url() {
    local url=$1
    case "$url" in
        git@github.com:*)       printf 'https://github.com/%s\n' "${url#git@github.com:}" ;;
        ssh://git@github.com/*) printf 'https://github.com/%s\n' "${url#ssh://git@github.com/}" ;;
        *)                      printf '%s\n' "$url" ;;
    esac
}

_airfield_repo_url() {
    local repo="${AIRFIELD_REPO:-https://github.com/airfield/airfield.git}"
    case "$repo" in
        *://*|git@*) _github_https_url "$repo" ;;
        */*)         printf 'https://github.com/%s.git\n' "$repo" ;;
        *)           printf 'https://github.com/airfield/airfield.git\n' ;;
    esac
}

_installed_airfield_version() {
    local bin shebang interp ver=""
    bin=$(command -v airfield 2>/dev/null || true)
    if [ -z "$bin" ] && [ -x "$HOME/.local/bin/airfield" ]; then
        bin="$HOME/.local/bin/airfield"
    fi
    [ -n "$bin" ] || return 1

    shebang=$(head -n 1 "$bin" 2>/dev/null || true)
    case "$shebang" in
        \#!*)
            interp=${shebang#\#!}
            interp=${interp#"${interp%%[![:space:]]*}"}
            # shellcheck disable=SC2086
            ver=$($interp -c 'import airfield; print(airfield.__version__)' 2>/dev/null || true)
            ;;
    esac
    [ -n "$ver" ] || return 1
    printf '%s\n' "$ver"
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

    local dirs=()
    local names=()
    local d
    if [ -d "$WS_DIR/.git" ]; then
        dirs+=("$WS_DIR")
        names+=("roboracer_ws")
        for d in "$WS_DIR"/packages/*; do
            [ -e "$d/.git" ] || continue
            dirs+=("$d")
            names+=("${d##*/}")
        done
    fi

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

    local airfield_idx=${#dirs[@]}
    (
        local af_url out latest_tag
        af_url=$(_airfield_repo_url)
        out=$(GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes" \
            timeout "$timeout_sec" git ls-remote --tags "$af_url" 'refs/tags/v*' 'refs/tags/V*' 2>/dev/null || true)
        latest_tag=$(printf '%s\n' "$out" \
            | sed -E -n 's|.*refs/tags/([vV][0-9]+\.[0-9]+\.[0-9]+)$|\1|p' \
            | awk '{v=$0; sub(/^[vV]/,"",v); print v "\t" $0}' \
            | sort -V -k1,1 \
            | tail -n 1 \
            | cut -f2)
        if [ -n "$latest_tag" ]; then
            printf 'AIRFIELD|%s\n' "$latest_tag" >"$tmpdir/$airfield_idx"
        else
            printf 'FAIL|airfield\n' >"$tmpdir/$airfield_idx"
        fi
    ) &
    wait

    local reached=0 unreachable=0 line airfield_latest=""
    local entries=()
    for ((i = 0; i <= airfield_idx; i++)); do
        [ -f "$tmpdir/$i" ] || continue
        line=$(<"$tmpdir/$i")
        case "$line" in
            ENTRY\|*)
                entries+=("$line")
                reached=$((reached + 1))
                ;;
            AIRFIELD\|*)
                airfield_latest=${line#AIRFIELD|}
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
        if [ -n "$airfield_latest" ]; then
            printf 'AIRFIELD_LATEST=%s\n' "$airfield_latest"
        fi
        if [ ${#entries[@]} -gt 0 ]; then
            printf '%s\n' "${entries[@]}"
        fi
    } >"$tmpfile" && mv -f "$tmpfile" "$CACHE_FILE" || rm -f "$tmpfile"
}

_cache_checked_at=0
_cache_reached=0
_cache_unreachable=0
_cache_airfield_latest=""
_airfield_cur=""
_airfield_latest=""
AIRFIELD_OUTDATED=0
OUTDATED=()

_read_cache_meta() {
    _cache_checked_at=0
    _cache_reached=0
    _cache_unreachable=0
    _cache_airfield_latest=""
    [ -f "$CACHE_FILE" ] || return 1
    local line
    while IFS= read -r line; do
        case "$line" in
            CHECKED_AT=*)      _cache_checked_at=${line#CHECKED_AT=} ;;
            REACHED=*)         _cache_reached=${line#REACHED=} ;;
            UNREACHABLE=*)     _cache_unreachable=${line#UNREACHABLE=} ;;
            AIRFIELD_LATEST=*) _cache_airfield_latest=${line#AIRFIELD_LATEST=} ;;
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
    AIRFIELD_OUTDATED=0
    _airfield_cur=$(_installed_airfield_version || true)
    _airfield_latest=""
    [ -f "$CACHE_FILE" ] || return 1

    if [ -n "$_airfield_cur" ] && [ -n "$_cache_airfield_latest" ]; then
        local cur_v lat_v highest
        cur_v=${_airfield_cur#[vV]}
        lat_v=${_cache_airfield_latest#[vV]}
        if [ "$cur_v" != "$lat_v" ]; then
            highest=$(printf '%s\n%s\n' "$cur_v" "$lat_v" | sort -V | tail -n 1)
            if [ "$highest" = "$lat_v" ]; then
                AIRFIELD_OUTDATED=1
                _airfield_latest=$_cache_airfield_latest
            fi
        fi
    fi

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

_join_items() {
    local joined
    printf -v joined '%s, ' "$@"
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
        if [ "$count" -eq 0 ] && [ "$AIRFIELD_OUTDATED" -eq 1 ]; then
            printf '${color grey}Updates: ${color yellow}airfield behind\n'
            printf '${font Ubuntu Mono:size=13}${color orange}  %s -> %s${font}\n' "$_airfield_cur" "$_airfield_latest"
        elif [ "$count" -gt 0 ]; then
            items=(${OUTDATED[@]+"${OUTDATED[@]}"})
            if [ "$AIRFIELD_OUTDATED" -eq 1 ]; then
                items+=("airfield")
            fi
            total=${#items[@]}
            repos=$(_join_items "${items[@]}")
            if [ ${#repos} -gt 42 ]; then
                repos="${repos:0:39}..."
            fi
            label="repos"
            [ "$total" -eq 1 ] && label="repo"
            printf '${color grey}Updates: ${color yellow}%d %s behind (pull)\n' "$total" "$label"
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
        if [ "$count" -gt 0 ] || [ "$AIRFIELD_OUTDATED" -eq 1 ]; then
            if [ "$count" -gt 0 ]; then
                repos=$(_join_items ${OUTDATED[@]+"${OUTDATED[@]}"})
                printf "${c_yellow}${c_bold}[UT-AV] Upstream changes available (pull needed):${c_reset} %s\n" "$repos"
                printf "        Update workspace and all repos:\n"
                printf "          ${c_bold}%s${c_reset}\n" "$UPDATE_CMD"
            fi
            if [ "$AIRFIELD_OUTDATED" -eq 1 ]; then
                printf "${c_yellow}${c_bold}[UT-AV] Airfield update available:${c_reset} %s -> %s\n" "$_airfield_cur" "$_airfield_latest"
                printf "        Update Airfield:\n"
                printf "          ${c_bold}%s${c_reset}\n" "$AIRFIELD_UPDATE_CMD"
            fi
        elif [ "$_cache_reached" -eq 0 ] && [ "$_cache_unreachable" -gt 0 ]; then
            printf "${c_dim}[UT-AV] Workspace updates: offline (could not reach GitHub)${c_reset}\n"
        elif [ -n "$_airfield_cur" ]; then
            printf "${c_green}[UT-AV] Workspace, repos, and Airfield (%s) are up to date.${c_reset}\n" "$_airfield_cur"
        else
            printf "${c_green}[UT-AV] Workspace and all repos are up to date.${c_reset}\n"
        fi
        ;;
esac

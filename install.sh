#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: bash install.sh [--system | --user] [VERSION]

  --system  Install to /usr/bin/opaste (default), using sudo when needed
  --user    Install to ~/.local/bin/opaste
  VERSION   Install a specific release, for example v0.1.0 or v0.1.0-beta.1
            Omit VERSION to install the latest stable release

Without --system or --user, an interactive terminal asks where to install.
Private releases require GitHub CLI access. Sign in with gh auth login.
EOF
}

fail() {
    printf 'opaste installer: %s\n' "$*" >&2
    exit 1
}

ask_yes() {
    local answer
    while true; do
        printf '%s [Y/n] ' "$1" >&3
        IFS= read -r answer <&3 || return 1
        case "${answer,,}" in
            ''|y|yes) return 0 ;;
            n|no) return 1 ;;
        esac
    done
}

scope=
version=
while (($#)); do
    case "$1" in
        --user) scope=user ;;
        --system) scope=system ;;
        -h|--help) usage; exit 0 ;;
        -*) fail "unknown option $1 (see --help)" ;;
        *)
            [[ -z "$version" && -n "$1" ]] || fail 'specify one release version'
            version=$1
            ;;
    esac
    shift
done

[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] ||
    fail 'released binaries currently support Linux x86-64'

desktop=${XDG_CURRENT_DESKTOP:-${XDG_SESSION_DESKTOP:-${DESKTOP_SESSION:-}}}
gnome=false
case ":${desktop,,}:" in
    *:gnome:*|*:gnome-*:*) gnome=true ;;
esac
if [[ ${XDG_SESSION_TYPE:-} == x11 ]]; then
    fail 'opaste requires a Wayland session'
fi

archive=opaste-linux-amd64.tar.gz
repository=Naz-Ovh/opaste
release_base="https://github.com/$repository/releases"
tag=()
release_path=latest/download
if [[ -n "$version" ]]; then
    # Match the GitHub release workflow's v-prefixed SemVer tags.
    number='(0|[1-9][0-9]*)'
    prerelease_id="($number|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"
    build_id='[0-9A-Za-z-]+'
    semver="^v?$number\.$number\.$number(-$prerelease_id(\.$prerelease_id)*)?(\+$build_id(\.$build_id)*)?$"
    LC_ALL=C
    [[ "$version" =~ $semver ]] || fail "invalid release version $version (see --help)"
    tag=("v${version#v}")
    release_path="download/${tag[0]}"
fi

interactive=false
if { exec 3<>/dev/tty; } 2>/dev/null; then
    interactive=true
fi
if [[ -z "$scope" ]]; then
    scope=system
    if [[ "$interactive" == true ]] &&
        ! ask_yes 'Install to /usr/bin/opaste? Choose n for ~/.local/bin/opaste.'; then
        scope=user
    fi
fi

privilege=()
if [[ "$scope" == system ]]; then
    destination=/usr/bin/opaste
    if ((EUID != 0)); then
        privilege=(sudo --)
    elif [[ "$gnome" == true || -n ${SUDO_USER:-} ]]; then
        fail 'run the installer as your desktop user with --system to configure GNOME'
    fi
else
    ((EUID != 0)) || fail 'run --user as your desktop user'
    destination="${HOME:?HOME is unset}/.local/bin/opaste"
fi

temp_dir=$(mktemp -d)
trap 'rm -rf -- "$temp_dir"' EXIT
printf 'Downloading opaste %s from GitHub.\n' "${version:-latest stable}"
if command -v gh >/dev/null && gh auth status --hostname github.com >/dev/null 2>&1; then
    GH_PROMPT_DISABLED=1 gh release download "${tag[@]}" --repo "$repository" \
        --pattern "$archive" --output "$temp_dir/$archive" ||
        fail 'could not download the archive. Check that the release and asset exist'
else
    curl --fail --silent --show-error --location --retry 3 --proto '=https' --proto-redir '=https' \
        --output "$temp_dir/$archive" "$release_base/$release_path/$archive" ||
        fail 'could not download the archive. For a private repo, sign in with gh auth login'
fi
tar -xOzf "$temp_dir/$archive" -- opaste > "$temp_dir/opaste" ||
    fail 'could not extract opaste from the release archive'
[[ -s "$temp_dir/opaste" ]] || fail 'the extracted binary is empty'

# Stage beside the destination so replacement is atomic, even across filesystems.
"${privilege[@]}" bash -e -c '
    source_file=$1
    destination=$2
    directory=${destination%/*}
    mkdir -p -- "$directory"
    staged=$(mktemp -- "$directory/.opaste.XXXXXXXX")
    trap '\''rm -f -- "$staged"'\'' EXIT
    install -m 0755 -- "$source_file" "$staged"
    mv -fT -- "$staged" "$destination"
' bash "$temp_dir/opaste" "$destination"
printf 'Installed opaste to %s\n' "$destination"

if [[ "$gnome" != true ]]; then
    printf 'Automatic desktop setup is available on GNOME Wayland.\n'
    exit 0
fi

"$destination" gnome setup
printf 'Log out and back in to load the GNOME clipboard extension.\n'
if [[ "$interactive" == true ]] && command -v gnome-session-quit >/dev/null &&
    ask_yes 'Log out now?'; then
    gnome-session-quit --logout --no-prompt
fi

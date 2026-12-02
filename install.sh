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

# Emoji and box-drawing characters need a UTF-8 terminal; others get plain ASCII.
charset=${LC_ALL:-${LC_CTYPE:-${LANG:-}}}
utf8=false
if [[ ${charset,,} == *utf-8* || ${charset,,} == *utf8* ]]; then
    utf8=true
fi

# Prints one status line, led by its emoji on UTF-8 terminals.
say() {
    if [[ "$utf8" == true ]]; then
        printf '%s %s\n' "$1" "$2"
    else
        printf '%s\n' "$2"
    fi
}

fail() {
    say ❌ "opaste installer: $*" >&2
    exit 1
}

# Prints one boxed row; an emoji is one character but two columns wide, so it is padded apart from the text.
banner_row() {
    local side=$1 width=$2 emoji=$3 text=$4
    if [[ "$utf8" == true ]]; then
        printf '%s  %s %-*s%s\n' "$side" "$emoji" $((width - 5)) "$text" "$side"
    else
        printf '%s  %-*s%s\n' "$side" $((width - 2)) "$text" "$side"
    fi
}

# Prints the 4-line title box, in amber when the terminal shows color.
banner() {
    local width=44 top bottom side color= reset=
    if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
        color=$'\e[38;5;178m' reset=$'\e[0m'
    fi
    if [[ "$utf8" == true ]]; then
        top="╭$(printf '─%.0s' $(seq "$width"))╮" bottom="╰$(printf '─%.0s' $(seq "$width"))╯" side=│
    else
        top="+$(printf -- '-%.0s' $(seq "$width"))+" bottom=$top side='|'
    fi
    printf '%s%s\n' "$color" "$top"
    banner_row "$side" "$width" 📋 "$1"
    banner_row "$side" "$width" ⚡ "$2"
    printf '%s%s\n' "$bottom" "$reset"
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
curl_flags=(--fail --location --retry 3 --proto '=https' --proto-redir '=https')
# The GitHub CLI is the fallback for private releases, which plain HTTPS cannot reach.
gh_ready() {
    command -v gh >/dev/null && gh auth status --hostname github.com >/dev/null 2>&1
}
# Match the GitHub release workflow's v-prefixed SemVer tags.
number='(0|[1-9][0-9]*)'
prerelease_id="($number|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"
build_id='[0-9A-Za-z-]+'
semver="^v?$number\.$number\.$number(-$prerelease_id(\.$prerelease_id)*)?(\+$build_id(\.$build_id)*)?$"
# Checks a version against the tag pattern with byte ranges, whatever the user's locale.
is_release_version() {
    local LC_ALL=C
    [[ $1 =~ $semver ]]
}
if [[ -n "$version" ]]; then
    is_release_version "$version" || fail "invalid release version $version (see --help)"
    tag="v${version#v}"
else
    # Resolve the latest stable tag first, so the banner names it and the download cannot drift.
    latest=$(curl "${curl_flags[@]}" --silent --output /dev/null --write-out '%{url_effective}' \
        "$release_base/latest") || latest=
    tag=${latest##*/}
    if ! is_release_version "$tag" && gh_ready; then
        tag=$(GH_PROMPT_DISABLED=1 gh release view --repo "$repository" --json tagName --jq .tagName) || tag=
    fi
    is_release_version "$tag" ||
        fail 'could not find the latest release. For a private repo, sign in with gh auth login'
fi

# Public releases download over HTTPS with a progress bar; private ones need the GitHub CLI.
asset_url="$release_base/download/$tag/$archive"
if curl "${curl_flags[@]}" --silent --head --output /dev/null "$asset_url"; then
    source=curl
elif gh_ready; then
    source=gh
else
    fail "could not find opaste $tag on GitHub. For a private repo, sign in with gh auth login"
fi

banner "opaste $tag" 'Clipboard manager for Wayland'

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
say 📦 "Downloading opaste $tag from GitHub..."
if [[ "$source" == curl ]]; then
    progress=(--silent)
    if [[ -t 2 ]]; then
        progress=(--progress-bar)
    fi
    curl "${curl_flags[@]}" "${progress[@]}" --show-error --output "$temp_dir/$archive" "$asset_url" ||
        fail 'could not download the archive'
else
    GH_PROMPT_DISABLED=1 gh release download "$tag" --repo "$repository" \
        --pattern "$archive" --output "$temp_dir/$archive" ||
        fail 'could not download the archive. Check that the release and asset exist'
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
say ✅ "Installed opaste $tag to $destination"

if [[ "$gnome" != true ]]; then
    say 💡 'Automatic desktop setup is available on GNOME Wayland.'
    exit 0
fi

say 🧩 'Setting up GNOME...'
"$destination" gnome setup
say 🎉 'Press Super+V to open opaste.'
say 🔄 'Log out and back in to load the GNOME clipboard extension.'
if [[ "$interactive" == true ]] && command -v gnome-session-quit >/dev/null &&
    ask_yes 'Log out now?'; then
    gnome-session-quit --logout --no-prompt
fi

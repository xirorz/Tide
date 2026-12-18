# Background repair has no root privileges. Stage missing build tools from
# pacman's configured repositories in this build's temporary directory.
stage_build_tools() {
    local dest=$1 name hash url signature archive
    shift
    mkdir -p "$dest"
    pacman -Sp --needed --print-format '%n %h %l %g' "$@" > "$dest/packages"
    while read -r name hash url signature; do
        [[ $hash =~ ^[0-9a-f]{64}$ && -n $signature ]] || return 1
        echo "Preparing $name for this build"
        archive="$dest/package"
        curl --fail --silent --show-error --location --proto '=https' \
            --connect-timeout 15 --max-time 300 -o "$archive" "$url"
        printf '%s  %s\n' "$hash" "$archive" | sha256sum --check --status
        printf '%s' "$signature" | base64 -d > "$archive.sig"
        pacman-key --verify "$archive.sig" "$archive"
        bsdtar -xf "$archive" -C "$dest" usr
    done < "$dest/packages"
}

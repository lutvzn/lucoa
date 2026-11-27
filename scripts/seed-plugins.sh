#!/bin/sh
# Places the image's Hermes plugins and skills in the Hermes home. Run by
# entrypoint.sh on each "serve" start, before Hermes starts. It never fails the
# start: problems are printed and skipped.
#
# Today that is:
#   - rtk's own Hermes plugin, rtk-rewrite (generated at build time by
#     `rtk init --agent hermes`), into $HERMES_HOME/plugins. It is never enabled
#     here: Hermes plugins are opt-in, so the owner turns it on with
#     `hermes plugins enable rtk-rewrite`.
#   - lucoa's capmonster plugin (plugins/capmonster in the repository): the
#     browser_solve_captcha tool, which solves captchas on the Camofox page
#     with the owner's CapMonster Cloud account. Also off until
#     `hermes plugins enable capmonster`; the key is set with
#     `hermes capmonster setup`.
#   - PhoneDriver's agent instructions (`phonedriver skill`) as the Hermes skill
#     $HERMES_HOME/skills/phonedriver. Its tools come from the phonedriver MCP
#     server, which the owner adds (docs/hermes.md#phone-control-phonedriver).
# Each is copied when missing, and replaced by a newer image's copy only while
# it is unedited (a checksum of the copy it placed is kept in
# $XDG_STATE_HOME/lucoa). Delete one to keep it out; it is not copied again
# while its checksum file remains.
set -u
umask 077

warn() { printf 'lucoa: plugins: %s\n' "$1" >&2; }

# Checksum of a plugin directory's files, ignoring Python's bytecode caches.
tree_sum() {
    (
        cd "$1" || exit 1
        find . -type f ! -path '*/__pycache__/*' ! -name '*.pyc' | LC_ALL=C sort | while IFS= read -r file; do
            printf '%s  %s\n' "$(sha256sum <"$file" | cut -d' ' -f1)" "$file"
        done
    ) | sha256sum | cut -d' ' -f1
}

# seed plugins|skills NAME
seed() {
    kind=$1
    name=$2
    source=/opt/lucoa/$kind/$name
    target=$HERMES_HOME/$kind/$name
    state=${XDG_STATE_HOME:-$HOME/.local/state}/lucoa
    case $kind in
        plugins) stamp=$state/$name.sha256 ;;
        *) stamp=$state/$kind-$name.sha256 ;;
    esac

    [ -d "$source" ] || { warn "$name is missing from the image"; return 0; }
    image_sum=$(tree_sum "$source") || return 1
    stamped=
    [ -f "$stamp" ] && stamped=$(cat "$stamp")

    if [ -e "$target" ]; then
        current=$(tree_sum "$target") || return 1
        [ "$current" = "$image_sum" ] && return 0
        [ "$current" = "$stamped" ] || return 0 # Edited by the owner: leave it.
        action=updated
    else
        [ -z "$stamped" ] || return 0 # Deleted by the owner: keep it out.
        action=placed
    fi

    mkdir -p "$HERMES_HOME/$kind" "$state" || return 1
    staging=$HERMES_HOME/$kind/.$name.lucoa-tmp
    rm -rf "$staging"
    cp -R "$source" "$staging" || return 1
    rm -rf "$target"
    mv "$staging" "$target" || return 1
    printf '%s\n' "$image_sum" >"$stamp.tmp" && mv "$stamp.tmp" "$stamp" || return 1
    case $kind in
        plugins)
            printf 'lucoa: plugins: %s Hermes plugin %s (off until the owner runs: hermes plugins enable %s)\n' \
                "$action" "$target" "$name" >&2 ;;
        *) printf 'lucoa: plugins: %s Hermes skill %s\n' "$action" "$target" >&2 ;;
    esac
}

seed plugins rtk-rewrite || warn 'rtk-rewrite not placed'
seed plugins capmonster || warn 'capmonster not placed'
seed skills phonedriver || warn 'phonedriver skill not placed'
exit 0

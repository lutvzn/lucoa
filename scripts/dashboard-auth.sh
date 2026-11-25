#!/bin/sh
# Makes sure the Hermes dashboard has a sign-in before it starts. Run by
# entrypoint.sh on each "serve" start. The dashboard listens on a non-loopback
# address, where Hermes refuses to start without an auth provider, so this
# container never serves it unauthenticated.
#
# The owner's own sign-in wins. It counts as configured when any of these is set:
#   - HERMES_DASHBOARD_BASIC_AUTH_PASSWORD or _PASSWORD_HASH,
#     HERMES_DASHBOARD_OAUTH_CLIENT_ID or HERMES_DASHBOARD_SESSION_TOKEN, in the
#     container environment or the Hermes home's .env
#   - a password or password_hash under dashboard.basic_auth in config.yaml
#     (what `hermes dashboard password` writes)
# Otherwise lucoa's own sign-in is used, created on first start:
#   - a random password for the user "lutvzn", saved for the owner in
#     $XDG_STATE_HOME/lucoa/dashboard-password (0600)
#   - its scrypt hash (made by `hermes dashboard password` in a throwaway Hermes
#     home) and a random session-signing secret, in
#     $XDG_STATE_HOME/lucoa/dashboard-auth.env (0600)
# supervise.sh passes that file to the dashboard process only, as
# HERMES_DASHBOARD_BASIC_AUTH_* variables. They are not written to config.yaml,
# which the signed-in dashboard sends to the browser (/api/config). The log
# names the password file, never the password.
set -eu
umask 077

config=$HERMES_HOME/config.yaml
dotenv=$HERMES_HOME/.env
state=${XDG_STATE_HOME:-$HOME/.local/state}/lucoa
password_file=$state/dashboard-password
auth_env=$state/dashboard-auth.env
runtime_env=$XDG_RUNTIME_DIR/dashboard-auth.env

owner_configured() {
    for name in HERMES_DASHBOARD_BASIC_AUTH_PASSWORD HERMES_DASHBOARD_BASIC_AUTH_PASSWORD_HASH \
        HERMES_DASHBOARD_OAUTH_CLIENT_ID HERMES_DASHBOARD_SESSION_TOKEN; do
        eval "value=\${$name:-}"
        [ -z "$value" ] || return 0
    done
    if [ -f "$dotenv" ] && grep -Eq '^[[:space:]]*(export[[:space:]]+)?HERMES_DASHBOARD_(BASIC_AUTH_PASSWORD(_HASH)?|OAUTH_CLIENT_ID|SESSION_TOKEN)=["'\'']?[^"'\''[:space:]]' "$dotenv"; then
        return 0
    fi
    # A non-empty password or password_hash inside dashboard: basic_auth:.
    [ -f "$config" ] && awk '
        function indent(s) { match(s, /^[ ]*/); return RLENGTH }
        /^[^ #]/ { top = $0 ~ /^dashboard:/; inside = 0; next }
        top && /^[ ]+basic_auth:/ { inside = 1; depth = indent($0); next }
        inside && /^[ ]*[^ #]/ && indent($0) <= depth { inside = 0 }
        inside && /^[ ]+(password|password_hash):[ ]*["'\'']?[^"'\'' ]/ { found = 1 }
        END { exit !found }
    ' "$config"
}

rm -f "$runtime_env"
owner_configured && exit 0

if [ ! -s "$auth_env" ]; then
    mkdir -p "$state"
    password=$(head -c 24 /dev/urandom | base64 | tr -d '/+=\n')
    secret=$(head -c 32 /dev/urandom | base64 | tr -d '\n')
    [ "${#password}" -ge 24 ] || { echo 'lucoa: could not generate a dashboard password' >&2; exit 1; }
    scratch=$(mktemp -d "$XDG_RUNTIME_DIR/hermes-hash.XXXXXX")
    trap 'rm -rf "$scratch"' EXIT HUP INT TERM
    printf '%s' "$password" | HERMES_HOME=$scratch hermes dashboard password \
        --username lutvzn --password-stdin >/dev/null
    hash=$(sed -n 's/^[[:space:]]*password_hash:[[:space:]]*["'\'']\{0,1\}\([^"'\'' ]*\).*/\1/p' "$scratch/config.yaml")
    case "$hash" in
        scrypt\$*) ;;
        *) echo 'lucoa: could not hash the dashboard password' >&2; exit 1 ;;
    esac
    case "$hash" in *"'"*) echo 'lucoa: unexpected dashboard password hash' >&2; exit 1 ;; esac
    printf '%s\n' "$password" >"$password_file.tmp"
    printf "HERMES_DASHBOARD_BASIC_AUTH_USERNAME='lutvzn'\nHERMES_DASHBOARD_BASIC_AUTH_PASSWORD_HASH='%s'\nHERMES_DASHBOARD_BASIC_AUTH_SECRET='%s'\n" \
        "$hash" "$secret" >"$auth_env.tmp"
    unset password secret hash
    mv "$password_file.tmp" "$password_file"
    mv "$auth_env.tmp" "$auth_env"
    cat >&2 <<EOF
lucoa: created the Hermes dashboard sign-in: user "lutvzn", password saved in
lucoa:   $password_file (readable only by lutvzn)
lucoa: Read it with: podman exec <container> cat $password_file
lucoa: For a new random password, delete that file and $auth_env, then restart.
EOF
fi
cp "$auth_env" "$runtime_env"

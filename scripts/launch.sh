#!/usr/bin/env bash
# secure-agent-setup launcher.
#
# Brings up a network-isolated agent container whose only egress is through a Squid
# allowlist proxy, with LLM calls reverse-proxied (and keyed) by nginx. The current
# directory is mounted at /workspace; extra dirs are opt-in via config.toml.
#
# Usage:  agent [--config PATH] [--dir EXTRA_DIR ...] [-- AGENT_ARGS...]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/toml.sh
source "$REPO_ROOT/scripts/lib/toml.sh"
# shellcheck source=lib/runtime.sh
source "$REPO_ROOT/scripts/lib/runtime.sh"
# shellcheck source=lib/llm.sh
source "$REPO_ROOT/scripts/lib/llm.sh"

die() { echo "agent: $*" >&2; exit 1; }
info() { echo "agent: $*" >&2; }

# --- args ---------------------------------------------------------------------------
CONFIG=""
CLI_EXTRA_DIRS=()
PASSTHRU=()
while [ $# -gt 0 ]; do
    case "$1" in
        --config) CONFIG="$2"; shift 2 ;;
        --dir)    CLI_EXTRA_DIRS+=("$2"); shift 2 ;;
        --)       shift; PASSTHRU=("$@"); break ;;
        *)        die "unknown arg '$1' (use --config, --dir, or -- to pass agent args)" ;;
    esac
done

# --- locate config ------------------------------------------------------------------
if [ -z "$CONFIG" ]; then
    if [ -f "$PWD/config.toml" ]; then CONFIG="$PWD/config.toml"
    elif [ -f "$REPO_ROOT/config.toml" ]; then CONFIG="$REPO_ROOT/config.toml"
    else die "no config.toml in $PWD or $REPO_ROOT (copy config.example.toml)"; fi
fi
[ -f "$CONFIG" ] || die "config not found: $CONFIG"
CONFIG_DIR="$(cd "$(dirname "$CONFIG")" && pwd)"
info "config: $CONFIG"

# --- read config --------------------------------------------------------------------
AGENT_TYPE="$(toml_get "$CONFIG" agent.type)";   : "${AGENT_TYPE:=claude-code}"
AGENT_CMD="$(toml_get "$CONFIG" agent.command)"
RUN_USER="$(toml_get "$CONFIG" runtime.user)";   : "${RUN_USER:=agent}"
ENGINE="$(detect_engine "$(toml_get "$CONFIG" runtime.engine)")" || exit 1
info "runtime: $ENGINE   agent: $AGENT_TYPE"

resolve_llm "$CONFIG" || exit 1
info "llm: $LLM_UPSTREAM_HOST (header: $LLM_AUTH_HEADER)"

# --- build effective allowlist ------------------------------------------------------
RUNDIR="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/asb.XXXXXX")"
chmod 700 "$RUNDIR"
ALLOWFILE="$RUNDIR/allowlist"
: > "$ALLOWFILE"
if toml_bool "$CONFIG" egress.allow_llm_only; then
    info "egress: LLM endpoint ONLY (allow_llm_only = true)"
else
    USER_ALLOW="$(toml_get "$CONFIG" egress.allowlist_file)"; : "${USER_ALLOW:=allowlist.txt}"
    case "$USER_ALLOW" in /*) : ;; *) USER_ALLOW="$CONFIG_DIR/$USER_ALLOW" ;; esac
    [ -f "$USER_ALLOW" ] || die "allowlist file not found: $USER_ALLOW"
    grep -vE '^\s*(#|$)' "$USER_ALLOW" >> "$ALLOWFILE" || true
    info "egress: $(grep -cvE '^\s*$' "$ALLOWFILE") allowlisted domain(s) + LLM"
fi
echo "$LLM_UPSTREAM_HOST" >> "$ALLOWFILE"   # the LLM host is always reachable

# --- render nginx config (0600; contains the injected secret) -----------------------
NGINX_CONF="$RUNDIR/nginx.conf"
tpl="$(cat "$REPO_ROOT/proxy/nginx/nginx.conf.template")"
tpl="${tpl//@@UPSTREAM@@/$LLM_UPSTREAM}"
tpl="${tpl//@@UPSTREAM_HOST@@/$LLM_UPSTREAM_HOST}"
tpl="${tpl//@@AUTH_HEADER_NAME@@/$LLM_AUTH_HEADER}"
tpl="${tpl//@@AUTH_HEADER_VALUE@@/$LLM_AUTH_VALUE}"
( umask 077; printf '%s\n' "$tpl" > "$NGINX_CONF" )

# --- names & networks ---------------------------------------------------------------
SID="asb-$$"
NET_EGRESS="$SID-egress"
NET_INTERNAL="$SID-internal"
C_SQUID="$SID-squid"; C_NGINX="$SID-nginx"; C_AGENT="$SID-agent"

cleanup() {
    info "tearing down..."
    $ENGINE rm -f "$C_AGENT" "$C_NGINX" "$C_SQUID" >/dev/null 2>&1 || true
    $ENGINE network rm "$NET_INTERNAL" >/dev/null 2>&1 || true
    $ENGINE network rm "$NET_EGRESS"   >/dev/null 2>&1 || true
    rm -rf "$RUNDIR"
}
trap cleanup EXIT INT TERM

# Agent network: no route off-host. Proxy bridges this to the egress network.
$ENGINE network create --internal "$NET_INTERNAL" >/dev/null
$ENGINE network create "$NET_EGRESS" >/dev/null

# --- start proxy tier ---------------------------------------------------------------
# Squid: forward proxy + allowlist. On both networks (agent-facing + egress).
$ENGINE run -d --name "$C_SQUID" \
    --network "$NET_INTERNAL" --network-alias squid \
    -v "$ALLOWFILE:/etc/squid/allowlist:ro,Z" \
    localhost/agent-sandbox/squid:latest >/dev/null
$ENGINE network connect "$NET_EGRESS" "$C_SQUID"

# nginx: LLM key injection. Reachable by the agent as http://nginx:8080; reaches the
# LLM via the egress network.
$ENGINE run -d --name "$C_NGINX" \
    --network "$NET_INTERNAL" --network-alias nginx \
    -v "$NGINX_CONF:/etc/nginx/nginx.conf:ro,Z" \
    localhost/agent-sandbox/nginx:latest >/dev/null
$ENGINE network connect "$NET_EGRESS" "$C_NGINX"

info "proxy tier up (squid + nginx)"

# --- mounts -------------------------------------------------------------------------
MOUNTS=(-v "$PWD:/workspace:Z")
if toml_bool "$CONFIG" mounts.read_only; then MOUNTS=(-v "$PWD:/workspace:ro,Z"); fi

# extra dirs: config first, then any --dir on the CLI
EXTRA=()
while IFS= read -r d; do [ -n "$d" ] && EXTRA+=("$d"); done < <(toml_array "$CONFIG" mounts.include_extra)
EXTRA+=("${CLI_EXTRA_DIRS[@]+"${CLI_EXTRA_DIRS[@]}"}")
for d in "${EXTRA[@]+"${EXTRA[@]}"}"; do
    d="${d/#\~/$HOME}"
    [ -d "$d" ] || die "extra mount dir does not exist: $d"
    MOUNTS+=(-v "$d:/mnt/$(basename "$d"):Z")
    info "extra mount: $d -> /mnt/$(basename "$d")"
done

# --- run the agent ------------------------------------------------------------------
# A dummy key satisfies clients that require one present; nginx overwrites the real
# auth header regardless, so the agent never holds the credential.
info "starting agent ($AGENT_TYPE)..."
set +e
$ENGINE run -it --rm --name "$C_AGENT" \
    --network "$NET_INTERNAL" \
    --user "$RUN_USER" \
    -w /workspace \
    "${MOUNTS[@]}" \
    -e HTTP_PROXY="http://squid:3128" \
    -e HTTPS_PROXY="http://squid:3128" \
    -e http_proxy="http://squid:3128" \
    -e https_proxy="http://squid:3128" \
    -e NO_PROXY="nginx,squid,localhost,127.0.0.1" \
    -e OPENAI_BASE_URL="http://nginx:8080/v1" \
    -e OPENAI_API_BASE="http://nginx:8080/v1" \
    -e ANTHROPIC_BASE_URL="http://nginx:8080" \
    -e OPENAI_API_KEY="sk-proxy-injected" \
    -e ANTHROPIC_API_KEY="sk-proxy-injected" \
    -e AGENT_MODEL="$(toml_get "$CONFIG" llm.model)" \
    "localhost/agent-sandbox/$AGENT_TYPE:latest" \
    ${AGENT_CMD:+sh -lc "$AGENT_CMD"} \
    "${PASSTHRU[@]+"${PASSTHRU[@]}"}"
rc=$?
set -e
exit $rc

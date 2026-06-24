#!/usr/bin/env bash
# Build the base, proxy, and agent images.
#
# Usage: ./scripts/build.sh [agent-type ...]
#   no args  -> base + proxies + ALL agent images
#   args     -> base + proxies + only the named agent images (claude-code, codex, ...)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$REPO_ROOT/scripts/lib/runtime.sh"
ENGINE="$(detect_engine "${ENGINE:-auto}")"
NS="localhost/agent-sandbox"

echo ">> using $ENGINE"

build() { # <tag> <context> <containerfile>
    echo ">> building $1"
    $ENGINE build -t "$1" -f "$3" "$2"
}

# Proxies (independent of the base).
build "$NS/squid:latest" "$REPO_ROOT/proxy/squid" "$REPO_ROOT/proxy/squid/Containerfile"
build "$NS/nginx:latest" "$REPO_ROOT/proxy/nginx" "$REPO_ROOT/proxy/nginx/Containerfile"

# Shared agent base.
build "$NS/base:latest" "$REPO_ROOT/containers/base" "$REPO_ROOT/containers/base/Containerfile"

# Agent images.
AGENTS=("$@")
if [ ${#AGENTS[@]} -eq 0 ]; then AGENTS=(claude-code codex opencode cline); fi
for a in "${AGENTS[@]}"; do
    cf="$REPO_ROOT/containers/$a/Containerfile"
    [ -f "$cf" ] || { echo "!! no Containerfile for agent '$a' ($cf)"; continue; }
    build "$NS/$a:latest" "$REPO_ROOT/containers/$a" "$cf"
done

echo ">> done"

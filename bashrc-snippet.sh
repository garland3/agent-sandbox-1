# Source this from ~/.bashrc to get the `agent` command in every shell:
#   source ~/git/secure-agent-setup/bashrc-snippet.sh
#
# Then `cd` into any repo and run `agent` — the current directory is mounted into a
# network-isolated agent container behind the egress proxy.

# Resolve this file's directory even when sourced.
__ASB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

agent() {
    "$__ASB_DIR/scripts/launch.sh" "$@"
}

# Optional: tab-completion-friendly alias for building images.
agent-build() {
    "$__ASB_DIR/scripts/build.sh" "$@"
}

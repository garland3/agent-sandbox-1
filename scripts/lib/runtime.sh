# Container-runtime detection. Honors [runtime].engine = auto|podman|docker.

# detect_engine <configured>  -> echoes "podman" or "docker", or exits non-zero.
detect_engine() {
    local configured="${1:-auto}"
    case "$configured" in
        podman|docker)
            command -v "$configured" >/dev/null 2>&1 || {
                echo "configured runtime '$configured' not found on PATH" >&2; return 1
            }
            echo "$configured" ;;
        auto|"")
            if command -v podman >/dev/null 2>&1; then echo podman
            elif command -v docker >/dev/null 2>&1; then echo docker
            else echo "neither podman nor docker found on PATH" >&2; return 1
            fi ;;
        *)
            echo "unknown runtime '$configured' (use auto|podman|docker)" >&2; return 1 ;;
    esac
}

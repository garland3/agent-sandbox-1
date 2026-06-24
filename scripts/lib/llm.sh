# Resolve the active LLM backend from config.toml into the values the nginx template
# and the Squid allowlist need. Reads the secret from the env var named in config —
# the key value itself never appears in config.toml.
#
# Sets these globals on success:
#   LLM_UPSTREAM       scheme://host[:port]
#   LLM_UPSTREAM_HOST  host (for Host header / SNI / allowlist)
#   LLM_AUTH_HEADER    header name to inject
#   LLM_AUTH_VALUE     header value to inject (contains the secret)

# host_of <url> -> bare host
host_of() { echo "$1" | sed -E 's#^[a-z]+://##; s#[:/].*$##'; }

resolve_llm() {
    local cfg="$1"
    local backend; backend="$(toml_get "$cfg" llm.backend)"

    local endpoint key_env key auth_style
    case "$backend" in
        internal)
            # Primary path: an internal OpenAI-compatible gateway (e.g. LiteLLM proxy).
            endpoint="$(toml_get "$cfg" llm.internal.endpoint)"
            key_env="$(toml_get "$cfg" llm.internal.key_env)"
            auth_style="$(toml_get "$cfg" llm.internal.auth_style)"; : "${auth_style:=bearer}"
            ;;
        openai)
            endpoint="$(toml_get "$cfg" llm.openai.endpoint)"
            key_env="$(toml_get "$cfg" llm.openai.key_env)"
            auth_style="bearer" ;;
        azure)
            endpoint="$(toml_get "$cfg" llm.azure.endpoint)"
            key_env="$(toml_get "$cfg" llm.azure.key_env)"
            auth_style="api-key" ;;          # Azure uses the literal "api-key" header
        bedrock)
            echo "backend 'bedrock' is not implemented yet — see proxy/sigv4/README.md" >&2
            return 1 ;;
        *)
            echo "unknown llm.backend '$backend' (use internal|openai|azure)" >&2
            return 1 ;;
    esac

    [ -n "$endpoint" ] || { echo "llm.$backend.endpoint is empty in $cfg" >&2; return 1; }
    key="$(printenv "$key_env")"
    [ -n "$key" ] || { echo "secret env var \$$key_env is not set (needed for backend '$backend')" >&2; return 1; }

    LLM_UPSTREAM="$endpoint"
    LLM_UPSTREAM_HOST="$(host_of "$endpoint")"
    case "$auth_style" in
        bearer)  LLM_AUTH_HEADER="Authorization"; LLM_AUTH_VALUE="Bearer $key" ;;
        api-key) LLM_AUTH_HEADER="api-key";        LLM_AUTH_VALUE="$key" ;;
        *)       LLM_AUTH_HEADER="$auth_style";     LLM_AUTH_VALUE="$key" ;;   # literal header name
    esac
}

# Minimal TOML reader — no Python/3.11 dependency (RHEL 9 ships 3.9, no tomllib).
# Handles the flat, sectioned schema this project controls: string/bool/number scalars
# and single-line string arrays. Not a general TOML parser.

# toml_get <file> <dotted.key>  -> prints the scalar value (quotes stripped), or empty.
toml_get() {
    local file="$1" want="$2"
    awk -v want="$want" '
        function trim(s){ gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
        /^[ \t]*#/ { next }
        /^[ \t]*\[/ {
            sec = $0; sub(/^[ \t]*\[/, "", sec); sub(/\].*$/, "", sec); sec = trim(sec); next
        }
        /=/ {
            key = $0; sub(/=.*$/, "", key); key = trim(key)
            val = $0; sub(/^[^=]*=/, "", val); val = trim(val)
            sub(/[ \t]*#.*$/, "", val); val = trim(val)        # strip trailing comment
            full = (sec == "" ? key : sec "." key)
            if (full == want) {
                gsub(/^"|"$/, "", val); gsub(/^'\''|'\''$/, "", val)
                print val; exit
            }
        }
    ' "$file"
}

# toml_array <file> <dotted.key>  -> prints each string element on its own line.
toml_array() {
    local file="$1" want="$2" raw
    raw="$(toml_get "$file" "$want")"
    raw="${raw#[}"; raw="${raw%]}"
    [ -z "$(echo "$raw" | tr -d ' ')" ] && return 0
    echo "$raw" | tr ',' '\n' | while IFS= read -r item; do
        item="$(echo "$item" | sed -e 's/^[ \t]*//' -e 's/[ \t]*$//' -e 's/^"//' -e 's/"$//')"
        [ -n "$item" ] && echo "$item"
    done
}

# toml_bool <file> <dotted.key>  -> exit 0 if true, 1 otherwise.
toml_bool() {
    [ "$(toml_get "$1" "$2")" = "true" ]
}

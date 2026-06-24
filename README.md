# secure-agent-setup

Run a coding agent (**claude-code**, **codex**, **opencode**, or **cline**) inside a
locked-down container whose **only** path to the network is a proxy that enforces a
**domain allowlist** and **injects LLM API keys** — so the agent process never holds a
secret and physically cannot reach any endpoint you did not approve.

Built for enterprises that need a *hard* guarantee on agent network I/O, not a
best-effort one.

```
            ┌──────────────────────── pod ────────────────────────┐
            │                                                      │
  cwd  ───► │  agent container            proxy containers        │
  (mounted) │  ┌───────────────┐          ┌──────────────────┐    │
            │  │ claude-code /  │          │ squid            │    │
            │  │ codex / open-  │─HTTPS_PROXY▶ (allowlist ACL │────┼──► github.com
            │  │ code / cline   │          │  + CONNECT)      │    │     pypi.org …
            │  │                │          └────────┬─────────┘    │     (only if allowlisted)
            │  │  NO egress     │                   │              │
            │  │  NO api keys   │─base_url─▶┌────────▼─────────┐    │
            │  └───────────────┘          │ nginx            │────┼──► Azure / OpenAI /
            │   (internal network,        │ (inject API key) │    │     internal endpoint
            │    no route to internet)    └──────────────────┘    │
            │                              ┌──────────────────┐    │
            │                              │ aws-sigv4-proxy  │────┼──► Bedrock (optional)
            │                              │ (Bedrock signing)│    │
            │                              └──────────────────┘    │
            └──────────────────────────────────────────────────────┘
```

## The security model (read this)

The guarantee does **not** come from `HTTP_PROXY` env vars — any process can ignore those.
It comes from **network topology**:

1. The agent container is attached **only** to a Podman network created with `--internal`
   (no NAT, no gateway, no route off-host). There is nowhere for a rogue packet to go.
2. The proxy pod is dual-homed: on that internal network **and** on a normal egress
   network. It is the single chokepoint.
3. DNS for the agent is resolved **by the proxy**, not the agent — so the agent cannot
   even exfiltrate via DNS lookups.
4. `HTTP(S)_PROXY` / base-URL env vars are set purely so well-behaved clients work out of
   the box. They are convenience, not the control.

Result: regardless of what the agent does — ignore the proxy, open a raw socket, do its
own DNS — it can only reach hosts on the Squid allowlist, and it can only reach the LLM
through nginx, which holds the key.

## Quick start

```bash
# 1. one-time: build the images
./scripts/build.sh

# 2. put your secrets in the environment (never in the TOML)
export AZURE_OPENAI_API_KEY=...        # or OPENAI_API_KEY / INTERNAL_LLM_KEY

# 3. add to ~/.bashrc so `agent` works from any project dir
echo 'source ~/git/secure-agent-setup/bashrc-snippet.sh' >> ~/.bashrc

# 4. from any repo:
cd ~/my-repo
agent            # mounts $PWD, launches the agent behind the proxy
```

`agent` reads `config.toml` (see `config.example.toml`) from the current dir if present,
otherwise the repo default. The current directory is always mounted; extra dirs are
opt-in only.

## Configuration

Everything lives in one TOML file — see [`config.example.toml`](config.example.toml).
Secrets are deliberately **not** in it; they are read from the environment at launch and
handed only to the proxy.

The egress allowlist is a separate plain-text file (one domain per line) — see
[`allowlist.example.txt`](allowlist.example.txt) — so it can be code-reviewed and
version-controlled on its own.

## Layout

| Path | What |
|------|------|
| `scripts/launch.sh` | the entry point `agent` resolves to |
| `scripts/build.sh` | builds base + proxy + agent images |
| `scripts/lib/` | runtime detection, TOML reader, shared helpers |
| `proxy/squid/` | forward proxy + allowlist ACL |
| `proxy/nginx/` | LLM reverse proxy + key injection |
| `proxy/sigv4/` | Bedrock SigV4 sidecar (optional) |
| `containers/base/` | shared UBI base image (non-root, toolchain, proxy wiring) |
| `containers/<agent>/` | thin per-agent image |
| `config.example.toml` | annotated configuration |
| `allowlist.example.txt` | annotated egress allowlist |

## Status

- [x] Network-isolated pod (Podman, `--internal` agent network)
- [x] Squid egress allowlist
- [x] nginx LLM key injection — Azure / OpenAI / internal
- [x] claude-code reference image
- [ ] codex / opencode / cline images (templated from claude-code)
- [ ] Bedrock SigV4 sidecar (scaffold present, wiring TODO)

See [`SECURITY.md`](SECURITY.md) for the threat model and what is / isn't covered.

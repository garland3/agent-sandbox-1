# Security model & threat model

## Goal

Give an untrusted-but-useful coding agent access to your source while guaranteeing it
can only talk to an explicitly approved set of network endpoints, and can never read the
LLM (or any other) API credential.

## The guarantee and where it comes from

| Control | Enforced by | Strength |
|---------|-------------|----------|
| Agent cannot reach non-allowlisted hosts | Podman `--internal` network: the agent container has **no route off-host**; the only reachable next hop is the proxy | **Hard** — independent of agent cooperation |
| Agent cannot reach disallowed domains *through* the proxy | Squid `dstdomain` allowlist, default-deny | **Hard** |
| Agent never holds the LLM key | Key injected by nginx; agent gets a dummy value | **Hard** — key is in the proxy's config file (0600) and process, never in the agent namespace |
| Agent cannot exfiltrate via DNS | DNS is resolved by the proxy, not the agent; the agent network has no external resolver | **Hard** |
| Well-behaved clients use the proxy automatically | `HTTP(S)_PROXY` env | Convenience only — **not** relied on for the guarantee |

The load-bearing control is **network topology**, not env vars. Even a process that
ignores `HTTPS_PROXY`, opens a raw socket, and ships its own resolver has nowhere to send
packets except the proxy, because the kernel has no route.

## What is NOT covered (out of scope / residual risk)

- **Allowlisted-host abuse.** If you allowlist `github.com`, the agent can push code to
  *any* GitHub repo it has credentials for. The allowlist controls hosts, not intent.
  Keep it minimal; prefer `allow_llm_only = true` for maximum isolation.
- **Data sent to the LLM.** Everything in `/workspace` can be sent to the configured LLM
  endpoint — that is the intended channel. Vet the endpoint accordingly.
- **Prompt content in proxy logs.** Squid logs request metadata (host, bytes); it does
  not log HTTPS bodies. nginx may log paths. Treat proxy logs as sensitive.
- **Local blast radius.** The agent has read/write to the mounted dirs. Mount read-only
  (`read_only = true`) or scope `include_extra` tightly when you don't trust the task.
- **Container escape.** Standard container isolation applies; this project does not add
  a stronger sandbox (gVisor/Kata). Rootless Podman reduces but does not eliminate this.
- **Secret in rendered nginx config.** The injected key lands in a `0600` file in a
  per-session `XDG_RUNTIME_DIR` tempdir, bind-mounted into nginx only, and removed on
  exit. It is never in the agent container.

## Hardening recommendations

- Run rootless Podman.
- Use `allow_llm_only = true` unless the task genuinely needs package installs / git.
- Keep `allowlist.txt` under code review — every line is an egress hole.
- Pin image digests in the Containerfiles for reproducible, auditable builds.
- Ship Squid/nginx logs to your SIEM for a full egress audit trail.

## Reporting

This is infrastructure tooling; review the generated Podman invocation in
`scripts/launch.sh` before using it on sensitive code.

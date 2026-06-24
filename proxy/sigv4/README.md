# Bedrock SigV4 sidecar (optional, not wired up)

AWS Bedrock does not accept a static API key — every request must be SigV4-signed with
AWS credentials. nginx can't produce that signature, so when `backend = "bedrock"` the
plan is to insert AWS's own [`aws-sigv4-proxy`](https://github.com/awslabs/aws-sigv4-proxy)
as a sidecar in the proxy pod:

```
agent ──base_url──▶ nginx ──▶ aws-sigv4-proxy ──(signs w/ IAM creds)──▶ bedrock-runtime.<region>.amazonaws.com
```

AWS credentials (`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` / `AWS_SESSION_TOKEN` or an
instance role) are passed **only** to this sidecar — the agent never holds them, exactly
like the static-key path.

## Status

Not implemented. `backend = "bedrock"` in `config.toml` currently errors out in
`scripts/launch.sh`. The current first-class backends are the OpenAI-compatible ones
(**internal / LiteLLM**, OpenAI, Azure), which cover the common enterprise gateway case.

## To implement

1. Add a `bedrock` branch in `scripts/lib/llm.sh` that, instead of rendering the nginx
   auth-injection config, starts `public.ecr.aws/aws-observability/aws-sigv4-proxy` in
   the proxy pod with `--name bedrock-runtime --region <region>` and passes the AWS env
   vars from the host.
2. Point nginx's `@@UPSTREAM@@` at the sidecar (`http://127.0.0.1:8080`) instead of the
   LLM endpoint directly, so allowlist + logging still flow through one place.
3. Add `bedrock-runtime.<region>.amazonaws.com` to the effective Squid allowlist.

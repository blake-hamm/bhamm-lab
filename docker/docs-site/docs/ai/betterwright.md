# BetterWright Browser Runtime

[BetterWright](https://github.com/BetterWright/betterwright) (MIT) is installed inside the Hermes pod as a persistent, policy-guarded Playwright browser runtime, piloted on the `forge` profile. It runs **alongside** the `chromium-cdp` sidecar — `browser_exec` remains the default browser path; BetterWright is a CLI tool the agent shells out to when it needs stealth, sessions, proof screenshots, or a browser that the CDP sidecar's fingerprint gives away. The optional built-in agent (`betterwright exec`) is not used — Hermes is the agent; no model key is configured for it.

- **Binary:** `/opt/data/tools/bin/betterwright` (bun global, `BUN_INSTALL=/opt/data/tools/bun` — npm-style global prefix on the `hermes-data` PVC — survives pod rebuilds, **not** in any image)
- **Runtime:** Bun **1.4.5** at `/opt/data/tools/bun/bin/bun` (symlinked `/opt/data/tools/bin/bun`; the hermes image has no Bun and no `unzip` — see recovery step 1)
- **Wrapper:** `/opt/data/tools/bin/bw` (exports state env + injects network-guard flags)
- **State:** per-profile `BETTERWRIGHT_HOME=/opt/data/profiles/<p>/home/.betterwright` (browser profiles, sessions, artifacts, vault)
- **Browser:** BetterChromium **156.0.8078.90** — BetterWright's source-patched stealth Chromium fork (752M extracted under `~/.betterwright/chromium`), *not* the image's Chrome for Testing

## Design

Global binary + global pinned runtime, **per-profile state** — the same split as pi. Only profiles given the wrapper use it; each profile's `BETTERWRIGHT_HOME` gets its own cookie jar, sessions, and (if ever used) vault, so browser identity never crosses profiles.

The CLI spawns a detached daemon per `(BETTERWRIGHT_HOME, profile)` holding a worker process that owns the browser, the snippet sandbox, and a mandatory loopback SOCKS guard; the daemon socket is `0600` inside the home. Sessions persist across CLI calls; `bw close --all` tears everything down (zero processes left).

Two hardening facts that are **CLI quirks, not config**:

- The `BETTERWRIGHT_BLOCK_LOOPBACK` / `BETTERWRIGHT_BLOCK_PRIVATE_NETWORK` env vars are only read by the **MCP server**, not the CLI. Without the `--block-loopback --block-private-network` flags a CLI run can reach `127.0.0.1:9222` — the shared `chromium-cdp` sidecar. The `bw` wrapper therefore injects both flags on every `run`/`repl`.
- Chromium's SUID sandbox is unusable as uid 10000 in this container (no `CAP_CHOWN`, userns blocked), so the wrapper sets `BETTERWRIGHT_CHROMIUM_ARGS=--no-sandbox` — the same posture as the `chromium-cdp` sidecar.

Egress is the pod's existing 443-only NetworkPolicy: `https` works, `http://` fails fast with `net::ERR_SOCKS_CONNECTION_FAILED` (the guard fails closed; no hangs).

The credential vault is created lazily on first saved credential (`vault.key` + `vault.enc`, owner-only, AES-256-GCM, URL-gated fill). Present state: **no records stored**; storing any is a deliberate decision, not a side effect.

Headless run:

```bash
/opt/data/tools/bin/bw run -c 'await bw.goto("https://news.ycombinator.com"); return { title: await bw.title() };'
```

## Reinstall / recovery

Run from inside the hermes pod (`kubectl exec` / dashboard terminal as the hermes user). Versions below are the validated pins.

```bash
# 0. unzip shim (the hermes image has no unzip; Python zipfile stand-in)
mkdir -p /opt/data/tools/bun/shims
cat > /opt/data/tools/bun/shims/unzip <<'SHIM'
#!/usr/bin/env python3
import sys, zipfile
zf = zipfile.ZipFile(sys.argv[1])
zf.extractall(sys.argv[2] if len(sys.argv) > 2 else '.')
SHIM
chmod +x /opt/data/tools/bun/shims/unzip

# 1. Bun runtime (pin the version you validated)
BUN_INSTALL=/opt/data/tools/bun
mkdir -p "$BUN_INSTALL" /opt/data/tools/bin
curl -fsSL -o /tmp/bun.zip \
  https://github.com/oven-sh/bun/releases/download/bun-v1.4.5/bun-linux-x64.zip
# verify against SHASUMS256.txt from the same release directory, then:
PATH=/opt/data/tools/bun/shims:$PATH unzip /tmp/bun.zip -d /tmp/bun-unpack
mv /tmp/bun-unpack/bun-linux-x64 "$BUN_INSTALL/bin" 2>/dev/null || true
ln -sf "$BUN_INSTALL/bin/bun" /opt/data/tools/bin/bun
/opt/data/tools/bin/bun --version   # expect 1.4.5

# 2. betterwright
BUN_INSTALL=/opt/data/tools/bun /opt/data/tools/bin/bun install -g betterwright@2.10.0
ln -sf "$BUN_INSTALL/bin/betterwright" /opt/data/tools/bin/betterwright

# 3. wrapper
cat > /opt/data/tools/bin/bw <<'EOF'
#!/usr/bin/env bash
# bw — BetterWright wrapper (hermes-data PVC, not in gitops).
set -euo pipefail
BW_HOME=/opt/data/tools/bun
export BUN_INSTALL="$BW_HOME"
export PATH="$BW_HOME/bin:$BW_HOME/shims:/opt/data/tools/bin:$PATH"
export BETTERWRIGHT_HOME="$HOME/.betterwright"
export BETTERWRIGHT_CHROMIUM_ARGS=--no-sandbox
[ -x "$BW_HOME/bin/betterwright" ] || { echo "bw: missing betterwright" >&2; exit 1; }
case "${1:-}" in
  run|repl)
    exec "$BW_HOME/bin/betterwright" "$@" --block-loopback --block-private-network ;;
  *)
    exec "$BW_HOME/bin/betterwright" "$@" ;;
esac
EOF
chmod 755 /opt/data/tools/bin/bw

# 4. browser artifact + health check
bw setup   # BetterChromium 156.0.8078.90, ~229MiB download, 752M extracted; sha256-verified
bw doctor  # expect ready:true, browser chromium-fork, SwiftShader warning (no /dev/dri) is normal
```

Smoke test: `bw run -c 'await bw.goto("https://news.ycombinator.com"); return { title: await bw.title() };'` (expect `ok:true`, "Hacker News", ~2.5s cold / ~40ms warm), then open `https://bot.sannysoft.com` and confirm the detection table is all green. Finish any session with `bw close --all`.

## Notes

- **Memory:** ~1.1 GiB RSS / ~0.53 GiB PSS per live browser (13 processes); zero when closed. Fits the hermes container's 4Gi limit; node-level `MemAvailable` is the real constraint — check it before adding profiles.
- **`--stealth` persistence quirk:** a `--stealth` run leaves the daemon in a state where subsequent normal runs fall back to ephemeral one-shot browsers and lose session state until `bw close --all`. Run `close --all` after any stealth run.
- **Snippet timeout:** default 120s per snippet; a timeout restarts the worker and drops tabs. Keep snippets short.
- **MCP mode** (`bw mcp`, stdio; `bw mcp --http [port] --host --allow-remote` for Streamable HTTP on port 3333) exists but is not wired to Hermes. If ever exposed: the HTTP transport has **no token auth** once `--allow-remote` is set — never expose it without an authenticated proxy in front.
- **Vault:** `bw vault list` is read-only; records are created only via `bw` login flows or explicit vault commands, never implicitly.
- Version as of install: Bun **1.4.5**, betterwright **2.10.0**, BetterChromium **156.0.8078.90**, installed 2026-12-22. Upgrades: `bun install -g betterwright@<version>` then `bw update` for the browser artifact; record both here. The project releases fast (61 versions in 5 months) — bump deliberately, not on a schedule.

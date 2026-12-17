# 03 — SSH Tunnel & Security Spec

## 1. How `colab ssh` Authenticates

`colab` CLI does **not** bake SSH keys into the VM at `colab new` time. Instead, authentication is performed per SSH connection:

1. `colab ssh` reads a local public key (defaulting to `~/.ssh/id_ed25519.pub` or `~/.ssh/id_ecdsa.pub`, or an explicit path via `-i/--identity`).
2. It opens an authenticated WebSocket (`wss://.../colab/ssh`) using the session's runtime proxy token and passes the public key in the `X-Colab-Ssh-Pubkey` HTTP header.
3. The local OpenSSH client (`ssh`) completes standard public-key authentication using the matching private key.

```mermaid
sequenceDiagram
    participant Agent as "Local Dev Agent (Port 8000)"
    participant SSH as "Local OpenSSH (ssh -N -L 8000)"
    participant Proxy as "colab ssh --proxy-mode"
    participant WS as "Colab WebSocket (/colab/ssh)"
    participant VM as "Colab VM sshd + serve_l4_turbo.py"

    SSH->>Proxy: Spawn ProxyCommand (stdin/stdout)
    Proxy->>WS: Connect wss://... with X-Colab-Ssh-Pubkey (ed25519/ecdsa)
    WS->>VM: Register pubkey & bridge stdio
    SSH->>VM: Standard SSH pubkey challenge (local private key)
    VM-->>SSH: Authenticated + Port Forward 127.0.0.1:8000 ready
    Agent->>SSH: HTTP POST http://127.0.0.1:8000/v1/chat/completions
    SSH->>VM: Forward over WebSocket tunnel
    VM-->>Agent: Streamed SSE tokens
```

### Key-Type Constraint
- **Accepted**: `ssh-ed25519`, `ecdsa-sha2-nistp256`, `ecdsa-sha2-nistp384`, `ecdsa-sha2-nistp521`.
- **Rejected**: `ssh-rsa` (Colab's `sshd` returns HTTP `400`).
- **Local Host Note**: Currently `~/.ssh/` on this host contains `dsh-dev-server.pub` without `id_ed25519.pub` or `id_ecdsa.pub`. Before running the SSH workflow, either generate `~/.ssh/id_ed25519` (`ssh-keygen -t ed25519`) or verify and pass `-i` pointing to an `ed25519`/`ecdsa` key.

---

## 2. Port Forwarding Tunnel (`127.0.0.1:8000`)

Because `colab ssh --proxy-mode` implements an OpenSSH-compatible `ProxyCommand` WebSocket-stdio bridge, the startup script can open a dedicated port-forwarding tunnel without modifying `~/.ssh/config`:

```bash
ssh -N \
  -o ExitOnForwardFailure=yes \
  -o ServerAliveInterval=30 \
  -o ServerAliveCountMax=3 \
  -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/dev/null \
  -o LogLevel=ERROR \
  -o "ProxyCommand=colab ssh --proxy-mode -s ${SESSION_NAME}" \
  -i "${SSH_KEY}" \
  -L "${LOCAL_PORT}:127.0.0.1:${REMOTE_PORT}" \
  root@colab-runtime
```

- **`-N`**: Do not execute a remote shell; hold only the port forward open.
- **`ExitOnForwardFailure=yes`**: Fail fast if local port `8000` is already bound.
- **`ServerAliveInterval=30`**: Keep the WebSocket/SSH tunnel alive across idle intervals.
- **Periodic Tunnel State Monitoring**: In foreground mode, the startup script probes `http://127.0.0.1:<port>/v1/models` every `--tunnel-interval` seconds (default `60`), updating `--status-file` (`tunnel_state: "UP" | "DEGRADED"`) and `--log-file`, and only emitting `EVENT=TUNNEL_STATE_CHANGED` when the state transitions.
- **Optional SSH Agent Forwarding (`-A`)**: If future workflows need `git pull` on private repos from inside the VM, `-A` can be added to interactive/command `ssh` calls without copying private keys onto the VM.

---

## 3. Concurrency & Connection Limits

- Colab limits the number of concurrent SSH sessions per runtime (HTTP `429` when exceeded).
- Running setup commands via `colab ssh -s <session> -- bash < ...` closes its SSH session as soon as setup finishes.
- Launching `serve_l4_turbo.py` detached (`nohup ... > /content/serve_l4_turbo.log 2>&1 < /dev/null &`) allows that command SSH session to exit immediately, leaving only **1** active SSH session for the `ssh -N -L 8000:127.0.0.1:8000` tunnel.
- If a prior client crashed and left stale `sshd` processes, `colab ssh -s <session> --force` clears them.

---

## 4. Secret & Credential Hygiene

1. **HF Token**: Stored at `~/.cache/huggingface/token` with `0600` permissions. Passed to the VM via stdin/env at runtime (never written into `AgyColabSkill/`, `Docs/`, or shell history if avoidable — e.g., read from file inside the script and piped securely).
2. **Colab Auth**: CLI uses `--auth=oauth2` (keyring) or `--auth=adc` (`gcloud`). `colab` state files (`sessions.json`, `settings.json`, `colab.log`) are maintained at `0600` by `colab-cli`.

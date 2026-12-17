# 04 — Antigravity Skill & Startup Script Spec

## 1. Extended Antigravity Skill (`SKILL.md`)

### Placement & Discovery
To ensure Antigravity CLI (`agy`) can invoke the skill from **any** working directory when Herder opens the **Colab Management** tab:
- **Global Skill Path**: `~/.gemini/config/skills/colab-l4-qwen4/SKILL.md` (with helper script under `~/.gemini/config/skills/colab-l4-qwen4/scripts/`).
- **Repo Copy**: Mirrored in `/home/craigmcmeechan/Desktop/ColabCli/AgyColabSkill/` (or `.agents/skills/colab-l4-qwen4/`) for version control and reference.

Per Antigravity's progressive disclosure model:
- `SKILL.md` YAML frontmatter defines `name: colab-l4-qwen4` and a clear `description` explaining when `agy` should activate it (e.g., when Herder opens Colab Management or when an on-demand L4 Qwen4-35B OpenAI endpoint is requested).
- `SKILL.md` instructs `agy` to:
  1. Verify local prerequisites (`colab`, `ssh`, `ed25519`/`ecdsa` key, `~/.cache/huggingface/token`, Colab auth via `colab sessions`).
  2. Run the startup script with the desired profile (`A`, `B`, or `C`) and isolated `--config` state if needed.
  3. Confirm the Step 4 `curl` smoke test succeeds against `http://127.0.0.1:8000/v1/chat/completions`.
  4. Report the active endpoint (`http://127.0.0.1:8000/v1`), model name (`qwen4-35b-a3b-l4-turbo`), session name, and cleanup command (`colab stop -s <session>`).

---

## 2. Startup Script Specification

### Proposed CLI Interface
```text
launch_qwen4_l4.sh [OPTIONS]
```

| Flag | Default | Description |
| :--- | :--- | :--- |
| `-s, --session <name>` | `qwen4-l4` | Colab session name. |
| `-m, --mode <A\|B\|C>` | `A` | Serving profile (`A` = Production AG-FSD, `B` = Strict Lossless, `C` = Quality `he_82_05`). |
| `-p, --port <port>` | `8000` | Local (and remote) port for the OpenAI-compatible server. |
| `-i, --identity <path>` | Auto (`~/.ssh/id_ed25519`) | SSH public/private key path (`ed25519` or `ecdsa`). |
| `--config <path>` | Default `colab` state | Optional isolated `sessions.json` path for parallel-safe `colab` runs. |
| `--hf-token-file <path>` | `~/.cache/huggingface/token` | Path to Hugging Face token file. |
| `--log-file <path>` | `/tmp/colab-l4-qwen4-<session>.log` | Shared detailed progress log for Orchestrator inspection. |
| `--status-file <path>` | `/tmp/colab-l4-qwen4-<session>.status.json` | Shared JSON status (`state`, `tunnel_state`, `api_url`, `model_name`, `tunnel_port`). |
| `--tunnel-interval <sec>` | `60` | Periodic tunnel health-check interval in foreground mode. |
| `--skip-smoke-test` | `false` | Skip the Step 4 streaming `curl` verification. |
| `--no-teardown` | `false` | Leave the VM running if the script exits (default: stop VM on `EXIT`/`INT`/`TERM`). |

### Execution Phases

```mermaid
stateDiagram-v2
    [*] --> Preflight: Check colab, ssh, curl, HF_TOKEN, ed25519 key, port 8000
    Preflight --> Provision: colab new -s session --gpu L4
    Provision --> Bootstrap: Install hf_transfer, download model, pip install requirements
    Bootstrap --> LaunchServer: Start serve_l4_turbo.py (Mode A/B/C) in background
    LaunchServer --> OpenTunnel: Start ssh -N -L 8000:127.0.0.1:8000
    OpenTunnel --> ReadinessPoll: Poll 127.0.0.1:8000 until server responds
    ReadinessPoll --> SmokeTest: Run Step 4 streaming curl test
    SmokeTest --> Serving: Ready at http://127.0.0.1:8000/v1
    Serving --> Teardown: SIGINT / SIGTERM / EXIT
    Preflight --> [*]: Abort on missing prereq (no VM created)
    Provision --> Teardown: Error during setup
    Bootstrap --> Teardown: Error during setup
    Teardown --> [*]: Kill SSH tunnel & colab stop -s session
```

1. **Preflight Checks**:
   - Confirm `colab`, `ssh`, `curl` exist on `PATH`.
   - Confirm `~/.cache/huggingface/token` exists and is non-empty (or `HF_TOKEN` env var is set).
   - Confirm usable `ed25519`/`ecdsa` SSH key exists (either default or `--identity`).
   - Confirm local port `8000` is not already in use.
2. **Provision L4 VM**:
   - Run `colab [--config ...] new -s "$SESSION" --gpu L4`.
   - Register cleanup trap (`colab [--config ...] stop -s "$SESSION"` + kill tunnel PID) unless `--no-teardown` is set.
3. **Bootstrap & Download (via `colab ssh -s "$SESSION" -- bash`)**:
   - Pass `HF_TOKEN` securely via environment/stdin (avoid echoing it in `xtrace` or logs).
   - Install `huggingface_hub[hf_transfer]`.
   - Query total repo byte size via `HfApi().repo_info(..., files_metadata=True)`, run `hf download` in the background (`HF_HUB_ENABLE_HF_TRANSFER=1`), and poll `du -sb` every 3s to emit newline-delimited `[download]` progress bars (`%`, GB, MB/s) to `stderr` for the Orchestrator.
   - Install `runtime/requirements.txt`.
4. **Launch Server Detached**:
   - Start `python runtime/serve_l4_turbo.py` with the flags for Mode `A`, `B`, or `C` in the background (`nohup ... > /content/serve_l4_turbo.log 2>&1 < /dev/null &`).
5. **Open SSH Tunnel**:
   - Start `ssh -N -L ${PORT}:127.0.0.1:${PORT} ...` in background and monitor its PID.
6. **Readiness Poll & Smoke Test**:
   - Poll `http://127.0.0.1:${PORT}/v1/models` every 5s, emitting `[startup] Loading model weights & CUDA graphs... (<elapsed>s / <timeout>s)` heartbeats until the server responds (default timeout `900s`, surfacing `/content/serve_l4_turbo.log` on failure).
   - Run the Step 4 streaming `curl` smoke test against `http://127.0.0.1:${PORT}/v1/chat/completions` (`model: "qwen4-35b-a3b-l4-turbo"`).
7. **Hold & Serve**:
   - Print ready banner (`http://127.0.0.1:8000/v1`, model `qwen4-35b-a3b-l4-turbo`) and wait on the tunnel process until `SIGINT`/`SIGTERM` (or return immediately if `--daemon` / background mode is desired — to be confirmed before implementation).

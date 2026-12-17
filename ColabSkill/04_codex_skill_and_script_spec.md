# 04 — Codex Skill & Startup Script Spec

## Codex discovery

The version-controlled skill lives at [`skills/colab-l4-qwen4/`](../skills/colab-l4-qwen4/). Install it user-wide at `~/.codex/skills/colab-l4-qwen4/` so Codex can find it from any working directory. Its `SKILL.md` describes when to activate it and its `scripts/launch_qwen4_l4.sh` implements the deterministic setup. The general CLI skill, `colab-operator`, remains separate.

## Startup interface

```text
launch_qwen4_l4.sh [OPTIONS]
```

| Flag | Default | Description |
| :--- | :--- | :--- |
| `-s, --session NAME` | `qwen4-l4` | Colab session name. |
| `-m, --mode A\|B\|C` | `A` | Serving profile. |
| `-p, --port PORT` | `8000` | Local and remote server port. |
| `-i, --identity PATH` | Auto | ed25519 or ECDSA private key. |
| `--config PATH` | CLI default | Isolated Colab session state. |
| `--auth oauth2\|adc` | CLI default | CLI control-plane authentication. |
| `--hf-token-file PATH` | `~/.cache/huggingface/token` | Private token file, mode `0600`. |
| `--log-file PATH` | `/tmp/colab-l4-qwen4-<session>.log` | Detailed progress log. |
| `--status-file PATH` | `/tmp/colab-l4-qwen4-<session>.status.json` | Machine-readable lifecycle status. |
| `--timeout SEC` | `1800` | Server readiness timeout, extended for an uncached JIT build. |
| `--tunnel-interval SEC` | `60` | Foreground tunnel health interval. |
| `--skip-smoke-test` | False | Skip streaming inference verification. |
| `--no-teardown` | False | Leave VM on script exit. |
| `--daemon` | False | Return after readiness, leaving tunnel and VM available. |

## Execution and reporting

The launcher checks prerequisites before allocation, then creates the L4 VM, uploads the credited runtime adaptation through the Colab file API, downloads the model, installs its requirements, replaces the upstream runtime module with the adapted copy, starts the server, opens the tunnel, and runs an HTTP streaming smoke test. A failed remote bootstrap must stop before tunnel creation and release the VM. The complete download progress goes to the log about every 3 seconds. Codex reads and posts the latest progress about every 20 seconds until download completion or failure, even if the latest percentage is unchanged. During server startup, Codex can download `/content/serve_l4_turbo.log` and summarize stage timings without using a second SSH connection.

The `READY` status includes the API URL, model name, session, tunnel PID, log path, and status path. Daemon mode intentionally leaves a billable VM and local tunnel running; Codex owns eventual teardown. The token must never appear in source, shell arguments, status files, chat updates, or logs.

## Verification

The regression test in `tests/test_colab_l4_launcher.py` mocks a remote download failure and verifies that progress is retained in the log, the failure is reported, the VM is stopped, and no tunnel is started. `bash -n` checks shell syntax. A live test must verify L4 allocation, the download log, readiness, the streaming endpoint, and cleanup of failed or stopped sessions.

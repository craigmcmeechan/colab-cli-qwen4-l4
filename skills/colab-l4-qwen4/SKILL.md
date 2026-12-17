---
name: colab-l4-qwen4
description: Launch and manage a Qwen4-35B OpenAI-compatible inference server on a Google Colab L4 VM through the colab CLI and a local SSH tunnel. Use when asked to start, check, or stop this endpoint.
---

# Colab L4 Qwen4 inference

This skill operates one named Colab L4 session serving `0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89` as `qwen4-35b-a3b-l4-turbo` at `http://127.0.0.1:8000/v1`. The first live model download transferred about 34.1 GiB and can take a long time. A live VM consumes Colab resources until stopped.

## Start

1. Check `colab version`, `colab sessions`, an ed25519 or ECDSA private/public key pair, and a readable Hugging Face token file at `~/.cache/huggingface/token`. Do not print the token. If `colab sessions` needs interactive OAuth, ask the user to finish it; `--auth adc` is another option when already configured.
2. Run `bash ~/.codex/skills/colab-l4-qwen4/scripts/launch_qwen4_l4.sh --daemon`. Use `--mode A|B|C`, `--session`, `--port`, `--identity`, `--auth`, or `--config` if needed. A is the upstream production default, B uses strict lossless verification, and C uses the quality tuning flags. The script allocates an L4 VM, downloads the model, installs its requirements, starts the server, opens an SSH tunnel, and runs a streaming chat-completions smoke test. `--daemon` leaves the VM and tunnel available after the script returns.
3. Keep the launcher command in a tool session that can be polled while it runs. The script writes detailed setup output and download progress to `/tmp/colab-l4-qwen4-<session>.log`, updating the download line about every 3 seconds. **During the download, read the latest progress from that log and post it in the conversation about every 20 seconds, even if the percentage has not changed.** Include downloaded bytes and rate when present; say when the latest value is unchanged so the user knows it is still being watched. Continue until download completes or fails. Do not wait silently for the full download.
   During model loading on future launches, use `colab download -s <session> /content/serve_l4_turbo.log <local-log-path>` about every 20 seconds and report the latest `[runtime] START` or `DONE` stage. This uses the file API, so it does not need another SSH connection. Individual Ninja compiler steps are not yet exposed.
4. On `READY`, report the API URL, model name, session, log path, status path, and tunnel state. Verify `GET /v1/models` through the local tunnel; the launcher already checks a streaming `POST /v1/chat/completions`. Keep the VM running when the user asked to make the model available.

## Inspect and stop

- Check the status JSON at `/tmp/colab-l4-qwen4-<session>.status.json`, the log, `colab sessions`, and `GET http://127.0.0.1:<port>/v1/models` for health. `colab ssh -s <session> -- 'tail -n 50 /content/serve_l4_turbo.log'` reads remote server logs.
- To stop, terminate the tunnel PID recorded in the status JSON, then run `colab stop -s <session>` with the same global `--auth` and `--config` options used at launch. Verify `colab sessions` no longer lists it. Do not stop unrelated sessions.
- If setup fails, inspect the log and confirm the script released its VM. For a `[?]` server-side orphan in `colab sessions`, unassign its endpoint through `state.client.unassign(endpoint)` as described in `AGENTS.md`, then recheck sessions.

Never put the Hugging Face token in source, shell arguments, status files, chat updates, or logs. Avoid interactive `colab auth`, `colab drivemount`, or bare `colab ssh` from an agent shell.

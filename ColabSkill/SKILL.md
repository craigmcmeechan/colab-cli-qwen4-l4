---
name: colab-l4-qwen4
description: >-
  Provision a Google Colab L4 GPU VM running 0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89
  as an OpenAI-compatible inference server forwarded to http://127.0.0.1:8000/v1.
  Use when Herder opens Colab Management on API quota exhaustion or when an on-demand
  local OpenAI-compatible Qwen4-35B endpoint is needed.
---

# Skill: Colab L4 Qwen4-35B Inference Endpoint (`colab-l4-qwen4`)

Provision a Google Colab **L4** (`sm_89`) VM, download and launch `0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89` (`runtime/serve_l4_turbo.py`), forward port `8000` to `127.0.0.1:8000` via `colab ssh --proxy-mode`, and verify with a streaming OpenAI smoke test.

## Prerequisites
1. **`colab` CLI authenticated**: Run `colab sessions` (or `colab --auth=adc sessions` if using ADC) to confirm credentials are valid before launching.
2. **SSH key (`ed25519` or `ecdsa`)**: Colab rejects RSA keys. Ensure `~/.ssh/id_ed25519` (or `id_ecdsa`) exists, or pass `-i /path/to/key`.
3. **Hugging Face token**: Stored at `~/.cache/huggingface/token` (`0600` permissions) or exported as `HF_TOKEN`.

## Quick Start

### Launch in background (`--daemon`) for Herder / Agent handoff
```bash
bash ~/.gemini/config/skills/colab-l4-qwen4/scripts/launch_qwen4_l4.sh --daemon
```
This provisions the L4 VM, downloads the model, starts `serve_l4_turbo.py` (Mode `A` by default), opens the `ssh -N -L 8000:127.0.0.1:8000` tunnel, runs the Step 4 streaming `curl` smoke test, and prints:
- **OpenAI Base URL**: `http://127.0.0.1:8000/v1`
- **Model Name**: `qwen4-35b-a3b-l4-turbo`

### Progress Feedback & Orchestrator Communication (Token-Saving Protocol)
To avoid burning tokens in Herder's Orchestrator loop:
1. **Shared Log & Status Files**: `launch_qwen4_l4.sh` writes all high-frequency progress (3s download ticks, pip output, 5s model-load ticks, periodic tunnel health checks) to:
   - Log file: `/tmp/colab-l4-qwen4-<session>.log` (override with `--log-file`)
   - Status JSON: `/tmp/colab-l4-qwen4-<session>.status.json` (override with `--status-file`)
2. **Major-Event-Only Reporting**: Only message/update the Orchestrator on **major lifecycle events** (`EVENT=SETTING_UP`, `EVENT=DOWNLOAD_STARTED`, `EVENT=DOWNLOAD_PROGRESS` at 25%/50%/75%, `EVENT=DOWNLOAD_COMPLETE`, `EVENT=PIP_REQUIREMENTS_STARTED/COMPLETE`, `EVENT=SSH_TUNNEL_CREATED`, `EVENT=LOCAL_SMOKE_TEST_PASSED`, `EVENT=READY`, or `EVENT=TUNNEL_STATE_CHANGED` / `EVENT=FAILED`).
3. **Final Handoff Payload**: Once `EVENT=READY` fires, report the exact API details to the Orchestrator:
   - **Full API URL**: `http://127.0.0.1:8000/v1` (or configured `--port`)
   - **Full Model Name**: `qwen4-35b-a3b-l4-turbo`
   - **Tunnel State / Status File**: `/tmp/colab-l4-qwen4-<session>.status.json`
   - **Shared Log File**: `/tmp/colab-l4-qwen4-<session>.log`

### Launch in foreground (auto-stops VM on exit/Ctrl+C)
```bash
bash ~/.gemini/config/skills/colab-l4-qwen4/scripts/launch_qwen4_l4.sh
```

## Serving Profiles (`-m / --mode`)
- **`A` (Default)**: Repetition-Safe AG-FSD + Anti-Loop Guards (150–195 tok/s)
- **`B`**: Strict Lossless Verification Mode (`--disable-spec-verify`, 133.0 tok/s mean)
- **`C`**: Quality Profile `he_82_05` (`--spec-p-strict 0.82 --spec-fuzzy-alpha 0.05 --spec-fuzzy-min-p 0.02 --spec-fuzzy-cum-p 0.90`, 151.7 tok/s mean)

## Common Options
- `-s, --session NAME`: Session name (default: `qwen4-l4`).
- `-p, --port PORT`: Local & remote port (default: `8000`).
- `-i, --identity PATH`: Explicit `ed25519` / `ecdsa` SSH key path.
- `--config PATH`: Isolate `colab` session state (recommended for parallel agent runs).
- `--auth oauth2|adc`: Override auth provider.
- `--skip-smoke-test`: Skip the Step 4 `curl` check.

## Teardown & Recovery
- **Stop tunnel + VM** (after `--daemon`):
  ```bash
  kill "$(cat /tmp/colab-l4-qwen4-qwen4-l4.pid)" 2>/dev/null || true
  colab stop -s qwen4-l4
  ```
- **Inspect remote server logs**:
  ```bash
  colab ssh -s qwen4-l4 -- 'tail -n 50 /content/serve_l4_turbo.log'
  ```
- **HTTP `429` on SSH**: Pass `colab ssh -s qwen4-l4 --force` to clear stale `sshd` sessions.
- **Always run `colab stop -s <name>` when finished** so idle L4 VMs do not burn compute units.

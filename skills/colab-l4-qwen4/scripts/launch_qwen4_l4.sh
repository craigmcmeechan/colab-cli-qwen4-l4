#!/usr/bin/env bash
set -euo pipefail
umask 077

SESSION="qwen4-l4"
MODE="A"
PORT="8000"
IDENTITY=""
COLAB_CONFIG=""
COLAB_AUTH=""
HF_TOKEN_FILE="${HOME}/.cache/huggingface/token"
READY_TIMEOUT=1800
TUNNEL_CHECK_INTERVAL=60
SKIP_SMOKE_TEST=0
NO_TEARDOWN=0
DAEMON=0
LOG_FILE=""
STATUS_FILE=""
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RUNTIME_PATCH="${SCRIPT_DIR}/../runtime/l4_turbo_runtime.py"

HF_REPO="0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89"
MODEL_DIR="Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89"
SERVED_MODEL="qwen4-35b-a3b-l4-turbo"

TUNNEL_PID=""
VM_CREATED=0

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Provision a Colab L4 VM, deploy Qwen4-35B-A3B (EXL3 2.65bpw + DFlash2 sm_89),
open an SSH port-forwarding tunnel on 127.0.0.1:PORT, and verify with a
streaming OpenAI-compatible smoke test.

Detailed progress is written to --log-file (for Codex tailing), while
stdout/stderr emits only major lifecycle events to save agent tokens.

Options:
  -s, --session NAME         Colab session name (default: qwen4-l4)
  -m, --mode A|B|C           Serving profile (default: A)
                               A: Production AG-FSD + Anti-Loop (150-195 tok/s)
                               B: Strict Lossless (--disable-spec-verify)
                               C: Quality he_82_05 (151.7 tok/s)
  -p, --port PORT            Local & remote server port (default: 8000)
  -i, --identity PATH        SSH key path (ed25519 or ecdsa; auto-detected by default)
      --config PATH          Isolated colab sessions.json path
      --auth oauth2|adc      Colab CLI auth provider
      --hf-token-file PATH   Hugging Face token file (default: ~/.cache/huggingface/token)
      --log-file PATH        Shared progress log (default: /tmp/colab-l4-qwen4-<session>.log)
      --status-file PATH     Shared status JSON (default: /tmp/colab-l4-qwen4-<session>.status.json)
      --timeout SEC          Readiness timeout in seconds (default: 1800)
      --tunnel-interval SEC  Periodic tunnel health check interval (default: 60)
      --skip-smoke-test      Skip the streaming curl smoke test
      --no-teardown          Keep the Colab VM running when this script exits
      --daemon               Detach tunnel in background after smoke test passes
  -h, --help                 Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -s|--session) SESSION="$2"; shift 2 ;;
    -m|--mode) MODE="${2^^}"; shift 2 ;;
    -p|--port) PORT="$2"; shift 2 ;;
    -i|--identity) IDENTITY="$2"; shift 2 ;;
    --config) COLAB_CONFIG="$2"; shift 2 ;;
    --auth) COLAB_AUTH="$2"; shift 2 ;;
    --hf-token-file) HF_TOKEN_FILE="$2"; shift 2 ;;
    --log-file) LOG_FILE="$2"; shift 2 ;;
    --status-file) STATUS_FILE="$2"; shift 2 ;;
    --timeout) READY_TIMEOUT="$2"; shift 2 ;;
    --tunnel-interval) TUNNEL_CHECK_INTERVAL="$2"; shift 2 ;;
    --skip-smoke-test) SKIP_SMOKE_TEST=1; shift ;;
    --no-teardown) NO_TEARDOWN=1; shift ;;
    --daemon) DAEMON=1; NO_TEARDOWN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'ERROR: Unknown argument: %s\n' "$1" >&2; exit 1 ;;
  esac
done

case "$MODE" in
  A|B|C) ;;
  *) printf "ERROR: Invalid --mode '%s'. Must be A, B, or C.\n" "$MODE" >&2; exit 1 ;;
esac

LOG_FILE="${LOG_FILE:-/tmp/colab-l4-qwen4-${SESSION}.log}"
STATUS_FILE="${STATUS_FILE:-/tmp/colab-l4-qwen4-${SESSION}.status.json}"
: > "$LOG_FILE"

log_only() {
  printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*" >> "$LOG_FILE"
}

emit_event() {
  local event="$1"
  shift
  local msg="$*"
  local line="[colab-l4-qwen4] EVENT=${event} ${msg}"
  printf '%s\n' "$line" >&2
  log_only "$line"
}

write_status() {
  local state="$1"
  local tunnel_state="$2"
  local detail="${3:-}"
  python3 - "$STATUS_FILE" "$state" "$tunnel_state" "$SESSION" "$MODE" "$PORT" "$SERVED_MODEL" "$HF_REPO" "$LOG_FILE" "${TUNNEL_PID:-}" "$detail" <<'PY'
import json, sys, datetime
path, state, tunnel_state, session, mode, port, model, repo, log_file, pid, detail = sys.argv[1:]
data = {
    "updated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "state": state,
    "tunnel_state": tunnel_state,
    "session": session,
    "mode": mode,
    "api_url": f"http://127.0.0.1:{port}/v1",
    "tunnel_port": int(port),
    "model_name": model,
    "hf_repo": repo,
    "tunnel_pid": int(pid) if pid.isdigit() else None,
    "log_file": log_file,
    "detail": detail,
}
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
PY
}

die() {
  emit_event "FAILED" "$*"
  write_status "FAILED" "DOWN" "$*" || true
  exit 1
}

COLAB_GLOBAL_ARGS=()
if [[ -n "$COLAB_CONFIG" ]]; then
  COLAB_GLOBAL_ARGS+=(--config "$COLAB_CONFIG")
fi
if [[ -n "$COLAB_AUTH" ]]; then
  COLAB_GLOBAL_ARGS+=(--auth "$COLAB_AUTH")
fi

colab_cmd() {
  colab "${COLAB_GLOBAL_ARGS[@]}" "$@"
}

cleanup() {
  local rc=$?
  if [[ "$DAEMON" -eq 1 && "$rc" -eq 0 ]]; then
    return 0
  fi
  if [[ -n "$TUNNEL_PID" ]] && kill -0 "$TUNNEL_PID" 2>/dev/null; then
    emit_event "TUNNEL_CLOSING" "pid=${TUNNEL_PID}"
    kill "$TUNNEL_PID" 2>/dev/null || true
    wait "$TUNNEL_PID" 2>/dev/null || true
  fi
  if [[ "$VM_CREATED" -eq 1 && "$NO_TEARDOWN" -eq 0 ]]; then
    emit_event "VM_STOPPING" "session=${SESSION}"
    colab_cmd stop -s "$SESSION" >/dev/null 2>&1 || true
  fi
  write_status "STOPPED" "DOWN" "exit_code=${rc}" || true
  return "$rc"
}
trap cleanup EXIT INT TERM HUP

# 1. Preflight checks
for bin in colab ssh curl python3; do
  command -v "$bin" >/dev/null 2>&1 || die "Required command '$bin' not found on PATH."
done
[[ -r "$RUNTIME_PATCH" ]] || die "Runtime patch '$RUNTIME_PATCH' is missing."

if [[ -z "${HF_TOKEN:-}" ]]; then
  [[ -r "$HF_TOKEN_FILE" ]] || die "HF_TOKEN is not set and '$HF_TOKEN_FILE' is missing/unreadable."
  HF_TOKEN="$(tr -d '[:space:]' < "$HF_TOKEN_FILE")"
  [[ -n "$HF_TOKEN" ]] || die "Hugging Face token file '$HF_TOKEN_FILE' is empty."
fi

resolve_ssh_key() {
  if [[ -n "$IDENTITY" ]]; then
    [[ -e "$IDENTITY" ]] || die "SSH identity '$IDENTITY' not found."
    printf '%s' "$IDENTITY"
    return 0
  fi
  local candidate pub
  for candidate in "${HOME}/.ssh/id_ed25519" "${HOME}/.ssh/id_ecdsa"; do
    if [[ -e "${candidate}.pub" && -e "$candidate" ]]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  for pub in "${HOME}/.ssh/"*.pub; do
    [[ -e "$pub" ]] || continue
    candidate="${pub%.pub}"
    [[ -e "$candidate" ]] || continue
    case "$(awk '{print $1}' "$pub")" in
      ssh-ed25519|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521)
        printf '%s' "$candidate"
        return 0
        ;;
    esac
  done
  die "No ed25519/ecdsa key found in ~/.ssh/. Run 'ssh-keygen -t ed25519' or pass --identity PATH."
}

SSH_PRIV_KEY="$(resolve_ssh_key)"
SSH_PUB_KEY="${SSH_PRIV_KEY%.pub}.pub"
[[ -e "$SSH_PUB_KEY" ]] || die "Public key '$SSH_PUB_KEY' not found."
KEY_TYPE="$(awk '{print $1}' "$SSH_PUB_KEY")"
case "$KEY_TYPE" in
  ssh-ed25519|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521) ;;
  *) die "Unsupported SSH key type '$KEY_TYPE' (Colab rejects RSA; use ed25519 or ecdsa)." ;;
esac

if python3 -c "import socket, sys; s = socket.socket(); s.settimeout(0.5); rc = s.connect_ex(('127.0.0.1', int(sys.argv[1]))); s.close(); sys.exit(0 if rc == 0 else 1)" "$PORT" 2>/dev/null; then
  die "Local port $PORT is already in use."
fi

# 2. Provision L4 VM
write_status "SETTING_UP" "DOWN" "Provisioning Colab L4 VM"
emit_event "SETTING_UP" "session=${SESSION} gpu=L4 mode=${MODE} log_file=${LOG_FILE} status_file=${STATUS_FILE}"
colab_cmd new -s "$SESSION" --gpu L4 >> "$LOG_FILE" 2>&1
VM_CREATED=1
colab_cmd upload -s "$SESSION" "$RUNTIME_PATCH" /content/l4_turbo_runtime_codex.py >> "$LOG_FILE" 2>&1
emit_event "RUNTIME_PATCH_UPLOADED" "staged=/content/l4_turbo_runtime_codex.py"

# 3. Bootstrap dependencies, download model, and launch serve_l4_turbo.py
MODE_ARGS=""
case "$MODE" in
  A) MODE_ARGS="" ;;
  B) MODE_ARGS="--disable-spec-verify" ;;
  C) MODE_ARGS="--spec-p-strict 0.82 --spec-fuzzy-alpha 0.05 --spec-fuzzy-min-p 0.02 --spec-fuzzy-cum-p 0.90" ;;
esac

write_status "DOWNLOADING" "DOWN" "Installing hf_transfer and downloading model"
LAST_MILESTONE=-1
while IFS= read -r line; do
  log_only "$line"
  case "$line" in
    "[remote] EVENT=DOWNLOAD_STARTED"*)
      emit_event "DOWNLOAD_STARTED" "${line#"[remote] EVENT=DOWNLOAD_STARTED "}"
      ;;
    "[remote] DOWNLOAD_PROGRESS "*)
      pct="${line#"[remote] DOWNLOAD_PROGRESS "}"
      pct="${pct%% *}"
      if [[ "$pct" =~ ^[0-9]+$ ]]; then
        milestone=$(( (pct / 25) * 25 ))
        if [[ "$milestone" -ge 25 && "$milestone" -gt "$LAST_MILESTONE" ]]; then
          LAST_MILESTONE=$milestone
          emit_event "DOWNLOAD_PROGRESS" "${line#"[remote] DOWNLOAD_PROGRESS "}"
          write_status "DOWNLOADING" "DOWN" "Model download ${milestone}%"
        fi
      fi
      ;;
    "[remote] EVENT=DOWNLOAD_COMPLETE"*)
      emit_event "DOWNLOAD_COMPLETE" "100%"
      ;;
    "[remote] EVENT=PIP_REQUIREMENTS_STARTED"*)
      emit_event "PIP_REQUIREMENTS_STARTED" "Installing runtime/requirements.txt"
      write_status "PIP_INSTALLING" "DOWN" "Installing runtime/requirements.txt"
      ;;
    "[remote] EVENT=PIP_REQUIREMENTS_COMPLETE"*)
      emit_event "PIP_REQUIREMENTS_COMPLETE" "Dependencies installed"
      ;;
    "[remote] EVENT=SERVER_LAUNCHED"*)
      emit_event "SERVER_LAUNCHED" "serve_l4_turbo.py starting (Mode ${MODE})"
      write_status "LOADING_MODEL" "DOWN" "Loading model and CUDA graphs"
      ;;
  esac
done < <(
  colab_cmd ssh -s "$SESSION" -i "$SSH_PRIV_KEY" -- bash -s <<REMOTE_EOF 2>&1
set -euo pipefail
export HF_TOKEN=$(printf '%q' "$HF_TOKEN")
export HF_HUB_ENABLE_HF_TRANSFER=1

cd /content
pip install -q -U "huggingface_hub[hf_transfer]"

TOTAL_BYTES=\$(python3 -c '
import os
from huggingface_hub import HfApi
info = HfApi(token=os.environ.get("HF_TOKEN")).repo_info("$HF_REPO", files_metadata=True)
print(sum(s.size or 0 for s in (info.siblings or [])))
' 2>/dev/null || echo 0)

echo "[remote] EVENT=DOWNLOAD_STARTED repo=$HF_REPO total_bytes=\$TOTAL_BYTES"
hf download "$HF_REPO" --local-dir "./$MODEL_DIR" > /content/hf_download.log 2>&1 &
DL_PID=\$!
DL_START=\$(date +%s)
PREV_BYTES=0
PREV_TIME=\$DL_START

while kill -0 "\$DL_PID" 2>/dev/null; do
  NOW=\$(date +%s)
  CUR_BYTES=\$(du -sb "/content/$MODEL_DIR" 2>/dev/null | awk '{print \$1}' || echo 0)
  DT=\$(( NOW - PREV_TIME ))
  if [[ "\$DT" -le 0 ]]; then DT=1; fi
  RATE_MBS=\$(awk -v c="\$CUR_BYTES" -v p="\$PREV_BYTES" -v dt="\$DT" 'BEGIN{d=c-p; if(d<0)d=0; printf "%.1f", d/(1048576*dt)}')
  CUR_GB=\$(awk -v c="\$CUR_BYTES" 'BEGIN{printf "%.2f", c/1073741824}')
  if [[ "\$TOTAL_BYTES" -gt 0 ]]; then
    PCT=\$(( CUR_BYTES * 100 / TOTAL_BYTES ))
    if [[ "\$PCT" -gt 99 ]]; then PCT=99; fi
    FILLED=\$(( PCT / 5 ))
    EMPTY=\$(( 20 - FILLED ))
    BAR=\$(printf '%*s' "\$FILLED" '' | tr ' ' '#')\$(printf '%*s' "\$EMPTY" '' | tr ' ' '-')
    TOT_GB=\$(awk -v t="\$TOTAL_BYTES" 'BEGIN{printf "%.2f", t/1073741824}')
    printf '[remote] DOWNLOAD_PROGRESS %d [%s] %s/%s GB (%s MB/s)\n' "\$PCT" "\$BAR" "\$CUR_GB" "\$TOT_GB" "\$RATE_MBS"
  else
    printf '[remote] DOWNLOAD_PROGRESS 0 %s GB (%s MB/s)\n' "\$CUR_GB" "\$RATE_MBS"
  fi
  PREV_BYTES=\$CUR_BYTES
  PREV_TIME=\$NOW
  sleep 3
done

if ! wait "\$DL_PID"; then
  echo "[remote] ERROR: hf download failed" >&2
  tail -n 50 /content/hf_download.log >&2 || true
  exit 1
fi
echo "[remote] EVENT=DOWNLOAD_COMPLETE"

echo "[remote] EVENT=PIP_REQUIREMENTS_STARTED"
cd "/content/$MODEL_DIR"
pip install -q -r runtime/requirements.txt
echo "[remote] EVENT=PIP_REQUIREMENTS_COMPLETE"
cp /content/l4_turbo_runtime_codex.py runtime/l4_turbo_runtime.py
echo "[remote] EVENT=RUNTIME_PATCH_APPLIED"

pkill -f "runtime/serve_l4_turbo.py" >/dev/null 2>&1 || true
nohup python runtime/serve_l4_turbo.py \\
  --model-dir ./exl3-2.65bpw \\
  --draft-dir ./dflash2-v6-8L-Large-b8 \\
  --dense4-overlay ./overlays/exl3_dense4_noqsa_overlay.safetensors \\
  --gdn3-overlay ./overlays/exl3_gdn3_overlay.safetensors \\
  --lmhead3-overlay ./overlays/exl3_lmhead3_overlay.safetensors \\
  $MODE_ARGS \\
  --max-context 262144 \\
  --host 127.0.0.1 --port "$PORT" \\
  > /content/serve_l4_turbo.log 2>&1 < /dev/null &

echo \$! > /content/serve_l4_turbo.pid
echo "[remote] EVENT=SERVER_LAUNCHED pid=\$(cat /content/serve_l4_turbo.pid)"
REMOTE_EOF
)
REMOTE_PID=$!
if ! wait "$REMOTE_PID"; then
  die "Remote setup failed (see ${LOG_FILE})."
fi

# 4. Open SSH port-forwarding tunnel
PROXY_CMD="colab"
for arg in "${COLAB_GLOBAL_ARGS[@]}"; do
  PROXY_CMD+=" $(printf '%q' "$arg")"
done
PROXY_CMD+=" ssh --proxy-mode -s $(printf '%q' "$SESSION") -i $(printf '%q' "$SSH_PRIV_KEY")"

ssh -N \
  -o ExitOnForwardFailure=yes \
  -o ServerAliveInterval=30 \
  -o ServerAliveCountMax=3 \
  -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/dev/null \
  -o LogLevel=ERROR \
  -o "ProxyCommand=$PROXY_CMD" \
  -i "$SSH_PRIV_KEY" \
  -L "127.0.0.1:${PORT}:127.0.0.1:${PORT}" \
  root@colab-runtime \
  >/tmp/colab-l4-tunnel-"${SESSION}".log 2>&1 &
TUNNEL_PID=$!

emit_event "SSH_TUNNEL_CREATED" "url=http://127.0.0.1:${PORT}/v1 pid=${TUNNEL_PID}"
write_status "LOADING_MODEL" "UP" "SSH tunnel established; waiting for server readiness"

# 5. Readiness poll (detailed ticks logged to $LOG_FILE only)
POLL_START=$(date +%s)
DEADLINE=$(( POLL_START + READY_TIMEOUT ))
READY=0
while [[ $(date +%s) -lt $DEADLINE ]]; do
  if ! kill -0 "$TUNNEL_PID" 2>/dev/null; then
    cat "/tmp/colab-l4-tunnel-${SESSION}.log" >> "$LOG_FILE" 2>&1 || true
    die "SSH tunnel exited unexpectedly during startup."
  fi
  if curl -sf "http://127.0.0.1:${PORT}/v1/models" >/dev/null 2>&1; then
    READY=1
    break
  fi
  ELAPSED=$(( $(date +%s) - POLL_START ))
  log_only "[startup] Waiting for serve_l4_turbo.py (${ELAPSED}s / ${READY_TIMEOUT}s)..."
  sleep 5
done

if [[ "$READY" -ne 1 ]]; then
  colab_cmd ssh -s "$SESSION" -i "$SSH_PRIV_KEY" -- 'tail -n 60 /content/serve_l4_turbo.log' >> "$LOG_FILE" 2>&1 || true
  die "Timed out waiting for serve_l4_turbo.py (see ${LOG_FILE})."
fi

# 6. Step 4 Smoke Test
if [[ "$SKIP_SMOKE_TEST" -eq 0 ]]; then
  SMOKE_OUT="$(curl -sfN "http://127.0.0.1:${PORT}/v1/chat/completions" \
    -H "Content-Type: application/json" \
    -d "{
      \"model\": \"${SERVED_MODEL}\",
      \"messages\": [{\"role\": \"user\", \"content\": \"Prove that there are infinitely many primes congruent to 3 mod 4.\"}],
      \"temperature\": 0.0,
      \"max_tokens\": 1024,
      \"stream\": true
    }")" || die "Local smoke test curl failed."

  if [[ "$SMOKE_OUT" != *"data:"* ]]; then
    die "Local smoke test response did not contain SSE data chunks."
  fi
  emit_event "LOCAL_SMOKE_TEST_PASSED" "model=${SERVED_MODEL}"
fi

write_status "READY" "UP" "OpenAI-compatible endpoint verified and serving"
emit_event "READY" "api_url=http://127.0.0.1:${PORT}/v1 model=${SERVED_MODEL} session=${SESSION}"

cat <<EOF
READY:
  API URL:     http://127.0.0.1:${PORT}/v1
  Model Name:  ${SERVED_MODEL}
  HF Repo:     ${HF_REPO}
  Tunnel Port: ${PORT}
  Session:     ${SESSION} (Mode ${MODE})
  Tunnel PID:  ${TUNNEL_PID}
  Log File:    ${LOG_FILE}
  Status File: ${STATUS_FILE}
  Stop cmd:    colab stop -s ${SESSION}
EOF

if [[ "$DAEMON" -eq 1 ]]; then
  printf '%s\n' "$TUNNEL_PID" > "/tmp/colab-l4-qwen4-${SESSION}.pid"
  exit 0
fi

# Foreground mode: periodic tunnel health check (writes to status/log; only emits on state change)
LAST_TUNNEL_HEALTH="UP"
while kill -0 "$TUNNEL_PID" 2>/dev/null; do
  if curl -sf --max-time 3 "http://127.0.0.1:${PORT}/v1/models" >/dev/null 2>&1; then
    CUR_HEALTH="UP"
  else
    CUR_HEALTH="DEGRADED"
  fi
  write_status "READY" "$CUR_HEALTH" "Periodic tunnel check"
  log_only "[tunnel] state=${CUR_HEALTH} pid=${TUNNEL_PID}"
  if [[ "$CUR_HEALTH" != "$LAST_TUNNEL_HEALTH" ]]; then
    emit_event "TUNNEL_STATE_CHANGED" "state=${CUR_HEALTH}"
    LAST_TUNNEL_HEALTH="$CUR_HEALTH"
  fi
  sleep "$TUNNEL_CHECK_INTERVAL"
done

die "SSH tunnel process exited unexpectedly."

# 02 — VM Provisioning & Model Spec

## 1. Colab Runtime Hardware Specification

- **Target Accelerator**: NVIDIA **L4** (`--gpu L4`, Ada Lovelace `sm_89`, 24 GB VRAM).
- **Machine Shape (`--high-mem`)**:
  - In `colab-cli` (`src/colab_cli/client.py`, `HIGH_MEM_MACHINES`), only `CPU`, `T4`, and `A100` expose a separate `--high-mem` (`shape=hm`) tier.
  - `L4` has only **one fixed machine shape** in Colab (already provisioned with the L4 high-RAM VM configuration). Passing `--high-mem` with `--gpu L4` is ignored by `colab new` with a warning to `stderr`.
  - **Provision command**: `colab new -s <session> --gpu L4`
- **Account Prerequisite**: The authenticated Google account must have Colab tier/quota entitlement for `L4` (otherwise `/tun/m/assign` returns HTTP `400` or `412`).

---

## 2. Step-by-Step VM Bootstrap Pipeline

```mermaid
flowchart TD
    Start["colab new -s session --gpu L4"] --> Token["Read HF_TOKEN from ~/.cache/huggingface/token"]
    Token --> Step1["Step 1: pip install huggingface_hub[hf_transfer] and hf download"]
    Step1 --> Step2["Step 2: pip install -r runtime/requirements.txt"]
    Step2 --> Mode{"Step 3: Select Serving Profile"}
    Mode -->|"Profile A (Default)"| RunA["AG-FSD + Anti-Loop (150-195 tok/s)"]
    Mode -->|"Profile B"| RunB["Strict Lossless (--disable-spec-verify)"]
    Mode -->|"Profile C"| RunC["Quality he_82_05 (spec-p-strict 0.82)"]
    RunA --> Tunnel["Open SSH Tunnel 127.0.0.1:8000"]
    RunB --> Tunnel
    RunC --> Tunnel
    Tunnel --> Step4["Step 4: Streaming curl Smoke Test (/v1/chat/completions)"]
```

### Step 1: Model & Runtime Download (Hugging Face)
- **Repository**: `0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89`
- **Authentication**: Read `HF_TOKEN` at runtime from `/home/craigmcmeechan/.cache/huggingface/token` (`0600` permissions). Never embed the token in scripts, docs, or git-tracked files.
- **Commands executed on the VM (`/content`)**:
  ```bash
  pip install -U "huggingface_hub[hf_transfer]"
  HF_HUB_ENABLE_HF_TRANSFER=1 HF_TOKEN="$HF_TOKEN" hf download \
    0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89 \
    --local-dir ./Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89
  ```
- **Progress Reporting (Non-TTY & Token-Saving)**: Because `colab ssh -- bash -s` runs without a PTY, `hf download` runs in the background while the remote script queries `HfApi().repo_info(..., files_metadata=True)` for the total byte count and polls `du -sb` every 3s. Detailed progress bars are written to `--log-file` (`/tmp/colab-l4-qwen4-<session>.log`), while `stderr` emits only major milestones (`EVENT=DOWNLOAD_STARTED`, `EVENT=DOWNLOAD_PROGRESS` at 25%/50%/75%, and `EVENT=DOWNLOAD_COMPLETE`).

### Step 2: Install Dependencies (Google Colab L4 / NVIDIA Ada `sm_89` / CUDA 12.x)
```bash
cd ./Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89
pip install -r runtime/requirements.txt
```

### Step 3: Launch Inference Server (`runtime/serve_l4_turbo.py`)

All three profiles bind `--host 127.0.0.1 --port 8000` inside the VM and configure `--max-context 262144`:

#### Profile A — Recommended Production Default *(Default)*
Repetition-Safe AG-FSD + Anti-Loop Guards (150–195 tok/s):
```bash
python runtime/serve_l4_turbo.py \
  --model-dir ./exl3-2.65bpw \
  --draft-dir ./dflash2-v6-8L-Large-b8 \
  --dense4-overlay ./overlays/exl3_dense4_noqsa_overlay.safetensors \
  --gdn3-overlay ./overlays/exl3_gdn3_overlay.safetensors \
  --lmhead3-overlay ./overlays/exl3_lmhead3_overlay.safetensors \
  --max-context 262144 \
  --host 127.0.0.1 --port 8000
```

#### Profile B — Strict Lossless Verification Mode
133.0 tok/s mean, exact target tokens only:
```bash
python runtime/serve_l4_turbo.py \
  --model-dir ./exl3-2.65bpw \
  --draft-dir ./dflash2-v6-8L-Large-b8 \
  --dense4-overlay ./overlays/exl3_dense4_noqsa_overlay.safetensors \
  --gdn3-overlay ./overlays/exl3_gdn3_overlay.safetensors \
  --lmhead3-overlay ./overlays/exl3_lmhead3_overlay.safetensors \
  --disable-spec-verify \
  --max-context 262144 \
  --host 127.0.0.1 --port 8000
```

#### Profile C — Quality Profile (`he_82_05`)
151.7 tok/s mean, 22/22 Top-200:
```bash
python runtime/serve_l4_turbo.py \
  --model-dir ./exl3-2.65bpw \
  --draft-dir ./dflash2-v6-8L-Large-b8 \
  --dense4-overlay ./overlays/exl3_dense4_noqsa_overlay.safetensors \
  --gdn3-overlay ./overlays/exl3_gdn3_overlay.safetensors \
  --lmhead3-overlay ./overlays/exl3_lmhead3_overlay.safetensors \
  --spec-p-strict 0.82 --spec-fuzzy-alpha 0.05 --spec-fuzzy-min-p 0.02 --spec-fuzzy-cum-p 0.90 \
  --max-context 262144 \
  --host 127.0.0.1 --port 8000
```

Because model weight loading + CUDA graph / PTX initialization can take time, the server must be started in the background on the VM (logging to `/content/serve_l4_turbo.log`) and polled until port `8000` is accepting connections.

### Step 4: Final Smoke Test (OpenAI API — Streaming, Reasoning & Tool Calling)
Once the SSH tunnel (`127.0.0.1:8000 -> VM:127.0.0.1:8000`) is up, verify end-to-end inference from the **local host**:

```bash
curl -s http://127.0.0.1:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "qwen4-35b-a3b-l4-turbo",
    "messages": [{"role": "user", "content": "Prove that there are infinitely many primes congruent to 3 mod 4."}],
    "temperature": 0.0,
    "max_tokens": 1024,
    "stream": true
  }'
```
A successful smoke test returns HTTP `200` with SSE `data: ...` chunks and terminates cleanly with `data: [DONE]`.

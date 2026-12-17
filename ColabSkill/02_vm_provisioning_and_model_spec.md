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
- **Authentication**: Read `HF_TOKEN` at runtime from `~/.cache/huggingface/token` (`0600` permissions). Never embed the token in scripts, docs, or git-tracked files.
- **Commands executed on the VM (`/content`)**:
  ```bash
  pip install -U "huggingface_hub[hf_transfer]"
  HF_HUB_ENABLE_HF_TRANSFER=1 HF_TOKEN="$HF_TOKEN" hf download \
    0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89 \
    --local-dir ./Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89
  ```
- **Progress Reporting**: Because `colab ssh -- bash -s` runs without a PTY, `hf download` runs in the background while the remote script queries `HfApi().repo_info(..., files_metadata=True)` for the total byte count and polls `du -sb` every 3s. Detailed progress bars are written to `--log-file` (`/tmp/colab-l4-qwen4-<session>.log`). Codex reads that log and posts the latest downloaded bytes and rate in the conversation about every 20 seconds until completion, including unchanged progress.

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

### Future: startup visibility and compiled-kernel reuse

The [model card](https://huggingface.co/0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89) says its custom Ada `sm_89` operators are JIT-compiled by PyTorch/Ninja on first startup. In the current model runtime, [`l4_turbo_runtime.py`](https://huggingface.co/0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89/blob/main/runtime/l4_turbo_runtime.py) calls `model.load(progressbar=False)` and `draft.load(progressbar=False)`. The CUDA extension modules call `torch.utils.cpp_extension.load_inline(..., verbose=False)` with fixed `/tmp/*_build` directories. The linked [`serve_l4_turbo.py`](https://huggingface.co/0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89/blob/main/runtime/serve_l4_turbo.py) prints "Loading model", invokes `build_l4_turbo_generator(cfg)` as one long call, then prints "Ready" and performs a warmup before starting HTTP. This explains why `/content/serve_l4_turbo.log` can show only "Loading model" for several minutes while work continues.

The [credited runtime adaptation](../skills/colab-l4-qwen4/runtime/l4_turbo_runtime.py) now emits named startup stages and elapsed times around target/draft loads, kernel patches, CUDA graph capture, and speculative verification. The launcher uploads it before model bootstrap and applies it before the server starts. Codex can retrieve the remote server log through the file API during readiness. Individual PyTorch/Ninja compiler steps remain hidden; enabling or capturing build output is a future improvement.

The fixed build directories make it possible to experiment with archiving compiled extensions from a successful L4 run and restoring them on later VMs. During the first live run, ExLlamaV3's larger core build was observed under `/root/.cache/torch_extensions/py313_cu130/exllamav3_ext/`; its `build.ninja` listed 210 object builds. The completed ExLlamaV3 and three custom-kernel build directories were archived on the VM and copied to a private local cache using the CLI file API. The archive is 84,231,656 bytes (SHA-256 `c6082fb0bcbadf5ec81e082dcbd24f88cc16cd7271921cd092d4b095b76f47d8`). It is not in Git or restored automatically. A single `.so` may be insufficient because Ninja uses build inputs and metadata to decide whether to rebuild.

Before reuse, record and compare the model source revision, extension source and flags, GPU architecture (`sm_89`), Python, PyTorch, CUDA toolkit/driver, compiler, and ABI. Keep archives private and verify a restored build with a clean startup and inference smoke test. A copied binary may be rejected or rebuilt by PyTorch/Ninja; cached extensions would only shorten compilation, not weight download, weight loading, or CUDA graph capture. A future benchmark should compare cold startup, restored-cache startup, and a mismatched-cache fallback before adopting this path.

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

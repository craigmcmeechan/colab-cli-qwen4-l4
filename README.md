# Codex Colab Remote Inference

This repository combines the [Google Colab CLI](https://github.com/googlecolab/google-colab-cli) with a [Codex skill](skills/colab-l4-qwen4/SKILL.md) and [launcher](skills/colab-l4-qwen4/scripts/launch_qwen4_l4.sh) for an on-demand remote inference server. Codex provisions a Colab **L4 GPU** VM, downloads [this specific Qwen4-35B EXL3/DFlash2 model](https://huggingface.co/0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89), starts its OpenAI-compatible server, and forwards it over SSH to `http://127.0.0.1:8000/v1` on your machine. The model includes custom Ada `sm_89` CUDA/PTX kernels. Its model card reports up to **9.11×** mean throughput versus a `llama.cpp Q4_K_M` baseline in the **Nucleus-94** profile; this launcher's default profile is **A**, so that figure is a model-card result, not a measured promise for this setup.

The first live model download transferred about 34.1 GiB. The launcher writes detailed progress to a local log; Codex checks that log and posts an update about every 20 seconds until the download completes. Once the streaming smoke test passes, the endpoint remains available for local AI clients until its tunnel and Colab VM are stopped.

First startup can take additional time after the download because the model loads weights and JIT-compiles custom CUDA kernels. Our [credited runtime adaptation](skills/colab-l4-qwen4/runtime/l4_turbo_runtime.py) logs the major load and kernel stages with elapsed times to the remote server log. The [model specification](ColabSkill/02_vm_provisioning_and_model_spec.md) describes compatibility checks for future reuse of compiled kernels; cache restoration is not enabled yet.

```mermaid
flowchart LR
    Codex --> Launcher[Codex skill and launcher]
    Launcher --> Colab[Colab L4 VM and Qwen4 server]
    Clients[Local AI clients] --> Tunnel[127.0.0.1:8000 SSH tunnel]
    Tunnel --> Colab
```

> [!NOTE]
> **Platform support:** the Colab CLI currently supports **Linux and macOS** only. Windows is not supported at this time.

## Install

Run from the repository root:

```bash
./install.sh
```

The installer adds `uv` if needed using [Astral's standalone installer](https://docs.astral.sh/uv/getting-started/installation/), installs `google-colab-cli` as a user tool, and copies the custom skill to `${CODEX_HOME:-~/.codex}/skills/colab-l4-qwen4`. It leaves an existing skill directory untouched. Start a new Codex turn after installation so the skill is discovered.

Before launching, you need Colab access with L4 entitlement, a matching ed25519 or ECDSA SSH key pair, and a Hugging Face account with an [access token](https://huggingface.co/settings/tokens) that can download the linked model. Store the token at `~/.cache/huggingface/token` with `0600` permissions; the launcher reads it from that file. Keep the token out of the repository and chat logs.

Run `colab sessions` once to check CLI authentication. If there is no cached OAuth credential, the CLI prints a Google sign-in URL and prompts for a pasted code. Alternatively, configure Application Default Credentials and run `colab --auth=adc sessions`. **`colab auth` is a different command:** it gives programs inside an already running VM Google Cloud credentials and is not required to authenticate this CLI or download the Hugging Face model.

## Launch and use the endpoint

Ask Codex to start the `colab-l4-qwen4` skill and make the model available. The skill runs the launcher, reports progress every 20 seconds during the download, and verifies a streaming chat completion. To run it directly:

```bash
bash ~/.codex/skills/colab-l4-qwen4/scripts/launch_qwen4_l4.sh --daemon
```

The upstream model provides three serving profiles. Select one with the launcher's `--mode` flag. The throughput figures below are from the upstream model card, not measurements from this repository.

| Mode | Upstream profile | Launcher setting | Upstream reported mean throughput |
| --- | --- | --- | --- |
| **A** (default) | Recommended production, repetition-safe AG-FSD and anti-loop guards | `--mode A` | 150–195 tokens/s range |
| **B** | Strict lossless verification | `--mode B` (`--disable-spec-verify`) | 133.0 tokens/s |
| **C** | Quality `he_82_05` | `--mode C` (four `--spec-*` tuning flags) | 151.7 tokens/s, 22/22 Top-200 |

To switch profiles, stop the current session and launch again with the chosen `--mode`. The current endpoint uses A.

When ready, local clients use **base URL** `http://127.0.0.1:8000/v1` and **model** `qwen4-35b-a3b-l4-turbo`. The local tunnel binds to loopback only. The detailed log and status file are `/tmp/colab-l4-qwen4-qwen4-l4.log` and `/tmp/colab-l4-qwen4-qwen4-l4.status.json`. Use `--session`, `--port`, `--identity`, `--config`, or `--auth` to change the defaults; see the [workflow spec](ColabSkill/README.md).

The server implements `POST /v1/chat/completions` with both `"stream": true` (server-sent events) and `"stream": false` (one JSON response). It does not implement the separate `POST /v1/completions` route. The default local setup needs no API key; if a client requires one, use a placeholder such as `local`. Do not enter your Hugging Face token as the client API key.

To stop the default daemon session, ask Codex to stop it or run:

```bash
kill "$(cat /tmp/colab-l4-qwen4-qwen4-l4.pid)"
colab stop -s qwen4-l4
colab sessions
```

The L4 VM consumes Colab resources while it remains allocated. The endpoint depends on the local SSH tunnel staying alive.

## Model source and credits

The model, serving code, and custom CUDA kernels come from [0xfaskety's Qwen4 L4 model repository](https://huggingface.co/0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89). Its model card credits the [Alibaba Qwen Team's foundation model](https://huggingface.co/Qwen/Qwen4-35B-A3B), [turboderp's EXL3 quantization](https://huggingface.co/turboderp/Qwen4-35B-A3B-exl3) and [ExLlamaV3](https://github.com/turboderp-org/exllamav3), and [RadixArk's initial DFlash2 architecture](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2). The model repository identifies Apache-2.0 as its license. See the [copied license, requirements, and source revision](vendor/qwen4_l4/SOURCE.md). This repository's Codex orchestration and launcher are separate additions; the performance results quoted above belong to the model's authors.

## General Colab CLI

The bundled CLI also provisions CPU, GPU, and TPU runtimes, executes local Python or notebooks remotely, manages files, and exports session history. Its command reference follows below; the [general `colab-operator` skill](skills/colab-operator/SKILL.md) covers those operations.

---

## Key Features

* **Instant VM Provisioning:** Spin up CPU, GPU (T4, L4, G4, H100, A100), or TPU (v5e1, v6e1) runtimes in seconds.
* **Robust Code Execution:** Run local Python scripts, Jupyter Notebooks (`.ipynb`), or piped `stdin` code; launch interactive REPLs or SSH shells (`colab ssh`).
* **Ephemeral Job Runner (`colab run`):** Provision a fresh VM, execute a local script with forwarded arguments, retrieve output files, and automatically tear down the runtime in a single command.
* **Activity-Based Liveness:** Sessions stay alive as long as the kernel is active, with the Colab backend automatically maintaining liveness.
* **Seamless Workspace Automation:** Mount Google Drive, authenticate Google Cloud Platform (GCP) credentials, and install dependencies with high-performance `uv` package management.
* **State & Log Archival:** Inspect local session states or export interactive history logs to standard Jupyter Notebooks, Markdown, or structured JSONL.

---

## General CLI quick start

Run a CPU-based VM runtime, execute some code, and clean up:

```bash
# 1. Provision a new session
colab new

# 2. Execute code from stdin
echo 'print("Hello from Google Colab!")' | colab exec

# 3. Stop and release the VM resource
colab stop
```

> [!NOTE]
> When only one session is active, you can omit the `-s, --session` option;
> the CLI automatically knows it.


---

## Command Index

Run `colab <command> --help` to view specific options, defaults, and detailed help.

### Session Management
| Command | Description |
| --- | --- |
| `colab new [-s NAME] [--gpu GPU] [--tpu TPU] [--high-mem]` | Allocate a new CPU, GPU, or TPU VM runtime (optionally high-RAM) |
| `colab sessions` | List all active sessions currently active on the backend |
| `colab status [-s NAME]` | Display hardware, machine shape, status, and local metadata for active sessions |
| `colab restart-kernel [-s NAME]` | Restart the active session's Jupyter kernel |
| `colab stop [-s NAME]` | Terminate a session VM and release its resources |
| `colab url [-s NAME] [--open]` | Print or open a browser URL connecting to the active session |

### Execution
| Command | Description |
| --- | --- |
| `colab run [--gpu GPU] [--tpu TPU] [--high-mem] [--keep] SCRIPT [ARGS...]` | Run a local script on a fresh VM, forwarding arguments, then release it |
| `colab exec [-s NAME] [-f FILE] [--output-image PATH]` | Execute Python code from stdin, a local `.py` file, or a `.ipynb` notebook |
| `colab repl [-s NAME] [--output-image PATH]` | Start an interactive Python REPL on the VM (exits cleanly on piped EOF) |
| `colab ssh [-s NAME] [--proxy-mode] [-i KEY] [--gpu GPU] [--tpu TPU] [--high-mem] [-- CMD ...]` | Open an SSH shell to the runtime over WebSocket, run a one-shot remote command (`-- CMD`), or act as an OpenSSH `ProxyCommand` bridge for IDE remote-dev |

### File Operations
| Command | Description |
| --- | --- |
| `colab ls [-s NAME] [PATH]` | List remote files on the VM |
| `colab upload [-s NAME] LOCAL REMOTE` | Upload a local file to the VM filesystem |
| `colab download [-s NAME] REMOTE LOCAL` | Download a remote file from the VM filesystem |
| `colab rm [-s NAME] PATH` | Delete a remote file on the VM filesystem |
| `colab edit [-s NAME] PATH` | Edit a remote file in-place using your local `$EDITOR` |

### Automation & Utilities
| Command | Description |
| --- | --- |
| `colab auth [-s NAME]` | Authenticate the VM for GCP services (BigQuery, GCS, etc.) |
| `colab logout` | Clear local OAuth2 and cached runtime tokens to sign out or switch accounts |
| `colab drivemount [-s NAME] [PATH]` | Mount Google Drive on the VM (default: `/content/drive`) |
| `colab install [-s NAME] [-r FILE \| PKG...]` | Install packages on the VM using `uv` (falls back to `pip`) |
| `colab log [-s NAME] [-n N] [-o FILE]` | View or export session history (`.ipynb`, `.md`, `.txt`, `.jsonl`) |
| `colab usage` | Show account compute-unit usage rate and balance |
| `colab pay` | Open the Colab subscription page to manage compute units |
| `colab version` | Print the installed version of the CLI |
| `colab update [--install]` | Check for a newer release (and optionally upgrade the CLI in place) |

### Global Options
* `--auth {oauth2,adc}` — Authentication strategy for the Colab API (default: `oauth2`). To authenticate with Application Default Credentials (`--auth adc`), run:
  ```bash
  gcloud auth application-default login \
      --scopes=openid,https://www.googleapis.com/auth/cloud-platform,https://www.googleapis.com/auth/userinfo.email,https://www.googleapis.com/auth/colaboratory
  ```
* `-c, --client-oauth-config PATH` — Path to public OAuth client credentials configuration (default: `~/.colab-cli-oauth-config.json`).
* `--config PATH` — Path to local session metadata storage (default: `~/.config/colab-cli/sessions.json`).
* `--logtostderr` — Direct debug logging output to stderr.

---

## Practical Examples

### Accelerator Training with Checkpoint Retrieval

Provision an A100 GPU, install requirements, run a local training script, retrieve the resulting model weights, and terminate the VM:

```bash
colab new -s trainer --gpu A100
colab install -s trainer torch transformers
colab exec -s trainer -f train.py
colab download -s trainer checkpoints/model.bin ./model.bin
colab stop -s trainer
```

### Workspace Notebook Execution with Drive Integration

Mount Google Drive, run a local notebook against the VM kernel (outputs are written back into `report_output.ipynb`), export a Markdown log of the execution, and clean up:

```bash
colab new -s analysis
colab drivemount -s analysis
colab exec -s analysis -f report.ipynb
colab log -s analysis -o execution_log.md
colab stop -s analysis
```

---

## Usage Notes

* **Machine shape:** Use `--high-mem` with `colab new`, `colab run`, or `colab ssh` (when auto-creating a runtime) to request a high-RAM machine shape. Requires Colab Pro or Pro+ entitlement for supported accelerators (CPU, T4, A100, etc.). Single-shape runtimes (G4, L4, H100, v5e1, v6e1) ignore this flag. Machine shape is shown in `colab sessions` and `colab status`.
* **TTY Requirements:** `colab repl` and interactive `colab ssh` expect a local TTY. When running inside automated scripts or pipelines, pipe stdin to `colab repl` (e.g., `echo "print(1)" | colab repl`) to trigger its non-interactive mode, or run one-shot shell commands with `colab ssh -s NAME -- CMD` (e.g., `colab ssh -s NAME -- ls /content`); pass untrusted values as separate arguments (after `--` where the program accepts it), since a single argument is a remote shell line. `colab ssh` needs a local `ssh` client and key, so where it can't work (no client or key, a tool not on the minimal ssh environment's `PATH`, or the runtime's concurrent SSH connections in use), pipe the commands to `colab exec` with IPython's `!` prefix (e.g., `echo '!ls /content' | colab exec`); each `!` line is its own shell and IPython expands `{expr}` and `$name` in it, so start a multi-line script with `%%bash` and keep untrusted text out of `!` lines.
* **Transparent Code Execution:** When calling `colab exec -f file.py`, the CLI reads the file locally and transmits its content to the remote kernel. You do not need to manually upload files before execution.
* **Storage & State Paths:** Session tokens and metadata are stored at `~/.config/colab-cli/sessions.json`. Global CLI settings are located at `~/.config/colab-cli/settings.json`. These can be customized or isolated via the global `--config` flag.

### Ephemeral Accelerator Jobs

Use `colab run` to run a local script on dedicated hardware without manual session lifecycle management. The CLI handles provisioning, script execution, and immediate VM teardown automatically:

```bash
# Run train.py on a T4 GPU and release the VM on completion
colab run --gpu T4 train.py
```

### Shebang Execution Support

To execute a local file directly on a remote accelerator, place the `colab run` interpreter in the shebang line:

```python
#!/usr/bin/env -S colab run --gpu L4 --keep
import torch

print("L4 GPU Available:", torch.cuda.is_available())
print("Device Name:", torch.cuda.get_device_name(0))
```

Make the script executable (`chmod +x script.py`) and run it: `./script.py`. The `--keep` option tells the CLI to preserve the session VM on completion so you can re-execute or inspect logs.

---

## Deep Dive Documentation

For comprehensive architectural overviews and deep-dives into specific CLI sub-systems, refer to the detailed documentation:

* [Session Management Architecture](docs/01_session_management.md)
* [Interactive & Non-Interactive Execution Design](docs/02_execution_and_interactive.md)
* [File Management & Jupyter Contents API](docs/03_file_management.md)
* [Authentication Providers & VM Automation](docs/04_automation_and_utility.md)
* [Ephemeral Job Runner Design](docs/05_run_command.md)

To view interactive walkthroughs of eleven real-world automated scenarios, check out the [Demo Walkthroughs](docs/demos.md).

---

## Contributing

Feedback and contributions are welcome! Please read [`CONTRIBUTING.md`](./CONTRIBUTING.md) for details.

---

## Legal & Privacy

See Colab's [Terms of Service](https://research.google.com/colaboratory/tos_v6.html) and the [Google Privacy Policy](https://policies.google.com/privacy), which apply to usage of this CLI.

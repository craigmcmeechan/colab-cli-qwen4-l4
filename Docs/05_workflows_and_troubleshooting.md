# 05 — Workflows & Troubleshooting

## Common Workflows

### 1. Ephemeral GPU Job (`colab run`)
Run a local script on a fresh T4 GPU VM and automatically release the VM when finished (even if the script errors):

```bash
colab run --gpu T4 --env WANDB_MODE=disabled train.py --epochs 10 > train.log
```
- Script stdout goes to `train.log`; `[colab]` lifecycle chatter goes to `stderr`.
- Make scripts directly executable with a shebang:
  ```python
  #!/usr/bin/env -S colab run --gpu T4
  import torch
  print("CUDA available:", torch.cuda.is_available())
  ```

### 2. Stateful Multi-Step Development (`new` → `install` → `exec` → `log` → `stop`)
Because kernel memory persists across `colab exec` calls:

```bash
# 1. Provision a named session (always pass -s for clarity)
colab new -s ml-exp

# 2. Install packages (uses uv pip install --system on VM)
colab install -s ml-exp pandas scikit-learn

# 3. Run setup once; variables stay in kernel RAM
echo "import pandas as pd; df = pd.DataFrame({'x': [1, 2, 3]})" | colab exec -s ml-exp

# 4. Run subsequent scripts/cells reusing `df`
colab exec -s ml-exp -f evaluate.py

# 5. Export the full session as a reproducible Jupyter notebook
colab log -s ml-exp -o ml-exp-report.ipynb

# 6. Always release the VM when finished
colab stop -s ml-exp
```

### 3. Executing a Jupyter Notebook
```bash
colab exec -s ml-exp -f analysis.ipynb
# Writes results to analysis_output.ipynb alongside analysis.ipynb
```
- First-line `# @title Step Name` comments label cells in CLI progress output.
- Plot outputs (PNG/JPEG) can be saved deterministically with `--output-image plot.png`.

### 4. One-Shot Shell Commands & IDE Remote SSH
```bash
# Byte-exact one-shot shell command on an existing VM
colab ssh -s ml-exp -- 'nvidia-smi | head -n 5'

# OpenSSH ProxyCommand entry in ~/.ssh/config for VS Code / Cursor / Antigravity IDE
# Host colab-dev
#   User root
#   ProxyCommand colab ssh --proxy-mode -s ml-exp --gpu T4 --rm
```
- `--rm` with `--proxy-mode` automatically stops the bridged VM when the SSH connection closes.

---

## Troubleshooting

### Authentication & Permissions

| Symptom | Cause | Fix |
| :--- | :--- | :--- |
| **`colab sessions` hangs waiting for input** | No OAuth2 token cached in the OS keyring (`_run_remote_flow` is waiting for a pasted authorization code). | Run `colab sessions` interactively in a terminal once to complete the browser copy-paste flow, **or** configure `gcloud` ADC and pass `--auth=adc`. |
| **HTTP `401` / `403` with `--auth=adc`** | ADC token is missing `colaboratory` or `userinfo.email` scopes, or project lacks Public API allowlist. | Re-mint ADC with all 4 scopes:<br>`gcloud auth application-default login --scopes=openid,https://www.googleapis.com/auth/cloud-platform,https://www.googleapis.com/auth/userinfo.email,https://www.googleapis.com/auth/colaboratory`<br>Verify with `colab --auth=adc whoami` and `colab --auth=adc test-public-api`. |
| **Keyring locked warning on Linux** | Desktop `SecretService` keyring collection is locked (`30s` wait). | Unlock the desktop keyring or switch to `--auth=adc` for headless runs. |
| **Confusing `colab auth` with CLI auth** | `colab auth` injects GCP credentials *inside* the VM kernel. | Use `--auth=oauth2` / `--auth=adc` (and `colab logout` to reset) for CLI-side authentication. |

### Runtime Allocation & Execution

| Symptom | Cause | Fix |
| :--- | :--- | :--- |
| **HTTP `400` or `412` on `colab new --gpu ...`** | Account lacks tier/quota for that accelerator, or too many concurrent VMs are assigned. | Check active VMs with `colab sessions` and free unused ones with `colab stop -s <name>` (or `colab stop --all`), or fall back to `--gpu T4` / CPU. |
| **`Session not found` or `404` on `exec`** | Colab backend idle-pruned or reclaimed the VM. | Run `colab sessions` (auto-prunes stale local state) and provision a fresh session with `colab new -s <name>`. |
| **Kernel wedged or execution timed out** | Long-running cell exceeded `--timeout` (default `30s`) or kernel hung. | Pass `--timeout 0` (or a larger value) to `exec`/`run`. If wedged, run `colab restart-kernel -s <name>` or `colab stop` + `colab new`. |
| **HTTP `429` on `colab ssh`** | Runtime's concurrent SSH session limit reached (e.g., from a crashed client or active IDE). | Reconnect with `colab ssh -s <name> --force` to clear existing SSH sessions, or fall back to `echo '!cmd' \| colab exec -s <name>`. |
| **Orphaned `[?]` session in `colab sessions`** | VM exists server-side with no local entry in `sessions.json`. | Stop it directly by endpoint: `colab stop -s <endpoint>` (or `colab stop --all`). |
| **Shebang `colab run` uses an old version** | Shebangs resolve `colab` via `$PATH` (`~/.local/bin/colab`), not a repo `.venv`. | Reinstall globally from source: `uv tool install --reinstall --force --from . google-colab-cli`, then check `colab version`. |

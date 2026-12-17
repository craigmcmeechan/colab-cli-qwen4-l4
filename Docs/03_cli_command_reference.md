# 03 — CLI Command Reference

## Global Options

Global flags must appear **before** the subcommand (`colab [OPTIONS] COMMAND [ARGS]...`):

| Flag | Env Var / Default | Description |
| :--- | :--- | :--- |
| `-c`, `--client-oauth-config <str>` | `~/.colab-cli-oauth-config.json` | Path to custom OAuth2 client config JSON (falls back to bundled `oauth_config.json`). |
| `--config <str>` | `~/.config/colab-cli/sessions.json` | Override the local session state file path (essential for parallel/isolated agent runs). |
| `--logtostderr` | `false` | Stream debug logs to stderr in addition to `~/.config/colab-cli/colab.log`. |
| `--auth <oauth2\|adc>` | `oauth2` | Control-plane authentication strategy. |
| `--public-api` / `--no-public-api` | `COLAB_CLI_PUBLIC_API` / `settings.json` (`false`) | Use `colaboratory.googleapis.com` instead of the default `colab.research.google.com/tun/m` API. |
| `--install-completion` / `--show-completion` | — | Install or print shell autocompletion script. |
| `-h`, `--help` | — | Show help and exit. |

> [!NOTE]
> When only **one** active session exists in `sessions.json`, `-s / --session` can be omitted on most commands and `resolve_session()` selects it automatically.

---

## Session Management

| Command | Syntax & Options | Behavior |
| :--- | :--- | :--- |
| `new` | `colab new [-s NAME] [--gpu T4\|L4\|G4\|H100\|A100] [--tpu V5E1\|V6E1] [--high-mem]` | Allocates a new Colab VM runtime. CPU is used if `--gpu`/`--tpu` are omitted. `--high-mem` requests a High-RAM shape (supported on CPU, T4, A100; ignored on L4/TPUs). |
| `sessions` | `colab sessions` | Queries server assignments, syncs/refreshes local proxy tokens, prunes stale local entries, and flags server orphans with `[?]`. |
| `status` | `colab status [-s NAME]` | Displays hardware variant, accelerator, machine shape, kernel IDLE/BUSY status, and last execution metadata. |
| `restart-kernel` | `colab restart-kernel [-s NAME]` | Restarts the remote Jupyter kernel while keeping the VM allocated. |
| `stop` | `colab stop [-s NAME] [--all]` | Unassigns/terminates a session (by name or server endpoint) or all active sessions (`--all`), releasing compute units. |
| `url` | `colab url [-s NAME] [--host URL] [--open]` | Prints a browser URL (`?dbu=...#datalabBackendUrl=...`) that attaches the Colab web UI to the existing CLI VM without creating a second runtime. |

> [!WARNING]
> An unrecognized `--gpu` string falls back to `A100` in the backend options, which often fails with HTTP `400` or `412` on accounts without A100 entitlement.

---

## Code Execution & Shell Access

| Command | Syntax & Options | Behavior |
| :--- | :--- | :--- |
| `run` | `colab run [-s NAME] [--gpu ...] [--tpu ...] [--high-mem] [--keep] [--timeout SEC] [--env KEY=VALUE]... SCRIPT [ARGS...]` | Ephemeral one-shot runner: validates `SCRIPT` locally first, provisions a VM, runs `SCRIPT` with `sys.argv` and `__name__ == "__main__"`, streams script stdout to stdout and `[colab]` status to stderr, propagates CPython exit codes, and tears down the VM unless `--keep` is passed. Works in shebangs (`#!/usr/bin/env -S colab run --gpu T4`). |
| `exec` | `colab exec [-s NAME] [-f FILE] [--output-image PATH] [--timeout SEC] [--env KEY=VALUE]...` | Executes Python code from `-f script.py`, `-f notebook.ipynb` (writes `<basename>_output.ipynb`), or piped `stdin` on an existing persistent kernel. `--timeout 0` disables the idle-output timeout (default `30.0s`). |
| `repl` | `colab repl [-s NAME] [--output-image PATH]` | Starts an interactive Python REPL attached to the session kernel (also accepts piped `stdin` and exits on EOF). |
| `ssh` | `colab ssh [-s NAME] [--proxy-mode] [-i KEY] [--gpu ...] [--tpu ...] [--high-mem] [--rm] [--force] [-- CMD [ARGS]...]` | Connects to the runtime over SSH-over-WebSocket. Supports interactive shell (auto-creating a runtime if none exists), one-shot remote command (`-- CMD`, byte-exact when piped), and OpenSSH `ProxyCommand` (`--proxy-mode`). `--force` clears dead SSH sessions on HTTP `429`. |

### Exit Code Semantics (`exec` and `run`)
- Uncaught Python exception → exit `1`
- `sys.exit()` or `sys.exit(0)` → exit `0` silently
- `sys.exit(N)` → exit `N`
- `sys.exit("msg")` → prints `msg` to `stderr`, exits `1`
- For `.ipynb` notebooks in `colab exec`, execution halts at the first non-zero cell while still saving `<basename>_output.ipynb`.
- IPython `!cmd` shell escapes do **not** raise kernel errors on non-zero shell exit; use `colab ssh -s NAME -- CMD` or `subprocess.run(..., check=True)` when exit status matters.

---

## File Operations

All file commands use the remote Jupyter Contents API (default `ls` path is `content`; `/content/...` absolute paths are recommended for clarity):

| Command | Syntax | Behavior |
| :--- | :--- | :--- |
| `ls` | `colab ls [-s NAME] [PATH]` | Lists files and directories at `PATH` (default `content`). |
| `upload` | `colab upload [-s NAME] LOCAL_PATH REMOTE_PATH` | Uploads a local file to the VM. |
| `download` | `colab download [-s NAME] REMOTE_PATH LOCAL_PATH` | Downloads a remote file from the VM. |
| `rm` | `colab rm [-s NAME] PATH` | Deletes a remote file on the VM. |
| `edit` | `colab edit [-s NAME] REMOTE_PATH` | Downloads a remote file, opens `$EDITOR`, and uploads changes on save. |

---

## Automation, Inspection & Utilities

| Command | Syntax | Behavior |
| :--- | :--- | :--- |
| `auth` | `colab auth [-s NAME]` | Interactive VM-side GCP auth (`USE_AUTH_EPHEM='0'`) for in-VM `gcloud`/BigQuery/GCS calls. **Human/TTY only.** |
| `drivemount` | `colab drivemount [-s NAME] [PATH]` | Interactive Google Drive mount (default `/content/drive`). **Human/TTY only.** |
| `install` | `colab install [-s NAME] [-r FILE \| PACKAGES...]` | Installs Python packages on the VM using `uv pip install --system` (falling back to `pip`). |
| `log` | `colab log [-s NAME] [-n N] [-t TYPE] [-o FILE]` | Displays or exports session history (`.ipynb`, `.md`, `.txt`, `.jsonl`). Without `-s`, lists sessions with logs. |
| `usage` | `colab usage` | Prints Colab compute-unit (CCU) balance and burn rate via `/tun/m/ccu-info`. |
| `pay` | `colab pay` | Opens the Colab signup/compute-unit page in the browser. |
| `logout` | `colab logout` | Clears cached OAuth2 keyring credentials and local proxy tokens. |
| `update` | `colab update [--install]` | Checks PyPI (`google-colab-cli`) and `notices.json`; `--install` runs `pip install -U google-colab-cli` (Linux/macOS). |
| `version` | `colab version` | Prints the installed CLI version (`0.8.1`). |
| `help` | `colab help [COMMAND]` | Alphabetical CLI help or subcommand help. |
| `readme` / `skill` | `colab readme`, `colab skill` | Prints the bundled `README.md` or `SKILL.md` (`README`/`SKILL` aliases are hidden). |
| `whoami` | `colab whoami` *(hidden)* | Prints active auth provider, email, audience, expiry, and scopes. |
| `test-public-api` | `colab test-public-api` *(hidden)* | Probes and caches Public API vs Tunnel API accessibility. |

---

## Non-Interactive Agent Constraints

When invoked by an AI agent (such as Antigravity's shell tool without a real TTY):
- **Safe to run**: `new`, `sessions`, `status`, `stop`, `restart-kernel`, `url`, `run`, `exec` (with `-f` or piped stdin), piped `repl` (`echo '...' | colab repl`), `ssh -s NAME -- CMD` (with `</dev/null`), `ls`, `upload`, `download`, `rm`, `install`, `log`, `usage`, `version`, `whoami`, `test-public-api`.
- **Will hang / require a human**: `colab auth`, `colab drivemount`, unpiped `colab repl`, interactive `colab ssh` (without `-- CMD`), `colab edit`, and initial `--auth=oauth2` login when no keyring token exists yet.

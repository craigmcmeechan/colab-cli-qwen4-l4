# 01 — Architecture & Internals

Colab CLI is structured as a fire-and-forget Python CLI (`requires-python >= 3.12`) built on **Typer**, **Pydantic**, **Requests**, and Google's **`jupyter-kernel-client`** fork. Each invocation authenticates, performs one control-plane or kernel operation, persists updated metadata, and exits cleanly.

---

## High-Level Component Architecture

```mermaid
flowchart TB
    User["Developer / Antigravity Agent"] --> CLI["cli.py (Typer + AlphabeticalGroup)"]
    CLI --> Common["common.py (Lazy State Singleton)"]
    Common --> Auth["auth.py (oauth2 / adc)"]
    Common --> Store["state.py (StateStore + SettingsStore)"]
    Common --> Hist["history.py (HistoryLogger JSONL)"]
    Common --> Client["client.py (Colab HTTP Control Plane)"]

    Client -->|"Default (use_public_api=False)"| Tunnel["colab.research.google.com/tun/m/..."]
    Client -->|"--public-api / COLAB_CLI_PUBLIC_API"| Public["colaboratory.googleapis.com/v1beta/..."]

    CLI --> Runtime["runtime.py (ColabRuntime)"]
    Runtime --> JKC["jupyter-kernel-client (WebSocket + HTTP)"]
    JKC --> VM["Remote Colab VM (/content)"]
```

---

## Package Layout

Source code lives under [`src/colab_cli/`](../src/colab_cli/):

| Module | Responsibility |
| :--- | :--- |
| [`cli.py`](../src/colab_cli/cli.py) | Root `typer.Typer` app (`AlphabeticalGroup`), global flags (`-c`, `--config`, `--logtostderr`, `--auth`, `--public-api/--no-public-api`), `help` command, and daily background update check suppression list. |
| [`common.py`](../src/colab_cli/common.py) | Lazy `State` singleton managing `store`, `settings_store`, `history`, `client`, `resolve_session()`, `get_session()` (with 5-minute `TOKEN_REFRESH_MARGIN`), and `sync_sessions()`. |
| [`auth.py`](../src/colab_cli/auth.py) | `AuthProvider` (`oauth2` / `adc`), OS keyring storage (`service="google-colab-cli"`, `username="oauth_token"`), legacy `token.json` migration, and remote copy-paste `InstalledAppFlow`. |
| [`client.py`](../src/colab_cli/client.py) | `Client` class for session lifecycle (`assign`, `unassign`, `list_assignments`, `get_consumption_user_info`, `check_api_access`), XSSI prefix stripping (`)]}'\n`), and dual-API translation. |
| [`runtime.py`](../src/colab_cli/runtime.py) | `ColabRuntime` wrapper over `jupyter_kernel_client` (`ColabKernelClient`, `KernelClient`, or `JupyterKernelClient`), WebSocket `colab_request` hook interception, and persistent kernel attachment (`_own_kernel = False`). |
| [`state.py`](../src/colab_cli/state.py) | `SessionState`, `Settings`, `UpdateNotice`, and `_LockedFileStore` (`filelock.ReadWriteLock`, `0o600` private file permissions). |
| [`contents.py`](../src/colab_cli/contents.py) | Jupyter Contents API client used by `ls`, `upload`, `download`, `rm`, and `edit`. |
| [`history.py`](../src/colab_cli/history.py) | Structured JSONL event logger writing per-session logs to `~/.config/colab-cli/history/`. |
| [`converter.py`](../src/colab_cli/converter.py) | Exports session JSONL history logs into `.ipynb`, `.md`, `.txt`, or `.jsonl`. |
| [`repl.py`](../src/colab_cli/repl.py) | Interactive and piped-stdin REPL loop using `prompt-toolkit`. |
| [`consumption.py`](../src/colab_cli/consumption.py) | Models and parser for `/tun/m/ccu-info` compute-unit balance and burn-rate reporting. |
| [`auto_update.py`](../src/colab_cli/auto_update.py) | Daily PyPI version + `notices.json` check and Linux/macOS `--install` self-upgrade. |
| [`commands/`](../src/colab_cli/commands/) | Functional command modules: `session.py`, `execution.py`, `files.py`, `automation.py`, `run.py`, `ssh.py`, `utility.py`, `usage.py`. |

---

## Core Design Principles

### 1. Persistent Kernel Across Fire-and-Forget Invocations
- A `colab new` command allocates a remote VM and returns a runtime proxy URL + token.
- On the first `colab exec` or `colab repl`, `ColabRuntime` starts a Jupyter kernel/session on that VM and saves `kernel_id` and `session_id` into `sessions.json`.
- `ColabRuntime` explicitly sets `self._kernel_client._own_kernel = False` so closing the CLI process disconnects the WebSocket **without** shutting down the kernel.
- Subsequent `colab exec` calls reattach to the exact same `kernel_id`/`session_id`, preserving variables, imports, and in-memory state until `colab restart-kernel` or `colab stop`.

### 2. Custom Jupyter Protocol Interception
Google Colab extends the Jupyter messaging protocol with `colab_request` messages (e.g., for auth/Drive prompts or Colab-specific UI requests). `ColabRuntime._apply_ws_hook()` wraps `wsclient.kernel_socket.on_message` for both `JupyterSubprotocol.DEFAULT` and `V1` so the CLI can intercept `colab_request` payloads before the underlying client processes them.

### 3. Local State, File Locking & Privacy
All local state defaults to `~/.config/colab-cli/` (created with `0o600` owner-only permissions via `private_opener` and `make_private` in [`state.py`](../src/colab_cli/state.py)):
- **`sessions.json`**: Map of session name → `SessionState` (`name`, `token`, `url`, `endpoint`, `token_expires_at`, `variant`, `accelerator`, `machine_shape`, `kernel_id`, `session_id`, `last_execution`, `running`). Protected by a `filelock.ReadWriteLock` (`sessions.json.lock`, `is_singleton=False`) for concurrent read/exclusive write safety.
- **`settings.json`**: `Settings` (`use_public_api`, `public_api_supported`, `tunnel_api_supported`, `enable_update_check`, `last_check`, `latest_version`, `update_notices`).
- **`history/*.jsonl`**: Per-session structured event stream (`execution`, `file_operation`, `session_terminated`, etc.).
- **`colab.log`**: Debug log file (also `0o600`, scrubbed of bearer tokens, proxy tokens, OAuth codes, and cookies).

> [!TIP]
> Pass `--config /path/to/custom-sessions.json` globally to isolate session state per agent or parallel job without colliding on `~/.config/colab-cli/sessions.json`.

# Colab CLI & Codex Integration Documentation

Welcome to the documentation suite for **Google Colab CLI** (`google-colab-cli`, `colab`) and its use by **Codex**.

Colab CLI lets developers and AI agents provision Google Colab CPU, GPU, and TPU runtimes, execute Python scripts and Jupyter notebooks on persistent remote kernels, manage remote files, open SSH-over-WebSocket tunnels, and archive session history — directly from the terminal.

---

## Documentation Index

| Document | Description |
| :--- | :--- |
| [01 — Architecture & Internals](01_architecture_and_internals.md) | Package layout, Typer CLI dispatch, `State`/`StateStore`, dual HTTP backend (`Tunnel` vs `Public API`), `ColabRuntime` WebSocket kernel protocol, and history logging. |
| [02 — Authentication & Backends](02_authentication_and_backends.md) | CLI-side `oauth2` (remote copy-paste + OS keyring) vs `adc`, required OAuth scopes, VM-side `colab auth` distinction, `colab whoami`, and `colab test-public-api`. |
| [03 — CLI Command Reference](03_cli_command_reference.md) | Complete reference for all global flags, subcommands, exit-code semantics, hidden diagnostic commands, and non-interactive agent constraints. |
| [04 — Codex Integration](04_codex_integration.md) | Global Codex skill installation, the L4 Qwen4 launcher, progress reporting, and session ownership. |
| [05 — Workflows & Troubleshooting](05_workflows_and_troubleshooting.md) | End-to-end developer/agent workflows (`colab run`, stateful `exec`, `ssh --proxy-mode`, notebook export) and recovery from common errors (401/403, 412, 429, keyring locks). |

---

## Local Environment Summary

- **Workspace Repository**: This checkout of `google-colab-cli`.
- **Global CLI Binary**: `colab` (`0.8.1`, installed via `uv tool install google-colab-cli` at `~/.local/bin/colab`)
- **Codex Skills**: General [`colab-operator`](../skills/colab-operator/SKILL.md) and dedicated [`colab-l4-qwen4`](../skills/colab-l4-qwen4/SKILL.md).

---

## Upstream Design Documents

In addition to this `Docs/` guide, the repository includes component-level design documents in [`docs/`](../docs/):

- [`docs/01_session_management.md`](../docs/01_session_management.md)
- [`docs/02_execution_and_interactive.md`](../docs/02_execution_and_interactive.md)
- [`docs/03_file_management.md`](../docs/03_file_management.md)
- [`docs/04_automation_and_utility.md`](../docs/04_automation_and_utility.md)
- [`docs/05_run_command.md`](../docs/05_run_command.md)
- [`docs/06_ssh_access.md`](../docs/06_ssh_access.md)
- [`docs/07_update_notices.md`](../docs/07_update_notices.md)
- [`docs/public_api_migration_plan.md`](../docs/public_api_migration_plan.md)

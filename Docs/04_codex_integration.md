# 04 — Codex Integration

Codex can operate Colab through two local skills:

- [`colab-operator`](../skills/colab-operator/SKILL.md) explains the general `colab` CLI for CPU, GPU, and TPU sessions, remote execution, files, and cleanup.
- [`colab-l4-qwen4`](../skills/colab-l4-qwen4/SKILL.md) manages the dedicated L4 Qwen4 inference endpoint and its [launcher](../skills/colab-l4-qwen4/scripts/launch_qwen4_l4.sh).

The skills are instructions and local scripts. The CLI itself is installed separately with `uv tool install google-colab-cli` or `pip install google-colab-cli`. Codex uses the CLI directly; no separate plugin or MCP server is needed for this workflow.

## Global installation

Run the root installer to install the CLI and custom skill:

```bash
./install.sh
```

Run it from the repository root. It copies the version-controlled skill to `${CODEX_HOME:-$HOME/.codex}/skills/colab-l4-qwen4` and leaves an existing installation unchanged. The general skill can be installed from the upstream GitHub path using Codex's skill installer. New skills become available to Codex on the next turn.

## How Codex operates the endpoint

Codex verifies CLI credentials and local prerequisites, runs the custom launcher in a tool session, and posts download progress from the log about every 20 seconds. The launcher writes detailed progress about every 3 seconds. On readiness, Codex reports the local OpenAI base URL and model name, verifies the tunnel, and leaves the VM available when requested. On failure or when asked to stop, Codex releases its named VM and checks for orphans. See [the workflow spec](../ColabSkill/01_architecture_and_codex_workflow.md).

Use a distinct `--config` state file when running independent Colab jobs in parallel, and carry the same option through status checks and teardown. Avoid `colab stop --all` because it may affect sessions Codex does not own.

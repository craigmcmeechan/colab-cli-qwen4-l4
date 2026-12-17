---
log:
2026-12-17: Added the Codex L4 Qwen4 skill, root installer, live progress reporting cadence, and remote-bootstrap failure handling.
2026-12-17: Documented future JIT startup progress and compatibility-gated reuse of compiled CUDA extensions; no runtime source changed.
2026-12-17: Added a credited runtime adaptation with load/kernel stage timings, uploaded by the launcher before bootstrap; extended first-run readiness to 1800 seconds after the live build exceeded 900 seconds.
---

# Design: Codex L4 Qwen4 Orchestration

The [Codex skill](../skills/colab-l4-qwen4/SKILL.md) owns a named Colab L4 session, model bootstrap, SSH tunnel, smoke test, status inspection, and eventual teardown. The [launcher](../skills/colab-l4-qwen4/scripts/launch_qwen4_l4.sh) implements the deterministic setup while Codex manages its process and communicates with the user.

The first live model download transferred about 34.1 GiB. The launcher polls remote downloaded bytes about every 3 seconds and records each progress line in a local log. Codex reads and posts the latest progress about every 20 seconds until completion or failure, even when the percentage is unchanged. Remote bootstrap failures propagate to the launcher, prevent tunnel creation, and trigger VM cleanup.

After allocation, the launcher uploads the [adapted runtime module](../skills/colab-l4-qwen4/runtime/l4_turbo_runtime.py) using the Colab Contents API. After the model download, it copies the module over the upstream runtime file before launching the server. It logs the start, completion, failure, and elapsed time for target/draft loads, kernel patches, CUDA graph setup, and speculative verification. The readiness limit is 1800 seconds for an uncached first build. The current live server was launched before this adaptation and is left running for client testing; the startup messages apply on the next launch.

`--daemon` returns after a streaming OpenAI smoke test and leaves the tunnel and VM available. The status JSON records the tunnel PID, session, model, and local API URL. Codex stops only its named session after terminating the tunnel, then checks `colab sessions` for an orphan. The Hugging Face token remains in a private local file and is passed to the remote bootstrap without being included in logs or source.

The root `install.sh` installs `uv` if needed, installs the published CLI with `uv tool install google-colab-cli`, and copies the custom skill into `${CODEX_HOME:-$HOME/.codex}/skills`. It preserves an existing skill directory.

## Verification

- `tests/test_colab_l4_launcher.py` simulates a failed remote download and asserts progress logging, non-zero status, no tunnel, and VM cleanup.
- `tests/test_qwen4_runtime_progress.py` checks that the adapted engine reports major startup stages while preserving the upstream target-load call.
- `tests/test_install_script.py` checks installation with existing and missing `uv`, plus preservation of an existing skill directory.
- `bash -n` and the skill validator check script syntax and skill metadata.
- A live test must verify L4 entitlement, actual download progress, server readiness, a streaming completion through the local tunnel, and cleanup when stopped.

## Future startup work

The [model runtime](https://huggingface.co/0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89/tree/main/runtime) disables model-load progress bars and CUDA extension build verbosity. The adaptation logs major stages but does not yet expose individual Ninja compiler steps. The first run's compiled ExLlamaV3 and custom-kernel directories were archived locally outside the repository. See the [model specification](../ColabSkill/02_vm_provisioning_and_model_spec.md) for the observed build directories and a compatibility checklist. Restoring those binaries on a new Colab VM remains untested and disabled.

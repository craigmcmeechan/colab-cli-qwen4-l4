# Colab L4 Qwen4 Skill — Specification Index

This folder documents the [Codex skill](../skills/colab-l4-qwen4/SKILL.md) that provisions a Google Colab **L4 GPU** VM, deploys **`0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89`** as an OpenAI-compatible inference server, and exposes it locally at `http://127.0.0.1:8000/v1` through an SSH tunnel.

---

## Specification Documents

| Document | Scope |
| :--- | :--- |
| [01 — Architecture & Codex Workflow](01_architecture_and_codex_workflow.md) | Codex, `colab` CLI, inference endpoint, and VM lifecycle. |
| [02 — VM Provisioning & Model Spec](02_vm_provisioning_and_model_spec.md) | Colab L4 hardware spec, `HF_TOKEN` secret handling, Hugging Face download (`hf_transfer`), dependency install, serving profiles (**A**, **B**, **C**), and the OpenAI streaming smoke test. |
| [03 — SSH Tunnel & Security Spec](03_ssh_tunnel_and_security_spec.md) | `colab ssh --proxy-mode` WebSocket bridge, `ssh -N -L` port forwarding, `ed25519`/`ecdsa` key authentication (`X-Colab-Ssh-Pubkey`), agent forwarding, and concurrency/security rules. |
| [04 — Codex Skill & Script Spec](04_codex_skill_and_script_spec.md) | Global Codex installation, CLI/script interface, progress reporting, readiness, and teardown. |

---

## Quick Reference

- **Target Model Repo**: `0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89`
- **Served Model ID**: `qwen4-35b-a3b-l4-turbo`
- **Local OpenAI Endpoint**: `http://127.0.0.1:8000/v1`
- **Colab Machine Spec**: `--gpu L4` (Ada Lovelace `sm_89`, single fixed machine shape)
- **HF Token Location**: `~/.cache/huggingface/token` (`0600` owner-only permissions; never stored in git)
- **Progress Log & Status**: `/tmp/colab-l4-qwen4-<session>.log` and `/tmp/colab-l4-qwen4-<session>.status.json`; Codex posts the latest download progress about every 20 seconds.

# AgyColabSkill — Specification Index

This folder contains the complete specification for **AgyColabSkill**: an extended **Antigravity CLI (`agy`)** skill and automation workflow that programmatically provisions a Google Colab **L4 GPU** VM, deploys **`0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89`** as an OpenAI-compatible inference server, and exposes it locally at `http://127.0.0.1:8000/v1` via an SSH tunnel for Herder's coding agents.

---

## Specification Documents

| Document | Scope |
| :--- | :--- |
| [01 — Architecture & Herder Workflow](01_architecture_and_herder_workflow.md) | End-to-end integration with Herder (**Orchestrator**, **Development**, and **Colab Management** tabs), `agy`, `colab` CLI, and VM lifecycle management. |
| [02 — VM Provisioning & Model Spec](02_vm_provisioning_and_model_spec.md) | Colab L4 hardware spec, `HF_TOKEN` secret handling, Hugging Face download (`hf_transfer`), dependency install, serving profiles (**A**, **B**, **C**), and the OpenAI streaming smoke test. |
| [03 — SSH Tunnel & Security Spec](03_ssh_tunnel_and_security_spec.md) | `colab ssh --proxy-mode` WebSocket bridge, `ssh -N -L` port forwarding, `ed25519`/`ecdsa` key authentication (`X-Colab-Ssh-Pubkey`), agent forwarding, and concurrency/security rules. |
| [04 — Antigravity Skill & Script Spec](04_antigravity_skill_and_script_spec.md) | Exact design of the extended Antigravity `SKILL.md`, global vs. workspace installation, CLI/script interface, readiness polling, and signal-safe teardown. |

---

## Quick Reference

- **Target Model Repo**: `0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89`
- **Served Model ID**: `qwen4-35b-a3b-l4-turbo`
- **Local OpenAI Endpoint**: `http://127.0.0.1:8000/v1`
- **Colab Machine Spec**: `--gpu L4` (Ada Lovelace `sm_89`, single fixed machine shape)
- **HF Token Location**: `~/.cache/huggingface/token` (`0600` owner-only permissions; never stored in git)
- **Shared Orchestrator Log & Status**: `/tmp/colab-l4-qwen4-<session>.log` and `/tmp/colab-l4-qwen4-<session>.status.json`

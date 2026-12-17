# 01 — Architecture & Herder Workflow

## Problem Statement

When primary LLM provider API quotas run low during autonomous development in **Herder**, coding agents in the **Development** tab need a drop-in, OpenAI-compatible fallback endpoint capable of high-speed reasoning and tool calling.

`AgyColabSkill` enables the Herder **Orchestrator** to spin up a dedicated **Colab Management** tab running **Antigravity CLI (`agy`)**, which provisions a Google Colab **L4 GPU** VM, serves `Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89` (up to ~150–195 tok/s with DFlash2 speculative decoding and `sm_89` CUDA/PTX kernels), and forwards port `8000` back to `127.0.0.1:8000` on the local host.

---

## Herder Multi-Tab Architecture

```mermaid
flowchart LR
    subgraph Herder["Herder Workspace"]
        Orch["Tab 1: Orchestrator<br/>(Monitors API Quota)"]
        subgraph Dev["Tab 2: Development (Vertical Split)"]
            Coder["Pane A: Developer Agent<br/>(Qwen Code / Codex / Pi - YOLO Mode)"]
            Tester["Pane B: Test Agent<br/>(Qwen Code / Codex / Pi - YOLO Mode)"]
        end
        ColabTab["Tab 3: Colab Management<br/>(Antigravity CLI + AgyColabSkill)"]
    end

    Tunnel["Local SSH Tunnel<br/>127.0.0.1:8000 -> VM:8000"]

    subgraph Colab["Google Colab L4 VM (sm_89)"]
        SSHD["sshd (/colab/ssh WebSocket)"]
        Server["runtime/serve_l4_turbo.py<br/>127.0.0.1:8000/v1<br/>model: qwen4-35b-a3b-l4-turbo"]
    end

    Orch -->|"1. Quota low -> Launch tab"| ColabTab
    ColabTab -->|"2. Provision + bootstrap + serve"| Server
    ColabTab -->|"3. ssh -N -L 8000:127.0.0.1:8000"| Tunnel
    Tunnel <-->|"WebSocket ProxyCommand"| SSHD
    SSHD --> Server
    Orch -->|"4. Point agents to<br/>http://127.0.0.1:8000/v1"| Dev
    Coder -->|"OpenAI API calls"| Tunnel
    Tester -->|"OpenAI API calls"| Tunnel
```

---

## Execution Sequence

```mermaid
sequenceDiagram
    participant Orch as Herder Orchestrator
    participant Agy as Colab Management Tab (agy)
    participant Script as Startup Script
    participant Colab as Colab Backend & L4 VM

    Orch->>Agy: Open tab on quota exhaustion
    Agy->>Script: Invoke AgyColabSkill startup script
    Script->>Colab: colab new -s <session> --gpu L4
    Colab-->>Script: L4 VM ready (endpoint + proxy token)
    Script->>Colab: colab ssh -s <session> -- bash (install hf_transfer, download model, pip install requirements)
    Script->>Colab: colab ssh -s <session> -- nohup python runtime/serve_l4_turbo.py ...
    Script->>Colab: ssh -N -L 8000:127.0.0.1:8000 (background/held tunnel)
    Script->>Script: Poll & run Step 4 curl smoke test on 127.0.0.1:8000/v1/chat/completions
    Script-->>Agy: Endpoint ready at http://127.0.0.1:8000/v1
    Note over Orch,Colab: Development tab agents (Developer + Test) run in YOLO mode against 127.0.0.1:8000/v1
    Agy->>Script: On exit / SIGINT / SIGTERM / stop command
    Script->>Colab: Close SSH tunnel & run colab stop -s <session>
```

---

## Lifecycle & Ownership Rules

1. **Single Pane Ownership**: The **Colab Management** tab owns the VM lifecycle. As long as the tunnel/management process is running, `http://127.0.0.1:8000/v1` remains available to the **Development** tab.
2. **Continuous Orchestrator Progress Feedback & Token-Saving Protocol (Core Requirement)**:
   - High-frequency details (3s download progress bars, `pip` output, 5s model-load heartbeats, periodic tunnel health checks) are written to a shared log (`/tmp/colab-l4-qwen4-<session>.log`) and machine-readable status file (`/tmp/colab-l4-qwen4-<session>.status.json`) that the Orchestrator can inspect anytime.
   - To conserve tokens, the `agy` agent only messages the Orchestrator on **major lifecycle events** (`SETTING_UP`, `DOWNLOAD_STARTED`, `DOWNLOAD_PROGRESS` at 25%/50%/75%, `DOWNLOAD_COMPLETE`, `PIP_REQUIREMENTS_STARTED/COMPLETE`, `SERVER_LAUNCHED`, `SSH_TUNNEL_CREATED`, `LOCAL_SMOKE_TEST_PASSED`, `READY`, or `TUNNEL_STATE_CHANGED` / `FAILED`).
   - On `READY`, `agy` supplies the full API URL (`http://127.0.0.1:<port>/v1`), full model name (`qwen4-35b-a3b-l4-turbo`), tunnel port, and status/log paths.
3. **Clean Teardown**: Traps on `EXIT`, `SIGINT`, `SIGTERM`, and `SIGHUP` must terminate the local SSH tunnel process and run `colab stop -s <session>` so no idle Colab L4 VM is orphaned.
4. **State Isolation**: To avoid colliding with any other `colab` CLI sessions on the host, the startup script should support an isolated `--config` path (e.g., `/tmp/agy-colab-<session>.json`) or a deterministic session name (e.g., `qwen4-l4`).

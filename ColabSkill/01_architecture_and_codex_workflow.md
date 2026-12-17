# 01 — Architecture & Codex Workflow

## Goal

Codex owns a named Google Colab L4 VM that serves `0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89` through a local OpenAI-compatible endpoint. The launcher provisions the VM, downloads roughly 30 GB of model files, installs dependencies, starts the server, opens an SSH tunnel, and runs a streaming smoke test. Other local clients can use `http://127.0.0.1:8000/v1` while Codex keeps the session available.

```mermaid
flowchart LR
    User --> Codex[Codex Colab management]
    Codex --> Launcher[launch_qwen4_l4.sh]
    Launcher --> CLI[colab CLI]
    CLI --> VM[Colab L4 VM]
    VM --> Server[Qwen4 inference server]
    Launcher --> Tunnel[Local SSH tunnel 127.0.0.1:8000]
    Tunnel --> Server
    Codex --> Log[Progress log and status JSON]
    Clients[Local coding clients] --> Tunnel
```

## Lifecycle

1. Codex checks CLI authentication, a supported SSH key, the Hugging Face token file, and local port availability.
2. The launcher creates `qwen4-l4` with `--gpu L4`. It records download progress and setup detail in `/tmp/colab-l4-qwen4-qwen4-l4.log` and state in the matching `.status.json` file.
3. During the download, Codex reads the latest log progress and posts an update in the conversation about every 20 seconds, including unchanged progress. The download can be slow without being stalled.
4. After the server is ready, the launcher opens the SSH tunnel and verifies streaming inference. Codex reports the endpoint, model name, session, and log/status paths.
5. In daemon mode, the tunnel and VM remain available until Codex is asked to stop them. Codex then terminates the recorded tunnel PID, stops its named Colab session, and checks for a server-side orphan.

The CLI's local session state can be isolated with `--config <path>`. Codex must use the same path for launch, inspection, and teardown. It must not stop unrelated sessions.

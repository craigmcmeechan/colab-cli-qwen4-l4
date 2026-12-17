# 04 — Antigravity Integration

`google-colab-cli` ships directly as a **Google Antigravity Plugin**, bundling an agent skill (`colab-operator`), an MCP server configuration (`colab-mcp`), and developer/agent guidelines (`AGENTS.md`).

---

## How the Plugin Is Packaged in This Repository

Antigravity discovers plugins via standard manifest and customization directories at the repository root:

```text
google-colab-cli/
├── .antigravity-plugin/
│   └── plugin.json              # Plugin metadata (name: "google-colab", version: "1.0", suggestedPrompts)
├── mcp_config.json              # Registers the "colab-mcp" stdio MCP server via uvx
├── skills/
│   └── colab-operator/
│       └── SKILL.md             # Progressive-disclosure skill teaching agents how to operate `colab`
├── AGENTS.md                    # Repository engineering rules & agent execution boundaries
└── pyproject.toml               # Force-includes README.md & SKILL.md inside the Python wheel
```

### 1. Plugin Manifest ([`.antigravity-plugin/plugin.json`](../.antigravity-plugin/plugin.json))
Declares:
- `name`: `"google-colab"`, `displayName`: `"Google Colab"`, `version`: `"1.0"`
- `suggestedPrompts`: Starter prompts for running GPU training scripts, executing notebooks, and checking compute-unit balance.

### 2. Progressive Skill ([`skills/colab-operator/SKILL.md`](../skills/colab-operator/SKILL.md))
Antigravity loads customizations via **progressive disclosure**:
1. At startup, Antigravity injects only the YAML frontmatter (`name: colab-operator` and `description`) into the agent's skill catalog so it does not consume context unnecessarily.
2. When a user asks to provision Colab CPU/GPU/TPU sessions, run remote code, sync files, or export notebooks, Antigravity reads `SKILL.md` in full before executing commands.
3. `SKILL.md` teaches the agent:
   - Persistent kernel semantics across fire-and-forget `colab exec` calls.
   - How `--auth=adc` vs `--auth=oauth2` works (and never to confuse CLI auth with `colab auth`).
   - Exact accelerator options (`T4`, `L4`, `G4`, `H100`, `A100`; `V5E1`, `V6E1`) and fallback on `400`/`412`.
   - When to use `colab run`, `colab exec`, `colab ssh -- CMD`, and `%%bash` fallbacks.
   - Which interactive commands (`colab auth`, `colab drivemount`, interactive `repl`/`ssh`) must be handed off to the human.
   - Parallel agent isolation via `--config <scratch-path>`.

### 3. Bundled MCP Server ([`mcp_config.json`](../mcp_config.json))
```json
{
  "mcpServers": {
    "colab-mcp": {
      "command": "uvx",
      "args": [
        "git+https://github.com/googlecolab/colab-mcp"
      ]
    }
  }
}
```
When the `google-colab` plugin is enabled, Antigravity's Language Server launches `colab-mcp` over stdio using `uvx` (from `uv`).

#### CLI (`colab`) vs. MCP Server (`colab-mcp`) — When to Use Each
| Dimension | Colab CLI (`colab`) via `colab-operator` Skill | Colab MCP Server (`colab-mcp`) |
| :--- | :--- | :--- |
| **Workflow** | Headless, terminal-driven provisioning & execution (`new`, `exec`, `run`, `ssh`, `stop`). | Interactive, in-notebook agent collaboration proxied via a local WebSocket server (`ColabSessionProxy` / `FastMCP`). |
| **Runtime Ownership** | CLI directly provisions, tracks (`sessions.json`), and terminates VMs. | Connects to a browser/extension Colab session over localhost WebSocket proxy. |
| **Best For** | Automated training runs, scripts/notebooks via `colab run`/`exec`, SSH remote commands, CI/agent pipelines. | Pair-coding inside an open Colab notebook in the browser. |

> [!TIP]
> You can even combine both workflows: create and populate a session with `colab new` / `colab exec`, then run `colab url -s <name> --open` to attach the Colab browser UI to the exact same VM.

---

## How Antigravity Loads & Manages the Plugin

Installing the plugin via:

```bash
agy plugin install https://github.com/googlecolab/google-colab-cli
```

creates and registers the following files under `~/.gemini/config/`:

```text
~/.gemini/config/
├── config.json                  # Records plugin enablement: {"plugins": {"google-colab": {"enabled": true}}}
├── import_manifest.json         # Tracks source ("antigravity") and imported components (["skills", "mcpServers"])
└── plugins/
    └── google-colab/            # Installed plugin directory (skill + mcp_config.json + manifest)
```

### Precedence & Discovery Rules
Per Antigravity's customization loading order (highest to lowest priority):
1. **Workspace Project** (`.agents/`, `AGENTS.md`, `.agents/skills/*/SKILL.md` walking up from CWD to `.git` root)
2. **Workspace Declared Configs** (`.agents/skills.json` / `.agents/plugins.json`)
3. **Global Discovery** (`~/.gemini/config/plugins/google-colab/`, `~/.gemini/config/skills/`)
4. **Built-in Customizations**
5. **Global Declared Configs**

If you customize `skills/colab-operator/SKILL.md` inside a project workspace (e.g., `.agents/skills/colab-operator/SKILL.md`), it overrides the global plugin copy for that repository. Likewise, `config.json`'s `"plugins": {"google-colab": {"enabled": ...}}` overrides the plugin's default enabled state and persists across `agy plugin` updates.

---

## Multi-Agent & Subagent Isolation in Antigravity

When Antigravity spawns subagents or parallel workflows that touch Colab simultaneously, sharing `~/.config/colab-cli/sessions.json` can cause naming collisions or unintended `colab stop --all` cleanup. Always isolate each subagent with `--config`:

```bash
colab --config /tmp/colab-agent-1.json new -s train-run
colab --config /tmp/colab-agent-1.json exec -s train-run -f train.py
colab --config /tmp/colab-agent-1.json stop -s train-run
```

---

## Local Verification Checklist

```bash
# 1. Verify uv, uvx, and colab binaries
which uv uvx colab
colab version

# 2. Verify Antigravity plugin registration
agy plugin list

# 3. Verify bundled skill is readable from the CLI itself
colab skill | head -n 10
```

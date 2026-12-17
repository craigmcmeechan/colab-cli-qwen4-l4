#!/usr/bin/env bash
set -euo pipefail

repo_root="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
skill_source="$repo_root/skills/colab-l4-qwen4"
skill_root="${CODEX_HOME:-$HOME/.codex}/skills"
skill_target="$skill_root/colab-l4-qwen4"

if ! command -v uv >/dev/null 2>&1; then
  command -v curl >/dev/null 2>&1 || { printf 'curl is required to install uv\n' >&2; exit 1; }
  uv_installer="$(mktemp)"
  trap 'rm -f "$uv_installer"' EXIT
  curl -LsSf https://astral.sh/uv/install.sh -o "$uv_installer"
  sh "$uv_installer"
fi

export PATH="$HOME/.local/bin:$PATH"
command -v uv >/dev/null 2>&1 || { printf 'uv was installed but is not on PATH\n' >&2; exit 1; }
uv tool install google-colab-cli

mkdir -p "$skill_root"
if [[ -e "$skill_target" || -L "$skill_target" ]]; then
  printf 'Codex skill already exists at %s; left it unchanged.\n' "$skill_target"
else
  cp -R "$skill_source" "$skill_target"
  printf 'Installed Codex skill at %s\n' "$skill_target"
fi

printf 'CLI setup complete. Check authentication with: colab sessions\n'

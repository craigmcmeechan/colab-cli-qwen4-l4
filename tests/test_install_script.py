import os
import subprocess
from pathlib import Path


INSTALLER = Path(__file__).resolve().parents[1] / "install.sh"


def test_installer_adds_cli_and_codex_skill_without_replacing_existing_skill(tmp_path):
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    uv = bin_dir / "uv"
    uv.write_text("#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"$UV_CALLS\"\n")
    uv.chmod(0o755)
    codex_home = tmp_path / "codex"
    env = os.environ.copy()
    env.update(
        HOME=str(tmp_path),
        CODEX_HOME=str(codex_home),
        PATH=f"{bin_dir}:{env['PATH']}",
        UV_CALLS=str(tmp_path / "uv_calls"),
    )

    first = subprocess.run(["bash", str(INSTALLER)], env=env, capture_output=True, text=True)
    assert first.returncode == 0, first.stderr
    installed = codex_home / "skills/colab-l4-qwen4"
    assert (installed / "SKILL.md").is_file()
    assert (installed / "scripts/launch_qwen4_l4.sh").is_file()
    assert "tool install google-colab-cli" in (tmp_path / "uv_calls").read_text()

    marker = installed / "user-note"
    marker.write_text("preserve")
    second = subprocess.run(["bash", str(INSTALLER)], env=env, capture_output=True, text=True)
    assert second.returncode == 0, second.stderr
    assert marker.read_text() == "preserve"


def test_installer_bootstraps_uv_when_missing(tmp_path):
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    fake_uv = tmp_path / "fake_uv"
    fake_uv.write_text("#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"$UV_CALLS\"\n")
    fake_uv.chmod(0o755)
    fake_installer = tmp_path / "fake_uv_installer"
    fake_installer.write_text(
        "#!/bin/sh\n"
        "mkdir -p \"$HOME/.local/bin\"\n"
        "cp \"$FAKE_UV\" \"$HOME/.local/bin/uv\"\n"
    )
    curl = bin_dir / "curl"
    curl.write_text("#!/bin/bash\ncp \"$FAKE_INSTALLER\" \"${@: -1}\"\n")
    curl.chmod(0o755)
    env = os.environ.copy()
    env.update(
        HOME=str(tmp_path),
        CODEX_HOME=str(tmp_path / "codex"),
        PATH=f"{bin_dir}:/usr/bin:/bin",
        FAKE_UV=str(fake_uv),
        FAKE_INSTALLER=str(fake_installer),
        UV_CALLS=str(tmp_path / "uv_calls"),
    )

    result = subprocess.run(["bash", str(INSTALLER)], env=env, capture_output=True, text=True)

    assert result.returncode == 0, result.stderr
    assert (tmp_path / ".local/bin/uv").is_file()
    assert "tool install google-colab-cli" in (tmp_path / "uv_calls").read_text()

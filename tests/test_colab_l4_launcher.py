import os
import socket
import subprocess
from pathlib import Path


LAUNCHER = Path(__file__).resolve().parents[1] / "skills/colab-l4-qwen4/scripts/launch_qwen4_l4.sh"


def test_readiness_default_allows_first_run_jit_build():
    result = subprocess.run(["bash", str(LAUNCHER), "--help"], capture_output=True, text=True)
    assert result.returncode == 0
    assert "default: 1800" in result.stdout


def test_remote_download_failure_logs_progress_and_stops_before_tunnel(tmp_path):
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    marker_dir = tmp_path / "markers"
    marker_dir.mkdir()
    colab = bin_dir / "colab"
    colab.write_text(
        "#!/usr/bin/env bash\n"
        "case \"$1\" in\n"
        "  new) touch \"$MARKER_DIR/new\" ;;\n"
        "  upload) touch \"$MARKER_DIR/upload\" ;;\n"
        "  ssh)\n"
        "    cat >/dev/null\n"
        "    printf '[remote] EVENT=DOWNLOAD_STARTED repo=test\\n'\n"
        "    printf '[remote] DOWNLOAD_PROGRESS 10 3.0/30 GB\\n'\n"
        "    printf '[remote] DOWNLOAD_PROGRESS 26 7.8/30 GB\\n'\n"
        "    printf '[remote] ERROR: hf download failed\\n'\n"
        "    exit 17 ;;\n"
        "  stop) touch \"$MARKER_DIR/stop\" ;;\n"
        "esac\n"
    )
    colab.chmod(0o755)
    ssh = bin_dir / "ssh"
    ssh.write_text("#!/usr/bin/env bash\ntouch \"$MARKER_DIR/tunnel\"\nexit 1\n")
    ssh.chmod(0o755)
    key = tmp_path / "id_ed25519"
    key.write_text("test key")
    key.with_suffix(".pub").write_text("ssh-ed25519 AAAA test\n")
    token_file = tmp_path / "hf_token"
    token_file.write_text("test-token\n")
    log_file = tmp_path / "launcher.log"
    status_file = tmp_path / "launcher.json"
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    env = os.environ.copy()
    env.pop("HF_TOKEN", None)
    env.update(
        HOME=str(tmp_path),
        PATH=f"{bin_dir}:{env['PATH']}",
        MARKER_DIR=str(marker_dir),
    )

    result = subprocess.run(
        [
            "bash",
            str(LAUNCHER),
            "--identity",
            str(key),
            "--port",
            str(port),
            "--hf-token-file",
            str(token_file),
            "--log-file",
            str(log_file),
            "--status-file",
            str(status_file),
        ],
        env=env,
        capture_output=True,
        text=True,
        timeout=10,
    )

    assert result.returncode != 0
    assert "DOWNLOAD_PROGRESS 10" in log_file.read_text()
    assert "DOWNLOAD_PROGRESS 26" in log_file.read_text()
    assert "EVENT=DOWNLOAD_PROGRESS" in result.stderr
    assert "Remote setup failed" in result.stderr
    assert (marker_dir / "new").exists()
    assert (marker_dir / "upload").exists()
    assert (marker_dir / "stop").exists()
    assert not (marker_dir / "tunnel").exists()

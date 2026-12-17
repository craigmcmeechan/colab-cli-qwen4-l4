import importlib.util
import io
import sys
from contextlib import redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock


RUNTIME = Path(__file__).resolve().parents[1] / "skills/colab-l4-qwen4/runtime/l4_turbo_runtime.py"


def test_target_load_reports_progress_stages(monkeypatch):
    model = MagicMock()
    config = MagicMock()
    config_type = MagicMock()
    config_type.from_directory.return_value = config
    model_type = MagicMock()
    model_type.from_config.return_value = model
    fake_exllama = SimpleNamespace(
        Cache=MagicMock(),
        Config=config_type,
        Generator=MagicMock(),
        Model=model_type,
        Tokenizer=MagicMock(),
    )
    monkeypatch.setitem(sys.modules, "torch", SimpleNamespace(float16="float16"))
    monkeypatch.setitem(sys.modules, "exllamav3", fake_exllama)
    monkeypatch.setitem(sys.modules, "exllamav3.cache", SimpleNamespace(CacheLayer_quant=object()))
    modules = {
        "dflash2_cudagraph_v10": ["patch_dflash2_cudagraph"],
        "exl3_l4_fused_runtime": ["patch_qsa_fast"],
        "gr_fp8_tc_v6_sm89": ["patch_dflash2_tc_v6", "patch_gated_residual_tc_v6"],
        "l4_v10_spec_verify": ["SpecVerifyConfig", "patch_generator_v10"],
        "moe_fused_ptx_sm89": ["patch_moe_fused_ptx"],
    }
    for name, functions in modules.items():
        monkeypatch.setitem(
            sys.modules,
            name,
            SimpleNamespace(**{function: MagicMock() for function in functions}),
        )

    spec = importlib.util.spec_from_file_location("vendored_l4_runtime", RUNTIME)
    runtime = importlib.util.module_from_spec(spec)
    monkeypatch.setitem(sys.modules, spec.name, runtime)
    spec.loader.exec_module(runtime)

    output = io.StringIO()
    with redirect_stdout(output):
        runtime.build_l4_turbo_generator(runtime.L4TurboConfig(model_dir="/tmp/model"))

    model.load.assert_called_once_with(progressbar=False)
    assert "[runtime] START target model load" in output.getvalue()
    assert "[runtime] DONE target model load" in output.getvalue()
    assert "[runtime] START fused MoE kernel" in output.getvalue()
    assert "[runtime] DONE fused MoE kernel" in output.getvalue()

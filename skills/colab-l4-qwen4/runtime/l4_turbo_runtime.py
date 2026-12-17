"""Unified NVIDIA L4 (sm_89) Qwen4-35B-A3B ExLlamaV3 + DFlash2 Turbo Runtime.

Assembles all accuracy-verified Ada sm_89 kernel, quantization, and speculative decoding components:
  1. Target EXL3 overlays (`dense4_noqsa`, optional `gdn3`, and `lmhead3`) via
     `SafetensorsCollection.add_tensor_files`, preserving 10L QSA at 6bpw for 256K Needle recall.
  2. QSA fast scoring (`score_tile=65536`, `EXL3_QSA_SCORE_TILE=65536`) keeping sparse attention
     active above 2,048 tokens across the full 262,144 context window.
  3. MMA K=64 pre-packed LDG.128 FP8 Tensor-Core kernels (`gr_fp8_tc_v6_sm89`) for 81 GatedResidual
     sites and all DFlash2 draft linear/MLP layers.
  4. Hand-written sm_89 PTX SMEM-fused 2.5bpw MoE kernel (`moe_fused_ptx_sm89` v2: coalesced
     `ld.global.cs.v4.u32` Gate+Up dual-stream + WKK=2 256-thread + v6b FP8 shared experts).
  5. Whole-model DFlash2 CUDA Graph + fused all-layer KV projection (`dflash2_cudagraph_v10`).
  6. Single-pass zero-copy CUDA speculative verification (`l4_v10_spec_verify` + `spec_verify_cuda_sm89`)
     with confidence-gated relative-floor Nucleus acceptance and T>0 speculative verification.
"""
from __future__ import annotations

import os
import time
from contextlib import contextmanager
from dataclasses import dataclass
from typing import Any


@contextmanager
def _stage(name: str):
    started = time.monotonic()
    print(f"[runtime] START {name}", flush=True)
    try:
        yield
    except Exception:
        print(f"[runtime] FAILED {name} after {time.monotonic() - started:.1f}s", flush=True)
        raise
    print(f"[runtime] DONE {name} in {time.monotonic() - started:.1f}s", flush=True)


@dataclass(frozen=True)
class L4TurboConfig:
    model_dir: str
    draft_dir: str | None = None
    dense4_noqsa_overlay: str | None = None
    gdn3_overlay: str | None = None
    lmhead3_overlay: str | None = None
    max_num_tokens: int = 262_144
    max_batch_size: int = 1
    max_history: int = 32
    num_draft_tokens: int = 7
    draft_block_size: int = 0
    hybrid_draft_tokens: int = 24
    qsa_score_tile: int = 65_536
    moe_mode: int = 1
    enable_fp8_hc: bool = True
    enable_fp8_draft: bool = True
    enable_moe_h2_reg: bool = True
    enable_v6_tc: bool = True
    enable_moe_ptx_v2: bool = True
    enable_dflash_cudagraph: bool = True
    spec_verify_enabled: bool = True
    spec_p_strict: float = 0.92
    spec_fuzzy_alpha: float = 0.02
    spec_fuzzy_min_p: float = 0.01
    spec_fuzzy_cum_p: float = 0.96
    spec_temp_p_strict: float = 0.94
    spec_temp_alpha: float = 0.02
    spec_temp_min_p: float = 0.008
    spec_temp_cum_p: float = 0.97


def configure_l4_env(score_tile: int = 65_536) -> dict[str, str]:
    """Set recommended ExLlamaV3 environment flags for Ada sm_89 L4."""
    updates = {
        "EXL3_NGRAM_STREAM": "0",
        "EXL3_MOE_FUSED_DET": "0",
        "EXL3_QSA_SCORE_TILE": str(int(score_tile)),
    }
    os.environ.update(updates)
    return updates


def build_l4_turbo_generator(cfg: L4TurboConfig) -> tuple[Any, dict[str, Any]]:
    """Load ExLlamaV3 target + DFlash2 draft model with all verified L4 sm_89 patches."""
    import torch
    from exllamav3 import Cache, Config, Generator, Model, Tokenizer
    from exllamav3.cache import CacheLayer_quant

    from dflash2_cudagraph_v10 import patch_dflash2_cudagraph
    from exl3_l4_fused_runtime import patch_qsa_fast
    from gr_fp8_tc_v6_sm89 import patch_dflash2_tc_v6, patch_gated_residual_tc_v6
    from l4_v10_spec_verify import SpecVerifyConfig, patch_generator_v10
    from moe_fused_ptx_sm89 import patch_moe_fused_ptx

    configure_l4_env(cfg.qsa_score_tile)
    info: dict[str, Any] = {"overlays": []}

    m_cfg = Config.from_directory(cfg.model_dir)
    m_cfg.infer_params.ngram_stream_from_disk = False
    for ov in (cfg.dense4_noqsa_overlay, cfg.gdn3_overlay, cfg.lmhead3_overlay):
        if ov and os.path.isfile(ov):
            m_cfg.stc.add_tensor_files(ov, warn_if_override=False)
            info["overlays"].append(os.path.basename(ov))

    model = Model.from_config(m_cfg)
    tokenizer = Tokenizer.from_config(m_cfg)
    cache = Cache(
        model,
        max_num_tokens=cfg.max_num_tokens,
        max_batch_size=cfg.max_batch_size,
        max_history=cfg.max_history,
        recurrent_dtype=torch.float16,
        layer_type=CacheLayer_quant,
        k_bits=4,
        v_bits=4,
    )
    with _stage("target model load"):
        model.load(progressbar=False)

    with _stage("QSA patch"):
        info["qsa"] = patch_qsa_fast(model, score_tile=cfg.qsa_score_tile)
    if cfg.enable_fp8_hc:
        with _stage("FP8 gated residual kernel"):
            if cfg.enable_v6_tc:
                info["hc"] = patch_gated_residual_tc_v6(model, max_r=32, free_fp16=False)
            else:
                from gr_fp8_cuda_sm89_v5 import patch_gated_residual_cuda_fp8_v5
                info["hc"] = patch_gated_residual_cuda_fp8_v5(model, max_r=16, free_fp16=False)

    if cfg.enable_moe_ptx_v2:
        with _stage("fused MoE kernel"):
            info["moe"] = patch_moe_fused_ptx(model, max_r=32, fp8_shared=True)
    elif cfg.enable_moe_h2_reg and cfg.moe_mode >= 0:
        from moe_h2_reg_sm89 import patch_moe_h2_reg
        with _stage("fused MoE fallback kernel"):
            info["moe"] = patch_moe_h2_reg(model, mode=cfg.moe_mode, max_r=16)

    draft = None
    draft_cache = None
    eff_num_draft = cfg.num_draft_tokens
    if cfg.draft_dir and os.path.isdir(cfg.draft_dir):
        d_cfg = Config.from_directory(cfg.draft_dir)
        draft = Model.from_config(d_cfg)
        draft_cache = Cache(draft, max_num_tokens=cfg.max_num_tokens, max_batch_size=cfg.max_batch_size)
        with _stage("draft model load"):
            draft.load(progressbar=False)
        blk_sz = cfg.draft_block_size if cfg.draft_block_size >= 2 else (cfg.num_draft_tokens + 1)
        draft.config.block_size = blk_sz
        if hasattr(draft, "input_layer") and draft.input_layer is not None:
            draft.input_layer.native_draft_len = blk_sz
        eff_num_draft = blk_sz - 1
        if cfg.enable_fp8_draft:
            with _stage("FP8 draft kernel"):
                if cfg.enable_v6_tc:
                    info["draft_fp8"] = patch_dflash2_tc_v6(draft, max_r=32)
                else:
                    from gr_fp8_cuda_sm89_v5 import patch_dflash2_cuda_fp8_v5
                    info["draft_fp8"] = patch_dflash2_cuda_fp8_v5(draft, max_r=16)
        if cfg.enable_dflash_cudagraph:
            with _stage("draft CUDA graph"):
                info["draft_cg"] = patch_dflash2_cudagraph(draft, capture_sample=True)

    gen = Generator(
        model=model,
        cache=cache,
        tokenizer=tokenizer,
        draft_model=draft,
        draft_cache=draft_cache,
        num_draft_tokens=eff_num_draft if draft is not None else 0,
        sparse_draft_head=0,
        hybrid_draft_tokens=cfg.hybrid_draft_tokens if draft is not None else 0,
        max_batch_size=cfg.max_batch_size,
    )

    if draft is not None and cfg.spec_verify_enabled:
        sv_cfg = SpecVerifyConfig(
            enabled=True,
            p_strict=cfg.spec_p_strict,
            fuzzy_alpha=cfg.spec_fuzzy_alpha,
            fuzzy_min_p=cfg.spec_fuzzy_min_p,
            fuzzy_top_k=0,
            fuzzy_cum_p=cfg.spec_fuzzy_cum_p,
            temp_fix_enabled=True,
            temp_p_strict=cfg.spec_temp_p_strict,
            temp_alpha=cfg.spec_temp_alpha,
            temp_min_p=cfg.spec_temp_min_p,
            temp_cum_p=cfg.spec_temp_cum_p,
            flexible_hybrid=False,
            use_cuda_kernel=True,
        )
        with _stage("speculative verification kernel"):
            info["spec_verify"] = patch_generator_v10(gen, sv_cfg)

    return gen, info

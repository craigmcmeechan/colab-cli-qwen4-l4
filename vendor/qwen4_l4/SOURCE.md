# Qwen4 L4 upstream material

The files in this directory were copied from [0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89](https://huggingface.co/0xfaskety/Qwen4-35B-A3B-EXL3-2.65bpw-DFlash2-8L-sm89) at revision `d767482b11de4e3a40c65cc79eb70065b1e222f9`:

- `requirements.upstream.txt` is an unmodified copy of `runtime/requirements.txt`.
- `LICENSE.upstream.txt` copies `exl3-2.65bpw/LICENSE` (Apache License 2.0) with line endings normalized to LF; its text is unchanged.

[`skills/colab-l4-qwen4/runtime/l4_turbo_runtime.py`](../../skills/colab-l4-qwen4/runtime/l4_turbo_runtime.py) is an adaptation of the upstream `runtime/l4_turbo_runtime.py` at the same revision. It adds only flushed startup stage and elapsed-time messages around model loading and kernel setup. The model assembly and inference parameters remain upstream's work.

The model card credits [Qwen/Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) by the Alibaba Qwen Team, [turboderp/Qwen4-35B-A3B-exl3](https://huggingface.co/turboderp/Qwen4-35B-A3B-exl3) and [ExLlamaV3](https://github.com/turboderp-org/exllamav3), and [RadixArk/Qwen4-35B-A3B-Dflash2](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2).

`environment.first-run.md` records versions observed in the first working Colab L4 VM. These are provenance for checking binary cache compatibility, not a fully resolved lock file. The Colab base image includes many other packages and may change independently.

# First successful L4 runtime

Observed 2026-12-17 on the first working Colab L4 VM. The model revision was `d767482b11de4e3a40c65cc79eb70065b1e222f9`.

| Component | Version |
| --- | --- |
| Python | 3.13.18 |
| PyTorch | 2.14.1+cu130 |
| PyTorch CUDA | 13.0 |
| GPU | NVIDIA L4 (`sm_89`) |
| CUDA compiler (`nvcc`) | 13.0, build `cuda_13.0.r13.0/compiler.36424714_0` |
| GCC / G++ | 13.3.0 |
| ExLlamaV3 | 1.7.4 |
| Ninja Python package | 1.13.2 |
| Ninja executable | 1.13.2.git.kitware.jobserver-pipe-1 |
| Triton | 3.8.0 |
| safetensors | 0.8.0 |
| huggingface_hub | 2.7.0 |
| hf_transfer | 0.1.9 |
| FastAPI | 0.165.0 |
| Uvicorn | 0.55.0 |
| Pydantic | 2.14.4 |

The first build produced a private local archive at `~/.cache/colab-l4-qwen4/first-run/qwen4-l4-jit-cache.tar.gz`, containing the ExLlamaV3 extension build cache and three custom kernel build directories. It is 84,231,656 bytes and its SHA-256 is `c6082fb0bcbadf5ec81e082dcbd24f88cc16cd7271921cd092d4b095b76f47d8`. The archive is not bundled with the repository or restored automatically. Only test reuse after matching the source, Python, PyTorch, CUDA, compiler, ABI, and GPU architecture; a cache hit on the same VM does not establish portability to a new VM.

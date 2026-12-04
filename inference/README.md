# inference/

| Path | Content | Status |
|---|---|---|
| `engine/guard/` | `h3-guard`: job supervisor (C, tested in CI) | built |
| `minimax-h3/h3-generate` | guarded `sd-cli` wrapper, RAM-aware weight residency | built, unverified on device |
| `vulkan/` `cpu/` `memory/` `quantization/` | reserved for H3-specific kernels and quantization work | empty until measurements (Phases 6–9) show stable-diffusion.cpp/ggml needs a change |

The engine is stable-diffusion.cpp, pinned and built by
`buildroot/package/stable-diffusion-cpp`. It already implements MiniMax-H3,
GGUF quantization, disk-backed weights, segmented execution with prefetch,
chunked attention and tiled VAE (see docs/FEASIBILITY.md §5). H3 Linux adds
no fork until a measured problem requires one.

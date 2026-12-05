# Memory architecture

Goal: run a model set whose files total ~25 GB on a phone with 6–12 GB of RAM,
without crashing, and without pretending storage is RAM.

## Principles

1. **Reuse the engine's mechanisms.** stable-diffusion.cpp already runs the components one after another, can keep weights on disk (`--params-backend <module>=disk`), segments graphs, prefetches the next segment's weights asynchronously, chunks attention (`minimax_h3_attn_chunk_budget`) and tiles the VAE spatially and temporally. H3 Linux configures these; it doesn't rewrite them. See FEASIBILITY.md §5 for the verified flags.
2. **File-backed weights, not swap.** A weight streamed from its GGUF file is a clean page-cache page. Under pressure the kernel drops it for free and re-reads it, with no write, no wear and no swap. Swap is reserved for *anonymous* memory (activations, buffers) that has nowhere else to go.
3. **zram first, storage swap last.** zram (zstd, priority 100) compresses anonymous pages in RAM. A storage swap file (priority 10) is only an overflow that lets a job finish instead of being OOM-killed. Swap is not GPU memory and is far slower than RAM.
4. **Fail safely.** `h3-guard` terminates the job (SIGTERM, then SIGKILL) and reports why when `MemAvailable` or PSI memory pressure crosses the profile's limit, instead of letting the system thrash or the OOM killer pick a victim.

## Residency per RAM variant (starting points, to be replaced by Phase 7 measurements)

| RAM | Text encoder (13.1 GB) | DiT (6.7 GB) | VAE (5.2 GB) | zram | Storage swap (`h3-swap auto`) |
|---|---|---|---|---|---|
| 12 GB (7 Pro) | disk (streamed, once per prompt) | RAM / page cache | RAM, tiled | 50% | 8 GiB |
| 10 GB (6T McLaren Edition) | disk | disk (streamed every step, prefetched) | RAM, tiled | 50% | 8 GiB |
| 8 GB | disk | disk (streamed every step, prefetched) | RAM, tiled | 50% | 16 GiB |
| 6 GB | disk | disk | RAM, tiled (smaller tiles if needed) | 50% | 16 GiB |

`h3-generate` picks the row from `/proc/meminfo` (≥ 10 GiB counts as the 12 GB variant). A 10 GB phone reports less than 10 GiB `MemTotal` once the kernel and firmware reservations are taken out, so it is treated like the 8 GB variant for the DiT; `h3-swap auto` gives it 8 GiB because it has more than 8 GiB. Whether the DiT can stay resident on 10 GB is a Phase 7 measurement.

Storage traffic per generation (estimate): 13.1 GB for the text encoder, plus 6.7 GB × steps on 6/8 GB devices, plus 5.2 GB for the VAE. At a published UFS 3.0 sequential read of ~1.5 GB/s (7 Pro) that is seconds per pass: small next to compute. The 6T has older UFS 2.1 storage; `h3-bench storage` measures what it actually reads. **Reads cause no flash wear**; only swap writes do, which is why storage swap is last.

## Swap profiles

`h3-swap set <disabled|auto|8|16|32|64> <dir>`: the file is allocated with `fallocate` (no data written), checked against max(10% of the filesystem, 8 GiB) of reserved free space, ext4/f2fs only, priority below zram. Phase 1 has no persistent filesystem, so swap stays disabled.

## Measurements to collect (Phase 6–7)

Per stage: peak RSS, `MemAvailable` minimum, PSI `memory full avg10` maximum, zram compression ratio (`mm_stat`), swap in/out (`/proc/vmstat pswpin/pswpout`), bytes read from storage (`/proc/diskstats`), and stage duration. `h3-guard -S` and `h3-bench` record the system side; `sd-cli -v` logs the engine side.

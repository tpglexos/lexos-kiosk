# From 60 FPS Terminal Braille Grids to Branchless `Z_240` AVX2 Kernels

**Author:** Tomás Perez Gorojovsky  
**Code & Reproducible Benchmark (MIT):** [`geo60_public_bench/`](README.md) · **Live Zero-Dependency Demo:** [GitHub Pages (`index.html`)](https://tpglexos.github.io/geo60-discrete-benchmark/) · **Zenodo DOI:** [`10.5281/zenodo.24899324`](https://doi.org/10.5281/zenodo.24899324)

---

## 1. How a Terminal Graphics Hack Turned Into a Year of Integer SIMD

This did not start as a SIMD project, or a shape-matching benchmark, or an excuse to cite Babylonian clay tablets.

It started in early 2026 because I wanted to render smooth 60 FPS procedural graphics inside a Linux terminal using Unicode Braille (`U+2800..U+28FF`, packing `2×4` subpixels into each character cell).

If you push a terminal hard enough, you run into absurd engineering problems fast:

- **March 2026 — Fighting the PTY grid and tearing:** With a microscopic `size=4` monospace font on a `1280×720` window, a single frame becomes `627` columns wide. Issuing standard ANSI clear-screen codes (`\033[2J`) at 60 FPS causes brutal stroboscopic flicker. Switching to cursor-hide (`\033[?25l`) plus in-place home-carriage overwrites (`\033[H`) killed the tearing, and adding an ordered `4×4` Bayer dithering matrix turned jagged binary Braille thresholds into smooth anti-aliased gradients.
- **Hitting the `sin()`/`cos()` wall:** Evaluating floating-point wave equations and trig fields over dense virtual subpixel grids every 16 ms cratered Python throughput to `10–15 FPS`. The first hack was pre-baking deterministic loops into frame caches. It worked, but it made the underlying problem obvious: doing real-time `float32` trig on CPU for geometric grids was burning cycles on precision nobody could even see.
- **Spring & Summer 2026 — Detours that taught the same lesson:** Over the next few months the experiments wandered through discrete MIDI event streams as compact timing bytecode, 3D Bresenham vector overlays projected over CRT shaders in WebGL, Doom/Quake-style spatial stability tests, Structure-of-Arrays (SoA) memory layouts, and dual-terminal `st` "Braille HD" captures running procedural SDFs over `250×150` cells (`500×600` subpixels) with a custom `5×7` bitmap font drawn *on top* of the Braille canvas because `size=4` text is unreadable.

![Visual evolution (Apr – Nov 2026): (A) Terminal perspective grid, (B) discrete 3D chess raycaster, (C) CRT scanline silhouette pass, and (D) real-time browser SDF engine running at 57 FPS](assets/journey_panel_1_terminal_to_sdf.png)
*Figure 1 — Four milestones across 2026: from discrete terminal perspective grids and 3D raycasters to CRT silhouette scanlines and a 57 FPS browser SDF viewport.*

Across all of those detours — Python prototypes, C loops, WebGL/JS, and Rust/WASM — the same three bugs kept showing up:

1. **Binary fractions fight geometry:** Powers of two (`1/2, 1/4, 1/8`) cannot cleanly represent `1/3`, `1/5`, or `1/6` of a circle without periodic rounding error.
2. **Transcendental drift across runtimes:** `sin()`, `cos()`, and `atan2()` in `float32` can differ by ULPs between Python/NumPy, GCC `libm`, browser JS, and WASM.
3. **Incremental rotation drift and 4× memory bloat:** Chained `float32` matrix rotations slowly walk off the unit circle, and storing `float32` geometric descriptors burns `4 KB+` per item when `1 KB` of `uint8` would fit in L1/L2 far more comfortably.

By November 2026, I stopped patching floating-point drift and asked a simpler question: **what if the angle representation itself was a compact, exact integer — and what happens when you compare 50,000 of them in AVX2?**

---

## 2. Why `Z_240` (`0..239`) Instead of Binary `0..255` Angles?

When systems programmers quantize angles into a single byte (`uint8_t`), the reflex is `0..255` (`1.40625°` per bin) because wraparound is a free `& 0xFF`.

That works fine if you only care about powers of two (`90° = 64`, `45° = 32`). The moment your geometry involves triangles, hexagons, pentagons, or clock/isometric grids (`30°`, `60°`, `72°`, `120°`), `256` breaks down:

- `30°` in `0..255` is `21.333...`
- `60°` is `42.666...`
- `72°` ($C_5$) is `51.2`
- `120°` ($C_3$) is `85.333...`

Every single one lands off-grid.

Instead, borrowing the divisibility logic of sexagesimal arithmetic (`60 = 2² × 3 × 5`, the same reason Plimpton 322 used base-60 regular numbers for exact geometric ratios), consider **`Z_240`**:

$$240 = \operatorname{lcm}(12, 16, 30, 60)$$

`240` still fits inside a single **`uint8_t`** (`[0..239]`), leaving 16 unused byte values, and gives **exact `1.5°` bins** ($360^\circ / 240$):

- **$C_{12}$ (`30°`)** = `20` (exact, `0.00°` error)
- **$C_8$ (`45°`)** = `30` (exact, `0.00°` error)
- **$C_6$ (`60°`)** = `40` (exact, `0.00°` error)
- **$C_5$ (`72°`)** = `48` (exact, `0.00°` error)
- **$C_4$ (`90°`)** = `60` (exact, `0.00°` error)
- **Arbitrary off-grid angles** (e.g., `17°`, `23°`): strictly bounded to **$\le \pm 0.75^\circ$** quantization error (verified across 36,000 continuous angles: max `0.7500°`, mean `0.3750°`).

![uint8 Angular Quantization: Z_240 vs. Binary Angles 0..255](assets/z240_circle_comparison.svg)

For discrete lattice transformations at multiples of `30°`, this pairs naturally with the cyclotomic ring $\mathbb{Z}[\zeta_{12}]$: a `+30°` rotation is pure integer addition/negation `(-c3, c0, c1 + c3, c2)` with determinant `+1` and `0.000e+00` drift after `100,000` chained steps. *(Fair caveat: a lookup table indexed by `k mod 12` also has zero drift on multiples of `30°`; the difference is that $\mathbb{Z}[\zeta_{12}]$ supports drift-free vector composition directly on the lattice, while `Z_240` handles sub-30° angular quantization at `1.5°` resolution.)*

---

## 3. Branchless Circular L1 in `Z_240` with Zero `DIV` (AVX2)

The obvious objection to `Z_240` on a CPU is: *"240 isn't a power of two — doesn't modular wraparound force an integer `DIV` or branches?"*

Not if you compute **circular L1 distance** between two `uint8` vectors $a, b \in [0, 239]^{1024}$:

$$d_{\text{circ}}(a, b) = \sum_{j=0}^{1023} \min\bigl(|a_j - b_j|,\; 240 - |a_j - b_j|\bigr)$$

Because every lane is guaranteed to be in `[0, 239]`, $|a_j - b_j| \le 239$, so `240 - |a_j - b_j|` never underflows an unsigned byte. In AVX2, the entire per-lane circular distance takes **4 branchless instructions** on 32 bytes at a time, and `_mm256_sad_epu8` horizontally sums the 32 unsigned bytes directly into four 64-bit accumulators with zero overflow risk (each lane is at most `120`, so `1024 × 120 = 122,880` fits trivially).

Here is the exact public kernel from [`avx2_bandwidth_bench.c`](avx2_bandwidth_bench.c) (MIT):

```c
/* Public Z_240 circular L1 distance batch scan (1024 B uint8 / vector) */
static void scan_z240_l1_avx2(
    const uint8_t *restrict cat,
    const uint8_t *restrict query,
    int32_t *restrict out,
    size_t n_rows
) {
    const __m256i v240  = _mm256_set1_epi8((char)240);
    const __m256i vzero = _mm256_setzero_si256();
    for (size_t i = 0; i < n_rows; ++i) {
        const uint8_t *row = cat + (i << 10);
        if (i + 2 < n_rows) {
            const char *pf = (const char *)(cat + ((i + 2) << 10));
            _mm_prefetch(pf,       _MM_HINT_T0);
            _mm_prefetch(pf + 256, _MM_HINT_T0);
            _mm_prefetch(pf + 512, _MM_HINT_T0);
            _mm_prefetch(pf + 768, _MM_HINT_T0);
        }
        __m256i acc0 = vzero;
        __m256i acc1 = vzero;
        for (size_t j = 0; j < 1024; j += 128) {
            /* 32 lanes: d = |a - q| via saturating unsigned sub */
            __m256i a0 = _mm256_loadu_si256((const __m256i *)(row + j));
            __m256i q0 = _mm256_loadu_si256((const __m256i *)(query + j));
            __m256i d0 = _mm256_or_si256(_mm256_subs_epu8(a0, q0),
                                         _mm256_subs_epu8(q0, a0));
            /* circular wrap: min(d, 240 - d), zero DIV, zero branches */
            __m256i c0 = _mm256_min_epu8(d0, _mm256_subs_epu8(v240, d0));
            acc0 = _mm256_add_epi64(acc0, _mm256_sad_epu8(c0, vzero));
            /* ... unrolled 4x across 128 bytes/iter (acc0, acc1) ... */
        }
        out[i] = hsum_epi64_avx2(_mm256_add_epi64(acc0, acc1));
    }
}
```

On non-AVX2 scalar targets (or plain JS), the same metric reduces to a `256`-byte lookup table `LUT[abs(a - b)]` that sits permanently inside L1d (`32 KiB/core`) right next to the `1 KB` query vector. Both paths produce **exact error `0`** against integer modular reference math.

---

## 4. Respecting the Memory Wall: Honest DRAM Bandwidth Benchmarks

One of the fastest ways to lose credibility on `r/simd` is claiming a `3×` speedup from "clever instructions" when the workload is actually memory-bound.

To keep the measurement honest, [`avx2_bandwidth_bench.c`](avx2_bandwidth_bench.c) benchmarks **three** self-contained AVX2 kernels over `N = 50,000` vectors of dimension `D = 1024` on a single CPU thread (AMD Ryzen 7 5700X, `32 KiB` L1d, `512 KiB` L2, `32 MiB` L3, `gcc -O3 -march=native -mavx2`):

| Kernel AVX2 (`N = 50,000 × 1024`, 1 thread) | Footprint | p50 (ms) | ns / comp | p95 / p99 (ms) | Throughput | Effective DRAM BW |
|---|---:|---:|---:|---|---:|---:|
| **AVX2 `int8` dot** (`maddubs` + `madd`) | **48.828 MiB** | **1.895** | **37.9 ns** | `2.246 / 2.323` | 527.7 QPS | **25.16 GiB/s (27.02 GB/s)** |
| **AVX2 `Z_240` circular L1** (`subs`+`min`+`sad`) | **48.828 MiB** | **2.546** | **50.9 ns** | `2.967 / 3.063` | 392.7 QPS | **18.73 GiB/s (20.11 GB/s)** |
| **AVX2 `Z_240` fused top-1** (no `out[]` store) | **48.828 MiB** | **1.917** | **38.4 ns** | — | 521.6 QPS | **~25 GB/s** |
| **AVX2 `float32` dot** (`fmadd_ps`, 4× RAM) | 195.312 MiB | 6.799 | 136.0 ns | `7.454 / 7.494` | 147.1 QPS | **28.05 GiB/s (30.12 GB/s)** |

Look at the last column — that is the real story:

- **`float32` actually achieves slightly higher raw memory bandwidth** (`30.12 GB/s`).
- Yet **`Z_240` finishes 2.67×–3.55× faster** (`2.546 ms` full scan / `1.917 ms` fused top-1 vs. `6.799 ms`) primarily because it **streams 4× fewer bytes from DRAM/L3** (`48.828 MiB` vs. `195.312 MiB`), landing right alongside `AVX2 int8` dot product (`1.895 ms`) while preserving circular angular semantics.

![L1 LUT and AVX2 Bandwidth Comparison](assets/l1_lut_speedup.svg)

---

## 5. Bit-Exact Cross-Platform Parity & Honest Trade-Offs

To let anyone audit the numbers without exposing proprietary encoder internals (see [`NOTICE.md`](NOTICE.md)), the public suite in `geo60_public_bench/` separates the **black-box encoder** from the **MIT-licensed verification and comparison layer**:

- Pre-encoded `1024 B uint8` signatures live in [`data/geo60_eval_signatures.npz`](data/geo60_eval_signatures.npz) (`36` archetypes, `360` queries/regime) and an unseen out-of-sample set [`data/geo60_heldout_signatures.npz`](data/geo60_heldout_signatures.npz) (`held_out_organic`, `seed=1337`, `24` new shapes, `120` queries).
- Every metric is computed **live** in Python (`run_reproducible_bench.py`), C/AVX2 (`avx2_bandwidth_bench.c`), and a zero-dependency HTML5 Canvas demo (`index.html` / `demo.html`) with **bit-exact parity (`err = 0`)** across all three implementations.
- Confidence intervals use **cluster block bootstrap (1,000 resamples)** grouped by archetype rather than naive i.i.d. Wilson intervals, and include a fair hole-aware spectral baseline (**`Fourier Multi-Contour + Holes`, `512 B float32`**).

![Geometric abstraction and 2x4 Unicode Braille studio (Nov – Dec 2026): (A) discrete geometry projection, heightmap, tangent normal map, and directional shading; (B) Floyd-Steinberg 2x4 Braille dithering interface](assets/journey_panel_2_geometry_braille.png)
*Figure 3 — Late-2026 pipeline outputs: discrete surface height/normal synthesis (left) alongside the 2×4 Unicode Braille dithering studio (right).*

### Where `Z_240` Wins — and Where `float32` Spectral Descriptors Win

Being upfront about the trade-offs (full SHA-256 audited tables in [`VERIFIED_GEO60_AUDIT.md`](VERIFIED_GEO60_AUDIT.md)):

| Benchmark Regime | `Fourier Multi-Contour + Holes` (`512 B f32`) | **Geo60 (`1024 B Z_240 u8`)** | `PCA-32×32` (`4096 B f32`) | `Dense 32×32 int8` (`1024 B`) |
|---|---:|---:|---:|---:|
| **Arbitrary rotation** (36 shapes, `Q=360`) | **0.9444** `[0.86, 1.00]` | 0.8806 `[0.78, 0.96]` | 0.6667 `[0.55, 0.78]` | 0.2472 `[0.17, 0.34]` |
| **Extreme scale `0.25x..4x`** (`Q=360`) | 0.9194 `[0.83, 0.99]` | 0.8917 `[0.79, 0.97]` | 0.7611 `[0.68, 0.84]` | **1.0000** `[1.00, 1.00]` |
| **Hard negatives** (stars + holes, `Q=360`) | **0.8694** `[0.67, 1.00]` | 0.8556 `[0.65, 1.00]` | 0.6972 `[0.51, 0.83]` | 0.5306 `[0.38, 0.68]` |
| **Held-out out-of-sample** (`24` unseen organic/multi-hole shapes, `Q=120`) | 0.9833 `[0.96, 1.00]` | **1.0000** `[1.00, 1.00]` | 1.0000 `[1.00, 1.00]` | 0.1333 `[0.07, 0.19]` |

- **If your pipeline allows `float32`, hierarchical contour extraction (`RETR_CCOMP`), and FFTs:** `Fourier Multi-Contour + Holes` (`512 B`) matches or beats Geo60 on clean synthetic templates at half the byte footprint.
- **If you want a pure `uint8` hot path:** no `float32`, zero `DIV`, bit-exact cross-platform matching, `20–27 GB/s` linear SIMD scans, and strong generalization on unseen organic and multi-perforated silhouettes (`120/120` on `held_out_organic`), `Z_240` hits a practical sweet spot.
- **Known failure modes (measured live):**
  1. Heavy morphological noise that seals internal perforations (`k = 45 px` drops hole-topology Recall@1 from `1.00` to `0.60`; `k = 75 px` to `0.40`).
  2. Severe partial occlusion (`>25–30%`) or strong perspective/anisotropic warp.
  3. Off-grid angular quantization is bounded at `±0.75°` — not meant for sub-degree metrology.

![Invariance and Recall@1 comparison across rotation, extreme scale, hard negatives, and out-of-sample shapes](assets/invariance_comparison.svg)
*Figure 4 — Live Recall@1 and invariance comparison across Geo60 (`Z_240 u8`, `1024 B`) and public CPU baselines (`run_reproducible_bench.py`, cluster block bootstrap 95% CIs).*

---

## 6. Reproduce in 30 Seconds — and Where This Goes Next

Everything in [`geo60_public_bench/`](README.md) runs CPU-only with zero GPU dependencies:

```bash
# 1. Compile and run the standalone C/AVX2 DRAM bandwidth benchmark
gcc -O3 -march=native -mavx2 avx2_bandwidth_bench.c -o /tmp/avx2_bandwidth_bench -lm
/tmp/avx2_bandwidth_bench

# 2. Run the full live Python benchmark suite (36 archetypes + held-out + bootstrap 95% CIs)
pip install -r requirements.txt
python3 run_reproducible_bench.py

# 3. Verify isolated tests & zero-dependency browser demo
python3 -m unittest test_public_showcase.py test_visual_demo.py -v
```

### What's Next: An Embedded "Optical Nerve" on ARM NEON

The same 4-instruction branchless `Z_240` circular L1 kernel maps almost 1:1 onto **ARM NEON** (`vabdq_u8`, `vsubq_u8`, `vminq_u8`, `vpaddlq_u8` / `vpadalq_u8`) and **WASM SIMD128** (`i8x16.sub_sat_u`, `v128.or`, `i8x16.min_u`).

That opens a direction I find much more interesting than desktop micro-benchmarks: an ultra-low-power, deterministic **"optical nerve"** for embedded robotics, edge vision, and vehicle telemetry — where a `1 KB` `uint8` geometric signature streams through L1/L2 cache with predictable worst-case latency, zero floating-point divergence across MCUs/SoCs, and no GPU required.

If you spot a faster instruction sequence for the AVX2 circular L1 inner loop (especially for Zen 3/4 or AVX-512 `vpdpbusd` / `vpsadbw` port utilization), or want to benchmark an ARM NEON port on a Pi 5 / Apple Silicon, I'd love to see the numbers.

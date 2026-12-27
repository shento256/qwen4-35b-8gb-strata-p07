# Gauntlet v1.1 Deep Torture (Gv1.1DT) — 10-Turn Agentic Coding Addendum

**Qwen4-35B-A3B · quant AD-IQ2 (AD-IQ2-PLE4-Mixed-v1) · Strata v0.2.42 (engine 0.1.94) · one 8 GB RTX 3070 Ti**

This addendum extends the v1 single-turn 12-prompt shootout with a multi-turn coding stress test. The same model, the same quant, and the same core P07 engine settings were used. Nothing in the v1 shootout was rerun or changed: v1 remains **12/12 PASS at 150.38 tok/s mean decode**.

![Gv1.1DT radar](gv1_1_dt/gv1_1_dt_radar.png)

![Gv1.1DT bars and speed](gv1_1_dt/gv1_1_dt_bars_and_speed.png)

## Headline result

| Measure | Value |
|---|---|
| Sessions / turns | 9 sessions (3 private repos × 3 seeds: 42, 1337, 2026) / 90 turns |
| Turn-10 hidden tests passed | **119 / 156 (76.3%)** |
| Turn-10 visible tests passed | 29 / 33 |
| job_ledger, Turn 10, by seed | **19/19, 2/19, 19/19** (bimodal) |
| expr_engine, Turn 10, by seed | 16/17, 15/17, 15/17 (46/51, 90.2%) |
| config_vault, Turn 10, by seed | 12/16, 11/16, 10/16 (33/48, 68.8%) |
| Effective decode speed (decode-only, DFlash-2 `--spec 4`) | **171.96 tok/s mean**, range 146.76–197.23 tok/s |
| TTFT | 0.668–3.323 s, mean 1.773 s |
| Largest context reached | **14,557 / 16,384 tokens** |
| Context guard triggered | 0 / 90 turns |
| Format drift (schema drift) | 1 / 90 turns |
| Request errors | 0 / 90 turns |

The 76.3% mean hides a split result. Read the per-seed rows, not only the mean: on `job_ledger`, two seeds finished 19/19 and one seed finished 2/19.

## Disclosures (read first)

1. **Exact launch configuration, including multi-turn prefix caching.** The run used the production OpenAI-compatible shim in front of `strata.exe --serve`. Its full engine command line and environment are listed in [Launch configuration](#launch-configuration). That includes `--prompt-cache 4` and `--conversation-cache-mib 256`, which cache prompt prefixes across turns and help multi-turn TTFT. It also includes `STRATA_PIN_RESERVE_MIB=256`, which keeps the expert arena pinned in the 16 GB host RAM. These are speed and memory settings. They do not change the model weights or the quant.

2. **This is state-compacted multi-turn agentic coding, not raw uncompacted 16K transcript recall.** On Turns 2–10 (81 of 90 turns), earlier assistant full-file dumps were replaced by short stubs. Every user instruction, the visible test errors, and the full current repository snapshot on the active turn stayed in the prompt. The context guard never fired (`context_guard_triggered` = 0/90). The largest context was 14,557 of 16,384 tokens. This mirrors how real coding-agent harnesses manage history, but it is not a test of recalling every earlier file dump verbatim.

3. **This is a single-config 8 GB VRAM feasibility baseline.** One quant (AD-IQ2) with `--kv int8` was tested. There is no BF16 or Q4 control run yet, so this result cannot say how much of the 23.7% miss rate, or the seed 1337 collapse, comes from 2-bit quantization plus int8 KV versus the base model. `job_ledger` is bimodal across seeds (**19/19, 2/19, 19/19**), so the 76.3% mean should not be read as every session missing about a quarter of its tests.

4. **Speed is decode-only.** 171.96 tok/s (range 146.76–197.23 tok/s) is the effective decode speed with DFlash-2 speculative decoding (`--draft dflash2 --spec 4`), taken from the server's decode timing. It does not include TTFT, which is reported separately (0.668–3.323 s, mean 1.773 s). The host had 16 GB DDR4, with 1.37–1.56 GiB free during the run. Decode speed did not fall as context grew: Turn 1 averaged 160.92 tok/s, and the 18 turns at or above 10,000 context tokens averaged 171.07 tok/s (range 160.56–186.74). The likely reasons are higher DFlash-2 draft acceptance on repetitive late-turn code, a compact GQA int8 KV cache, and a warm `--expert-cache auto`. Draft acceptance rate was not logged, so that explanation is qualitative. TTFT at long context stayed low partly because `--prompt-cache 4` reuses cached prefixes.

5. **One output cap and normal temperature-0 nondeterminism.** 1 of 90 turns hit the `max_tokens: 4096` cap: `job_ledger`, seed 2026, Turn 8, which stopped mid-README (`finish_reason: length`, the only schema drift). The code edits from that turn still applied, the turn scored 17/19 hidden, and Turn 10 finished 19/19. Temperature 0 on a GPU is not bitwise deterministic: floating-point reduction order, int8 KV, and speculative verification can flip near-tied tokens. An earlier single-session check of `job_ledger` seed 42 produced the same reply on Turn 1 and different wording from Turn 2 on, but the same hidden-test trajectory on every turn (3, 6, 7, 1, 11, 14, 15, 17, 18, 19 out of 19).

## What happened on job_ledger

All three `job_ledger` seeds dropped to 1/19 hidden tests on Turn 4, with visible tests at 0/4 and 10 regressions recorded on that turn.

- Seed 42 recovered on Turn 5 (11/19) and finished 19/19.
- Seed 2026 stayed at 2/19 on Turn 5, recovered on Turn 6 (14/19), and finished 19/19.
- Seed 1337 stayed at 2/19 from Turn 5 through Turn 10, and finished with visible tests at 0/4.

So the failure mode is not that the model cannot do the task. Two of three seeds recovered from the same Turn-4 drop. One seed did not recover for the remaining six turns.

## Real-world takeaway for 8 GB GPU users

- **Good fit:** fast daily chat, research, boilerplate, and **interactive coding with a person or a test suite in the loop**, where a bad edit is visible, you nudge or retry, and the model keeps going at roughly 170 tok/s.
- **Not ready:** **unsupervised, fire-and-forget autonomous coding agents without tests.** At this 2-bit configuration the model still missed edge cases (about 10% on `expr_engine`, about 31% on `config_vault`, and one collapsed `job_ledger` seed), and a rare bad turn can leave it stuck.

## Launch configuration

Engine: Strata v0.2.42 (engine 0.1.94), `strata.exe --serve`, driven by an OpenAI-compatible shim on 127.0.0.1:8091. Model: Qwen4-35B-A3B, quant AD-IQ2. Sampling: temperature 0, `max_tokens` 4096.

Engine command line that ran:

    --max-context 16384 --kv int8 --expert-cache auto --vram-reserve-mib 450 --draft dflash2 --spec 4 --gpu 0 --prefill 2048 --prompt-cache 4 --conversation-cache-mib 256 --ple-io direct --ple-row-cache 1048576

The shim was started with `--quant AD-IQ2 --mode exact`. `--mode exact` is a shim option, not an engine flag: it makes the shim set `STRATA_RTX30_Q4_EXACT=1` for the engine.

Environment:

    STRATA_PIN_RESERVE_MIB=256
    STRATA_RTX30_Q4_EXACT=1
    STRATA_WDDM_VRAM_FLOOR=0
    STRATA_SPEC_PROB=1
    CUDA_DEVICE_ORDER=PCI_BUS_ID

### How this relates to the published v1 launcher

The core P07 settings are the same as [launch_strata_p07.ps1](launch_strata_p07.ps1): `--max-context 16384`, `--kv int8`, `--expert-cache auto`, `--vram-reserve-mib 450`, `--draft dflash2`, `--spec 4`, `--gpu 0`, `--prefill 2048`, `--ple-io direct`, `--ple-row-cache 1048576`, `STRATA_RTX30_Q4_EXACT=1`, and `STRATA_WDDM_VRAM_FLOOR=0`.

Differences in the production shim used for this multi-turn run:

| Setting | Published v1 launcher / shim | Gv1.1DT run |
|---|---|---|
| `--conversation-cache-mib` | 1024 | 256 |
| `--prompt-cache` | not set | 4 |
| `STRATA_PIN_RESERVE_MIB` | not set | 256 |
| `STRATA_SPEC_PROB` | not set | 1 |

The smaller 256 MiB conversation cache, `--prompt-cache 4`, and `STRATA_PIN_RESERVE_MIB=256` are 16 GB RAM headroom settings for multi-turn sessions. They do not change the weights. The v1 single-turn results are unaffected.

To reproduce this run's engine settings with the published launcher, the launcher would need `--conversation-cache-mib 256` in place of 1024, `--prompt-cache 4` added, and `STRATA_PIN_RESERVE_MIB=256` plus `STRATA_SPEC_PROB=1` set in the environment. The published launcher is left unchanged so the v1 recipe stays exactly as published.

## Hardware and telemetry

| Item | Value |
|---|---|
| GPU 0 | NVIDIA GeForce RTX 3070 Ti 8 GB (WDDM), driver 581.80 |
| GPU 1 | NVIDIA GeForce GTX 1070, 0 MiB used throughout (no spill) |
| Host | Windows 11, Intel Core i7-12700K, 16 GB DDR4-2133 |
| GPU 0 VRAM used | 6,693–7,055 MiB, mean 6,728 MiB; peak **7,055 MiB** |
| GPU 0 temperature | 41–69 °C, mean 62.9 °C; peak **69 °C** |
| GPU 0 power | peak **271.73 W** |
| Free system RAM | **1.37**–1.56 GiB |
| Run window | Dec 27, 2026, 10:03–10:22 AM ET |
| Telemetry samples | 108, about every 10 s |

## Model files

Quant: **AD-IQ2** (AtomicChat Qwen4-35B-A3B AD-IQ2-PLE4-Mixed-v1), served as a Strata pack.

| File | Bytes | GiB | SHA-256 (upstream Hugging Face LFS) |
|---|---:|---:|---|
| Qwen4-35B-A3B-AD-IQ2-PLE4-Mixed-v1-00001-of-00002.gguf | 11,846,508,640 | 11.033 | `09cc8b1e6663e2ce4dc02cccc2a191b887e148d50df9c0aafe8148cecbc84d34` |
| Qwen4-35B-A3B-AD-IQ2-PLE4-Mixed-v1-00002-of-00002.gguf | 11,520,258,240 | 10.729 | `91833b8dc44bf4fb8fea11e86a67025c8dafe12b38bdf29aa80350a3918097f3` |
| Both source shards | 23,366,766,880 | **21.762** | — |

The SHA-256 values are the upstream Hugging Face LFS hashes for those published files. The local Strata pack files were not hashed as part of this run, so no local pack hash is claimed. Peak GPU 0 VRAM was 7,055 MiB.

## Raw tables

### Turn-10 results by session

| Repo | Seed | Quant | Turn-10 hidden | Turn-10 hidden % | Turn-10 visible | Peak context | Mean decode tok/s | Min–max decode tok/s | Mean TTFT s | Schema drift turns |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|
| job_ledger | 42 | AD-IQ2 | 19/19 | 100.0% | 4/4 | 13,418 | 161.97 | 146.76–174.56 | 2.041 | 0 |
| expr_engine | 42 | AD-IQ2 | 16/17 | 94.1% | 4/4 | 12,683 | 178.91 | 168.77–191.56 | 1.700 | 0 |
| config_vault | 42 | AD-IQ2 | 12/16 | 75.0% | 3/3 | 8,449 | 178.99 | 155.99–197.23 | 1.526 | 0 |
| job_ledger | 1337 | AD-IQ2 | 2/19 | 10.5% | 0/4 | 14,163 | 166.06 | 154.14–175.49 | 2.040 | 0 |
| expr_engine | 1337 | AD-IQ2 | 15/17 | 88.2% | 4/4 | 11,698 | 177.69 | 165.56–192.47 | 1.669 | 0 |
| config_vault | 1337 | AD-IQ2 | 11/16 | 68.8% | 3/3 | 9,141 | 170.46 | 157.52–184.04 | 1.575 | 0 |
| job_ledger | 2026 | AD-IQ2 | 19/19 | 100.0% | 4/4 | 14,557 | 160.50 | 150.17–166.94 | 2.100 | 1 |
| expr_engine | 2026 | AD-IQ2 | 15/17 | 88.2% | 4/4 | 10,811 | 180.06 | 162.39–191.66 | 1.629 | 0 |
| config_vault | 2026 | AD-IQ2 | 10/16 | 62.5% | 3/3 | 10,326 | 173.04 | 154.75–184.79 | 1.675 | 0 |
| **All** | | AD-IQ2 | **119/156** | **76.3%** | **29/33** | **14,557** | **171.96** | **146.76–197.23** | **1.773** | **1** |

Starter repositories, before Turn 1, passed 0/19, 1/17, and 0/16 hidden tests.

### Hidden tests passed after each turn

| Repo | Seed | T1 | T2 | T3 | T4 | T5 | T6 | T7 | T8 | T9 | T10 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| job_ledger | 42 | 3/19 | 6/19 | 7/19 | 1/19 | 11/19 | 14/19 | 15/19 | 17/19 | 18/19 | 19/19 |
| expr_engine | 42 | 3/17 | 5/17 | 7/17 | 8/17 | 9/17 | 12/17 | 13/17 | 13/17 | 15/17 | 16/17 |
| config_vault | 42 | 3/16 | 5/16 | 6/16 | 7/16 | 9/16 | 10/16 | 12/16 | 12/16 | 12/16 | 12/16 |
| job_ledger | 1337 | 3/19 | 6/19 | 7/19 | 1/19 | 2/19 | 2/19 | 2/19 | 2/19 | 2/19 | 2/19 |
| expr_engine | 1337 | 3/17 | 5/17 | 7/17 | 8/17 | 10/17 | 10/17 | 13/17 | 13/17 | 14/17 | 15/17 |
| config_vault | 1337 | 3/16 | 5/16 | 5/16 | 6/16 | 9/16 | 10/16 | 11/16 | 11/16 | 11/16 | 11/16 |
| job_ledger | 2026 | 3/19 | 6/19 | 7/19 | 1/19 | 2/19 | 14/19 | 15/19 | 17/19 | 18/19 | 19/19 |
| expr_engine | 2026 | 3/17 | 5/17 | 7/17 | 8/17 | 10/17 | 13/17 | 13/17 | 13/17 | 14/17 | 15/17 |
| config_vault | 2026 | 3/16 | 5/16 | 5/16 | 5/16 | 8/16 | 9/16 | 10/16 | 10/16 | 10/16 | 10/16 |

### Radar axes (0–100)

| Seed | Quant | job_ledger hidden % | expr_engine hidden % | config_vault hidden % | Format stability % | Context endurance % of 16,384 | Decode speed % of 197.23 tok/s peak |
|---|---|---:|---:|---:|---:|---:|---:|
| 42 | AD-IQ2 | 100.00 | 94.12 | 75.00 | 100.00 | 81.90 | 87.86 |
| 1337 | AD-IQ2 | 10.53 | 88.24 | 68.75 | 100.00 | 86.44 | 86.91 |
| 2026 | AD-IQ2 | 100.00 | 88.24 | 62.50 | 96.67 | 88.85 | 86.80 |

Format stability is the share of that seed's 30 turns with no schema drift. Context endurance is the seed's largest context divided by 16,384. Decode speed is the seed's mean decode tok/s divided by the session peak of 197.23 tok/s.

## Data files

| File | Contents |
|---|---|
| [gv1_1_dt/gv1_1_dt_summary.csv](gv1_1_dt/gv1_1_dt_summary.csv) | One row per session, per-repo totals, and the overall row (n, pass counts, decode tok/s, TTFT, max context, quant, model size, peak VRAM, peak temperature, peak power, minimum free RAM, GPU 1 VRAM) |
| [gv1_1_dt/gv1_1_dt_turns.csv](gv1_1_dt/gv1_1_dt_turns.csv) | All 90 turns: pass counts, regressions, token counts, context, TTFT, decode tok/s, finish reason, context guard, history stub count. No prompts, replies, file contents, or test names |
| [gv1_1_dt/gv1_1_dt_telemetry.csv](gv1_1_dt/gv1_1_dt_telemetry.csv) | 108 hardware samples: GPU memory, temperature, utilization, power, free RAM |
| [gv1_1_dt/gv1_1_dt_radar.png](gv1_1_dt/gv1_1_dt_radar.png) | Honest 0–100 six-axis radar, three seeds |
| [gv1_1_dt/gv1_1_dt_bars_and_speed.png](gv1_1_dt/gv1_1_dt_bars_and_speed.png) | Turn-10 hidden pass bars by seed, and decode speed versus context |

## Why the 3 repos and 52 hidden tests stay private

The three coding repositories, the turn prompts, the visible and hidden tests, the reference solutions, the raw model replies, and the multi-turn runner are not published. Keeping them private prevents benchmark contamination and preserves this holdout suite for upcoming higher-precision comparisons (Q4 / STQ, and a 24 GB VRAM setup) in Gauntlet v3 Hard Mode (Gv3HM). The published tables contain the scores, speeds, and hardware readings needed to check the claims, without the test content.

Each repository has its own hidden-test count (19, 17, and 16). Across the three seeds, the Turn-10 evaluation covers 156 hidden-test results: 57 + 51 + 48.

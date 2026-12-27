# Qwen4-35B-A3B on a single 8 GB RTX 3070 Ti — Strata P07

![Qwen4-35B-A3B RTX 3070 Ti Leaderboard](qwen4-3070ti-leaderboard.png)


**150.38 tok/s average · 194.19 tok/s peak · 12/12 PASS**

12-prompt deterministic shootout (temperature 0, seed 42) on Windows 11, Intel Core i7-12700K, 16 GB DDR4-2133, and one 8 GB RTX 3070 Ti. The model ran entirely on that GPU.

| Rank | Setup | Score | Mean tok/s |
|---:|---|---:|---:|
| 1 | Strata P07 (AD-IQ2 + DFlash-2 exact) | 12/12 | **150.38** |
| 2 | Strata P08 (AD-IQ2 + DFlash-2 fast) | 12/12 | 149.27 |
| 3 | Strata P06 (GSQ-RCO-IQ2_S + DFlash-2) | 11/12 | 127.81 |
| — | Patched llama.cpp fork (Phase D2) | prior baseline | 80.09 |
| — | Stock unpatched fork | — | 66.7 (midpoint of 62.9–70.4) |

### Strata P07 by category

| Category | Result | Decode tok/s |
|---|---|---|
| Math (M1–M3) | 3/3 PASS | 149.2–181.1 |
| Coding (C1–C3) | 3/3 PASS | 138.3–194.2 (peak 194.19) |
| Long-context (10.9–11.8K, L1–L3) | 3/3 PASS | 91.1–154.0 |
| Technical (T1–T3) | 3/3 PASS | 87.6–183.1 |

Per-prompt numbers are in [shootout_leaderboard.md](shootout_leaderboard.md) and [shootout_prompts.csv](shootout_prompts.csv).

## Gauntlet v1.1 Deep Torture (`Gv1.1DT`) — 10-Turn Agentic Coding Addendum

A follow-up multi-turn stress test of the same Strata P07 setup: Qwen4-35B-A3B, quant **AD-IQ2**, one 8 GB RTX 3070 Ti. Three private coding repos were each run for 10 turns at seeds 42, 1337, and 2026 (9 sessions, 90 turns). The v1 shootout above is unchanged.

- **Turn-10 hidden tests: 119/156 (76.3%).** Per seed, `job_ledger` finished **19/19, 2/19, 19/19**; `expr_engine` 16/17, 15/17, 15/17; `config_vault` 12/16, 11/16, 10/16.
- **Decode speed held out to 14,557 tokens:** 171.96 tok/s mean effective decode with DFlash-2 (`--spec 4`), range 146.76–197.23 tok/s. TTFT 0.668–3.323 s (mean 1.773 s).
- **Single-config baseline:** AD-IQ2 + `--kv int8` only, with no BF16/Q4 control yet. History was state-compacted on Turns 2–10 (details in the addendum).

Full write-up, exact launch flags, disclosures, and raw tables: [GV1_1_DEEP_TORTURE.md](GV1_1_DEEP_TORTURE.md).

![Gv1.1DT radar: three seeds on six 0-100 axes, quant AD-IQ2](gv1_1_dt/gv1_1_dt_radar.png)

![Gv1.1DT Turn-10 hidden pass rate by seed and decode speed versus context, quant AD-IQ2](gv1_1_dt/gv1_1_dt_bars_and_speed.png)

## Why we built this (Replacing 9B Fast with 35B MoE)

The daily local assistant was a 9B "Fast" model. The goal of this work was to replace that 9B daily driver with Qwen4-35B-A3B, a 35B mixture-of-experts model, on the same single 8 GB RTX 3070 Ti, without giving up fast interactive speed.

This repository is the completed v1 shootout for that target. On one 8 GB RTX 3070 Ti, Strata P07 ran Qwen4-35B-A3B at **150.38 tok/s** mean decode (**194.19 tok/s** peak) and scored **12/12 PASS** on the 12-prompt deterministic suite (temperature 0, seed 42). The earlier llama.cpp baselines for the same 35B model on this card are the ones in the table above: 66.7 tok/s stock (midpoint of 62.9–70.4) and 80.09 tok/s after patches.

No 9B Fast decode speed from this same 12-prompt suite is included in the saved result files, so this section does not quote a 9B tok/s number.

## Credits

- **[Niko1221/Strata](https://github.com/Niko1221/Strata)** v0.2.42 — the engine, including DFlash-2 speculative decoding. The 113–130 tok/s results on an 8 GB RTX 3070 were the launch point for this tuning.
- **[@sudoingX](https://github.com/sudoingX)** — the qwen4-rtx3060 llama.cpp fork this work started from (62.9–70.4 tok/s stock on this RTX 3070 Ti, 80.09 tok/s after patches).
- **[AtomicChat/Qwen4-35B-A3B-GGUF](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-GGUF)** — the AD-IQ2 quant (AD-IQ2-PLE4-Mixed-v1) used by P07.
- Tuning, benchmarking, and this write-up were done with **Grok Bot**.

## Setup

1. Get **Strata v0.2.42** from [github.com/Niko1221/Strata](https://github.com/Niko1221/Strata) and build or unpack it so strata.exe is available. This bundle does not ship the engine.
2. Get the **AD-IQ2** Qwen4-35B-A3B files from [huggingface.co/AtomicChat/Qwen4-35B-A3B-GGUF](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-GGUF), and prepare the Strata pack the way the Strata release describes. P07 expects this layout under the model folder:
   - pack-trunk40/
   - trunk40.gguf
   - expert-profile-40x256.bin
3. Keep the Engram/PLE shard used as --ple-gguf (the UD-IQ2_XS shard 2 file) and the DFlash-2 assets that ship with Strata:
   - dflash2-q4_0-sel.pack — the single-GPU draft pack (Q4_0 selector, the tight 8 GB choice)
   - draft_vocab.bin
4. Edit the path variables at the top of [launch_strata_p07.ps1](launch_strata_p07.ps1). The defaults are generic placeholders:

        C:\AI\strata-v0242\strata.exe
        C:\AI\strata-v0242\models\ad-iq2
        C:\AI\models\qwen4-35b-a3b\Qwen4-35B-A3B-UD-IQ2_XS-00002-of-00002.gguf
        C:\AI\strata-v0242\models\dflash2-q4_0-sel.pack
        C:\AI\strata-v0242\models\draft_vocab.bin

5. Launch:

        powershell -ExecutionPolicy Bypass -File .\launch_strata_p07.ps1

The script checks that every file exists, clears leftover STRATA_* tuning variables, sets STRATA_RTX30_Q4_EXACT=1 and STRATA_WDDM_VRAM_FLOOR=0, and starts strata.exe --serve with the P07 flags.

### Exact P07 flags

        STRATA_RTX30_Q4_EXACT=1
        STRATA_WDDM_VRAM_FLOOR=0
        CUDA_DEVICE_ORDER=PCI_BUS_ID

        strata.exe --serve
          --pack <model>\pack-trunk40
          --native <model>\trunk40.gguf
          --native-dense-gguf <model>\trunk40.gguf
          --ple-gguf <ple shard 2>
          --ple-io direct
          --ple-row-cache 1048576
          --expert-profile <model>\expert-profile-40x256.bin
          --expert-cache auto
          --kv int8
          --max-context 16384
          --prefill 2048
          --conversation-cache-mib 1024
          --gpu 0
          --draft dflash2
          --draft-model <dflash2-q4_0-sel.pack>
          --mtp-draft-vocab <draft_vocab.bin>
          --spec 4
          --vram-reserve-mib 450

strata.exe --serve does not open an HTTP port. It keeps the model loaded and uses the engine's line protocol on stdin/stdout (GEN / T / DONE). The published shootout talked to it through a small OpenAI-compatible shim on 127.0.0.1:8091 that launched this same command. Any client that speaks that protocol, or a shim in front of it, can drive the server.

P08 is the same command with STRATA_RTX30_Q4=1 instead of STRATA_RTX30_Q4_EXACT=1. It scored 12/12 at 149.27 tok/s. P07 is the one to copy if you want the exact kernels.

## OpenAI-compatible shim

[strata_openai_shim.py](strata_openai_shim.py) starts `strata.exe --serve` as a child process and exposes an OpenAI-compatible `POST /v1/chat/completions` endpoint on `127.0.0.1:8091`. It also answers `GET /health`.

The shim imports `strata_tokenizer` from the Strata `tools` folder. Defaults are generic placeholders under `C:\AI\...` and can be overridden with flags or environment variables (`STRATA_ROOT`, `STRATA_EXE`, `STRATA_TOOLS`, `STRATA_PLE_GGUF`, `STRATA_DRAFT_MODEL`, `STRATA_DRAFT_VOCAB`).

P07 (AD-IQ2, exact kernels):

    python strata_openai_shim.py --quant AD-IQ2 --mode exact --port 8091

That sets `STRATA_RTX30_Q4_EXACT=1`. `--mode fast` sets `STRATA_RTX30_Q4=1` instead (the P08 setting). Useful path flags: `--strata-root`, `--strata-exe`, `--tools-dir`, `--model-dir`, `--ple-gguf`, `--draft-model`, `--draft-vocab`.

Example request after the shim prints `READY`:

    curl http://127.0.0.1:8091/v1/chat/completions -H "Content-Type: application/json" -d "{\"model\":\"default\",\"temperature\":0,\"seed\":42,\"messages\":[{\"role\":\"user\",\"content\":\"Hello\"}]}"

## Reproduce the 12-prompt shootout

[bench_quality_shootout.ps1](bench_quality_shootout.ps1) sends the 12 prompts in [bench_quality_prompts.json](bench_quality_prompts.json) to an OpenAI-compatible `/v1/chat/completions` endpoint. The published runs used temperature 0 and seed 42. Grading is exact-rule based, with no LLM judge. The default `-BaseUrl` is `http://127.0.0.1:8091`.

Validate the suite without contacting a server:

    powershell -ExecutionPolicy Bypass -File .\bench_quality_shootout.ps1 -DryRun

Run the published P07 arm against the shim:

    powershell -ExecutionPolicy Bypass -File .\bench_quality_shootout.ps1 -BaseUrl http://127.0.0.1:8091 -Label "Strata_P07_1gpu_ADIQ2_dflash2_exact" -Seed 42 -Temperature 0

Results are written under `shootout_results\` next to the script: `shootout_prompts.csv`, `shootout_summary.csv`, and `shootout_leaderboard.md`.

The saved v1 results are already in this repository:

- [shootout_summary.csv](shootout_summary.csv) - one row per arm. P07 is 12/12 with mean decode 150.38 tok/s and mean TTFT 1195.6 ms.
- [shootout_prompts.csv](shootout_prompts.csv) - 36 per-prompt rows (12 prompts x P06, P07, P08).
- [shootout_leaderboard.md](shootout_leaderboard.md) - ranked table plus the P07 per-prompt detail.

## Four tips for 8 GB GPU owners

1. **Keep the whole active model on the fast GPU.** Splitting layers onto an older second card slowed this setup down, because the slower card held up every token. One RTX 3070 Ti ran P07 at full speed.
2. **Use DFlash-2 with exact acceptance (--draft dflash2 --spec 4).** A small drafter proposes several tokens and the main model verifies them in one pass. Exact acceptance keeps the output the same as ordinary decoding, which is how P07 stayed at 12/12 while roughly doubling the patched-fork baseline.
3. **Fit everything in 8 GB: AD-IQ2, STRATA_RTX30_Q4_EXACT=1, and --kv int8.** That combination keeps the active weights, the KV cache, and the DFlash-2 drafter on the card together, with --vram-reserve-mib 450 left free. Use the single-GPU draft pack dflash2-q4_0-sel.pack.
4. **Read the Engram/PLE table directly and keep the conversation cache bounded.** --ple-io direct plus --ple-row-cache 1048576 serves the ~10.7 GiB PLE table from system RAM without parking it in VRAM. --conversation-cache-mib 1024 stops the server from sizing its parked-conversation cache from free RAM, which matters on a 16 GB machine.

Storage speed does not change decode tok/s once the model is loaded. A faster SSD mainly shortens cold loads.

## Files

| File | What it is |
|---|---|
| README.md | This write-up: results, setup, shim, and how to reproduce the shootout |
| launch_strata_p07.ps1 | Windows PowerShell launcher with the exact P07 environment and flags |
| strata_openai_shim.py | OpenAI-compatible HTTP shim for `strata.exe --serve` on 127.0.0.1:8091 |
| bench_quality_shootout.ps1 | 12-prompt deterministic shootout harness |
| bench_quality_prompts.json | The 12 graded prompts (3 math, 3 coding, 3 long-context, 3 technical) |
| shootout_leaderboard.md | Leaderboard plus the P07 per-prompt table |
| shootout_prompts.csv | Per-prompt results for P06, P07, and P08 (36 rows) |
| shootout_summary.csv | One summary row per arm, including P07 12/12 and 150.38 tok/s |
| qwen4-3070ti-leaderboard.png | Share image of the leaderboard |
| GV1_1_DEEP_TORTURE.md | Gauntlet v1.1 Deep Torture addendum: 10-turn agentic coding results, flags, and disclosures |
| gv1_1_dt/ | Gv1.1DT charts, sanitized summary, per-turn metrics, and telemetry |
| LICENSE | MIT license |
| .gitignore | Ignore local Python, result, and log files |
| .github/workflows/ci.yml | Syntax, result-integrity, and privacy checks |

# Qwen4 Intelligence + Speed Shootout Leaderboard

Updated: 2026-12-25 10:51:09 (local) | 12 deterministic prompts, temperature=0, seed=42

| Rank | Label | Score | Math | Coding | Long-ctx | Technical | head_ok | Mean tok/s | Mean TTFT ms | Long-ctx TTFT ms |
|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | Strata_P07_1gpu_ADIQ2_dflash2_exact | 12/12 | 3/3 | 3/3 | 3/3 | 3/3 | 12/12 | 150.38 | 1195.6 | 3520.0 |
| 2 | Strata_P08_1gpu_ADIQ2_dflash2_fast | 12/12 | 3/3 | 3/3 | 3/3 | 3/3 | 12/12 | 149.27 | 1227.7 | 3517.3 |
| 3 | Strata_P06_1gpu_GSQIQ2S_dflash2_fast | 11/12 | 2/3 | 3/3 | 3/3 | 3/3 | 12/12 | 127.81 | 1361.5 | 3971.1 |

## Latest run detail: Strata_P07_1gpu_ADIQ2_dflash2_exact

| Prompt | Category | Result | head_ok | TTFT ms | tok/s | Out tok | Prompt tok | Extracted | Notes |
|---|---|---|---|---:|---:|---:|---:|---|---|
| M1 | math_logic | PASS | yes | 894.5 | 149.22 | 152 | 123 | 668 |  |
| M2 | math_logic | PASS | yes | 319.6 | 181.14 | 82 | 94 | 105 |  |
| M3 | math_logic | PASS | yes | 404.6 | 160.91 | 394 | 226 | white,yellow,green,red,blue |  |
| C1 | coding | PASS | yes | 459.7 | 138.34 | 80 | 194 | (code block) |  |
| C2 | coding | PASS | yes | 411.8 | 194.19 | 103 | 212 | (code block) |  |
| C3 | coding | PASS | yes | 337.6 | 178.81 | 40 | 121 | (code block) |  |
| L1 | long_context | PASS | yes | 3513.8 | 91.05 | 102 | 10943 | 739184 |  |
| L2 | long_context | PASS | yes | 3461.4 | 140.11 | 8 | 11359 | 41.6 |  |
| L3 | long_context | PASS | yes | 3584.8 | 154 | 328 | 11828 | 12:55 |  |
| T1 | technical | PASS | yes | 338.9 | 183.05 | 227 | 108 | 192.168.10.32,192.168.10.47,14 |  |
| T2 | technical | PASS | yes | 319.6 | 87.58 | 44 | 89 | P0302 indicates a misfire in cylinder 2. |  |
| T3 | technical | PASS | yes | 301 | 146.11 | 118 | 123 | 9.90 |  |

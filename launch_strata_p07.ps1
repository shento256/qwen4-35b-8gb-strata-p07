<#
.SYNOPSIS
  Launch Strata_P07: Qwen4-35B-A3B (AtomicChat AD-IQ2) + DFlash-2 exact on one 8 GB RTX 30-series GPU.

.DESCRIPTION
  Reproduces the Strata_P07_1gpu_ADIQ2_dflash2_exact arm:
    12/12 PASS, 150.38 tok/s mean decode, 194.19 tok/s peak
    (12 deterministic prompts, temperature=0, seed=42)

  Engine: Strata v0.2.42 (https://github.com/Niko1221/Strata)
  Model:  AtomicChat Qwen4-35B-A3B AD-IQ2 (https://huggingface.co/AtomicChat/Qwen4-35B-A3B-GGUF)

  strata.exe --serve keeps the model loaded and speaks the engine's own line
  protocol on stdin/stdout (GEN / T / DONE). It does not open an HTTP port.
  The published shootout reached it through a small OpenAI-compatible shim on
  127.0.0.1:8091 that starts this same command as a child process.

  Edit the path variables below, then run:
    powershell -ExecutionPolicy Bypass -File .\launch_strata_p07.ps1
#>

# ======================= Edit these paths =======================
$StrataExe      = "C:\AI\strata-v0242\strata.exe"
$ModelDir       = "C:\AI\strata-v0242\models\ad-iq2"          # AD-IQ2 pack + trunk
$PleGguf        = "C:\AI\models\qwen4-35b-a3b\Qwen4-35B-A3B-UD-IQ2_XS-00002-of-00002.gguf"  # Engram/PLE shard 2
$DraftModel     = "C:\AI\strata-v0242\models\dflash2-q4_0-sel.pack"  # single-GPU DFlash-2 pack (Q4_0 selector)
$DraftVocab     = "C:\AI\strata-v0242\models\draft_vocab.bin"
$GpuIndex       = "0"   # the RTX 3070 Ti. Keep the model on this one GPU.
# ================================================================

$ErrorActionPreference = "Stop"

$Pack          = Join-Path $ModelDir "pack-trunk40"
$Trunk         = Join-Path $ModelDir "trunk40.gguf"
$ExpertProfile = Join-Path $ModelDir "expert-profile-40x256.bin"

$required = @(
    @{ Name = "strata.exe"; Path = $StrataExe },
    @{ Name = "pack-trunk40"; Path = $Pack },
    @{ Name = "trunk40.gguf"; Path = $Trunk },
    @{ Name = "expert profile"; Path = $ExpertProfile },
    @{ Name = "PLE GGUF"; Path = $PleGguf },
    @{ Name = "DFlash-2 draft pack"; Path = $DraftModel },
    @{ Name = "draft vocab"; Path = $DraftVocab }
)
$missing = @($required | Where-Object { -not (Test-Path -LiteralPath $_.Path) })
if ($missing.Count -gt 0) {
    Write-Host "Missing files. Fix the path variables at the top of this script:" -ForegroundColor Yellow
    foreach ($m in $missing) { Write-Host ("  {0}: {1}" -f $m.Name, $m.Path) }
    exit 1
}

# Clear any leftover Strata tuning flags, then set the exact P07 environment.
$clearKeys = @(
    "STRATA_RTX30_Q4", "STRATA_RTX30_Q4_EXACT", "STRATA_WDDM_VRAM_FLOOR",
    "STRATA_IQ_STAGE_TABLES", "STRATA_EXPERT_I8_KQUANTS", "STRATA_DF2_STAGE",
    "STRATA_DF2_KV_FUSE", "STRATA_DF2_ATTN_SPLIT", "STRATA_SPLIT_LINK_MIN"
)
foreach ($k in $clearKeys) { Remove-Item -Path ("Env:" + $k) -ErrorAction SilentlyContinue }

$env:CUDA_DEVICE_ORDER = "PCI_BUS_ID"
$env:STRATA_RTX30_Q4_EXACT = "1"
$env:STRATA_WDDM_VRAM_FLOOR = "0"

$strataArgs = @(
    "--serve",
    "--pack", $Pack,
    "--native", $Trunk,
    "--native-dense-gguf", $Trunk,
    "--ple-gguf", $PleGguf,
    "--ple-io", "direct",
    "--ple-row-cache", "1048576",
    "--expert-profile", $ExpertProfile,
    "--expert-cache", "auto",
    "--kv", "int8",
    "--max-context", "16384",
    "--prefill", "2048",
    "--conversation-cache-mib", "1024",
    "--gpu", $GpuIndex,
    "--draft", "dflash2",
    "--draft-model", $DraftModel,
    "--mtp-draft-vocab", $DraftVocab,
    "--spec", "4",
    "--vram-reserve-mib", "450"
)

Write-Host "Strata_P07  |  AD-IQ2 + DFlash-2 exact  |  GPU $GpuIndex" -ForegroundColor Cyan
Write-Host "STRATA_RTX30_Q4_EXACT=1  STRATA_WDDM_VRAM_FLOOR=0  CUDA_DEVICE_ORDER=PCI_BUS_ID"
Write-Host ($StrataExe + " " + ($strataArgs -join " "))
Write-Host "Protocol: GEN / T / DONE on stdin and stdout. Press Ctrl+C to stop." -ForegroundColor DarkGray

& $StrataExe @strataArgs
exit $LASTEXITCODE

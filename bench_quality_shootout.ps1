<#
.SYNOPSIS
  Deterministic Intelligence + Speed Shootout for Qwen4-35B-A3B finalists.

.DESCRIPTION
  Sends 12 objectively graded prompts (3 Math & Logic, 3 Coding & Debugging,
  3 Long-Context Recall @ ~10-12K tokens, 3 Technical/Practical) to any
  OpenAI-compatible /v1/chat/completions endpoint (fork/llama.cpp, Strata,
  PolyStrata) with temperature 0 and seed 42, streaming the response to measure
  TTFT, decode tok/s and output tokens. Grades with exact rules (no LLM judge),
  checks head_ok / anti-degeneration, and writes per-prompt CSV + JSONL plus a
  Markdown leaderboard.

  Long-context haystacks are generated deterministically inside this script
  (portable LCG, identical on Windows PowerShell 5.1 and PowerShell 7+), so the
  prompts JSON stays small.

  Compatible with Windows PowerShell 5.1 and PowerShell 7+.

.EXAMPLE
  .\bench_quality_shootout.ps1 -DryRun
  .\bench_quality_shootout.ps1 -BaseUrl http://127.0.0.1:8091 -Label "fork-gsq-iq2s"
#>
param(
    [string]$BaseUrl = "http://127.0.0.1:8091",
    [string]$Label = "unlabeled",
    [string]$Model = "default",
    [string]$PromptsPath = "",
    [string]$OutputDir = "",
    [int]$Seed = 42,
    [double]$Temperature = 0,
    [int]$MaxTokensOverride = 0,
    [int]$TimeoutSec = 900,
    [string]$ApiKey = "",
    [switch]$NoStream,
    [switch]$SaveHaystacks,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
$Inv = [System.Globalization.CultureInfo]::InvariantCulture
$ScriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ScriptDir)) { $ScriptDir = (Get-Location).Path }
if ([string]::IsNullOrWhiteSpace($PromptsPath)) { $PromptsPath = Join-Path $ScriptDir "bench_quality_prompts.json" }
if ([string]::IsNullOrWhiteSpace($OutputDir)) { $OutputDir = Join-Path $ScriptDir "shootout_results" }

# ============================================================================
# Helpers
# ============================================================================
function Get-Prop {
    param($Obj, [string]$Name, $Default = $null)
    if ($null -eq $Obj) { return $Default }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name) -and $null -ne $Obj[$Name]) { return $Obj[$Name] }
        return $Default
    }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -ne $p -and $null -ne $p.Value) { return $p.Value }
    return $Default
}

function Get-Sha256Hex {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))
    } finally { $sha.Dispose() }
    return (($bytes | ForEach-Object { $_.ToString("x2") }) -join "")
}

function Write-Utf8File {
    param([string]$Path, [string]$Text, [switch]$Append)
    $enc = New-Object System.Text.UTF8Encoding($false)
    if ($Append) { [System.IO.File]::AppendAllText($Path, $Text, $enc) }
    else { [System.IO.File]::WriteAllText($Path, $Text, $enc) }
}

function ConvertTo-CsvField {
    param($Value)
    if ($null -eq $Value) { return "" }
    $s = [string]$Value
    if ($s -match '[",\r\n]') { return '"' + ($s -replace '"', '""') + '"' }
    return $s
}

function ConvertTo-CsvLine {
    param([object[]]$Values)
    return (($Values | ForEach-Object { ConvertTo-CsvField $_ }) -join ",")
}

function Format-Num {
    param($Value, [int]$Decimals = 2)
    if ($null -eq $Value) { return "" }
    return ([double]$Value).ToString("F$Decimals", $Inv)
}

# ============================================================================
# Deterministic haystack generator (portable 32-bit LCG; no System.Random,
# whose algorithm differs between .NET Framework and .NET Core)
# ============================================================================
$script:LcgState = [uint64]1

function Reset-Lcg {
    param([int]$SeedValue, [string]$Salt)
    $h = Get-Sha256Hex ("$SeedValue|$Salt")
    $script:LcgState = [uint64][Convert]::ToUInt32($h.Substring(0, 8), 16)
    if ($script:LcgState -eq 0) { $script:LcgState = [uint64]1 }
}

function Get-LcgNext {
    param([int]$Modulo)
    $script:LcgState = (($script:LcgState * [uint64]1664525) + [uint64]1013904223) % [uint64]4294967296
    # high bits (low bits of an LCG have short periods)
    $hi = [uint64][math]::Floor([double]$script:LcgState / 65536.0)
    return [int]($hi % [uint64]$Modulo)
}

function Get-TokenEstimate {
    # Approximation of BPE token count for log-style ASCII text:
    # letter runs ~1 token per 4.5 chars, digit runs ~1 token per 2.5 digits, symbols 1 each.
    param([string]$Text)
    $t = 0.0
    foreach ($m in [regex]::Matches($Text, '[A-Za-z]+|\d+|[^\sA-Za-z\d]|\s+')) {
        $v = $m.Value
        if ($v -match '^[A-Za-z]+$') { $t += [math]::Max(1.0, [math]::Ceiling($v.Length / 4.5)) }
        elseif ($v -match '^\d+$') { $t += [math]::Ceiling($v.Length / 2.5) }
        elseif ($v -match '^\s+$') { if ($v.Contains("`n")) { $t += 1.0 } }
        else { $t += 1.0 }
    }
    return [int][math]::Round($t)
}

$script:HsNodes = @("edge-gw-01","edge-gw-02","ingest-a","ingest-b","cache-03","db-primary","db-replica","worker-07","worker-11","scheduler","metrics-agg","auth-svc")
$script:HsSubs  = @("thermal","network","storage","memory","scheduler","power","fan-ctrl","disk-io","rpc","tls")
$script:HsStats = @("OK","OK","OK","OK","INFO","NOTICE","WARN")
$script:HsMsgs  = @("heartbeat nominal","queue depth stable","checkpoint flushed","lease renewed","scrape completed","connection pool resized","cache warm","rotation complete","probe acknowledged","batch committed","backlog drained","session refreshed")

function New-HaystackLine {
    param([int]$Seq)
    $day = 1 + ($Seq % 27)
    $hh = Get-LcgNext 24
    $mm = Get-LcgNext 60
    $ss = Get-LcgNext 60
    $node = $script:HsNodes[(Get-LcgNext $script:HsNodes.Count)]
    $sub = $script:HsSubs[(Get-LcgNext $script:HsSubs.Count)]
    $st = $script:HsStats[(Get-LcgNext $script:HsStats.Count)]
    $msg = $script:HsMsgs[(Get-LcgNext $script:HsMsgs.Count)]
    $whole = 10 + (Get-LcgNext 80)
    $frac = Get-LcgNext 100
    $lat = 1 + (Get-LcgNext 400)
    return ("[2026-03-{0:D2} {1:D2}:{2:D2}:{3:D2}] seq={4:D5} node={5} subsystem={6} status={7} reading={8}.{9:D2} latency_ms={10} msg=`"{11}`"" -f $day, $hh, $mm, $ss, $Seq, $node, $sub, $st, $whole, $frac, $lat, $msg)
}

function New-Haystack {
    param($Spec, [string]$PromptId, [int]$SeedValue)
    Reset-Lcg -SeedValue $SeedValue -Salt $PromptId
    $target = [int](Get-Prop $Spec "target_tokens" 11000)
    $lines = New-Object System.Collections.Generic.List[string]
    $est = 0
    $seq = 1
    $lines.Add("===== BEGIN SYSTEM AUDIT LOG (deterministic synthetic corpus $PromptId) =====")
    while ($est -lt ($target - 120)) {
        $ln = New-HaystackLine -Seq $seq
        $lines.Add($ln)
        $est += (Get-TokenEstimate $ln) + 1
        $seq++
    }
    $fillerCount = $lines.Count
    $inserts = @()
    foreach ($n in @(Get-Prop $Spec "needles" @())) { $inserts += ,@([double]$n.depth, [string]$n.text) }
    foreach ($d in @(Get-Prop $Spec "decoys" @())) { $inserts += ,@([double]$d.depth, [string]$d.text) }
    $inserts = @($inserts | Sort-Object { [double]$_[0] } -Descending)
    foreach ($ins in $inserts) {
        $pos = [int][math]::Round([double]$ins[0] * ($fillerCount - 1))
        if ($pos -lt 1) { $pos = 1 }
        if ($pos -gt $lines.Count) { $pos = $lines.Count }
        $lines.Insert($pos, [string]$ins[1])
    }
    $lines.Add("===== END SYSTEM AUDIT LOG =====")
    $text = ($lines -join "`n")
    $needleInfo = @()
    foreach ($n in @(Get-Prop $Spec "needles" @())) {
        $idx = $text.IndexOf([string]$n.text)
        $depth = -1.0
        if ($idx -ge 0) { $depth = [math]::Round($idx / [double]$text.Length, 3) }
        $count = ([regex]::Matches($text, [regex]::Escape([string]$n.text))).Count
        $needleInfo += @{ text = [string]$n.text; depth = $depth; occurrences = $count }
    }
    return @{
        text = $text
        chars = $text.Length
        lines = $lines.Count
        est_tokens = (Get-TokenEstimate $text)
        sha256 = (Get-Sha256Hex $text)
        needles = $needleInfo
    }
}

function Build-UserContent {
    param($Prompt, [int]$SeedValue)
    $hs = Get-Prop $Prompt "haystack" $null
    if ($null -eq $hs) {
        return @{ content = [string]$Prompt.prompt; haystack = $null }
    }
    $h = New-Haystack -Spec $hs -PromptId ([string]$Prompt.id) -SeedValue $SeedValue
    $content = $h.text + "`n`n" + [string]$Prompt.question
    return @{ content = $content; haystack = $h }
}

# ============================================================================
# Grading
# ============================================================================
function Remove-ThinkBlocks {
    param([string]$Text)
    if ($null -eq $Text) { return "" }
    $t = [regex]::Replace($Text, '(?s)<think>.*?</think>', '')
    # unclosed think block => no final answer emitted
    $t = [regex]::Replace($t, '(?s)<think>.*$', '')
    return $t
}

function Get-LastCodeBlock {
    param([string]$Text)
    $ms = [regex]::Matches($Text, '(?s)```[^\n`]*\n(.*?)```')
    if ($ms.Count -gt 0) { return $ms[$ms.Count - 1].Groups[1].Value }
    $m = [regex]::Match($Text, '(?s)```[^\n`]*\n(.*)$')
    if ($m.Success) { return $m.Groups[1].Value }
    return $Text
}

function Get-FinalLine {
    param([string]$Text)
    $ms = [regex]::Matches($Text, '(?im)(?:^|[\s>*_`#-])\**\s*FINAL(?:\s+ANSWER)?\s*\**\s*:\s*\**\s*(.+?)\s*$')
    if ($ms.Count -gt 0) { return @{ found = $true; line = $ms[$ms.Count - 1].Groups[1].Value } }
    $lines = @($Text -split "\r?\n" | Where-Object { $_.Trim().Length -gt 0 })
    if ($lines.Count -gt 0) { return @{ found = $false; line = $lines[$lines.Count - 1].Trim() } }
    return @{ found = $false; line = "" }
}

function Get-NormalizedNumber {
    param([string]$Line)
    $s = $Line -replace '(?<=\d),(?=\d{3}\b)', ''
    $ms = [regex]::Matches($s, '-?\d+(?:\.\d+)?')
    if ($ms.Count -eq 0) { return $null }
    return $ms[0].Value
}

function Invoke-Grade {
    param($Prompt, [string]$RawText)
    $g = $Prompt.grade
    $reasons = New-Object System.Collections.Generic.List[string]
    $text = Remove-ThinkBlocks $RawText
    $graded = ""
    $extracted = ""
    $mode = [string]$g.mode

    if ([string]::IsNullOrWhiteSpace($text)) {
        $reasons.Add("empty_answer")
        return @{ pass = $false; reasons = ($reasons -join ";"); graded_text = ""; extracted = "" }
    }

    if ($mode -eq "code_block") {
        $graded = Get-LastCodeBlock $text
        $extracted = "(code block)"
        foreach ($r in @(Get-Prop $g "required" @())) {
            if (-not [regex]::IsMatch($graded, [string]$r.pattern)) { $reasons.Add("missing_" + [string]$r.name) }
        }
        foreach ($f in @(Get-Prop $g "forbidden" @())) {
            if ([regex]::IsMatch($graded, [string]$f.pattern)) { $reasons.Add("forbidden_" + [string]$f.name) }
        }
    } else {
        $fl = Get-FinalLine $text
        $graded = [string]$fl.line
        $ex = [string](Get-Prop $g "extract" "text")
        switch ($ex) {
            "number" {
                $n = Get-NormalizedNumber $graded
                if ($null -eq $n) { $reasons.Add("no_number_in_answer"); $extracted = "" }
                else {
                    $extracted = $n
                    $exp = [string]$g.expected
                    $tol = Get-Prop $g "numeric_tolerance" $null
                    $ok = $false
                    if ($null -ne $tol) {
                        $ok = ([math]::Abs([double]::Parse($n, $Inv) - [double]::Parse($exp, $Inv)) -le [double]$tol)
                    } else {
                        $ok = ([math]::Abs([double]::Parse($n, $Inv) - [double]::Parse($exp, $Inv)) -lt 0.0000001)
                    }
                    if (-not $ok) { $reasons.Add("expected_" + $exp + "_got_" + $n) }
                }
            }
            "time" {
                $m = [regex]::Match($graded, '\b(\d{1,2}):(\d{2})\b')
                if (-not $m.Success) { $reasons.Add("no_time_in_answer") }
                else {
                    $extracted = ("{0:D2}:{1}" -f [int]$m.Groups[1].Value, $m.Groups[2].Value)
                    if ($extracted -ne [string]$g.expected) { $reasons.Add("expected_" + [string]$g.expected + "_got_" + $extracted) }
                }
            }
            "colors" {
                $cols = @([regex]::Matches($graded.ToLowerInvariant(), '\b(red|blue|green|yellow|white)\b') | ForEach-Object { $_.Value })
                $extracted = ($cols -join ",")
                if ($extracted -ne [string]$g.expected) { $reasons.Add("expected_" + [string]$g.expected + "_got_" + $extracted) }
            }
            "subnet" {
                $ips = @([regex]::Matches($graded, '\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b') | ForEach-Object { $_.Value })
                $rest = [regex]::Replace($graded, '\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b', ' ')
                $nums = @([regex]::Matches($rest, '\b\d+\b') | ForEach-Object { $_.Value })
                $hosts = ""
                if ($nums.Count -gt 0) { $hosts = $nums[$nums.Count - 1] }
                $n1 = ""; $n2 = ""
                if ($ips.Count -gt 0) { $n1 = $ips[0] }
                if ($ips.Count -gt 1) { $n2 = $ips[1] }
                $extracted = "$n1,$n2,$hosts"
                if ($extracted -ne [string]$g.expected) { $reasons.Add("expected_" + [string]$g.expected + "_got_" + $extracted) }
            }
            default {
                $extracted = $graded
                $opts = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
                foreach ($r in @(Get-Prop $g "required" @())) {
                    if (-not [regex]::IsMatch($graded, [string]$r.pattern, $opts)) { $reasons.Add("missing_" + [string]$r.name) }
                }
                foreach ($f in @(Get-Prop $g "forbidden" @())) {
                    if ([regex]::IsMatch($graded, [string]$f.pattern, $opts)) { $reasons.Add("forbidden_" + [string]$f.name) }
                }
            }
        }
    }

    return @{
        pass = ($reasons.Count -eq 0)
        reasons = ($reasons -join ";")
        graded_text = $graded
        extracted = $extracted
    }
}

function Test-HeadOk {
    param([string]$Text, [string]$Kind = "prose", [string]$FinishReason = "")
    $reasons = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return @{ ok = $false; reason = "empty_output" }
    }
    $trimmed = $Text.Trim()
    $bad = ([regex]::Matches($trimmed, [string][char]0xFFFD)).Count
    if ($bad -ge 3) { $reasons.Add("utf8_garble($bad)") }
    if ($trimmed -match '(.{16,60})\1{4,}') { $reasons.Add("repetition_loop") }
    $ls = @($trimmed -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -ge 8 })
    if ($ls.Count -ge 8) {
        $top = $ls | Group-Object | Sort-Object Count -Descending | Select-Object -First 1
        if ($top.Count -ge 6 -and ($top.Count / [double]$ls.Count) -gt 0.5) { $reasons.Add("repeated_lines($($top.Count))") }
    }
    $words = @([regex]::Split($trimmed.ToLowerInvariant(), '\W+') | Where-Object { $_.Length -gt 0 })
    if ($words.Count -ge 40) {
        $uniq = ($words | Select-Object -Unique).Count
        $ratio = $uniq / [double]$words.Count
        if ($ratio -lt 0.15) { $reasons.Add("low_vocab_ratio($([math]::Round($ratio, 3)))") }
    }
    if ($trimmed -match '(?s)<think>' -and $trimmed -notmatch '</think>') { $reasons.Add("unclosed_think") }
    if ($FinishReason -eq "length") { $reasons.Add("truncated_max_tokens") }
    if ($Kind -eq "code" -and $trimmed -notmatch '(```|def |SELECT|__global__|WHERE)') { $reasons.Add("missing_code_tokens") }
    $reason = "ok"
    if ($reasons.Count -gt 0) { $reason = ($reasons -join ";") }
    return @{ ok = ($reasons.Count -eq 0); reason = $reason }
}

# ============================================================================
# HTTP streaming request
# ============================================================================
function Get-Endpoint {
    param([string]$Base)
    $b = $Base.TrimEnd('/')
    if ($b -match '/chat/completions$') { return $b }
    if ($b -match '/v1$') { return "$b/chat/completions" }
    return "$b/v1/chat/completions"
}

function Invoke-ChatStream {
    param(
        [string]$Endpoint,
        [string]$ModelName,
        [string]$System,
        [string]$User,
        [int]$MaxTokens,
        [int]$SeedValue,
        [double]$Temp,
        [int]$Timeout,
        [string]$Key,
        [bool]$Stream
    )
    $payload = @{
        model       = $ModelName
        messages    = @(
            @{ role = "system"; content = $System },
            @{ role = "user";   content = $User }
        )
        max_tokens  = $MaxTokens
        temperature = $Temp
        seed        = $SeedValue
        stream      = $Stream
    }
    if ($Stream) { $payload["stream_options"] = @{ include_usage = $true } }
    $json = $payload | ConvertTo-Json -Depth 8 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)

    $req = [System.Net.HttpWebRequest]::Create($Endpoint)
    $req.Method = "POST"
    $req.ContentType = "application/json; charset=utf-8"
    if ($Stream) { $req.Accept = "text/event-stream" } else { $req.Accept = "application/json" }
    $req.Timeout = $Timeout * 1000
    $req.ReadWriteTimeout = $Timeout * 1000
    $req.ContentLength = $bytes.Length
    if (-not [string]::IsNullOrWhiteSpace($Key)) { $req.Headers.Add("Authorization", "Bearer $Key") }
    try { $req.ServicePoint.Expect100Continue = $false } catch { }

    $sb = New-Object System.Text.StringBuilder
    $sbR = New-Object System.Text.StringBuilder
    $ttft = -1.0
    $firstMs = -1.0
    $chunks = 0
    $serverTps = -1.0
    $usageCompletion = -1
    $usagePrompt = -1
    $finish = ""

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $rs = $req.GetRequestStream()
    $rs.Write($bytes, 0, $bytes.Length)
    $rs.Close()
    $resp = $req.GetResponse()
    $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
    try {
        if (-not $Stream) {
            $all = $reader.ReadToEnd()
            $sw.Stop()
            $obj = $all | ConvertFrom-Json
            $ch = @(Get-Prop $obj "choices" @())
            if ($ch.Count -gt 0) {
                $msg = Get-Prop $ch[0] "message" $null
                [void]$sb.Append([string](Get-Prop $msg "content" ""))
                [void]$sbR.Append([string](Get-Prop $msg "reasoning_content" ""))
                $finish = [string](Get-Prop $ch[0] "finish_reason" "")
            }
            $u = Get-Prop $obj "usage" $null
            $usageCompletion = [int](Get-Prop $u "completion_tokens" -1)
            $usagePrompt = [int](Get-Prop $u "prompt_tokens" -1)
            $tm = Get-Prop $obj "timings" $null
            if ($null -eq $tm) { $tm = Get-Prop $obj "x_strata_timings" $null }
            $serverTps = [double](Get-Prop $tm "predicted_per_second" -1.0)
            $ttft = [double](Get-Prop $tm "prompt_ms" -1.0)
        } else {
            while ($null -ne ($line = $reader.ReadLine())) {
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                if (-not $line.StartsWith("data:")) { continue }
                $data = $line.Substring(5).Trim()
                if ($data -eq "[DONE]") { break }
                try { $obj = $data | ConvertFrom-Json } catch { continue }
                $ch = Get-Prop $obj "choices" $null
                if ($null -ne $ch) {
                    $chArr = @($ch)
                    if ($chArr.Count -gt 0) {
                        $delta = Get-Prop $chArr[0] "delta" $null
                        $c = [string](Get-Prop $delta "content" "")
                        $rr = [string](Get-Prop $delta "reasoning_content" "")
                        if ($c.Length -gt 0 -or $rr.Length -gt 0) {
                            if ($ttft -lt 0) { $ttft = $sw.Elapsed.TotalMilliseconds; $firstMs = $sw.Elapsed.TotalMilliseconds }
                            $chunks++
                            if ($c.Length -gt 0) { [void]$sb.Append($c) }
                            if ($rr.Length -gt 0) { [void]$sbR.Append($rr) }
                        }
                        $fr = Get-Prop $chArr[0] "finish_reason" $null
                        if ($null -ne $fr -and [string]$fr -ne "") { $finish = [string]$fr }
                    }
                }
                $u = Get-Prop $obj "usage" $null
                if ($null -ne $u) {
                    $ct = [int](Get-Prop $u "completion_tokens" -1)
                    if ($ct -gt 0) { $usageCompletion = $ct }
                    $pt = [int](Get-Prop $u "prompt_tokens" -1)
                    if ($pt -gt 0) { $usagePrompt = $pt }
                }
                $tm = Get-Prop $obj "timings" $null
                if ($null -eq $tm) { $tm = Get-Prop $obj "x_strata_timings" $null }
                if ($null -ne $tm) {
                    $pps = [double](Get-Prop $tm "predicted_per_second" -1.0)
                    if ($pps -gt 0) { $serverTps = $pps }
                }
            }
        }
    } finally {
        $reader.Close()
        $resp.Close()
    }
    $sw.Stop()
    $totalMs = $sw.Elapsed.TotalMilliseconds

    $content = $sb.ToString()
    $reasoning = $sbR.ToString()
    $full = $content
    if ($reasoning.Length -gt 0) {
        if ($content.Length -gt 0) { $full = "<think>" + $reasoning + "</think>" + $content }
        else { $full = $reasoning }
    }

    $outTok = $usageCompletion
    $tokSrc = "usage"
    if ($outTok -le 0) { $outTok = $chunks; $tokSrc = "stream_chunks" }

    $tps = -1.0
    $tpsSrc = ""
    if ($serverTps -gt 0) { $tps = $serverTps; $tpsSrc = "server_timings" }
    elseif ($outTok -gt 1 -and $firstMs -gt 0 -and $totalMs -gt $firstMs) {
        $tps = ($outTok - 1) / (($totalMs - $firstMs) / 1000.0); $tpsSrc = "client_stream"
    } elseif ($outTok -gt 0 -and $totalMs -gt 0) {
        $tps = $outTok / ($totalMs / 1000.0); $tpsSrc = "client_total"
    }

    return @{
        text = $full
        ttft_ms = [math]::Round($ttft, 1)
        total_ms = [math]::Round($totalMs, 1)
        output_tokens = $outTok
        token_source = $tokSrc
        prompt_tokens = $usagePrompt
        decode_tps = [math]::Round($tps, 2)
        tps_source = $tpsSrc
        finish_reason = $finish
    }
}

# ============================================================================
# Load + validate suite
# ============================================================================
if (-not (Test-Path -LiteralPath $PromptsPath)) { throw "Prompts file not found: $PromptsPath" }
$suite = [System.IO.File]::ReadAllText($PromptsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$prompts = @(Get-Prop $suite "prompts" @())

function Test-Suite {
    $errors = New-Object System.Collections.Generic.List[string]
    $report = New-Object System.Collections.Generic.List[string]
    if ($prompts.Count -ne 12) { $errors.Add("expected 12 prompts, found $($prompts.Count)") }
    foreach ($cat in @("math_logic","coding","long_context","technical")) {
        $n = @($prompts | Where-Object { $_.category -eq $cat }).Count
        if ($n -ne 3) { $errors.Add("category $cat has $n prompts (expected 3)") }
    }
    $ids = @{}
    foreach ($p in $prompts) {
        $id = [string]$p.id
        if ($ids.ContainsKey($id)) { $errors.Add("duplicate id $id") }
        $ids[$id] = $true
        $g = $p.grade
        if ($null -eq $g) { $errors.Add("$id missing grade"); continue }
        foreach ($rx in (@(Get-Prop $g "required" @()) + @(Get-Prop $g "forbidden" @()))) {
            try { [void][regex]::new([string]$rx.pattern) } catch { $errors.Add("$id regex '$($rx.name)' invalid: $($_.Exception.Message)") }
        }
        $info = ""
        if ($null -ne (Get-Prop $p "haystack" $null)) {
            $a = Build-UserContent -Prompt $p -SeedValue $Seed
            $b = Build-UserContent -Prompt $p -SeedValue $Seed
            if ($a.haystack.sha256 -ne $b.haystack.sha256) { $errors.Add("$id haystack not deterministic") }
            $et = [int]$a.haystack.est_tokens
            if ($et -lt 10000 -or $et -gt 12500) { $errors.Add("$id haystack est tokens $et outside ~10-12K") }
            foreach ($ni in $a.haystack.needles) {
                if ($ni.occurrences -ne 1) { $errors.Add("$id needle occurrences=$($ni.occurrences): $($ni.text)") }
            }
            $depths = (($a.haystack.needles | ForEach-Object { "$($_.depth)" }) -join "/")
            $info = " haystack: chars=$($a.haystack.chars) lines=$($a.haystack.lines) est_tokens=$et sha256=$($a.haystack.sha256.Substring(0,12)) needle_depth=$depths"
            if ($SaveHaystacks) {
                if (-not (Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }
                Write-Utf8File -Path (Join-Path $OutputDir "haystack_$id.txt") -Text $a.content
            }
        } elseif ([string]::IsNullOrWhiteSpace([string]$p.prompt)) {
            $errors.Add("$id has no prompt text")
        }
        $np = 0; $nf = 0
        foreach ($s in @(Get-Prop $g "selftest_pass" @())) {
            $res = Invoke-Grade -Prompt $p -RawText ([string]$s)
            $np++
            if (-not $res.pass) { $errors.Add("$id selftest_pass sample FAILED grading ($($res.reasons)): " + (([string]$s) -replace "\s+", " ")) }
        }
        foreach ($s in @(Get-Prop $g "selftest_fail" @())) {
            $res = Invoke-Grade -Prompt $p -RawText ([string]$s)
            $nf++
            if ($res.pass) { $errors.Add("$id selftest_fail sample PASSED grading: " + (([string]$s) -replace "\s+", " ")) }
        }
        if ($np -lt 1 -or $nf -lt 1) { $errors.Add("$id needs selftest_pass and selftest_fail samples") }
        $report.Add(("  {0,-3} {1,-13} {2,-45} selftest +{3}/-{4}{5}" -f $id, $p.category, $p.title, $np, $nf, $info))
    }
    return @{ errors = $errors; report = $report }
}

$validation = Test-Suite
Write-Host "Shootout suite validation: $($prompts.Count) prompts from $PromptsPath"
foreach ($l in $validation.report) { Write-Host $l }
if ($validation.errors.Count -gt 0) {
    Write-Host "VALIDATION FAILED ($($validation.errors.Count) errors):" -ForegroundColor Red
    foreach ($e in $validation.errors) { Write-Host "  - $e" -ForegroundColor Red }
    exit 2
}
Write-Host "Validation OK: 12 prompts (3 per category), regexes compile, haystacks deterministic, grading self-tests pass." -ForegroundColor Green

if ($DryRun) {
    Write-Host "DryRun complete (no server contacted)."
    exit 0
}

# ============================================================================
# Run shootout
# ============================================================================
if (-not (Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }
$endpoint = Get-Endpoint $BaseUrl
$safeLabel = ($Label -replace '[^A-Za-z0-9_.-]', '_')
$stamp = (Get-Date).ToString("yyyyMMdd-HHmmss")
$csvPath = Join-Path $OutputDir "shootout_prompts.csv"
$jsonlPath = Join-Path $OutputDir "shootout_prompts.jsonl"
$summaryCsv = Join-Path $OutputDir "shootout_summary.csv"
$summaryJsonl = Join-Path $OutputDir "shootout_summary.jsonl"
$leaderboard = Join-Path $OutputDir "shootout_leaderboard.md"
$respDir = Join-Path $OutputDir ("responses_" + $safeLabel + "_" + $stamp)
New-Item -ItemType Directory -Path $respDir -Force | Out-Null

$promptHeader = "timestamp,label,prompt_id,category,pass,head_ok,head_issue,ttft_ms,decode_tps,tps_source,output_tokens,prompt_tokens,total_ms,finish_reason,extracted,grade_reasons,error"
$summaryHeader = "timestamp,label,base_url,score,max_score,math_logic,coding,long_context,technical,head_ok_count,mean_decode_tps,mean_ttft_ms,mean_ttft_longctx_ms,total_output_tokens,wall_s"
if (-not (Test-Path $csvPath)) { Write-Utf8File -Path $csvPath -Text ($promptHeader + "`n") }
if (-not (Test-Path $summaryCsv)) { Write-Utf8File -Path $summaryCsv -Text ($summaryHeader + "`n") }

$rows = New-Object System.Collections.Generic.List[object]
$wall = [System.Diagnostics.Stopwatch]::StartNew()
Write-Host ""
Write-Host "Running shootout '$Label' against $endpoint (temperature=$Temperature seed=$Seed)"

foreach ($p in $prompts) {
    $id = [string]$p.id
    $built = Build-UserContent -Prompt $p -SeedValue $Seed
    $mt = [int](Get-Prop $p "max_tokens" 1536)
    if ($MaxTokensOverride -gt 0) { $mt = $MaxTokensOverride }
    $err = ""
    $res = $null
    try {
        $res = Invoke-ChatStream -Endpoint $endpoint -ModelName $Model -System ([string]$p.system) -User ([string]$built.content) -MaxTokens $mt -SeedValue $Seed -Temp $Temperature -Timeout $TimeoutSec -Key $ApiKey -Stream (-not $NoStream)
    } catch {
        $err = $_.Exception.Message
        if ($_.Exception.InnerException) { $err += " | " + $_.Exception.InnerException.Message }
    }

    if ($null -eq $res) {
        $row = [ordered]@{
            timestamp = (Get-Date).ToString("s"); label = $Label; prompt_id = $id; category = [string]$p.category
            pass = $false; head_ok = $false; head_issue = "request_error"; ttft_ms = -1; decode_tps = -1; tps_source = ""
            output_tokens = 0; prompt_tokens = -1; total_ms = -1; finish_reason = ""; extracted = ""; grade_reasons = "request_error"; error = $err
        }
    } else {
        Write-Utf8File -Path (Join-Path $respDir "$id.txt") -Text $res.text
        $grade = Invoke-Grade -Prompt $p -RawText $res.text
        $head = Test-HeadOk -Text $res.text -Kind ([string](Get-Prop $p "kind" "prose")) -FinishReason ([string]$res.finish_reason)
        $row = [ordered]@{
            timestamp = (Get-Date).ToString("s"); label = $Label; prompt_id = $id; category = [string]$p.category
            pass = [bool]$grade.pass; head_ok = [bool]$head.ok; head_issue = [string]$head.reason
            ttft_ms = $res.ttft_ms; decode_tps = $res.decode_tps; tps_source = $res.tps_source
            output_tokens = $res.output_tokens; prompt_tokens = $res.prompt_tokens; total_ms = $res.total_ms
            finish_reason = $res.finish_reason; extracted = [string]$grade.extracted; grade_reasons = [string]$grade.reasons; error = ""
        }
        if ($null -ne $built.haystack) { $row["haystack_sha256"] = $built.haystack.sha256; $row["haystack_est_tokens"] = $built.haystack.est_tokens }
    }
    $rows.Add($row)
    $verdict = "FAIL"; if ($row.pass) { $verdict = "PASS" }
    $hk = "head_ok"; if (-not $row.head_ok) { $hk = "HEAD_BAD:" + $row.head_issue }
    Write-Host ("  {0,-3} {1,-13} {2}  ttft={3}ms  tps={4}  out={5}  {6}  {7} {8}" -f $id, $row.category, $verdict, $row.ttft_ms, $row.decode_tps, $row.output_tokens, $hk, $row.grade_reasons, $row.error)

    Write-Utf8File -Path $csvPath -Append -Text ((ConvertTo-CsvLine @($row.timestamp, $row.label, $row.prompt_id, $row.category, $row.pass, $row.head_ok, $row.head_issue, $row.ttft_ms, $row.decode_tps, $row.tps_source, $row.output_tokens, $row.prompt_tokens, $row.total_ms, $row.finish_reason, $row.extracted, $row.grade_reasons, $row.error)) + "`n")
    Write-Utf8File -Path $jsonlPath -Append -Text (([pscustomobject]$row | ConvertTo-Json -Depth 5 -Compress) + "`n")
}
$wall.Stop()

function Get-CatScore {
    param([string]$Cat)
    return @($rows | Where-Object { $_.category -eq $Cat -and $_.pass }).Count
}
$score = @($rows | Where-Object { $_.pass }).Count
$headOk = @($rows | Where-Object { $_.head_ok }).Count
$tpsVals = @($rows | Where-Object { [double]$_.decode_tps -gt 0 } | ForEach-Object { [double]$_.decode_tps })
$ttftVals = @($rows | Where-Object { [double]$_.ttft_ms -gt 0 } | ForEach-Object { [double]$_.ttft_ms })
$ttftLong = @($rows | Where-Object { $_.category -eq "long_context" -and [double]$_.ttft_ms -gt 0 } | ForEach-Object { [double]$_.ttft_ms })
$meanTps = -1.0; if ($tpsVals.Count -gt 0) { $meanTps = ($tpsVals | Measure-Object -Average).Average }
$meanTtft = -1.0; if ($ttftVals.Count -gt 0) { $meanTtft = ($ttftVals | Measure-Object -Average).Average }
$meanTtftLong = -1.0; if ($ttftLong.Count -gt 0) { $meanTtftLong = ($ttftLong | Measure-Object -Average).Average }
$totOut = ($rows | ForEach-Object { [int]$_.output_tokens } | Measure-Object -Sum).Sum

$summary = [ordered]@{
    timestamp = (Get-Date).ToString("s"); label = $Label; base_url = $BaseUrl
    score = $score; max_score = $prompts.Count
    math_logic = (Get-CatScore "math_logic"); coding = (Get-CatScore "coding")
    long_context = (Get-CatScore "long_context"); technical = (Get-CatScore "technical")
    head_ok_count = $headOk
    mean_decode_tps = [math]::Round($meanTps, 2); mean_ttft_ms = [math]::Round($meanTtft, 1); mean_ttft_longctx_ms = [math]::Round($meanTtftLong, 1)
    total_output_tokens = $totOut; wall_s = [math]::Round($wall.Elapsed.TotalSeconds, 1)
    temperature = $Temperature; seed = $Seed
}
Write-Utf8File -Path $summaryCsv -Append -Text ((ConvertTo-CsvLine @($summary.timestamp, $summary.label, $summary.base_url, $summary.score, $summary.max_score, $summary.math_logic, $summary.coding, $summary.long_context, $summary.technical, $summary.head_ok_count, $summary.mean_decode_tps, $summary.mean_ttft_ms, $summary.mean_ttft_longctx_ms, $summary.total_output_tokens, $summary.wall_s)) + "`n")
Write-Utf8File -Path $summaryJsonl -Append -Text (([pscustomobject]$summary | ConvertTo-Json -Depth 5 -Compress) + "`n")

# Leaderboard: latest summary per label, sorted by score desc, then mean tok/s desc
$all = @()
if (Test-Path $summaryJsonl) {
    foreach ($l in [System.IO.File]::ReadAllLines($summaryJsonl)) {
        if ([string]::IsNullOrWhiteSpace($l)) { continue }
        try { $all += ($l | ConvertFrom-Json) } catch { }
    }
}
$latest = @{}
foreach ($s in $all) { $latest[[string]$s.label] = $s }
$sorted = @($latest.Values | Sort-Object @{ Expression = { [int]$_.score }; Descending = $true }, @{ Expression = { [double]$_.mean_decode_tps }; Descending = $true })

$md = New-Object System.Collections.Generic.List[string]
$md.Add("# Qwen4 Intelligence + Speed Shootout Leaderboard")
$md.Add("")
$md.Add("Updated: " + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + " (local) | 12 deterministic prompts, temperature=$Temperature, seed=$Seed")
$md.Add("")
$md.Add("| Rank | Label | Score | Math | Coding | Long-ctx | Technical | head_ok | Mean tok/s | Mean TTFT ms | Long-ctx TTFT ms |")
$md.Add("|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
$rank = 1
foreach ($s in $sorted) {
    $md.Add("| $rank | $($s.label) | $($s.score)/$($s.max_score) | $($s.math_logic)/3 | $($s.coding)/3 | $($s.long_context)/3 | $($s.technical)/3 | $($s.head_ok_count)/12 | $(Format-Num $s.mean_decode_tps 2) | $(Format-Num $s.mean_ttft_ms 1) | $(Format-Num $s.mean_ttft_longctx_ms 1) |")
    $rank++
}
$md.Add("")
$md.Add("## Latest run detail: $Label")
$md.Add("")
$md.Add("| Prompt | Category | Result | head_ok | TTFT ms | tok/s | Out tok | Prompt tok | Extracted | Notes |")
$md.Add("|---|---|---|---|---:|---:|---:|---:|---|---|")
foreach ($rw in $rows) {
    $v = "FAIL"; if ($rw.pass) { $v = "PASS" }
    $h = "yes"; if (-not $rw.head_ok) { $h = "no (" + $rw.head_issue + ")" }
    $note = [string]$rw.grade_reasons
    if ($rw.error) { $note = "$note $($rw.error)" }
    $note = $note -replace '\|', '/'
    $md.Add("| $($rw.prompt_id) | $($rw.category) | $v | $h | $($rw.ttft_ms) | $($rw.decode_tps) | $($rw.output_tokens) | $($rw.prompt_tokens) | $(([string]$rw.extracted) -replace '\|', '/') | $note |")
}
Write-Utf8File -Path $leaderboard -Text (($md -join "`n") + "`n")

Write-Host ""
Write-Host ("SUMMARY {0}: score {1}/{2} | math {3}/3 code {4}/3 longctx {5}/3 tech {6}/3 | head_ok {7}/12 | mean tok/s {8} | mean TTFT {9} ms" -f $Label, $score, $prompts.Count, $summary.math_logic, $summary.coding, $summary.long_context, $summary.technical, $headOk, $summary.mean_decode_tps, $summary.mean_ttft_ms)
Write-Host "CSV:         $csvPath"
Write-Host "JSONL:       $jsonlPath"
Write-Host "Summary:     $summaryCsv"
Write-Host "Leaderboard: $leaderboard"
Write-Host "Responses:   $respDir"
exit 0

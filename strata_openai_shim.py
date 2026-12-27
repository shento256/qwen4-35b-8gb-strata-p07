"""OpenAI-compatible HTTP shim for strata.exe --serve.

strata.exe --serve speaks a line protocol on stdin/stdout and does not open an
HTTP port. This shim starts that process and exposes POST /v1/chat/completions
on 127.0.0.1:8091.

P07 is: python strata_openai_shim.py --quant AD-IQ2 --mode exact
"""
import argparse, json, os, subprocess, sys, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

# Generic placeholders. Override with flags or STRATA_* environment variables.
DEFAULT_STRATA_ROOT = os.environ.get("STRATA_ROOT", r"C:\AI\strata-v0242")
DEFAULT_TOOLS = os.environ.get("STRATA_TOOLS", os.path.join(DEFAULT_STRATA_ROOT, "tools"))
DEFAULT_EXE = os.environ.get("STRATA_EXE", os.path.join(DEFAULT_STRATA_ROOT, "strata.exe"))
DEFAULT_PLE = os.environ.get(
    "STRATA_PLE_GGUF",
    r"C:\AI\models\qwen4-35b-a3b\Qwen4-35B-A3B-UD-IQ2_XS-00002-of-00002.gguf",
)
DEFAULT_DRAFT_VOCAB = os.environ.get(
    "STRATA_DRAFT_VOCAB", os.path.join(DEFAULT_STRATA_ROOT, "models", "draft_vocab.bin")
)
DEFAULT_DRAFT_MODEL = os.environ.get(
    "STRATA_DRAFT_MODEL", os.path.join(DEFAULT_STRATA_ROOT, "models", "dflash2-q4_0-sel.pack")
)

def default_models(strata_root):
    models_root = os.path.join(strata_root, "models")
    return {
        "UD-IQ2_XS": os.path.join(models_root, "ud-iq2_xs"),
        "GSQ-RCO-IQ2_S": os.path.join(models_root, "gsq-iq2_s"),
        "AD-IQ2": os.path.join(models_root, "ad-iq2"),
    }

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--quant", required=True, choices=["UD-IQ2_XS", "GSQ-RCO-IQ2_S", "AD-IQ2"])
    ap.add_argument("--mode", required=True, choices=["exact", "fast"])
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8091)
    ap.add_argument("--vram-reserve-mib", type=int, default=450)
    ap.add_argument("--strata-root", default=DEFAULT_STRATA_ROOT, help="Folder that contains strata.exe and models/")
    ap.add_argument("--strata-exe", default=None, help="Path to strata.exe (default: <strata-root>/strata.exe)")
    ap.add_argument("--tools-dir", default=None, help="Folder that contains strata_tokenizer.py (default: <strata-root>/tools)")
    ap.add_argument("--model-dir", default=None, help="Override the quant folder (pack-trunk40, trunk40.gguf, expert profile)")
    ap.add_argument("--ple-gguf", default=DEFAULT_PLE, help="Engram/PLE shard used as --ple-gguf")
    ap.add_argument("--draft-model", default=None, help="DFlash-2 draft pack (default: <strata-root>/models/dflash2-q4_0-sel.pack)")
    ap.add_argument("--draft-vocab", default=None, help="DFlash-2 draft vocab (default: <strata-root>/models/draft_vocab.bin)")
    args = ap.parse_args()

    strata_root = args.strata_root
    exe = args.strata_exe or os.environ.get("STRATA_EXE") or os.path.join(strata_root, "strata.exe")
    tools_dir = args.tools_dir or os.environ.get("STRATA_TOOLS") or os.path.join(strata_root, "tools")
    ple_gguf = args.ple_gguf
    draft_model = args.draft_model or os.environ.get("STRATA_DRAFT_MODEL") or os.path.join(strata_root, "models", "dflash2-q4_0-sel.pack")
    draft_vocab = args.draft_vocab or os.environ.get("STRATA_DRAFT_VOCAB") or os.path.join(strata_root, "models", "draft_vocab.bin")
    models = default_models(strata_root)
    work = args.model_dir or models[args.quant]

    sys.path.insert(0, tools_dir)
    import strata_tokenizer as st
    tok_dir = Path(work) / "pack-trunk40" / "tokenizer"
    tok = st.Tokenizer.from_gguf(os.path.join(work, "trunk40.gguf"))
    with open(tok_dir / "vocab.json", encoding="utf-8") as f:
        vocab = json.load(f)
    IM_START = vocab.get("<|im_start|>", 248045)
    IM_END   = vocab.get("<|im_end|>", 248046)
    THINK_OPEN  = vocab.get("<think>", None)
    THINK_CLOSE = vocab.get("</think>", None)
    NL = tok.encode("\n")

    def encode_messages(messages):
        ids = []
        has_sys = any(m.get("role") == "system" for m in messages)
        if not has_sys:
            ids += [IM_START] + tok.encode("system\nReasoning effort is set to off.") + [IM_END] + NL
        for m in messages:
            role = m.get("role", "user")
            content = m.get("content", "")
            if role == "system":
                content = (content + "\nReasoning effort is set to off.").strip()
            ids += [IM_START] + tok.encode(role + "\n" + content) + [IM_END] + NL
        ids += [IM_START] + tok.encode("assistant\n")
        if THINK_OPEN is not None and THINK_CLOSE is not None:
            ids += [THINK_OPEN, THINK_CLOSE]
        else:
            ids += tok.encode("<think></think>")
        return ids

    cmd = [
        exe, "--serve",
        "--pack", os.path.join(work, "pack-trunk40"),
        "--native", os.path.join(work, "trunk40.gguf"),
        "--native-dense-gguf", os.path.join(work, "trunk40.gguf"),
        "--ple-gguf", ple_gguf, "--ple-io", "direct", "--ple-row-cache", "1048576",
        "--expert-profile", os.path.join(work, "expert-profile-40x256.bin"),
        "--expert-cache", "auto", "--kv", "int8", "--max-context", "16384", "--prefill", "2048",
        "--conversation-cache-mib", "1024",
        "--gpu", "0",
        "--draft", "dflash2", "--draft-model", draft_model, "--mtp-draft-vocab", draft_vocab, "--spec", "4",
        "--vram-reserve-mib", str(args.vram_reserve_mib),
    ]
    env = os.environ.copy()
    for k in ["STRATA_RTX30_Q4", "STRATA_RTX30_Q4_EXACT", "STRATA_WDDM_VRAM_FLOOR"]:
        env.pop(k, None)
    env["CUDA_DEVICE_ORDER"] = "PCI_BUS_ID"
    env["STRATA_WDDM_VRAM_FLOOR"] = "0"
    if args.mode == "exact":
        env["STRATA_RTX30_Q4_EXACT"] = "1"
    else:
        env["STRATA_RTX30_Q4"] = "1"

    print(f"Launching strata ({args.quant} {args.mode}) on port {args.port}...", flush=True)
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env, bufsize=1)
    stderr_lines = []
    def drain_err():
        for line in proc.stderr:
            stderr_lines.append(line.rstrip())
    threading.Thread(target=drain_err, daemon=True).start()

    t0 = time.time()
    ready = False
    while time.time() - t0 < 180:
        line = proc.stdout.readline()
        if not line:
            break
        if line.strip().startswith("READY"):
            ready = True
            break
    if not ready:
        print("FAILED_LOAD:", " | ".join(stderr_lines[-10:]), flush=True)
        proc.kill()
        sys.exit(1)
    print(f"READY in {time.time()-t0:.1f}s", flush=True)

    lock = threading.Lock()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *a):
            pass
        def do_GET(self):
            if self.path == "/health":
                body = json.dumps({"status": "ok"}).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            else:
                self.send_response(404)
                self.end_headers()

        def do_POST(self):
            if not self.path.endswith("/chat/completions"):
                self.send_response(404)
                self.end_headers()
                return
            ln = int(self.headers.get("Content-Length", "0"))
            req = json.loads(self.rfile.read(ln).decode("utf-8"))
            messages = req.get("messages", [])
            max_tokens = int(req.get("max_tokens", 512))
            pids = encode_messages(messages)
            csv_ids = ",".join(str(x) for x in pids)

            with lock:
                proc.stdin.write(f"GEN {max_tokens} {csv_ids}\n")
                proc.stdin.flush()
                out_ids = []
                done_line = ""
                while True:
                    line = proc.stdout.readline()
                    if not line:
                        break
                    s = line.strip()
                    if s.startswith("DONE "):
                        done_line = s
                        break
                    if s.startswith("TOK "):
                        for part in s[4:].split():
                            try: out_ids.append(int(part))
                            except ValueError: pass
                    else:
                        try: out_ids.append(int(s))
                        except ValueError: pass

            parts = done_line.split()
            n_gen = int(parts[1]) if len(parts) > 1 else len(out_ids)
            n_prompt = int(parts[2]) if len(parts) > 2 else len(pids)
            prefill_ms = float(parts[3]) if len(parts) > 3 else 0.0
            decode_ms = float(parts[4]) if len(parts) > 4 else 0.0
            stop_reason = parts[5] if len(parts) > 5 else "stop"
            if stop_reason not in ("stop", "length"):
                stop_reason = "stop"
            text = tok.decode(out_ids) if out_ids else ""
            # Strip trailing <|im_end|> if present
            if text.endswith("<|im_end|>"):
                text = text[:-len("<|im_end|>")]
            tps = round(n_gen / (decode_ms / 1000.0), 2) if decode_ms > 0 else 0.0

            resp = {
                "id": "strata-1",
                "object": "chat.completion",
                "choices": [{
                    "index": 0,
                    "message": {"role": "assistant", "content": text},
                    "finish_reason": stop_reason,
                }],
                "usage": {"prompt_tokens": n_prompt, "completion_tokens": n_gen, "total_tokens": n_prompt + n_gen},
                "timings": {"predicted_per_second": tps, "prompt_ms": round(prefill_ms, 1), "predicted_ms": round(decode_ms, 1)},
            }
            body = json.dumps(resp).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    srv = HTTPServer((args.host, args.port), Handler)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        proc.kill()

if __name__ == "__main__":
    main()

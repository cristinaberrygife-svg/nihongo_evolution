import argparse
import concurrent.futures
import json
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

API_URL = "https://cloudflare-edge-tts.cristinaberrygife.workers.dev/tts"
VOICE = "ja-JP-NanamiNeural"


def hash_key(voice: str, text: str) -> str:
    data = f"{voice}|{text.strip()}".encode("utf-8")
    h = 0xCBF29CE484222325
    for b in data:
        h ^= b
        h = (h * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return f"{h:016x}"


def collect_texts(data_dir: Path, levels: list[str]) -> list[str]:
    selected = set(levels)
    if "all" in selected:
        selected = {"n5", "n4", "n3", "n2", "n1", "bank"}

    seen: dict[str, None] = {}

    def add(val):
        if isinstance(val, str):
            t = val.strip()
            if t:
                seen[t] = None

    for lv in ["n5", "n4", "n3", "n2", "n1"]:
        if lv not in selected:
            continue
        vf = data_dir / f"{lv}.json"
        if vf.exists():
            for item in json.loads(vf.read_text(encoding="utf-8")):
                add(item.get("word"))
                add(item.get("exampleJp"))
        gf = data_dir / f"grammar_{lv}.json"
        if gf.exists():
            for item in json.loads(gf.read_text(encoding="utf-8")):
                add(item.get("exampleJp"))

    if "bank" in selected or "n5" in selected:
        bf = data_dir / "jlpt_bank.json"
        if bf.exists():
            bank = json.loads(bf.read_text(encoding="utf-8"))
            for q in bank.get("questions", []):
                add(q.get("audioScript"))
        jvf = data_dir / "jlpt_vocab.json"
        if jvf.exists():
            for item in json.loads(jvf.read_text(encoding="utf-8")):
                add(item.get("word"))
                add(item.get("exampleJp"))

    return list(seen.keys())


def fetch_audio(text: str, out_file: Path) -> str:
    if out_file.exists() and out_file.stat().st_size >= 200:
        return "skip"

    payload = json.dumps({"text": text, "voice": VOICE}, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(
        API_URL,
        data=payload,
        headers={
            "Content-Type": "application/json",
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
        },
        method="POST",
    )

    last_err = ""
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                audio_bytes = resp.read()
            if len(audio_bytes) >= 200:
                out_file.parent.mkdir(parents=True, exist_ok=True)
                out_file.write_bytes(audio_bytes)
                return "ok"
            last_err = f"too small ({len(audio_bytes)}B)"
        except Exception as e:
            last_err = str(e)
        time.sleep(0.8 * (attempt + 1))

    return f"fail:{last_err}"


def rebuild_index(out_dir: Path):
    audio_root = out_dir / "audio"
    hashes = sorted(
        p.stem for p in audio_root.rglob("*.mp3") if p.stat().st_size >= 200
    )
    (out_dir / "index.txt").write_text("\n".join(hashes) + ("\n" if hashes else ""), encoding="utf-8")
    (out_dir / ".nojekyll").write_text("", encoding="utf-8")
    total_mb = sum(p.stat().st_size for p in audio_root.rglob("*.mp3")) / (1024 * 1024)
    return len(hashes), total_mb


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--levels", nargs="+", default=["n5"],
                        choices=["n5", "n4", "n3", "n2", "n1", "bank", "all"])
    parser.add_argument("--out", default=r"D:\nihongo_tts_audio")
    parser.add_argument("--workers", type=int, default=4)
    args = parser.parse_args()

    data_dir = Path("assets/data")
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)

    texts = collect_texts(data_dir, args.levels)
    print(f"目标级别: {args.levels} | 去重后共 {len(texts)} 条 | 输出目录: {out_dir}")

    tasks = []
    for t in texts:
        h = hash_key(VOICE, t)
        tasks.append((t, out_dir / "audio" / h[:2] / f"{h}.mp3"))

    ok = skip = fail = 0
    start = time.time()
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as pool:
        futs = [pool.submit(fetch_audio, t, f) for t, f in tasks]
        for i, fut in enumerate(concurrent.futures.as_completed(futs), 1):
            res = fut.result()
            if res == "ok":
                ok += 1
            elif res == "skip":
                skip += 1
            else:
                fail += 1
                if fail <= 10:
                    print(f"  [失败] {res}", file=sys.stderr)
            if i % 50 == 0 or i == len(tasks):
                elapsed = time.time() - start
                print(f"进度: {i}/{len(tasks)} | 新增:{ok} 跳过:{skip} 失败:{fail} | 用时:{elapsed:.0f}s")

    total_count, total_mb = rebuild_index(out_dir)
    print(f"\n完成！音频仓库当前累计 {total_count} 条，总计 {total_mb:.1f} MB，已更新 index.txt")
    if fail > 0:
        print("有少量失败项，重新运行一次相同命令会自动只补跑失败的条目。")


if __name__ == "__main__":
    main()
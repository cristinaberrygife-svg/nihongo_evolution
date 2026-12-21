import argparse
import json
import sys
import time
import urllib.request
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")

API_URL = "https://cloudflare-edge-tts.cristinaberrygife.workers.dev/tts"
VOICE_MAP = {
    "female": "ja-JP-NanamiNeural",
    "male": "ja-JP-KeitaNeural",
    "narrator": "ja-JP-NanamiNeural",
}
OUT_ROOT = Path(r"D:\nihongo_tts_audio\jlpt")
BASE_PUBLIC_URL = "https://cristinaberrygife-svg.github.io/nihongo-tts-audio/jlpt"


def skip_id3(data: bytes) -> bytes:
    if data[:3] == b"ID3" and len(data) >= 10:
        size = (
            ((data[6] & 0x7F) << 21)
            | ((data[7] & 0x7F) << 14)
            | ((data[8] & 0x7F) << 7)
            | (data[9] & 0x7F)
        )
        if 10 + size < len(data):
            return data[10 + size :]
    return data


def make_silence_like(sample_mp3: bytes, seconds: float) -> bytes:
    raw = skip_id3(sample_mp3)
    br_v1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]
    br_v2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0]
    sr_v1 = [44100, 48000, 32000, 0]
    sr_v2 = [22050, 24000, 16000, 0]
    sr_v25 = [11025, 12000, 8000, 0]

    fallback = b""
    limit = min(len(raw) - 4, 4096)
    for i in range(max(0, limit)):
        b0, b1, b2, b3 = raw[i], raw[i + 1], raw[i + 2], raw[i + 3]
        if b0 != 0xFF or (b1 & 0xE0) != 0xE0:
            continue
        ver = (b1 >> 3) & 0x03
        layer = (b1 >> 1) & 0x03
        if layer != 1 or ver == 1:
            continue
        br_idx = (b2 >> 4) & 0x0F
        sr_idx = (b2 >> 2) & 0x03
        pad = (b2 >> 1) & 0x01
        if ver == 3:
            br, sr = br_v1[br_idx], sr_v1[sr_idx]
            if not br or not sr:
                continue
            base_len = (144 * br * 1000) // sr
            frame_dur = 1152.0 / sr
        else:
            br = br_v2[br_idx]
            sr = sr_v2[sr_idx] if ver == 2 else sr_v25[sr_idx]
            if not br or not sr:
                continue
            base_len = (72 * br * 1000) // sr
            frame_dur = 576.0 / sr
        if base_len <= 4:
            continue
        sample_len = base_len + pad
        header = bytes([0xFF, b1 | 0x01, b2 & 0xFD, b3])
        one_frame = header + b"\x00" * (base_len - 4)
        count = max(1, round(seconds / frame_dur))
        candidate = one_frame * count
        if not fallback:
            fallback = candidate
        if (
            i + sample_len + 1 < len(raw)
            and raw[i + sample_len] == 0xFF
            and (raw[i + sample_len + 1] & 0xE0) == 0xE0
        ):
            return candidate
    return fallback


def fetch_mp3(text: str, voice: str) -> bytes:
    payload = json.dumps({"text": text, "voice": voice}, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(
        API_URL,
        data=payload,
        headers={
            "Content-Type": "application/json",
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
        },
        method="POST",
    )
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=25) as resp:
                data = resp.read()
            if len(data) >= 200:
                return skip_id3(data)
        except Exception:
            if attempt == 2:
                raise
        time.sleep(0.8 * (attempt + 1))
    raise RuntimeError("audio too small")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--file", default="assets/data/jlpt_bank.json")
    parser.add_argument("--level", choices=["N5", "N4", "N3", "N2", "N1"])
    parser.add_argument("--version", default="1")
    parser.add_argument("--force", action="store_true")
    args = parser.parse_args()

    OUT_ROOT.mkdir(parents=True, exist_ok=True)
    path = Path(args.file)
    data = json.loads(path.read_text(encoding="utf-8"))
    qs = data.get("questions", [])

    targets = [
        q for q in qs
        if q.get("category") == "listening"
        and q.get("audioTurns")
        and (not args.level or q.get("level") == args.level)
    ]
    print(f"找到 {len(targets)} 道带 audioTurns 的听力题。")

    updated = 0
    failed = []
    for i, q in enumerate(targets, 1):
        qid = q["id"]
        out_mp3 = OUT_ROOT / f"{qid}.mp3"
        if not args.force and out_mp3.exists() and out_mp3.stat().st_size >= 1000:
            q["audioUrl"] = f"{BASE_PUBLIC_URL}/{qid}.mp3?v={args.version}"
            updated += 1
            continue

        try:
            merged = bytearray()
            first_chunk = None
            for idx, t in enumerate(q["audioTurns"]):
                role = t.get("role", "female")
                txt = (t.get("text") or "").strip()
                if not txt:
                    continue
                chunk = fetch_mp3(txt, VOICE_MAP.get(role, VOICE_MAP["female"]))
                if first_chunk is None:
                    first_chunk = chunk
                if idx > 0 and first_chunk:
                    pause = 1.1 if role == "narrator" else 0.55
                    merged.extend(make_silence_like(first_chunk, pause))
                merged.extend(chunk)

            if len(merged) >= 1000:
                out_mp3.write_bytes(bytes(merged))
                q["audioUrl"] = f"{BASE_PUBLIC_URL}/{qid}.mp3?v={args.version}"
                updated += 1
                print(f"  [{i}/{len(targets)}] ✓ {qid}.mp3 ({len(merged)//1024}KB)")
            else:
                failed.append(qid)
        except Exception as e:
            failed.append(qid)
            print(f"  [{i}/{len(targets)}] ✗ {qid} 失败: {e}")

    path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"\n完成！已更新 {updated} 题 audioUrl，失败 {len(failed)} 题。")
    if failed:
        print("失败列表:", failed)


if __name__ == "__main__":
    main()
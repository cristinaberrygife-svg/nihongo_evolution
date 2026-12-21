import json
import re
import time
import urllib.request
from pathlib import Path

API_URL = "https://cloudflare-edge-tts.cristinaberrygife.workers.dev/tts"
VOICE_FEMALE = "ja-JP-NanamiNeural"
VOICE_MALE = "ja-JP-KeitaNeural"
OUT_DIR = Path(r"D:\nihongo_tts_audio")


def hash_key(voice: str, text: str) -> str:
    data = f"{voice}|{text.strip()}".encode("utf-8")
    h = 0xCBF29CE484222325
    for b in data:
        h ^= b
        h = (h * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return f"{h:016x}"


def fetch_mp3(text: str, voice: str) -> bytes:
    payload = json.dumps({"text": text, "voice": voice}, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(
        API_URL,
        data=payload,
        headers={
            "Content-Type": "application/json",
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
        },
        method="POST",
    )
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                data = resp.read()
            if len(data) >= 200:
                return data
        except Exception as e:
            if attempt == 2:
                raise e
        time.sleep(0.8 * (attempt + 1))
    raise RuntimeError("audio too small")


def parse_turns(script: str) -> list[tuple[str, str]]:
    parts = [p.strip() for p in re.split(r"(?=(?:男|女|男性|女性|男声|女声|店員|客|先生|学生|A|B)[：:])", script.strip()) if p.strip()]
    turns = []
    for p in parts:
        m = re.match(r"^([^：:]+)[：:]\s*(.+)$", p)
        if m:
            role, line = m.group(1).strip(), m.group(2).strip()
            voice = VOICE_MALE if ("男" in role or role == "B") else VOICE_FEMALE
            if line:
                turns.append((voice, line))
        else:
            turns.append((VOICE_FEMALE, p))
    return turns


def save_mp3(voice: str, text: str, data: bytes):
    h = hash_key(voice, text)
    out = OUT_DIR / "audio" / h[:2] / f"{h}.mp3"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(data)


def main():
    bank = json.loads(Path("assets/data/jlpt_bank.json").read_text(encoding="utf-8"))
    listening = [q for q in bank.get("questions", []) if q.get("audioScript")]
    print(f"共找到 {len(listening)} 道听力题，开始生成男女双人对话音频...")

    ok = 0
    for i, q in enumerate(listening, 1):
        script = q["audioScript"].strip()
        turns = parse_turns(script)
        merged = bytearray()
        for voice, line in turns:
            mp3 = fetch_mp3(line, voice)
            save_mp3(voice, line, mp3)
            merged.extend(mp3)
        if merged:
            # 覆盖整段 audioScript 的音频为男女拼接版
            save_mp3(VOICE_FEMALE, script, bytes(merged))
            ok += 1
        print(f"  [{i}/{len(listening)}] {q.get('id')} 完成 ({len(turns)} 句对话)")

    # 重建 index.txt
    audio_root = OUT_DIR / "audio"
    hashes = sorted(p.stem for p in audio_root.rglob("*.mp3") if p.stat().st_size >= 200)
    (OUT_DIR / "index.txt").write_text("\n".join(hashes) + "\n", encoding="utf-8")
    print(f"\n全部完成！成功升级 {ok} 道双人听力，index.txt 已更新（共 {len(hashes)} 条）。")


if __name__ == "__main__":
    main()
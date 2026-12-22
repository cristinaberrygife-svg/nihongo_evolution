import argparse
import asyncio
import json
import re
import sys
from pathlib import Path

import edge_tts

sys.stdout.reconfigure(encoding="utf-8")

VOICE = "ja-JP-NanamiNeural"


def fnv1a_64(voice: str, text: str) -> str:
    data = f"{voice}|{text.strip()}".encode("utf-8")
    h = 0xCBF29CE484222325
    prime = 0x100000001B3
    mask = 0xFFFFFFFFFFFFFFFF
    for b in data:
        h ^= b
        h = (h * prime) & mask
    return f"{h:016x}"


def clean_cheatsheet_text(text: str) -> str:
    s = re.sub(r"（[^）]*）", "", text)
    s = s.replace("／", "。").replace("—", "").strip()
    return s


def detect_mp3_layout(index_html_path: Path, audio_dir: Path) -> str:
    """自动识别静态音频路径结构：shard2_audio / shard2 / audio / flat"""
    if index_html_path.exists():
        html = index_html_path.read_text(encoding="utf-8", errors="ignore")
        m = re.search(r"function\s+fetchStaticBlob[\s\S]{0,600}", html)
        snippet = m.group(0) if m else html
        has_shard = bool(re.search(r"(slice|substring)\s*\(\s*0\s*,\s*2\s*\)", snippet))
        has_audio_dir = "/audio/" in snippet
        if has_shard and has_audio_dir:
            return "shard2_audio"
        if has_shard:
            return "shard2"
        if has_audio_dir:
            return "audio"

    # 兜底：检查本地音频目录里已有的 mp3 结构
    if audio_dir.exists():
        for p in audio_dir.rglob("*.mp3"):
            rel = p.relative_to(audio_dir).parts
            if len(rel) == 3 and rel[0] == "audio" and len(rel[1]) == 2:
                return "shard2_audio"
            if len(rel) == 2 and len(rel[0]) == 2:
                return "shard2"
            if len(rel) == 2 and rel[0] == "audio":
                return "audio"
            return "flat"

    return "audio"


def target_mp3_path(audio_dir: Path, layout: str, h: str) -> Path:
    if layout == "shard2_audio":
        return audio_dir / "audio" / h[:2] / f"{h}.mp3"
    if layout == "shard2":
        return audio_dir / h[:2] / f"{h}.mp3"
    if layout == "audio":
        return audio_dir / "audio" / f"{h}.mp3"
    return audio_dir / f"{h}.mp3"


def collect_texts(assets_dir: Path) -> list[str]:
    texts: list[str] = []
    seen: set[str] = set()

    def add(raw: object) -> None:
        if not isinstance(raw, str):
            return
        t = raw.strip()
        if not t or t in seen:
            return
        seen.add(t)
        texts.append(t)

    # 1. N5 ~ N1 语法库例句
    for level in ("n5", "n4", "n3", "n2", "n1"):
        fp = assets_dir / f"grammar_{level}.json"
        if not fp.exists():
            continue
        data = json.loads(fp.read_text(encoding="utf-8"))
        items = data if isinstance(data, list) else data.get("items", [])
        for item in items:
            if not isinstance(item, dict):
                continue
            examples = item.get("examples") or []
            for ex in examples:
                if isinstance(ex, str):
                    add(ex)
                elif isinstance(ex, dict):
                    for key in ("jp", "japanese", "sentence", "text", "example"):
                        if key in ex:
                            add(ex[key])
            for key in ("exampleJp", "example_jp", "sentence"):
                if key in item:
                    add(item[key])

    # 2. 语法速查专题（与 grammar_cheatsheet_page.dart 清洗规则完全一致）
    cs_path = assets_dir / "grammar_cheatsheet.json"
    if cs_path.exists():
        cs = json.loads(cs_path.read_text(encoding="utf-8"))

        for v in cs.get("specialGodanVerbs", []):
            for k in ("word", "masu", "te", "nai"):
                add(clean_cheatsheet_text(str(v.get(k, ""))))

        for a in cs.get("correlativeAdverbs", []):
            add(clean_cheatsheet_text(str(a.get("exampleJp", ""))))

        for g in cs.get("confusableGroups", []):
            for it in g.get("items", []):
                add(clean_cheatsheet_text(str(it.get("example", ""))))

        for k in cs.get("keigoTable", []):
            for field in ("sonkei", "kenjo", "exampleJp"):
                add(clean_cheatsheet_text(str(k.get(field, ""))))

        for g in cs.get("counterTable", []):
            for c in g.get("counts", []):
                add(clean_cheatsheet_text(str(c.get("r", ""))))

    return texts


async def synthesize_one(
    sem: asyncio.Semaphore,
    text: str,
    out_path: Path,
    retries: int = 3,
) -> bool:
    async with sem:
        out_path.parent.mkdir(parents=True, exist_ok=True)
        for attempt in range(1, retries + 1):
            try:
                comm = edge_tts.Communicate(text, VOICE)
                await comm.save(str(out_path))
                if out_path.exists() and out_path.stat().st_size >= 200:
                    return True
            except Exception as exc:
                if attempt == retries:
                    print(f"  [失败] {text[:24]} -> {exc}")
                await asyncio.sleep(0.8 * attempt)
        if out_path.exists():
            out_path.unlink(missing_ok=True)
        return False


async def run(audio_dir: Path, concurrency: int) -> None:
    project_root = Path.cwd()
    assets_dir = project_root / "assets" / "data"
    layout = detect_mp3_layout(project_root / "web" / "index.html", audio_dir)
    print(f"音频仓库目录: {audio_dir} | 检测到路径布局: {layout}")

    index_file = audio_dir / "index.txt"
    existing_hashes: set[str] = set()
    if index_file.exists():
        for line in index_file.read_text(encoding="utf-8").splitlines():
            h = line.strip()
            if h:
                existing_hashes.add(h)

    texts = collect_texts(assets_dir)
    pending: list[tuple[str, str, Path]] = []
    for t in texts:
        h = fnv1a_64(VOICE, t)
        mp3 = target_mp3_path(audio_dir, layout, h)
        if h in existing_hashes and mp3.exists() and mp3.stat().st_size >= 200:
            continue
        pending.append((t, h, mp3))

    print(f"扫描到语法与速查文本共 {len(texts)} 条，需新生成 {len(pending)} 条")
    if not pending:
        print("全部音频均已存在，无需重新生成。")
        return

    sem = asyncio.Semaphore(concurrency)
    done = 0
    ok_count = 0

    async def worker(t: str, h: str, mp3: Path) -> None:
        nonlocal done, ok_count
        ok = await synthesize_one(sem, t, mp3)
        done += 1
        if ok:
            ok_count += 1
            existing_hashes.add(h)
        if done % 25 == 0 or done == len(pending):
            print(f"进度: {done}/{len(pending)} (成功 {ok_count})")

    await asyncio.gather(*(worker(t, h, mp3) for t, h, mp3 in pending))

    index_file.write_text(
        "\n".join(sorted(existing_hashes)) + "\n",
        encoding="utf-8",
    )
    print(f"完成！本次新增 {ok_count} 条，index.txt 总计 {len(existing_hashes)} 条。")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--audio-dir",
        required=True,
        help="本地 nihongo-tts-audio 仓库路径，例如 D:\\nihongo-tts-audio",
    )
    parser.add_argument("--concurrency", type=int, default=6)
    args = parser.parse_args()
    asyncio.run(run(Path(args.audio_dir), args.concurrency))


if __name__ == "__main__":
    main()
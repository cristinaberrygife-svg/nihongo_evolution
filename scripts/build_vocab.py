import csv
import io
import json
import urllib.request
from pathlib import Path

BASE_URL = "https://raw.githubusercontent.com/jamsinclair/open-anki-jlpt-decks/main/src"
OUTPUT_DIR = Path(__file__).resolve().parent.parent / "assets" / "data"

# 每个等级分配独立 ID 段，避免日后增删词条时与 SQLite 中的学习进度冲突
LEVELS = [
    ("N5", "n5", 10000),
    ("N4", "n4", 20000),
    ("N3", "n3", 30000),
    ("N2", "n2", 40000),
    ("N1", "n1", 50000),
]


def fetch_and_convert(level_tag: str, filename: str, id_offset: int) -> int:
    url = f"{BASE_URL}/{filename}.csv"
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=20) as resp:
        raw_text = resp.read().decode("utf-8-sig")

    reader = csv.DictReader(io.StringIO(raw_text))
    items = []
    seen = set()

    for idx, row in enumerate(reader, start=1):
        word = (row.get("expression") or "").strip()
        reading = (row.get("reading") or "").strip()
        meaning = (row.get("meaning") or "").strip()

        # 纯假名词条的 expression 可能为空，直接用 reading 兜底
        if not word:
            word = reading
        if not word or not meaning:
            continue

        key = (word, reading)
        if key in seen:
            continue
        seen.add(key)

        items.append(
            {
                "id": id_offset + idx,
                "word": word,
                "reading": reading or word,
                "meaning": meaning,
                "jlptLevel": level_tag,
                "exampleJp": None,
                "exampleCn": None,
            }
        )

    out_path = OUTPUT_DIR / f"{filename}.json"
    out_path.write_text(
        json.dumps(items, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    return len(items)


def main() -> None:
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    total = 0

    for level_tag, filename, id_offset in LEVELS:
        print(f"正在下载并转换 {level_tag} ...")
        count = fetch_and_convert(level_tag, filename, id_offset)
        total += count
        print(f"  -> 生成 assets/data/{filename}.json（共 {count} 词）")

    print(f"\n全部完成！总计生成 {total} 个 JLPT 词条。")


if __name__ == "__main__":
    main()
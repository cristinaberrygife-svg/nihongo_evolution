import json
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

DATA_DIR = Path(__file__).resolve().parent.parent / "assets" / "data"
ALL_LEVELS = ["n5", "n4", "n3", "n2", "n1"]
BATCH_SIZE = 20
MAX_CHARS_PER_BATCH = 1000
SAVE_EVERY_BATCHES = 5


def has_chinese(text: str) -> bool:
    return bool(re.search(r"[\u4e00-\u9fff]", text))


def translate_text(text: str, retries: int = 3) -> str:
    params = urllib.parse.urlencode(
        {
            "client": "gtx",
            "sl": "en",
            "tl": "zh-CN",
            "dt": "t",
            "q": text,
        }
    )
    url = f"https://translate.googleapis.com/translate_a/single?{params}"
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})

    for attempt in range(1, retries + 1):
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            return "".join(part[0] for part in data[0] if part and part[0])
        except Exception as exc:
            if attempt == retries:
                raise RuntimeError(f"翻译请求失败: {exc}") from exc
            time.sleep(1.5 * attempt)
    return text


def translate_batch(texts: list[str]) -> list[str]:
    cleaned = [t.replace("\r", " ").replace("\n", "; ").strip() for t in texts]
    joined = "\n".join(cleaned)
    translated = translate_text(joined)
    lines = [line.strip() for line in translated.split("\n")]

    # 行数完全对齐就直接采用；极少数情况行数错位则逐条兜底
    if len(lines) == len(cleaned):
        return lines

    results = []
    for item in cleaned:
        results.append(translate_text(item).strip())
        time.sleep(0.2)
    return results


def save_json(path: Path, items: list[dict]) -> None:
    path.write_text(
        json.dumps(items, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )


def process_level(level: str) -> None:
    path = DATA_DIR / f"{level}.json"
    if not path.exists():
        print(f"跳过：未找到 {path}")
        return

    items = json.loads(path.read_text(encoding="utf-8"))
    pending_indices = [
        i
        for i, item in enumerate(items)
        if item.get("meaning") and not has_chinese(item["meaning"])
    ]

    total_pending = len(pending_indices)
    if total_pending == 0:
        print(f"[{level.upper()}] 全部 {len(items)} 词已完成汉化，无需重复处理。")
        return

    print(f"[{level.upper()}] 待汉化 {total_pending} / {len(items)} 词...")

    done = 0
    batch_count = 0
    cursor = 0

    while cursor < total_pending:
        batch_idx = []
        batch_texts = []
        char_len = 0

        while cursor < total_pending and len(batch_idx) < BATCH_SIZE:
            idx = pending_indices[cursor]
            text = items[idx]["meaning"]
            if batch_idx and char_len + len(text) > MAX_CHARS_PER_BATCH:
                break
            batch_idx.append(idx)
            batch_texts.append(text)
            char_len += len(text) + 1
            cursor += 1

        translated_list = translate_batch(batch_texts)
        for idx, zh_meaning in zip(batch_idx, translated_list):
            if zh_meaning:
                items[idx]["meaning"] = zh_meaning

        done += len(batch_idx)
        batch_count += 1
        print(f"  [{level.upper()}] 进度: {done}/{total_pending}")

        if batch_count % SAVE_EVERY_BATCHES == 0:
            save_json(path, items)

        time.sleep(0.3)

    save_json(path, items)
    print(f"[{level.upper()}] 汉化完成并已保存！\n")


def main() -> None:
    targets = [arg.lower() for arg in sys.argv[1:]] or ALL_LEVELS
    for level in targets:
        process_level(level)
    print("全部指定词书处理完成！")


if __name__ == "__main__":
    main()
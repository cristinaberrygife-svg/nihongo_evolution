import json
import re
import tempfile
import urllib.request
import time
import zipfile
from pathlib import Path

DATA_DIR = Path(__file__).resolve().parent.parent / "assets" / "data"
CACHE_DIR = Path(tempfile.gettempdir()) / "nihongo_evolution_cache"
LEVELS = ["n5", "n4", "n3", "n2", "n1"]

KANJIUM_ACCENTS_URL = (
    "https://raw.githubusercontent.com/mifunetoshiro/kanjium/"
    "master/data/source_files/raw/accents.txt"
)
JMDICT_LATEST_API = (
    "https://api.github.com/repos/scriptin/jmdict-simplified/releases/latest"
)
HEADERS = {"User-Agent": "NihongoEvolution-Builder/1.0"}


def download_file(url: str, dest: Path, retries: int = 2) -> Path:
    if dest.exists() and dest.stat().st_size > 0:
        return dest
    CACHE_DIR.mkdir(parents=True, exist_ok=True)

    urls = []
    if url.startswith("https://github.com/"):
        urls.extend([
            f"https://ghfast.top/{url}",
            f"https://gh-proxy.com/{url}",
            url,
        ])
    elif url.startswith("https://raw.githubusercontent.com/"):
        parts = url.removeprefix("https://raw.githubusercontent.com/").split("/", 3)
        if len(parts) == 4:
            urls.append(f"https://cdn.jsdelivr.net/gh/{parts[0]}/{parts[1]}@{parts[2]}/{parts[3]}")
        urls.append(url)
    else:
        urls.append(url)

    tmp_dest = dest.with_suffix(dest.suffix + ".part")
    last_err = None

    for target_url in urls:
        for attempt in range(1, retries + 1):
            try:
                req = urllib.request.Request(target_url, headers=HEADERS)
                with urllib.request.urlopen(req, timeout=60) as resp, tmp_dest.open("wb") as out:
                    while True:
                        chunk = resp.read(65536)
                        if not chunk:
                            break
                        out.write(chunk)
                tmp_dest.replace(dest)
                return dest
            except Exception as exc:
                last_err = exc
                if tmp_dest.exists():
                    tmp_dest.unlink()
                print(f"    节点波动（第 {attempt}/{retries} 次），切换/重试中...")
                time.sleep(1.5)

    raise RuntimeError(f"下载失败: {last_err}")
    return dest


def number_to_circled(num: int) -> str:
    if num == 0:
        return "⓪"
    if 1 <= num <= 20:
        return chr(0x2460 + num - 1)
    return f"[{num}]"


def normalize_key(text: str) -> str:
    # 去掉常见括注或波浪号，提高词典匹配率
    cleaned = re.sub(r"[〜～・\s]", "", text or "")
    cleaned = re.sub(r"（.*?）|\(.*?\)", "", cleaned)
    return cleaned.strip()


def load_pitch_accents() -> tuple[dict[tuple[str, str], str], dict[str, str]]:
    print("1/3 正在获取 Kanjium 声调词典...")
    accent_file = download_file(KANJIUM_ACCENTS_URL, CACHE_DIR / "accents.txt")
    exact_map: dict[tuple[str, str], str] = {}
    word_map: dict[str, str] = {}

    for line in accent_file.read_text(encoding="utf-8", errors="ignore").splitlines():
        parts = line.split("\t")
        if len(parts) < 3:
            continue
        word = parts[0].strip()
        reading = parts[1].strip() or word
        raw_accent = parts[2].strip()

        match = re.search(r"(\d+)", raw_accent)
        if not match:
            continue
        circled = number_to_circled(int(match.group(1)))

        exact_map.setdefault((word, reading), circled)
        word_map.setdefault(word, circled)

    print(f"    -> 已加载 {len(exact_map)} 条声调记录")
    return exact_map, word_map


def map_pos_tags(tags: list[str]) -> str | None:
    if not tags:
        return None

    has_noun = any(t in {"n", "n-adv", "n-t", "n-pref", "n-suf"} for t in tags)
    has_vs = any(t.startswith("vs") for t in tags)
    if has_noun and has_vs:
        return "名·サ变"

    for tag in tags:
        if tag.startswith("v5"):
            return "五段动词"
        if tag.startswith("v1"):
            return "一段动词"
        if tag == "vk":
            return "カ变动词"
        if tag.startswith("vs"):
            return "サ变动词"
        if tag in {"adj-i", "adj-ix"}:
            return "い形容词"
        if tag == "adj-na":
            return "な形容词"
        if tag == "adj-no":
            return "の形容词"
        if tag == "adj-pn":
            return "连体词"
        if tag in {"adv", "adv-to"}:
            return "副词"
        if tag in {"n", "n-adv", "n-t", "n-pref", "n-suf"}:
            return "名词"
        if tag == "pn":
            return "代词"
        if tag == "conj":
            return "连词"
        if tag == "prt":
            return "助词"
        if tag == "int":
            return "感叹词"
        if tag == "ctr":
            return "量词"
        if tag == "pref":
            return "接头词"
        if tag == "suf":
            return "接尾词"
        if tag == "exp":
            return "惯用语"
    return None


def load_jmdict_pos() -> tuple[dict[tuple[str, str], str], dict[str, str]]:
    print("2/3 正在获取 JMdict 词性词典（首次下载约 15MB）...")
    cached_zips = sorted(CACHE_DIR.glob("jmdict-eng-*.json.zip"))
    if cached_zips:
        zip_path = cached_zips[-1]
    else:
        req = urllib.request.Request(JMDICT_LATEST_API, headers=HEADERS)
        with urllib.request.urlopen(req, timeout=30) as resp:
            release = json.loads(resp.read().decode("utf-8"))

        target_asset = None
        for asset in release.get("assets", []):
            name = asset.get("name", "")
            if (
                name.startswith("jmdict-eng-")
                and name.endswith(".json.zip")
                and "common" not in name
            ):
                target_asset = asset
                break

        if not target_asset:
            raise RuntimeError("未在 JMdict Release 中找到目标词典包。")

        zip_path = download_file(
            target_asset["browser_download_url"],
            CACHE_DIR / target_asset["name"],
        )

    with zipfile.ZipFile(zip_path, "r") as zf:
        json_name = next(n for n in zf.namelist() if n.endswith(".json"))
        jmdict_data = json.loads(zf.read(json_name).decode("utf-8"))

    exact_map: dict[tuple[str, str], str] = {}
    word_map: dict[str, str] = {}

    for entry in jmdict_data.get("words", []):
        senses = entry.get("sense", [])
        pos_label = None
        for sense in senses:
            pos_label = map_pos_tags(sense.get("partOfSpeech", []))
            if pos_label:
                break
        if not pos_label:
            continue

        kanji_list = [k["text"] for k in entry.get("kanji", []) if k.get("text")]
        kana_list = [k["text"] for k in entry.get("kana", []) if k.get("text")]

        for kana in kana_list:
            exact_map.setdefault((kana, kana), pos_label)
            word_map.setdefault(kana, pos_label)
            for kanji in kanji_list:
                exact_map.setdefault((kanji, kana), pos_label)
                word_map.setdefault(kanji, pos_label)

    print(f"    -> 已加载 {len(exact_map)} 条词性记录")
    return exact_map, word_map


def lookup(
    word: str,
    reading: str,
    exact_map: dict[tuple[str, str], str],
    word_map: dict[str, str],
) -> str | None:
    if (word, reading) in exact_map:
        return exact_map[(word, reading)]
    if word in word_map:
        return word_map[word]

    nw = normalize_key(word)
    nr = normalize_key(reading)
    if (nw, nr) in exact_map:
        return exact_map[(nw, nr)]
    if nw in word_map:
        return word_map[nw]
    if nr in word_map:
        return word_map[nr]
    return None


def main() -> None:
    accent_exact, accent_word = load_pitch_accents()
    pos_exact, pos_word = load_jmdict_pos()

    print("3/3 正在批量补全 N5–N1 词库文件...")
    for level in LEVELS:
        path = DATA_DIR / f"{level}.json"
        if not path.exists():
            continue

        items = json.loads(path.read_text(encoding="utf-8"))
        accent_hits = 0
        pos_hits = 0

        for item in items:
            word = item.get("word", "")
            reading = item.get("reading", "")

            pitch = lookup(word, reading, accent_exact, accent_word)
            pos = lookup(word, reading, pos_exact, pos_word)

            item["pitchAccent"] = pitch
            item["partOfSpeech"] = pos

            if pitch:
                accent_hits += 1
            if pos:
                pos_hits += 1

        path.write_text(
            json.dumps(items, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )
        total = len(items)
        print(
            f"  [{level.upper()}] 共 {total} 词 | "
            f"声调命中 {accent_hits} ({accent_hits / total:.1%}) | "
            f"词性命中 {pos_hits} ({pos_hits / total:.1%})"
        )

    print("\n全部词书补全完成！")


if __name__ == "__main__":
    main()
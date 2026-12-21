import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

from janome.tokenizer import Tokenizer

sys.stdout.reconfigure(encoding="utf-8")

GRAMMAR_FILES = [
    "assets/data/grammar_n5.json",
    "assets/data/grammar_n4.json",
    "assets/data/grammar_n3.json",
    "assets/data/grammar_n2.json",
    "assets/data/grammar_n1.json",
]
VOCAB_FILES = [
    "assets/data/n5.json",
    "assets/data/n4.json",
    "assets/data/n3.json",
    "assets/data/n2.json",
    "assets/data/n1.json",
]

KANJI_RE = re.compile(r"[\u4e00-\u9fff\u3005]")
NUM_AUDIT_RE = re.compile(r"[一二三四五六七八九十百千数何]")

# 1. 修复原例句中的 5 处笔误: (file, old_jp_substring) -> (new_jp, new_cn or None)
SENTENCE_PATCHES = {
    ("assets/data/grammar_n3.json", "この曲を開くたびに"): (
        "この曲を聴くたびに、学生時代を思い出します。",
        None,
    ),
    ("assets/data/grammar_n3.json", "電気かついているから"): (
        "電気がついているから、在宅に違いない。",
        None,
    ),
    ("assets/data/grammar_n2.json", "常作接续对比"): (
        "駅から近いかわりに、値段が高い。",
        "虽然离车站近，但价格贵。",
    ),
    ("assets/data/grammar_n2.json", "伝え方ようによっては"): (
        "伝えようによっては、誤解を招く。",
        None,
    ),
    ("assets/data/grammar_n2.json", "本日をもって、受付を終了いたします。"): (
        "受付は一階ロビーにて行っております。",
        "受理在一楼大厅进行。",
    ),
}

# 2. 合并词典易拆错的特殊复合数词/促音/浊音词: surface -> (平假名读音, 中文词义)
COMPOUND_READINGS = {
    "一週間": ("いっしゅうかん", "一周"),
    "一人旅": ("ひとりたび", "独自旅行"),
    "一人": ("ひとり", "一个人"),
    "二人": ("ふたり", "两个人"),
    "二日": ("ふつか", "两天"),
    "三日": ("みっか", "三天"),
    "四日": ("よっか", "四天"),
    "五日": ("いつか", "五天"),
    "六日": ("むいか", "六天"),
    "七日": ("なのか", "七天"),
    "八日": ("ようか", "八天"),
    "九日": ("ここのか", "九天"),
    "十日": ("とおか", "十天"),
    "二十日": ("はつか", "二十天"),
    "数日": ("すうじつ", "数日"),
    "一つ": ("ひとつ", "一个"),
    "二つ": ("ふたつ", "两个"),
    "三つ": ("みっつ", "三个"),
    "四つ": ("よっつ", "四个"),
    "五つ": ("いつつ", "五个"),
    "六つ": ("むっつ", "六个"),
    "七つ": ("ななつ", "七个"),
    "八つ": ("やっつ", "八个"),
    "九つ": ("ここのつ", "九个"),
    "四時": ("よじ", "四点"),
    "七時": ("しちじ", "七点"),
    "九時": ("くじ", "九点"),
    "四月": ("しがつ", "四月"),
    "七月": ("しちがつ", "七月"),
    "九月": ("くがつ", "九月"),
    "三百": ("さんびゃく", "三百"),
    "六百": ("ろっぴゃく", "六百"),
    "八百": ("はっぴゃく", "八百"),
    "三千": ("さんぜん", "三千"),
    "八千": ("はっせん", "八千"),
    "一回": ("いっかい", "一次"),
    "一階": ("いっかい", "一楼"),
    "一刻": ("いっこく", "一刻"),
    "一杯": ("いっぱい", "一杯"),
    "日本": ("にほん", "日本"),
}

# 3. 按语境精准覆盖的多音字读音（以及对应词义修正）
CONTEXT_OVERRIDES = {
    "N5#26|何": ("なん", "什么"),
    "N5#42|辛くないです": ("からくないです", "不辣"),
    "N4#50|間": ("あいだ", "期间"),
    "N4#56|十分": ("じゅっぷん", "十分钟"),
    "N3#10|通って": ("かよって", "往返/常去"),
    "N2#8|開ける": ("ひらける", "打开/开辟"),
    "N2#21|開いた": ("あいた", "开了"),
}


def has_kanji(text: str) -> bool:
    return bool(KANJI_RE.search(text))


def kata_to_hira(text: str) -> str:
    return "".join(
        chr(ord(ch) - 0x60) if 0x30A1 <= ord(ch) <= 0x30F6 else ch
        for ch in text
    )


def load_vocab_meanings() -> dict[str, str]:
    votes: dict[str, Counter] = defaultdict(Counter)
    direct: dict[str, str] = {}
    for vf in VOCAB_FILES:
        p = Path(vf)
        if not p.exists():
            continue
        data = json.loads(p.read_text(encoding="utf-8"))
        for item in data:
            meaning = (
                item.get("meaning") or item.get("cn") or item.get("meaningCn") or ""
            ).strip()
            if meaning:
                short_m = re.split(r"[；;、/，,（(]", meaning)[0].strip()[:12]
                for field in ("word", "kanji", "expression", "surface"):
                    w = (item.get(field) or "").strip()
                    if w and short_m and w not in direct:
                        direct[w] = short_m
            for tok in item.get("exampleTokens") or []:
                s = (tok.get("s") or "").strip()
                m = (tok.get("m") or "").strip()
                if s and m and len(m) <= 16:
                    votes[s][m] += 1
    merged = dict(direct)
    for s, counter in votes.items():
        if s not in merged:
            merged[s] = counter.most_common(1)[0][0]
    return merged


def merge_compounds(groups: list[dict]) -> list[dict]:
    """贪心合并 3-token / 2-token / 1-token 的已知特殊复合词与数词。"""
    out = []
    i = 0
    n = len(groups)
    while i < n:
        matched = False
        for span in (3, 2, 1):
            if i + span <= n:
                comb = "".join(g["s"] for g in groups[i : i + span])
                if comb in COMPOUND_READINGS:
                    r_hira, m_fixed = COMPOUND_READINGS[comb]
                    out.append(
                        {
                            "s": comb,
                            "r_hira_forced": r_hira,
                            "m_forced": m_fixed,
                            "r_kata": "",
                            "base": comb,
                            "pos0": "名詞",
                            "pos1": "一般",
                            "unknown": False,
                        }
                    )
                    i += span
                    matched = True
                    break
        if not matched:
            out.append(groups[i])
            i += 1
    return out


def tokenize_sentence(
    tokenizer: Tokenizer, sentence: str, vocab_map: dict[str, str], tag: str
) -> tuple[list[dict], list[str], list[str]]:
    raw = list(tokenizer.tokenize(sentence))
    groups = []

    for tok in raw:
        pos = tok.part_of_speech.split(",")
        pos0, pos1 = pos[0], pos[1] if len(pos) > 1 else ""
        surf = tok.surface
        base = tok.base_form if tok.base_form != "*" else surf
        read = tok.reading if tok.reading != "*" else ""

        if (
            groups
            and groups[-1]["pos0"] == "名詞"
            and groups[-1]["pos1"] == "サ変接続"
            and pos0 == "動詞"
            and base == "する"
        ):
            g = groups[-1]
            g["s"] += surf
            g["r_kata"] += read or surf
            g["base"] = g["base"] + "する"
            g["pos0"] = "動詞"
            g["pos1"] = "自立"
            g["unknown"] = g["unknown"] or (tok.reading == "*" and has_kanji(surf))
            continue

        if groups and groups[-1]["pos0"] in ("動詞", "形容詞"):
            if pos0 == "助動詞" or (
                pos0 == "助詞" and pos1 == "接続助詞" and surf in ("て", "で")
            ):
                g = groups[-1]
                g["s"] += surf
                g["r_kata"] += read or surf
                continue

        groups.append(
            {
                "s": surf,
                "r_kata": read,
                "base": base,
                "pos0": pos0,
                "pos1": pos1,
                "unknown": tok.reading == "*" and has_kanji(surf),
            }
        )

    groups = merge_compounds(groups)

    tokens = []
    unknown_hits = []
    num_hits = []

    for g in groups:
        s = g["s"]
        pos0 = g["pos0"]
        base = g["base"]

        if "r_hira_forced" in g:
            r = g["r_hira_forced"]
        elif pos0 in ("記号", "助詞") or not has_kanji(s):
            r = ""
        else:
            r = kata_to_hira(g["r_kata"]) if g["r_kata"] else ""

        if "m_forced" in g:
            m = g["m_forced"]
        elif pos0 in ("記号", "助詞", "助動詞"):
            m = ""
        else:
            m = vocab_map.get(base) or vocab_map.get(s) or ""

        ov_key = f"{tag}|{s}"
        if ov_key in CONTEXT_OVERRIDES:
            r, m_ov = CONTEXT_OVERRIDES[ov_key]
            if m_ov:
                m = m_ov

        tokens.append({"s": s, "r": r, "m": m})

        if g["unknown"] and ov_key not in CONTEXT_OVERRIDES:
            unknown_hits.append(f"[{tag}] 未知读音: {s} | {sentence}")
        if NUM_AUDIT_RE.search(s) and has_kanji(s):
            num_hits.append(f"[{tag}] {s}({r})")

    if "".join(t["s"] for t in tokens) != sentence:
        raise ValueError(f"[{tag}] 切词拼接不一致")

    return tokens, unknown_hits, num_hits


def main() -> None:
    vocab_map = load_vocab_meanings()
    tokenizer = Tokenizer()

    patched_count = 0
    all_unknown = []
    all_num = []
    missing_m = 0

    for gf in GRAMMAR_FILES:
        p = Path(gf)
        data = json.loads(p.read_text(encoding="utf-8"))
        for item in data:
            jp = item.get("exampleJp", "")
            for (target_file, old_sub), (new_jp, new_cn) in SENTENCE_PATCHES.items():
                if gf == target_file and old_sub in jp:
                    print(f"修复例句 [{item['level']}#{item['id']}]: {jp} -> {new_jp}")
                    item["exampleJp"] = new_jp
                    if new_cn is not None:
                        item["exampleCn"] = new_cn
                    jp = new_jp
                    patched_count += 1

            tag = f"{item['level']}#{item['id']}"
            tokens, unk, nums = tokenize_sentence(tokenizer, jp, vocab_map, tag)
            item["exampleTokens"] = tokens
            all_unknown.extend(unk)
            all_num.extend(nums)
            missing_m += sum(1 for t in tokens if has_kanji(t["s"]) and not t["m"])

        p.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")

    Path("tools/num_reading_audit.txt").write_text("\n".join(all_num), encoding="utf-8")
    print(
        f"\n全部完成！修复原例句={patched_count} 处 | 未知读音={len(all_unknown)} | "
        f"缺词义汉字词={missing_m}"
    )
    if all_unknown:
        print("仍存在未知读音:", all_unknown)
    print(f"数字/量词抽检清单已写入 tools\\num_reading_audit.txt（共 {len(all_num)} 项）")


if __name__ == "__main__":
    main()
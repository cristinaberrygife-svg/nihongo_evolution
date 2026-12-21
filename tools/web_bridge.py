import argparse
import json
import re
import sys
from collections import Counter
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")

import gen_jlpt_pipeline as gp

PROMPT_ROOT = Path("tools/web_prompts")
INBOX_ROOT = Path("tools/web_inbox")


def web_specs(level: str) -> list[dict]:
    reading_len = "150～230字" if level == "N3" else "180～280字"
    return [
        {
            "key": "01_vocab",
            "category": "vocab",
            "cat_code": "v",
            "subType": "context_vocab",
            "count": 15,
            "desc": (
                "共15道文字词汇题：\n"
                "- 第1～5题 subType=\"kanji_reading\"：3道汉字读音 + 2道假名写汉字（用「」标出目标词，干扰项考长短音/浊音/形近字/音训读混淆）。\n"
                "- 第6～10题 subType=\"context_vocab\"：5道上下文选词（（ ）挖空，4个同词性选项，考搭配/自动他动/方向性/副词呼应）。\n"
                "- 第11～15题 subType=\"paraphrase_usage\"：3道近义替换（用「」标出目标词）+ 2道词语正确用法（给出4个独立句子选最自然的一项）。"
            ),
        },
        {
            "key": "02_grammar",
            "category": "grammar",
            "cat_code": "g",
            "subType": "grammar_choice",
            "count": 10,
            "desc": (
                "共10道文法题：\n"
                "- 第1～7题 subType=\"grammar_choice\"：句子/短对话文法填空（（ ）挖空，考接续限制、部分/绝对否定、后项意志限制、相似句型辨析）。\n"
                "- 第8～10题 subType=\"star_order\"：星号排序题（题干严格使用 ___ ___ ★ ___ 四个空位）。"
                "务必用固定接续锁死语序，避开副词/修饰语可换位的双解结构；解析中写出完整正确句子。"
            ),
        },
        {
            "key": "03_reading",
            "category": "reading",
            "cat_code": "r",
            "subType": "short_reading",
            "count": 5,
            "desc": (
                f"共5道短篇读解（每篇 passage 独立且为 {reading_len} 自然日语）：\n"
                "- 第1～3题：实用类（通知/邮件/公告/备忘录），至少含1处「ただし/なお/のみ」限定条件；正解须同义改写，干扰项偷换范围/条件反转/绝对化。\n"
                "- 第4～5题：随笔/观点类，考作者主张或原因（筆者が言いたいこと／理由）；正文需含转折（しかし/確かに…だが）。"
            ),
        },
        {
            "key": "04_listening_dialog",
            "category": "listening",
            "cat_code": "l",
            "subType": "task_comprehension",
            "count": 7,
            "desc": (
                "共7道对话听力（audioTurns 须含 5～7 句自然男女口语对话 + 最后 1 条 role=\"narrator\" 的日语提问）：\n"
                "- 第1～4题 subType=\"task_comprehension\"：课题理解，每题至少埋2个陷阱（被否定的提议、他人分工、先后顺序「まず」、临时改期）。\n"
                "- 第5～7题 subType=\"point_comprehension\"：要点理解，考原因/改变主意后的结论/条件比较，答案同义改写。\n"
                "同一说话人的敬简体语体必须前后严格一致。"
            ),
        },
        {
            "key": "05_listening_qr",
            "category": "listening",
            "cat_code": "l",
            "subType": "quick_response",
            "count": 3,
            "desc": (
                "共3道即时应答（subType=\"quick_response\"）：\n"
                "- audioTurns 含 1 句自然口语发言（male 或 female）。\n"
                "- prompt 固定为「次の発言に対する返事として最も自然なものはどれか。」\n"
                "- 4个短口语选项长度接近，避免字面重复原词的白给项，重点考委婉拒绝、寒暄与敬语视角。"
            ),
        },
    ]


def _to_int(v, default=None):
    if isinstance(v, bool):
        return default
    if isinstance(v, (int, float)):
        return int(v)
    if isinstance(v, str) and re.fullmatch(r"\s*-?\d+\s*", v):
        return int(v.strip())
    return default


def _read_inbox_file(folder: Path, stem: str) -> Path | None:
    for ext in (".json", ".txt"):
        p = folder / f"{stem}{ext}"
        if p.exists() and p.read_text(encoding="utf-8", errors="ignore").strip():
            return p
    return None


def _paper_dir(root: Path, level: str, paper: int) -> Path:
    d = root / f"{level.lower()}_mock_{paper:02d}"
    d.mkdir(parents=True, exist_ok=True)
    return d


def _staging_file(level: str, paper: int) -> Path:
    gp.STAGING_DIR.mkdir(parents=True, exist_ok=True)
    return gp.STAGING_DIR / f"{level.lower()}_mock_{paper:02d}.json"


def _write_blind_qa_prompts(level: str, paper: int, questions: list[dict], chunk_size: int, prefix: str = "qa"):
    pdir = _paper_dir(PROMPT_ROOT, level, paper)
    # 清理同类旧盲审文件，避免混淆
    for old in pdir.glob(f"{prefix}_*.txt"):
        old.unlink()

    pending = [q for q in questions if q.get("qaStatus") != "passed"]
    if not pending:
        print("没有待盲审的题目。")
        return

    total_chunks = (len(pending) + chunk_size - 1) // chunk_size
    for ci in range(total_chunks):
        chunk = pending[ci * chunk_size : (ci + 1) * chunk_size]
        blind_items = [
            {
                "id": q["id"],
                "level": q["level"],
                "category": q["category"],
                "subType": q.get("subType"),
                "passage": q.get("passage"),
                "audioScript": q.get("audioScript"),
                "audioTurns": q.get("audioTurns"),
                "prompt": q["prompt"],
                "options": q["options"],
            }
            for q in chunk
        ]
        prompt_text = f"""你是极其严苛的 {level} 日语母语审题考官。
下面给你 {len(blind_items)} 道原创模拟题（你看不到原答案），请逐题独立作答并严格审查：
1. 独立给出你认为唯一的正确答案下标 answerIndex（0~3）。
2. 检查日语自然度 naturalness（1~5）、难度匹配度 levelFit（1~5）、是否存在双解或无解歧义 ambiguity（true/false）、干扰项质量 trapQuality（1~5，是否太白给）。
3. 若 subType="star_order"，务必枚举所有看似合理的排列，填写 validOrdersCount（仅 1 种自然正确语序填 1，超过 1 种或无解填实际数量）。
4. 若 category="listening"，重点检查同一说话人敬体/简体语体是否前后一致 registerConsistent（true/false），以及只听不看原文是否像自然口语。

请只输出合法 JSON 对象（不要额外解释）：
{{
  "results": [
    {{
      "id": "原题id",
      "answerIndex": 0,
      "naturalness": 5,
      "levelFit": 5,
      "ambiguity": false,
      "trapQuality": 4,
      "validOrdersCount": 1,
      "registerConsistent": true,
      "reason": "简短中文说明（如有双解/语体跳跃/病句请指出）"
    }}
  ]
}}

待审题目：
{json.dumps(blind_items, ensure_ascii=False, indent=2)}
"""
        out_path = pdir / f"{prefix}_{ci + 1:02d}.txt"
        out_path.write_text(prompt_text, encoding="utf-8")
        print(f"  已生成盲审提示词: {out_path} ({len(blind_items)} 题)")


def cmd_export(level: str, paper: int):
    pdir = _paper_dir(PROMPT_ROOT, level, paper)
    idir = _paper_dir(INBOX_ROOT, level, paper)
    words, grammars = gp.load_seeds(level, paper)
    sys_rule = gp.GENERATOR_SYS_TEMPLATE.format(level=level)

    seed_hint = (
        f"本套卷（模拟卷 {paper:02d}）专属考点参考切片（若某项本身不自然请忽略，改用本级标准考点）：\n"
        f"参考词汇：{', '.join(words[:24])}\n"
        f"参考文法：{', '.join(grammars[:14])}"
    )

    specs = web_specs(level)
    for spec in specs:
        targets = gp.assign_target_indices(level, paper, spec["key"], spec["count"])
        content = f"""{sys_rule}

本次任务：生成 {spec['count']} 道 {level} 原创仿真题。
{spec['desc']}

为防止答案位置扎堆，请将这 {spec['count']} 道题的 correctIndex 依次设为：{targets}（0~3 分别对应 options 第 1~4 项）。

{seed_hint}

返回 JSON 格式（严格保持字段名，数组长度严格为 {spec['count']}）：
{{
  "questions": [
    {{
      "subType": "{spec['subType']}",
      "trapDesign": {{"corePoint": "核心考点", "d1": "干扰项1陷阱", "d2": "干扰项2陷阱", "d3": "干扰项3陷阱"}},
      "passage": null,
      "audioTurns": [{{"role": "female", "text": "..."}}, {{"role": "male", "text": "..."}}, {{"role": "narrator", "text": "..."}}],
      "prompt": "100%纯日语题干（严禁中文提示）",
      "options": ["选项1", "选项2", "选项3", "选项4"],
      "correctIndex": {targets[0]},
      "explanation": "简洁中文解析：直接引用日语选项原词说明正误与干扰项陷阱",
      "grammarPoint": "文法题填写，其余填 null",
      "connection": "文法题填写，其余填 null",
      "usage": "文法题填写，其余填 null",
      "similarComparison": null,
      "exampleSentence": null
    }}
  ]
}}
注意：非听力题 audioTurns 设为 null；非阅读题 passage 设为 null。若输出较长请保持完整合法 JSON。"""
        out_path = pdir / f"{spec['key']}.txt"
        out_path.write_text(content, encoding="utf-8")

    print(f"已导出 {len(specs)} 份出题提示词到: {pdir}")
    print(f"请在网页端逐份生成，把回复原样粘贴保存为同名的 .txt 或 .json 放入: {idir}")
    print(f"全部放好后运行: python .\\tools\\web_bridge.py import --level {level} --paper {paper}")


def cmd_import(level: str, paper: int, qa_chunk: int):
    idir = _paper_dir(INBOX_ROOT, level, paper)
    specs = web_specs(level)
    cat_counters = {"v": 0, "g": 0, "r": 0, "l": 0}
    questions = []
    done_keys = []
    missing = []

    for spec in specs:
        fpath = _read_inbox_file(idir, spec["key"])
        if not fpath:
            missing.append(spec["key"])
            continue
        raw = fpath.read_text(encoding="utf-8")
        try:
            parsed = gp.extract_json(raw)
        except Exception as e:
            print(f"[解析失败] {fpath.name}: {e}")
            missing.append(spec["key"])
            continue

        items = parsed.get("questions", parsed) if isinstance(parsed, dict) else parsed
        if not isinstance(items, list) or not items:
            print(f"[格式异常] {fpath.name}: 未找到 questions 数组")
            missing.append(spec["key"])
            continue

        for item in items:
            if not isinstance(item, dict):
                continue
            item["correctIndex"] = _to_int(item.get("correctIndex"), item.get("correctIndex"))
            # 兜底修正 subType，防止模型漏标星号排序题
            if spec["category"] == "grammar" and "★" in str(item.get("prompt", "")):
                item["subType"] = "star_order"
            if spec["key"] == "05_listening_qr":
                item["subType"] = "quick_response"
            cat_counters[spec["cat_code"]] += 1
            nq = gp.normalize_question(item, level, paper, spec, seq=cat_counters[spec["cat_code"]])
            questions.append(nq)
        done_keys.append(spec["key"])
        print(f"[已导入] {fpath.name} -> {len(items)} 题")

    if not questions:
        raise SystemExit(f"未在 {idir} 找到任何有效回复文件。")

    # 先跑一次本地硬规则预检
    hard_fail = 0
    seen_prompts = set()
    for q in questions:
        errs = gp.hard_check(q)
        p_norm = (q.get("prompt") or "").strip()
        if p_norm in seen_prompts and q.get("subType") != "quick_response":
            errs.append("题干与本卷其他题重复")
        seen_prompts.add(p_norm)
        if errs:
            hard_fail += 1
            q["qaNote"] = "硬规则预检提醒: " + "; ".join(errs)

    st_file = _staging_file(level, paper)
    state = {"doneKeys": done_keys, "questions": questions}
    st_file.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")

    dist = Counter(q["correctIndex"] for q in questions if isinstance(q.get("correctIndex"), int))
    print(f"\n暂存已写入: {st_file}（共 {len(questions)} 题，硬规则预检提示 {hard_fail} 题，答案分布 {dict(sorted(dist.items()))}）")
    if missing:
        print(f"尚未导入/解析失败的批次: {missing}")

    print("\n正在生成脱敏盲审提示词（请新开无历史对话窗口或用另一模型审查）：")
    _write_blind_qa_prompts(level, paper, questions, qa_chunk, prefix="qa")
    print(f"盲审结果请保存为 qa_01.txt / qa_02.txt ... 放入: {idir}")
    print(f"保存后运行: python .\\tools\\web_bridge.py apply-qa --level {level} --paper {paper}")


def _write_repair_prompt(level: str, paper: int, failed_qs: list[tuple[dict, str]]):
    if not failed_qs:
        return
    pdir = _paper_dir(PROMPT_ROOT, level, paper)
    payload = []
    for q, reason in failed_qs:
        clean = {k: v for k, v in q.items() if k not in ("qaStatus", "qaNote")}
        payload.append({"failureReason": reason, "question": clean})

    prompt_text = f"""{gp.GENERATOR_SYS_TEMPLATE.format(level=level)}

下面有 {len(failed_qs)} 道 {level} 模拟题未通过严苛盲审。请严格保留每题原有的 id、category、subType，彻底重写或修复其缺陷（不要只改标点）：
只输出合法 JSON 对象：
{{
  "questions": [ ... 修复后的题目对象（须包含 id 与全部原字段） ... ]
}}

待返修题目：
{json.dumps(payload, ensure_ascii=False, indent=2)}
"""
    out_path = pdir / "repair_needed.txt"
    out_path.write_text(prompt_text, encoding="utf-8")
    print(f"已导出返修提示词: {out_path}（{len(failed_qs)} 题）")
    print(f"把返修回复存为 repair_reply.txt 放入 inbox 后运行: python .\\tools\\web_bridge.py apply-repair --level {level} --paper {paper}")


def cmd_apply_qa(level: str, paper: int):
    st_file = _staging_file(level, paper)
    if not st_file.exists():
        raise SystemExit(f"找不到暂存文件: {st_file}，请先运行 import")
    idir = _paper_dir(INBOX_ROOT, level, paper)

    # 读取所有 qa_*.json / qa_*.txt 回复
    review_map: dict[str, dict] = {}
    qa_files = sorted(
        p for p in idir.iterdir()
        if p.is_file() and p.suffix in (".json", ".txt") and p.stem.startswith("qa_")
    )
    if not qa_files:
        raise SystemExit(f"在 {idir} 未找到 qa_*.txt 或 qa_*.json 盲审回复文件")

    for f in qa_files:
        try:
            parsed = gp.extract_json(f.read_text(encoding="utf-8"))
        except Exception as e:
            print(f"[盲审文件解析失败] {f.name}: {e}")
            continue
        items = parsed.get("results", parsed.get("reviews", parsed)) if isinstance(parsed, dict) else parsed
        if not isinstance(items, list):
            print(f"[盲审文件格式异常] {f.name}")
            continue
        for r in items:
            if isinstance(r, dict) and r.get("id"):
                review_map[str(r["id"]).strip()] = r
        print(f"[已读取盲审] {f.name} -> {len(items)} 条")

    state = json.loads(st_file.read_text(encoding="utf-8"))
    qs = state.get("questions", [])
    seen_prompts = set()
    passed = 0
    failed_qs: list[tuple[dict, str]] = []

    for q in qs:
        if q.get("qaStatus") == "passed":
            passed += 1
            seen_prompts.add((q.get("prompt") or "").strip())
            continue

        errs = gp.hard_check(q)
        p_norm = (q.get("prompt") or "").strip()
        if p_norm in seen_prompts and q.get("subType") != "quick_response":
            errs.append("题干重复")
        if errs:
            q["qaStatus"] = "rejected"
            q["qaNote"] = "硬规则未过: " + "; ".join(errs)
            failed_qs.append((q, q["qaNote"]))
            continue

        res = review_map.get(q["id"])
        if not res:
            q["qaStatus"] = "needs_review"
            q["qaNote"] = "未找到该题盲审结果"
            failed_qs.append((q, q["qaNote"]))
            continue

        ci = q["correctIndex"]
        ans = _to_int(res.get("answerIndex"), -1)
        nat = _to_int(res.get("naturalness"), 0)
        fit = _to_int(res.get("levelFit"), 0)
        trap = _to_int(res.get("trapQuality"), 4)
        amb = bool(res.get("ambiguity", True))
        reason = str(res.get("reason", "")).strip()

        fails = []
        if ans != ci:
            fails.append(f"盲答={ans}≠原答={ci}")
        if nat < 4:
            fails.append(f"自然度({nat}/5)")
        if fit < 4:
            fails.append(f"级别匹配({fit}/5)")
        if amb:
            fails.append("双解/歧义")
        if trap < 3:
            fails.append(f"干扰项偏弱({trap}/5)")
        if q.get("subType") == "star_order":
            vo = _to_int(res.get("validOrdersCount"), 2)
            if vo != 1:
                fails.append(f"排序非唯一解(validOrdersCount={vo})")
        if q.get("category") == "listening" and res.get("registerConsistent") is False:
            fails.append("敬简体语体跳跃")

        if fails:
            q["qaStatus"] = "rejected"
            q["qaNote"] = f"盲审未过: {'; '.join(fails)} | {reason}"
            failed_qs.append((q, q["qaNote"]))
        else:
            q["qaStatus"] = "passed"
            q["qaNote"] = f"网页盲审通过(自然度{nat}/匹配{fit})"
            seen_prompts.add(p_norm)
            passed += 1

    st_file.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    dist = Counter(q["correctIndex"] for q in qs if q.get("qaStatus") == "passed")
    print(f"\n盲审结果已应用：通过 {passed}/{len(qs)} 题，未过/待审 {len(failed_qs)} 题 | 答案分布 {dict(sorted(dist.items()))}")

    if failed_qs:
        print("未通过题目：")
        for q, r in failed_qs:
            print(f"  ✗ {q['id']} | {r}")
        _write_repair_prompt(level, paper, failed_qs)
    if passed > 0:
        print(f"\n可合并通过题目: python .\\tools\\gen_jlpt_pipeline.py merge --level {level} --paper {paper}")


def cmd_apply_repair(level: str, paper: int, qa_chunk: int):
    st_file = _staging_file(level, paper)
    if not st_file.exists():
        raise SystemExit(f"找不到暂存文件: {st_file}")
    idir = _paper_dir(INBOX_ROOT, level, paper)
    rpath = _read_inbox_file(idir, "repair_reply")
    if not rpath:
        raise SystemExit(f"请在 {idir} 保存 repair_reply.txt 或 repair_reply.json")

    parsed = gp.extract_json(rpath.read_text(encoding="utf-8"))
    items = parsed.get("questions", parsed) if isinstance(parsed, dict) else parsed
    if not isinstance(items, list) or not items:
        raise SystemExit("repair_reply 格式异常：未找到 questions 数组")

    state = json.loads(st_file.read_text(encoding="utf-8"))
    qs = state.get("questions", [])
    idx_by_id = {q["id"]: i for i, q in enumerate(qs)}
    updated = 0

    for item in items:
        if not isinstance(item, dict) or not item.get("id"):
            continue
        qid = str(item["id"]).strip()
        if qid not in idx_by_id:
            print(f"[跳过未知ID] {qid}")
            continue
        orig = qs[idx_by_id[qid]]
        item["correctIndex"] = _to_int(item.get("correctIndex"), item.get("correctIndex"))
        spec = {
            "category": orig["category"],
            "cat_code": orig["category"][0],
            "subType": item.get("subType") or orig.get("subType") or orig["category"],
        }
        nq = gp.normalize_question(item, level, paper, spec, forced_id=qid)
        qs[idx_by_id[qid]] = nq
        updated += 1

    st_file.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"已更新 {updated} 道返修题目，正在生成复审提示词（qa_recheck_*.txt）：")
    _write_blind_qa_prompts(level, paper, qs, qa_chunk, prefix="qa_recheck")
    print("把复审回复存为 qa_recheck_01.txt 后再次运行 apply-qa 即可。")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("action", choices=["export", "import", "apply-qa", "apply-repair"])
    p.add_argument("--level", required=True, choices=["N5", "N4", "N3", "N2", "N1"])
    p.add_argument("--paper", type=int, default=1)
    p.add_argument("--qa-chunk", type=int, default=15)
    args = p.parse_args()

    if args.action == "export":
        cmd_export(args.level, args.paper)
    elif args.action == "import":
        cmd_import(args.level, args.paper, args.qa_chunk)
    elif args.action == "apply-qa":
        cmd_apply_qa(args.level, args.paper)
    else:
        cmd_apply_repair(args.level, args.paper, args.qa_chunk)


if __name__ == "__main__":
    main()
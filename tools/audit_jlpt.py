import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")

bank_path = Path("assets/data/jlpt_bank.json")
data = json.loads(bank_path.read_text(encoding="utf-8"))
qs = data.get("questions", [])

print(f"\n=== 题库总览 (version={data.get('version')}, total={len(qs)}) ===")
if qs:
    print("现有字段:", list(qs[0].keys()))

by_lv_cat = defaultdict(Counter)
sessions = Counter()
issues = Counter()
sample_issues = defaultdict(list)

cn_hint = re.compile(r"选择|正确|哪个|哪些|什么|意思|对.{0,3}说|下面|填入|根据|请选|对话中|短文中|“")
opt_prefix = re.compile(r"^[A-Da-d]\s*[:：\.、\)]")
exp_letter = re.compile(r"(?:正确答案是|答案是|正解は)\s*([A-D])")
letters = ["A", "B", "C", "D"]

ids = set()
prompts_seen = set()

for q in qs:
    qid = q.get("id", "")
    lv = q.get("level", "?")
    cat = q.get("category", "?")
    sess = q.get("examSession", "?")
    by_lv_cat[lv][cat] += 1
    sessions[f"{lv}|{sess}"] += 1

    if qid in ids:
        issues["重复ID"] += 1
    ids.add(qid)

    prompt = (q.get("prompt") or "").strip()
    if not prompt:
        issues["空题干"] += 1
    elif cn_hint.search(prompt):
        issues["题干含中文提示"] += 1
        if len(sample_issues["题干含中文提示"]) < 2:
            sample_issues["题干含中文提示"].append(f"{qid}: {prompt}")

    opts = q.get("options") or []
    if len(opts) != 4:
        issues["选项非4个"] += 1
    if any(opt_prefix.match(str(o).strip()) for o in opts):
        issues["选项带A/B/C/D前缀"] += 1
    if len(set(str(o).strip() for o in opts)) < len(opts):
        issues["选项内容重复"] += 1

    ci = q.get("correctIndex")
    if not isinstance(ci, int) or not (0 <= ci < len(opts)):
        issues["correctIndex越界"] += 1
    else:
        exp = (q.get("explanation") or "").strip()
        m = exp_letter.search(exp)
        if m and m.group(1) != letters[ci]:
            issues["解析字母与correctIndex冲突"] += 1
            sample_issues["解析字母与correctIndex冲突"].append(f"{qid}: idx={ci}({letters[ci]}) vs exp={m.group(1)}")

    if cat == "listening":
        script = (q.get("audioScript") or "").strip()
        turns = re.findall(r"(?:男|女|A|B)[：:]", script)
        if len(script) < 40 or len(turns) <= 2:
            issues["听力对话过短(<=2句或<40字)"] += 1
        if not q.get("audioUrl"):
            issues["听力未绑定audioUrl"] += 1

    if prompt in prompts_seen:
        issues["题干完全重复"] += 1
    prompts_seen.add(prompt)

print("\n=== 各级别 × 板块题量 ===")
for lv in ["N5", "N4", "N3", "N2", "N1"]:
    c = by_lv_cat.get(lv, {})
    total_lv = sum(c.values())
    print(f"  {lv}: 共{total_lv:3d}题 | {dict(c)}")

print("\n=== 现有试卷/场次 (level|examSession) ===")
for k, v in sorted(sessions.items()):
    print(f"  {k}: {v}题")

print("\n=== 问题体检结果 ===")
for k, v in issues.most_common():
    print(f"  - {k}: {v}题")
    for s in sample_issues.get(k, []):
        print(f"      示例: {s}")
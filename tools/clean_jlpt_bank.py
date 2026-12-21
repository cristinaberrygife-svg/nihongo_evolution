import json
import re
import shutil
import sys
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")

bank_path = Path("assets/data/jlpt_bank.json")
backup_path = Path("assets/data/jlpt_bank.bak.json")
if not backup_path.exists():
    shutil.copy2(bank_path, backup_path)
    print(f"已创建备份: {backup_path}")

data = json.loads(bank_path.read_text(encoding="utf-8"))
qs = data.get("questions", [])
prefix_re = re.compile(r"^[A-Da-d]\s*[:：\.、\)]\s*")

cleaned_opts = 0
for q in qs:
    opts = q.get("options") or []
    new_opts = []
    changed = False
    for o in opts:
        s = str(o).strip()
        s2 = prefix_re.sub("", s).strip()
        if s2 != s:
            changed = True
        new_opts.append(s2)
    if changed:
        cleaned_opts += 1
        q["options"] = new_opts

    # 补充默认字段，兼容后续按整卷/板块隔离
    if not q.get("paperId"):
        q["paperId"] = f"{q.get('level', 'xx').lower()}_starter"
    if not q.get("source"):
        q["source"] = "legacy"

data["total"] = len(qs)
bank_path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
print(f"清洗完成！共去除 {cleaned_opts} 道题的选项字母前缀，当前总题数 {len(qs)}。")
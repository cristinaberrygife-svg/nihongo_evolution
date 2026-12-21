import argparse
import json
import os
import random
import re
import shutil
import sys
import time
import urllib.error
import urllib.request
from collections import Counter
from datetime import datetime
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")

STAGING_DIR = Path("tools/staging")
BACKUP_DIR = Path("tools/backups")
BANK_PATH = Path("assets/data/jlpt_bank.json")

OPT_PREFIX_RE = re.compile(r"^[A-Da-d1-4]\s*[:：\.、\)]\s*")
CN_HINT_RE = re.compile(
    r"选择|正确|哪个|哪些|什么|意思|对.{0,3}说|下面|填入|根据|请选|对话中|短文中|选项|题意|选出"
)
# 仅包含明确非日语常用汉字的简体字符（避免误伤 那/把/会/発/体/国/学 等日语汉字）
SIMPLIFIED_CN_RE = re.compile(r"[这们为说对话选错吗呢吧过进还让给问时电车买见闻请题项认]")
ROLE_PREFIX_RE = re.compile(
    r"^(?:男|女|男性|女性|男声|女声|旁白|質問|ナレーター|A|B)\s*[：:]\s*"
)


def get_llm_config(prefer_qa: bool = False) -> tuple[str, str, str]:
    if prefer_qa and os.environ.get("QA_API_KEY", "").strip():
        base = os.environ.get("QA_API_BASE", os.environ.get("LLM_API_BASE", "")).strip().rstrip("/")
        key = os.environ.get("QA_API_KEY", "").strip()
        model = os.environ.get("QA_MODEL", os.environ.get("LLM_MODEL", "")).strip()
        if base and key and model:
            return base, key, model

    base = os.environ.get("LLM_API_BASE", "").strip().rstrip("/")
    key = os.environ.get("LLM_API_KEY", "").strip()
    model = os.environ.get("LLM_MODEL", "").strip()
    if not (base and key and model):
        raise SystemExit(
            "请先在当前 PowerShell 设置环境变量：\n"
            '  $env:LLM_API_BASE = "https://你的接口地址/v1"\n'
            '  $env:LLM_API_KEY  = "你的API_Key"\n'
            '  $env:LLM_MODEL    = "你的模型名"\n'
            "（可选：设置 QA_API_BASE / QA_API_KEY / QA_MODEL 用于跨模型交叉盲审）"
        )
    return base, key, model


def call_llm(
    messages: list[dict],
    temperature: float = 0.6,
    prefer_qa: bool = False,
    timeout: int = 120,
) -> str:
    base, key, model = get_llm_config(prefer_qa=prefer_qa)
    url = f"{base}/chat/completions"
    payload = {
        "model": model,
        "messages": messages,
        "temperature": temperature,
    }
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=body,
        headers={
            "Authorization": f"Bearer {key}",
            "Content-Type": "application/json",
            "User-Agent": "nihongo-evolution-pipeline/2.0",
        },
        method="POST",
    )
    last_err = ""
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            return data["choices"][0]["message"]["content"]
        except urllib.error.HTTPError as e:
            err_text = e.read().decode("utf-8", errors="ignore")[:300]
            last_err = f"HTTP {e.code}: {err_text}"
        except Exception as e:
            last_err = str(e)
        time.sleep(1.8 * (attempt + 1))
    raise RuntimeError(f"LLM 调用失败: {last_err}")


def extract_json(text: str):
    s = text.strip()
    if s.startswith("```"):
        s = re.sub(r"^```(?:json)?\s*", "", s, flags=re.IGNORECASE)
        s = re.sub(r"\s*```$", "", s)
    try:
        return json.loads(s)
    except Exception:
        for left, right in [("{", "}"), ("[", "]")]:
            i = s.find(left)
            j = s.rfind(right)
            if i != -1 and j > i:
                return json.loads(s[i : j + 1])
        raise


def slice_pool(pool: list[str], paper: int, total_papers: int, take: int) -> list[str]:
    if not pool:
        return []
    n = len(pool)
    idx = (paper - 1) % total_papers
    chunk_size = max(take, (n + total_papers - 1) // total_papers)
    start = (idx * chunk_size) % n
    out = []
    for k in range(min(take, n)):
        out.append(pool[(start + k) % n])
    return out


def load_seeds(level: str, paper: int) -> tuple[list[str], list[str]]:
    lv = level.lower()
    vocab_file = Path(f"assets/data/{lv}.json")
    grammar_file = Path(f"assets/data/grammar_{lv}.json")

    words = []
    if vocab_file.exists():
        raw_v = json.loads(vocab_file.read_text(encoding="utf-8"))
        pool = []
        for x in raw_v:
            w = (x.get("word") or x.get("expression") or "").strip()
            m = (x.get("meaning") or "").strip()
            if w:
                pool.append(f"{w}（{m}）" if m else w)
        rng_v = random.Random(f"{lv}_vocab_partition_v2")
        rng_v.shuffle(pool)
        words = slice_pool(pool, paper, 10, 32)

    grammars = []
    if grammar_file.exists():
        raw_g = json.loads(grammar_file.read_text(encoding="utf-8"))
        pool = []
        for x in raw_g:
            p = (x.get("pattern") or x.get("grammar") or x.get("title") or "").strip()
            m = (x.get("meaning") or "").strip()
            if p:
                pool.append(f"{p}（{m}）" if m else p)
        rng_g = random.Random(f"{lv}_grammar_partition_v2")
        rng_g.shuffle(pool)
        grammars = slice_pool(pool, paper, 10, 18)

    return words, grammars


def build_batch_specs(level: str, test_mode: bool) -> list[dict]:
    reading_len = "150～230字" if level == "N3" else "180～280字"
    if test_mode:
        return [
            {
                "key": "vocab_test",
                "category": "vocab",
                "cat_code": "v",
                "subType": "context_vocab",
                "count": 1,
                "desc": "1道文脈規定（上下文选词）。4个同词性选项，设计方向反转/搭配错误/近义混淆陷阱，不要出白给题。",
            },
            {
                "key": "grammar_test",
                "category": "grammar",
                "cat_code": "g",
                "subType": "grammar_choice",
                "count": 1,
                "desc": "1道句子文法选择。4个选项都能接在空位附近，重点考接续限制、部分否定/绝对否定差异或相似句型语境辨析。",
            },
            {
                "key": "grammar_star_test",
                "category": "grammar",
                "cat_code": "g",
                "subType": "star_order",
                "count": 1,
                "desc": "1道星号排序题（题干含 ___ ___ ★ ___，4个日语短语片段）。务必先自检全部排列确保仅1种自然语序；correctIndex 指向 ★ 位置；解析写出完整语序。",
            },
            {
                "key": "reading_test",
                "category": "reading",
                "cat_code": "r",
                "subType": "short_reading",
                "count": 1,
                "desc": f"1道短篇通知/邮件读解（passage {reading_len}，自然日语）。正确选项必须同义改写，禁止照抄原句；3个干扰项分别采用偷换范围、条件反转、以偏概全。",
            },
            {
                "key": "listening_test",
                "category": "listening",
                "cat_code": "l",
                "subType": "task_comprehension",
                "count": 1,
                "desc": "1道课题理解听力（audioTurns 含 5～7 句自然男女口语对话 + 最后 1 条 role='narrator' 的日语提问，含「まず」等顺序词）。强制加入条件反转、他人分工排除、后续步骤干扰；上下级/朋友敬简体必须前后严格一致。",
            },
        ]

    return [
        {
            "key": "vocab_1",
            "category": "vocab",
            "cat_code": "v",
            "subType": "kanji_reading",
            "count": 5,
            "desc": "3道汉字读音 + 2道假名写汉字（用「」标出目标词）。干扰项必须设陷：长短音、浊音/半浊音、连浊、形近汉字或音训读混淆。",
        },
        {
            "key": "vocab_2",
            "category": "vocab",
            "cat_code": "v",
            "subType": "context_vocab",
            "count": 5,
            "desc": "5道上下文选词（用（ ）挖空）。4个选项必须同词性且难度相近，重点考查动宾搭配、自动他动/方向性差异（如預かる/預ける）或副词呼应。",
        },
        {
            "key": "vocab_3",
            "category": "vocab",
            "cat_code": "v",
            "subType": "paraphrase_usage",
            "count": 5,
            "desc": "3道近义替换（用「」标出目标词，替换词须贴合原句语境）+ 2道词语正确用法（给出4个独立句子，选出目标词使用最自然的一项）。",
        },
        {
            "key": "grammar_1",
            "category": "grammar",
            "cat_code": "g",
            "subType": "grammar_choice",
            "count": 5,
            "desc": "5道句子文法填空（用（ ）挖空）。考点须贴合该级别核心文法（接续限制、部分否定/绝对否定、后项意志限制、授受/敬语/使役被动、相似句型辨析）。",
        },
        {
            "key": "grammar_2",
            "category": "grammar",
            "cat_code": "g",
            "subType": "grammar_choice",
            "count": 2,
            "desc": "2道短对话/复合句文法填空，考查呼应关系（副词呼应、逆接/顺接逻辑或书面/口语体一致性）。",
        },
        {
            "key": "grammar_star",
            "category": "grammar",
            "cat_code": "g",
            "subType": "star_order",
            "count": 3,
            "desc": "3道星号排序题（题干严格使用 ___ ___ ★ ___ 四个空位，禁止多空少空）。优先利用固定接续锁死语序，避开副词/修饰语可任意换位的双解结构；解析中必须给出完整正确句子。",
        },
        {
            "key": "reading_1",
            "category": "reading",
            "cat_code": "r",
            "subType": "short_reading",
            "count": 3,
            "desc": f"3道实用类短篇读解（通知/邮件/公告/备忘录，每篇 passage 独立且为 {reading_len}）。至少含1处「ただし/なお/のみ」限定条件；正确项做同义改写，干扰项用偷换时间/楼层/条件反转/绝对化。",
        },
        {
            "key": "reading_2",
            "category": "reading",
            "cat_code": "r",
            "subType": "short_reading",
            "count": 2,
            "desc": f"2道随笔/观点类短篇读解（每篇 passage 独立且为 {reading_len}）。题干考作者主张或原因（筆者が言いたいこと／理由）；正文需含转折（しかし/確かに…だが）避免直白划原句。",
        },
        {
            "key": "listening_1",
            "category": "listening",
            "cat_code": "l",
            "subType": "task_comprehension",
            "count": 4,
            "desc": "4道课题理解（audioTurns 含 5～7 句自然男女口语对话 + 最后 1 条 role='narrator' 的日语提问）。每题至少埋入2个真实陷阱（被否定的提议、他人分工、先后顺序、临时改期），且敬简体语体前后严格一致。",
        },
        {
            "key": "listening_2",
            "category": "listening",
            "cat_code": "l",
            "subType": "point_comprehension",
            "count": 3,
            "desc": "3道要点理解（audioTurns 含 5～7 句自然对话 + 最后 1 条 narrator 提问）。考查原因、改变主意后的结论、或条件比较；答案须同义改写，不要照搬对话原词。",
        },
        {
            "key": "listening_3",
            "category": "listening",
            "cat_code": "l",
            "subType": "quick_response",
            "count": 3,
            "desc": "3道即时应答（audioTurns 含 1 句自然口语发言；prompt 固定为「次の発言に対する返事として最も自然なものはどれか。」）。4个短口语选项长度接近，避免字面重复原词的白给答案，重点考语用得体度、委婉拒绝、寒暄与敬语视角。",
        },
    ]


def assign_target_indices(level: str, paper: int, key: str, count: int) -> list[int]:
    rng = random.Random(f"{level}_{paper}_{key}_ans_v2")
    pool = [0, 1, 2, 3]
    out = []
    while len(out) < count:
        rng.shuffle(pool)
        out.extend(pool)
    return out[:count]


def normalize_question(
    q: dict, level: str, paper: int, spec: dict, forced_id: str | None = None, seq: int = 1
) -> dict:
    qid = forced_id or f"{level.lower()}_m{paper:02d}_{spec['cat_code']}_{seq:03d}"
    paper_id = f"{level.lower()}_mock_{paper:02d}"
    exam_session = f"模拟卷 {paper:02d}"

    opts = [OPT_PREFIX_RE.sub("", str(o).strip()).strip() for o in (q.get("options") or [])]

    audio_turns = []
    audio_script = q.get("audioScript")
    if spec["category"] == "listening":
        raw_turns = q.get("audioTurns") or []
        for t in raw_turns:
            if not isinstance(t, dict):
                continue
            role = str(t.get("role", "female")).strip().lower()
            if role not in ("male", "female", "narrator"):
                role = (
                    "male"
                    if "男" in role
                    else ("narrator" if "旁" in role or "narr" in role or "質" in role else "female")
                )
            txt = ROLE_PREFIX_RE.sub("", str(t.get("text", "")).strip()).strip()
            if txt:
                audio_turns.append({"role": role, "text": txt})
        if audio_turns:
            role_label = {"male": "男", "female": "女", "narrator": "質問"}
            audio_script = "\n".join(f"{role_label[t['role']]}：{t['text']}" for t in audio_turns)
    else:
        audio_script = None

    raw_ci = q.get("correctIndex")
    ci = int(raw_ci) if isinstance(raw_ci, (int, float)) and not isinstance(raw_ci, bool) else raw_ci

    return {
        "id": qid,
        "level": level,
        "paperId": paper_id,
        "examSession": exam_session,
        "category": spec["category"],
        "subType": q.get("subType") or spec["subType"],
        "passage": (str(q["passage"]).strip() if q.get("passage") else None),
        "audioScript": audio_script,
        "audioTurns": audio_turns if spec["category"] == "listening" else None,
        "audioUrl": None,
        "prompt": str(q.get("prompt", "")).strip(),
        "options": opts,
        "correctIndex": ci,
        "explanation": str(q.get("explanation", "")).strip(),
        "grammarPoint": q.get("grammarPoint") or None,
        "connection": q.get("connection") or None,
        "usage": q.get("usage") or None,
        "similarComparison": q.get("similarComparison") or None,
        "exampleSentence": q.get("exampleSentence") or None,
        "trapDesign": q.get("trapDesign") or None,
        "qaStatus": "pending",
        "source": "original_blueprint_ai",
    }


def hard_check(q: dict) -> list[str]:
    errs = []
    prompt = (q.get("prompt") or "").strip()
    opts = q.get("options") or []
    ci = q.get("correctIndex")
    cat = q.get("category")
    sub = q.get("subType") or ""

    if not prompt:
        errs.append("空题干")
    elif CN_HINT_RE.search(prompt) or SIMPLIFIED_CN_RE.search(prompt):
        errs.append(f"题干含中文提示或简体字: {prompt[:30]}")

    if len(opts) != 4:
        errs.append(f"选项数量为{len(opts)}(须为4)")
    elif any(not o for o in opts):
        errs.append("存在空选项")
    elif len(set(opts)) < 4:
        errs.append("选项重复")
    elif any(SIMPLIFIED_CN_RE.search(o) for o in opts):
        errs.append("选项含疑似简体中文")

    if not isinstance(ci, int) or not (0 <= ci < 4):
        errs.append(f"correctIndex越界: {ci}")
    elif sub != "star_order" and len(opts) == 4:
        lens = [len(o) for o in opts]
        other_avg = sum(lens[k] for k in range(4) if k != ci) / 3
        if other_avg >= 3 and lens[ci] >= other_avg * 3.0:
            errs.append(f"正确选项长度显著过长({lens[ci]}字 vs 均值{other_avg:.1f}字)，易一眼猜中")

    if len((q.get("explanation") or "").strip()) < 15:
        errs.append("解析过短或为空")

    if sub == "star_order":
        if "★" not in prompt:
            errs.append("星号排序题缺少★标记")
        if prompt.count("_") < 3 and prompt.count("＿") < 3:
            errs.append("星号排序题空位不足")

    if cat == "reading":
        passage = (q.get("passage") or "").strip()
        if len(passage) < 90:
            errs.append(f"读解短文过短({len(passage)}字)")
        elif SIMPLIFIED_CN_RE.search(passage):
            errs.append("读解短文含疑似简体中文")

    if cat == "listening":
        turns = q.get("audioTurns") or []
        if any(SIMPLIFIED_CN_RE.search(t.get("text", "")) for t in turns):
            errs.append("听力脚本含疑似简体中文")
        if sub == "quick_response":
            if not (1 <= len(turns) <= 3):
                errs.append(f"即时应答轮数异常({len(turns)}轮，应为1～3轮)")
        else:
            if len(turns) < 4:
                errs.append(f"听力对话轮数过少({len(turns)}轮，须>=4轮含提问)")
            if not any(t.get("role") in ("male", "female") for t in turns):
                errs.append("听力缺少男女角色对话")

    return errs


GENERATOR_SYS_TEMPLATE = """你是日本语能力考试（{level}）资深教研命题专家，专门编写高训练价值的原创 {level} 仿真变式题（严禁抄袭历年真题）。
硬性原则：
1. 所有题干（prompt）、短文（passage）、选项（options）和听力文本（audioTurns）必须是100%地道自然的日语，严禁夹杂任何简体中文或中文提示。
2. 禁止出“白给题”：每题必须先在 trapDesign 字段中写清核心考点与3个干扰项各自采用的考场陷阱（例如方向反转、部分否定/绝对否定混淆、同义改写、条件反转、偷换范围、他人分工排除、先后顺序陷阱、语体不得体），再据此写出正文。
3. 解析（explanation）用简洁精准的中文撰写，直接引用日语选项原词说明正误，避免只写“选A/选第2项”。
4. options 数组中严禁带 A:/B:/C:/D: 或 1./2. 前缀；4个选项长度尽量均衡。
5. 听力对话中，每个角色的敬体/简体语体必须前后严格一致，并适当融入自然口语衔接词（如 あのう、えっ、じゃあ、うーん）。
6. 只返回合法 JSON 对象，不要附加 Markdown 解释文字。"""


def build_blind_review_prompt(q: dict) -> tuple[str, dict]:
    level = q["level"]
    sub = q.get("subType") or ""
    cat = q["category"]

    payload = {
        "level": level,
        "category": cat,
        "subType": sub,
        "passage": q.get("passage"),
        "audioScript": q.get("audioScript"),
        "audioTurns": q.get("audioTurns"),
        "prompt": q["prompt"],
        "options": q["options"],
    }

    if sub == "star_order":
        sys_prompt = (
            f"你是极其严苛的 {level} 日语母语审题考官，专门审查星号排序题（★）是否唯一解。\n"
            "你看不到原答案。请把4个选项填入 ___ ___ ★ ___ 中，认真尝试所有看似合理的排列组合，检查是否只有唯一一种自然且语法正确的语序。\n"
            "只输出合法 JSON：\n"
            "{"
            '"answerIndex": 0, '
            '"reconstructedSentence": "完整正确句子", '
            '"validOrdersCount": 1, '
            '"naturalness": 5, '
            '"levelFit": 5, '
            '"ambiguity": false, '
            '"reason": "简短中文说明（若有第二种合理语序请明确写出）"'
            "}"
        )
    elif cat == "listening":
        sys_prompt = (
            f"你是极其严苛的 {level} 日语母语听力审题考官。\n"
            "你看不到原答案。请独立作答，并重点审查：\n"
            "1) 同一说话人的敬体/简体语体是否前后一致（有无突兀乱跳）；\n"
            "2) 遮住文字只靠听一遍，对话是否像自然日语口语而非生硬书面语；\n"
            "3) 答案是否唯一、干扰项是否合理有区分度。\n"
            "只输出合法 JSON：\n"
            "{"
            '"answerIndex": 0, '
            '"naturalness": 5, '
            '"registerConsistent": true, '
            '"levelFit": 5, '
            '"ambiguity": false, '
            '"trapQuality": 4, '
            '"reason": "简短中文说明"'
            "}"
        )
    else:
        sys_prompt = (
            f"你是极其严苛的 {level} 日语母语审题考官。\n"
            "你看不到原答案。请独立作答并审查：\n"
            "1) 日语是否100%自然地道；2) 难度是否贴合本级且非白给题；3) 是否存在双解/无解歧义。\n"
            "只输出合法 JSON：\n"
            "{"
            '"answerIndex": 0, '
            '"naturalness": 5, '
            '"levelFit": 5, '
            '"ambiguity": false, '
            '"trapQuality": 4, '
            '"reason": "简短中文说明"'
            "}"
        )
    return sys_prompt, payload


def evaluate_blind_qa(q: dict) -> tuple[bool, str, bool]:
    """返回 (passed, note, is_api_error)"""
    errs = hard_check(q)
    if errs:
        return False, "硬规则未过: " + "; ".join(errs), False

    sys_prompt, payload = build_blind_review_prompt(q)
    try:
        raw = call_llm(
            [
                {"role": "system", "content": sys_prompt},
                {"role": "user", "content": json.dumps(payload, ensure_ascii=False)},
            ],
            temperature=0.0,
            prefer_qa=True,
        )
        res = extract_json(raw)
    except Exception as e:
        return False, f"盲审异常: {e}", True

    ci = q["correctIndex"]
    ans = res.get("answerIndex")
    nat = res.get("naturalness", 0)
    fit = res.get("levelFit", 0)
    amb = bool(res.get("ambiguity", True))
    reason = str(res.get("reason", "")).strip()
    sub = q.get("subType") or ""
    cat = q["category"]

    fails = []
    if ans != ci:
        fails.append(f"盲答={ans} 与原答={ci} 不一致")
    if nat < 4:
        fails.append(f"自然度偏低({nat}/5)")
    if fit < 4:
        fails.append(f"级别匹配偏低({fit}/5)")
    if amb:
        fails.append("存在双解或歧义")

    if sub == "star_order":
        valid_orders = res.get("validOrdersCount", 2)
        if valid_orders != 1:
            fails.append(f"排序存在多解或无解(validOrdersCount={valid_orders})")
    elif cat == "listening":
        if res.get("registerConsistent") is False:
            fails.append("敬简体语体前后不一致")
        if res.get("trapQuality", 4) < 3:
            fails.append(f"听力干扰项过弱(trapQuality={res.get('trapQuality')})")
    else:
        if res.get("trapQuality", 4) < 3:
            fails.append(f"题目干扰项偏水(trapQuality={res.get('trapQuality')})")

    if fails:
        return False, f"盲审未过: {'; '.join(fails)} | {reason}", False

    warn = ""
    if sub != "star_order":
        lens = [len(o) for o in q["options"]]
        other_avg = sum(lens[k] for k in range(4) if k != ci) / 3
        if other_avg > 0 and lens[ci] >= other_avg * 2.2:
            warn = " [提示:正解略长]"
    return True, f"盲审通过(自然度{nat}/匹配{fit}){warn}", False


def repair_question(q: dict, failure_reason: str) -> dict | None:
    level = q["level"]
    paper = int(re.search(r"_m(\d+)_", q["id"]).group(1)) if re.search(r"_m(\d+)_", q["id"]) else 1
    spec = {
        "category": q["category"],
        "cat_code": q["category"][0],
        "subType": q.get("subType") or q["category"],
    }
    clean_q = {k: v for k, v in q.items() if k not in ("qaStatus", "qaNote")}
    user_prompt = f"""下面这道 {level} 原创模拟题在严苛审题中未通过，请针对缺陷进行彻底修复或重出同考点高质量新题。
未通过原因：{failure_reason}

原题 JSON：
{json.dumps(clean_q, ensure_ascii=False, indent=2)}

要求：
- 保留相同的 category（{q['category']}）、subType（{spec['subType']}）；
- 如因多解/语体/答案偏长/太白给被打回，请彻底改写句子或干扰项，不要只修补标点；
- 只返回修复后的单个题目 JSON 对象（包含 trapDesign、prompt、passage、audioTurns、options、correctIndex、explanation 等全部字段）。"""

    try:
        raw = call_llm(
            [
                {"role": "system", "content": GENERATOR_SYS_TEMPLATE.format(level=level)},
                {"role": "user", "content": user_prompt},
            ],
            temperature=0.5,
        )
        parsed = extract_json(raw)
        if isinstance(parsed, dict) and "questions" in parsed and isinstance(parsed["questions"], list):
            parsed = parsed["questions"][0]
        if not isinstance(parsed, dict):
            return None
        return normalize_question(parsed, level, paper, spec, forced_id=q["id"])
    except Exception:
        return None


def cmd_generate(level: str, paper: int, test_mode: bool):
    STAGING_DIR.mkdir(parents=True, exist_ok=True)
    out_file = STAGING_DIR / f"{level.lower()}_mock_{paper:02d}.json"
    state = (
        json.loads(out_file.read_text(encoding="utf-8"))
        if out_file.exists()
        else {"doneKeys": [], "questions": []}
    )

    words, grammars = load_seeds(level, paper)
    specs = build_batch_specs(level, test_mode)
    cat_counters = {"v": 0, "g": 0, "r": 0, "l": 0}
    for existing in state["questions"]:
        m = re.search(r"_([vgrl])_(\d+)$", existing.get("id", ""))
        if m:
            cat_counters[m.group(1)] = max(cat_counters[m.group(1)], int(m.group(2)))

    seed_hint = (
        f"本套卷（模拟卷 {paper:02d}）专属不重复考点参考切片（若某个参考项本身不自然请忽略，改用本级标准考点）：\n"
        f"参考词汇：{', '.join(words[:20])}\n"
        f"参考文法：{', '.join(grammars[:12])}"
    )

    system_prompt = GENERATOR_SYS_TEMPLATE.format(level=level)

    for spec in specs:
        if spec["key"] in state["doneKeys"]:
            print(f"[跳过已完成批次] {spec['key']}")
            continue

        targets = assign_target_indices(level, paper, spec["key"], spec["count"])
        user_prompt = f"""请生成 {spec['count']} 道 {level} {spec['category']}（subType={spec['subType']}）高质量原创仿真题。
命题蓝图要求：{spec['desc']}
为防止答案扎堆，请将这 {spec['count']} 道题的 correctIndex 依次设为：{targets}（0~3 分别对应 options 第 1~4 项）。

{seed_hint}

返回 JSON 格式（严格保持字段名，数组长度严格为 {spec['count']}）：
{{
  "questions": [
    {{
      "subType": "{spec['subType']}",
      "trapDesign": {{
        "corePoint": "核心考点",
        "d1": "某干扰项陷阱类型",
        "d2": "某干扰项陷阱类型",
        "d3": "某干扰项陷阱类型"
      }},
      "passage": null,
      "audioTurns": [{{"role": "female", "text": "..."}}, {{"role": "male", "text": "..."}}, {{"role": "narrator", "text": "..."}}],
      "prompt": "100%纯日语题干（严禁中文提示）",
      "options": ["选项1", "选项2", "选项3", "选项4"],
      "correctIndex": {targets[0]},
      "explanation": "简洁中文解析：直接引用日语选项原词说明正误与干扰项陷阱",
      "grammarPoint": "文法题填写考点，其余填 null",
      "connection": "文法题填写接续，其余填 null",
      "usage": "文法题填写用法，其余填 null",
      "similarComparison": "可选，易混辨析或 null",
      "exampleSentence": "可选，自然日语例句或 null"
    }}
  ]
}}
注意：非听力题将 audioTurns 设为 null；非阅读题将 passage 设为 null。"""

        print(f"[生成中] {level} 模拟卷{paper:02d} -> {spec['key']} ({spec['count']}题)...")
        raw = call_llm(
            [{"role": "system", "content": system_prompt}, {"role": "user", "content": user_prompt}],
            temperature=0.6,
        )
        parsed = extract_json(raw)
        items = parsed.get("questions", parsed) if isinstance(parsed, dict) else parsed
        if not isinstance(items, list) or not items:
            raise RuntimeError(f"批次 {spec['key']} 返回格式异常: {raw[:200]}")

        for item in items[: spec["count"]]:
            cat_counters[spec["cat_code"]] += 1
            nq = normalize_question(item, level, paper, spec, seq=cat_counters[spec["cat_code"]])
            state["questions"].append(nq)

        state["doneKeys"].append(spec["key"])
        out_file.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
        print(f"  已保存，累计 {len(state['questions'])} 题 -> {out_file}")

    print(f"\n生成完成！下一步运行质检：python .\\tools\\gen_jlpt_pipeline.py qa --level {level} --paper {paper}")


def cmd_qa(level: str, paper: int, repair_rounds: int):
    in_file = STAGING_DIR / f"{level.lower()}_mock_{paper:02d}.json"
    if not in_file.exists():
        raise SystemExit(f"找不到暂存文件: {in_file}，请先运行 generate")

    state = json.loads(in_file.read_text(encoding="utf-8"))
    qs = state.get("questions", [])
    seen_prompts = set()
    passed = 0
    repaired_passed = 0
    rejected = []

    for i, q in enumerate(qs):
        if q.get("qaStatus") == "passed":
            passed += 1
            seen_prompts.add((q.get("prompt") or "").strip())
            continue

        p_norm = (q.get("prompt") or "").strip()
        if p_norm in seen_prompts and q.get("subType") != "quick_response":
            ok, note, api_err = False, "硬规则未过: 题干与本卷其他题重复", False
        else:
            ok, note, api_err = evaluate_blind_qa(q)

        # 不合格且非网络故障时，自动返修并重跑盲审
        tries = 0
        while not ok and not api_err and tries < repair_rounds:
            tries += 1
            print(f"  [{i+1}/{len(qs)}] ↻ {q['id']} 第{tries}次返修（原因: {note[:80]}）")
            fixed = repair_question(q, note)
            if not fixed:
                break
            if (fixed.get("prompt") or "").strip() in seen_prompts and fixed.get("subType") != "quick_response":
                note = "返修后仍与本卷其他题题干重复"
                continue
            ok, note, api_err = evaluate_blind_qa(fixed)
            if ok or not api_err:
                q = fixed
                qs[i] = fixed

        if ok:
            q["qaStatus"] = "passed"
            q["qaNote"] = note + (" [经返修通过]" if tries > 0 else "")
            seen_prompts.add((q.get("prompt") or "").strip())
            passed += 1
            if tries > 0:
                repaired_passed += 1
            print(f"  [{i+1}/{len(qs)}] ✓ {q['id']} | {q['qaNote']}")
        else:
            q["qaStatus"] = "needs_review" if api_err else "rejected"
            q["qaNote"] = note
            rejected.append({"id": q["id"], "subType": q.get("subType"), "reason": note})
            print(f"  [{i+1}/{len(qs)}] ✗ {q['id']} | {note}")

        in_file.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")

    dist = Counter(q["correctIndex"] for q in qs if q.get("qaStatus") == "passed")
    rej_file = STAGING_DIR / f"{level.lower()}_mock_{paper:02d}_rejected.json"
    rej_file.write_text(json.dumps(rejected, ensure_ascii=False, indent=2), encoding="utf-8")
    print(
        f"\n质检完成！通过 {passed}/{len(qs)} 题（其中返修救回 {repaired_passed} 题），"
        f"淘汰/待核查 {len(rejected)} 题 | 答案分布(0/1/2/3): {dict(sorted(dist.items()))}"
    )
    print(f"未通过明细: {rej_file}")


def cmd_merge(level: str, paper: int):
    in_file = STAGING_DIR / f"{level.lower()}_mock_{paper:02d}.json"
    if not in_file.exists():
        raise SystemExit(f"找不到暂存文件: {in_file}")

    state = json.loads(in_file.read_text(encoding="utf-8"))
    passed_qs = [q for q in state.get("questions", []) if q.get("qaStatus") == "passed"]
    if not passed_qs:
        raise SystemExit("没有 qaStatus=='passed' 的题目可合并")

    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    bank = json.loads(BANK_PATH.read_text(encoding="utf-8"))
    backup = BACKUP_DIR / f"jlpt_bank.pre_merge_{datetime.now().strftime('%Y%m%d_%H%M%S')}.bak.json"
    shutil.copy2(BANK_PATH, backup)

    existing_by_id = {q["id"]: i for i, q in enumerate(bank["questions"])}
    added = updated = 0
    cat_counter = Counter()
    for raw_q in passed_qs:
        # 剥离仅用于生成/质检阶段的内部字段，保持前端 JSON 精简
        q = {k: v for k, v in raw_q.items() if k not in ("trapDesign", "qaNote")}
        cat_counter[q["category"]] += 1
        if q["id"] in existing_by_id:
            bank["questions"][existing_by_id[q["id"]]] = q
            updated += 1
        else:
            bank["questions"].append(q)
            added += 1

    bank["total"] = len(bank["questions"])
    bank["version"] = datetime.now().strftime("%Y.%m.%d")
    BANK_PATH.write_text(json.dumps(bank, ensure_ascii=False, indent=2), encoding="utf-8")
    print(
        f"合并完成！新增 {added} 题、更新 {updated} 题（分类: {dict(cat_counter)}），"
        f"主库总计 {bank['total']} 题（备份已存入 {backup}）。"
    )


def main():
    p = argparse.ArgumentParser()
    p.add_argument("action", choices=["generate", "qa", "merge"])
    p.add_argument("--level", required=True, choices=["N5", "N4", "N3", "N2", "N1"])
    p.add_argument("--paper", type=int, default=1)
    p.add_argument("--test", action="store_true", help="小批量试跑5题（词汇/文法/★排序/阅读/听力各1题）")
    p.add_argument("--repair-rounds", type=int, default=1, help="质检未过时自动返修重试轮数")
    args = p.parse_args()

    if args.action == "generate":
        cmd_generate(args.level, args.paper, args.test)
    elif args.action == "qa":
        cmd_qa(args.level, args.paper, args.repair_rounds)
    else:
        cmd_merge(args.level, args.paper)


if __name__ == "__main__":
    main()
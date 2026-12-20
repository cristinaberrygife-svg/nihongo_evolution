import argparse
import datetime
import getpass
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

LEVELS = ["N5", "N4", "N3", "N2", "N1"]
CATEGORIES = ["vocab", "grammar", "reading", "listening"]

CATEGORY_RULES = {
    "vocab": (
        "文字词汇题（漢字読み・表記・文脈規定・言い換え類義・用法）。"
        "题干用「（  ）」留空或对目标词加「」提问，4个选项长度与词性保持一致且只有唯一正确答案。"
        "passage 和 audioScript 必须为 null。"
    ),
    "grammar": (
        "语法选择题（文の文法，考助词、接续、敬语、句型搭配）。"
        "题干用「（  ）」留空，4个选项为易混语法点，且只有唯一正确答案。"
        "必须填写 grammarPoint、connection、usage、similarComparison、exampleSentence。"
        "passage 和 audioScript 必须为 null。"
    ),
    "reading": (
        "短篇阅读理解题。"
        "必须在 passage 字段写一段符合该级别难度的自然日语短文（N5/N4 约 80~140 字，N3 约 140~220 字，N2/N1 约 200~320 字），"
        "prompt 围绕短文提问，4个选项只有一个严格符合原文，audioScript 必须为 null。"
    ),
    "listening": (
        "听力理解题（将由日语 TTS 朗读）。"
        "必须在 audioScript 字段写一段自然男女对话或通知广播（如「女：…… 男：……」），"
        "N5/N4 用简洁日常口语，N3~N1 可加入时间变更、条件转折等经典 JLPT 听力干扰信息。"
        "prompt 提出明确问题，4个选项只有唯一正确答案，passage 必须为 null。"
    ),
}

LEVEL_HINTS = {
    "N5": "基础入门级：常用汉字极少（多用平假名加空格辅助阅读），基本助词、ます/て/ない形、日常高频词。",
    "N4": "初级进阶：日常汉字与基础敬语、可能态/被动态/使役态、～てもいい/～なければならない/～そうだ等。",
    "N3": "中级过渡：书面与口语衔接，～のに/～わけだ/～おかげで/～ことにする等高频 N3 语法与复合动词。",
    "N2": "中高级：新闻、职场与说明文表达，～にもかかわらず/～にあたって/～ざるを得ない/～ものの等。",
    "N1": "高级：正式书面语、抽象论述与微妙语感辨析，～であろうと/～を余儀なくされる/～ならではの/～禁じ得ない等。",
}


def call_chat_completion(base_url: str, api_key: str, model: str, messages: list, temperature: float = 0.7) -> str:
    cleaned = base_url.rstrip("/")
    endpoint = cleaned if cleaned.endswith("/chat/completions") else f"{cleaned}/chat/completions"

    payload = json.dumps(
        {
            "model": model,
            "temperature": temperature,
            "messages": messages,
        },
        ensure_ascii=False,
    ).encode("utf-8")

    req = urllib.request.Request(
        endpoint,
        data=payload,
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {api_key}",
        },
        method="POST",
    )

    try:
        with urllib.request.urlopen(req, timeout=90) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", errors="replace")[:300]
        raise RuntimeError(f"HTTP {e.code}: {detail}") from e
    except Exception as e:
        raise RuntimeError(f"网络请求失败: {e}") from e

    data = json.loads(raw)
    choices = data.get("choices") or []
    if not choices:
        raise RuntimeError("API 未返回 choices")
    content = (choices[0].get("message") or {}).get("content") or ""
    if not content.strip():
        raise RuntimeError("API 返回内容为空")
    return content.strip()


def extract_json_payload(raw_text: str):
    cleaned = raw_text.strip()
    cleaned = re.sub(r"^```(?:json)?\s*", "", cleaned, flags=re.MULTILINE)
    cleaned = re.sub(r"\s*```$", "", cleaned, flags=re.MULTILINE)

    obj_start, obj_end = cleaned.find("{"), cleaned.rfind("}")
    arr_start, arr_end = cleaned.find("["), cleaned.rfind("]")

    if obj_start != -1 and (arr_start == -1 or obj_start < arr_start) and obj_end > obj_start:
        parsed = json.loads(cleaned[obj_start : obj_end + 1])
        if isinstance(parsed, dict) and isinstance(parsed.get("questions"), list):
            return parsed["questions"]
        if isinstance(parsed, list):
            return parsed

    if arr_start != -1 and arr_end > arr_start:
        parsed = json.loads(cleaned[arr_start : arr_end + 1])
        if isinstance(parsed, list):
            return parsed

    raise ValueError("未能从模型输出中提取有效 JSON 数组")


def normalize_question(raw: dict, level: str, category: str, session_label: str, seq_num: int):
    if not isinstance(raw, dict):
        return None

    prompt = str(raw.get("prompt") or "").strip()
    raw_options = raw.get("options")
    if not prompt or not isinstance(raw_options, list) or len(raw_options) != 4:
        return None

    options = [str(o).strip() for o in raw_options]
    if any(not o for o in options) or len(set(options)) < 4:
        return None

    try:
        correct_index = int(raw.get("correctIndex"))
    except (TypeError, ValueError):
        return None
    if not (0 <= correct_index <= 3):
        return None

    passage = raw.get("passage")
    passage = str(passage).strip() if passage else None
    audio_script = raw.get("audioScript")
    audio_script = str(audio_script).strip() if audio_script else None

    if category == "reading" and not passage:
        return None
    if category == "listening" and not audio_script:
        return None
    if category in ("vocab", "grammar"):
        passage = None
        audio_script = None

    explanation = str(raw.get("explanation") or "").strip()
    if not explanation:
        return None

    def opt_str(key: str):
        v = raw.get(key)
        s = str(v).strip() if v is not None else ""
        return s if s else None

    qid = f"{level.lower()}_sim_{category[0]}_{seq_num:04d}"
    return {
        "id": qid,
        "level": level,
        "examSession": session_label,
        "category": category,
        "passage": passage,
        "audioScript": audio_script,
        "audioUrl": None,
        "prompt": prompt,
        "options": options,
        "correctIndex": correct_index,
        "explanation": explanation,
        "grammarPoint": opt_str("grammarPoint"),
        "connection": opt_str("connection"),
        "usage": opt_str("usage"),
        "similarComparison": opt_str("similarComparison"),
        "exampleSentence": opt_str("exampleSentence"),
    }


def load_existing(output_path: Path) -> list:
    if not output_path.exists():
        return []
    try:
        data = json.loads(output_path.read_text(encoding="utf-8"))
        if isinstance(data, dict) and isinstance(data.get("questions"), list):
            return data["questions"]
        if isinstance(data, list):
            return data
    except Exception as e:
        print(f"[警告] 读取已有题库失败，将新建文件: {e}")
    return []


def save_bank(output_path: Path, questions: list):
    output_path.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "version": datetime.date.today().strftime("%Y.%m.%d"),
        "total": len(questions),
        "questions": questions,
    }
    output_path.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )


def build_prompt(level: str, category: str, count: int, avoid_hints: list) -> list:
    avoid_block = ""
    if avoid_hints:
        recent = avoid_hints[-30:]
        avoid_block = "请避免与以下已有考点或题干重复：\n- " + "\n- ".join(recent)

    system_prompt = f"""你是资深 JLPT 日语能力考命题专家。
请为 JLPT {level} 原创 {count} 道高质量仿真选择题（切勿照抄市面版权真题），题型为：{category}。
级别要求：{LEVEL_HINTS[level]}
题型要求：{CATEGORY_RULES[category]}
{avoid_block}

严格要求：
1. 每道题必须只有 1 个绝对正确的选项，其余 3 个干扰项逻辑合理但明确错误，确保 correctIndex 与 options[correctIndex] 100% 匹配！
2. 严禁输出 Markdown 代码块或任何解释，只返回合法 JSON 对象：
{{
  "questions": [
    {{
      "passage": null,
      "audioScript": null,
      "prompt": "题干",
      "options": ["选项A", "选项B", "选项C", "选项D"],
      "correctIndex": 0,
      "explanation": "清晰准确的中文解析（2~3句，说明为何选正确答案及干扰项为何错）",
      "grammarPoint": "核心考点或关键词条（可为 null）",
      "connection": "接续方法（语法题必填，其他可为 null）",
      "usage": "正确用途与语境（可为 null）",
      "similarComparison": "易混语法/词汇辨析（可为 null）",
      "exampleSentence": "典型日语例句（附中文翻译，可为 null）"
    }}
  ]
}}
"""
    return [
        {"role": "system", "content": system_prompt},
        {"role": "user", "content": f"请生成 {count} 道 JLPT {level} {category} 原创题，严格输出 JSON。"},
    ]


def main():
    parser = argparse.ArgumentParser(description="批量生成 JLPT 原创仿真题库 JSON")
    parser.add_argument("--levels", nargs="+", default=LEVELS, choices=LEVELS, help="要生成的级别，默认 N5~N1 全部")
    parser.add_argument("--categories", nargs="+", default=CATEGORIES, choices=CATEGORIES, help="要生成的板块，默认 4 板块全部")
    parser.add_argument("--target", type=int, default=5, help="每个（级别×板块）的目标题目总数（默认 5，全选即 5×4×5=100 题）")
    parser.add_argument("--batch-size", type=int, default=5, help="单次 API 请求生成题数（建议 3~5，防止截断）")
    parser.add_argument("--session", default="精选模拟", help="写入 examSession 的套题名称（如：精选模拟一）")
    parser.add_argument("--base-url", default=os.environ.get("AI_BASE_URL", "https://api.deepseek.com/v1"))
    parser.add_argument("--model", default=os.environ.get("AI_MODEL", "deepseek-chat"))
    parser.add_argument("--api-key", default=os.environ.get("AI_API_KEY", ""))
    parser.add_argument("--output", default="assets/data/jlpt_bank.json")
    args = parser.parse_args()

    api_key = args.api_key.strip()
    if not api_key:
        api_key = getpass.getpass("请输入 API Key（输入时屏幕不显示，输完回车）: ").strip()
    if not api_key:
        print("未提供 API Key，已退出。")
        sys.exit(1)

    output_path = Path(args.output)
    questions = load_existing(output_path)
    seen_prompts = {q.get("prompt", "").strip() for q in questions}
    print(f"当前本地题库已有 {len(questions)} 题 -> 目标每个（级别×板块）补齐至 {args.target} 题\n")

    for level in args.levels:
        for category in args.categories:
            existing_bucket = [
                q for q in questions if q.get("level") == level and q.get("category") == category
            ]
            current_count = len(existing_bucket)
            if current_count >= args.target:
                print(f"[跳过] {level} / {category} 已有 {current_count} 题（达到目标 {args.target}）")
                continue

            seq_num = current_count + 1
            retries = 0
            while current_count < args.target and retries < 3:
                need = min(args.batch_size, args.target - current_count)
                avoid_hints = [
                    q.get("grammarPoint") or q.get("prompt", "")[:24]
                    for q in questions
                    if q.get("level") == level and q.get("category") == category
                ]
                print(f"[生成中] {level} / {category}：请求 {need} 题（当前 {current_count}/{args.target}）...", flush=True)

                try:
                    msgs = build_prompt(level, category, need, avoid_hints)
                    raw_content = call_chat_completion(args.base_url, api_key, args.model, msgs)
                    raw_items = extract_json_payload(raw_content)

                    added = 0
                    for item in raw_items:
                        if current_count >= args.target:
                            break
                        norm = normalize_question(item, level, category, args.session, seq_num)
                        if not norm:
                            continue
                        if norm["prompt"] in seen_prompts:
                            continue
                        seen_prompts.add(norm["prompt"])
                        questions.append(norm)
                        seq_num += 1
                        current_count += 1
                        added += 1

                    save_bank(output_path, questions)
                    print(f"  ✓ 本批入库 {added} 题（{level}/{category} 进度 {current_count}/{args.target}，总计 {len(questions)} 题）")
                    if added == 0:
                        retries += 1
                    else:
                        retries = 0
                    time.sleep(0.8)
                except Exception as e:
                    retries += 1
                    print(f"  ✗ 出错（第 {retries}/3 次重试）: {e}")
                    time.sleep(2.0)

    print(f"\n全部完成！当前题库共 {len(questions)} 题，已写入：{output_path}")


if __name__ == "__main__":
    main()
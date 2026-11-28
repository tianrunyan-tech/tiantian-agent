# ──────────────────────────────────────────────────────────────
# Tools/xhs_extract.py
#
# 把一条真实的小红书招聘帖变成 App 里的岗位（JobPost）。
# 流程参考 xhs-job-monitor：
#   1. 短链 → 帖子页 → 读出标题、正文、发布时间（分享链接带 xsec_token，网页里直接有 __INITIAL_STATE__）
#   2. 用模型按 xhs-job-monitor 的 prompt contract 判断是不是真实招聘帖、抽结构化字段，
#      另外补上 App 需要的字段（城市、类型、方向、职责 / 要求 / 注意事项分条、投递邮箱、邮件标题、兜底匹配点）
#   3. 输出 JSON，并打印一段可以直接放进 Integrations/XiaohongshuJobs.swift 的 JobPost
# 用法：python3 Tools/xhs_extract.py <小红书链接> [输出 json 路径]
# 模型 Key 从 TiantianAgent/App/Secrets.swift 读取，不打印、不落盘。
# ──────────────────────────────────────────────────────────────
import json, re, sys, os, urllib.request, datetime

UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def secrets():
    s = open(os.path.join(ROOT, "TiantianAgent/App/Secrets.swift"), encoding="utf-8").read()
    key = re.search(r'apiKey\s*=\s*"([^"]+)"', s).group(1)
    model = re.search(r'model\s*=\s*"([^"]+)"', s).group(1)
    return key, model

def fetch_note(link):
    req = urllib.request.Request(link, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=30) as r:
        final_url, html = r.geturl(), r.read().decode("utf-8", "ignore")
    m = re.search(r"window.__INITIAL_STATE__=(\{.*?\})</script>", html, re.S)
    if not m:
        raise SystemExit("页面里没有帖子数据（可能需要登录或链接失效）")
    state = json.loads(m.group(1).replace("undefined", "null"))
    def walk(o):
        if isinstance(o, dict):
            if "desc" in o and ("title" in o or "noteId" in o):
                yield o
            for v in o.values(): yield from walk(v)
        elif isinstance(o, list):
            for v in o: yield from walk(v)
    note = next(walk(state), None)
    if not note:
        raise SystemExit("没找到帖子正文")
    note_id = note.get("noteId") or re.search(r"/item/([0-9a-f]+)", final_url).group(1)
    token = re.search(r"xsec_token=([^&]+)", final_url)
    url = final_url
    return {"note_id": note_id, "url": url, "title": note.get("title") or "", "desc": note.get("desc") or "",
            "time_ms": note.get("time"), "tags": [t.get("name") for t in note.get("tagList", []) if t.get("name")]}

SYSTEM = """你是招聘帖结构化提取器。只输出合法 JSON，不要代码块。
先按 xhs-job-monitor 的规则判断是否为真实招聘帖：面经、培训/中介营销、个人求职、只列一堆岗位类别没有具体 JD 的引流内推广告，都不是招聘帖（is_job_post=false，data=null）。
是招聘帖时输出：
{"is_job_post": true, "judgment_reason": "一句话理由",
 "data": {
  "company": "公司或团队名，帖子没写公司就用帖子里对团队的称呼（如「MIT 穿戴团队」）",
  "job_title": "干净的岗位名，不带公司、部门、动词、修饰",
  "location": "城市，没有就 null",
  "type": "实习 / 校招 / 社招 之一",
  "grade": "补充说明，如「26 届」「每周 4 天」，没有就 null",
  "role": "岗位大类，如 产品 / 算法 / 运营 / 设计 / 开发 / 数据",
  "directions": ["方向关键词，2-4 个，如 AI、C 端、运动健康、出海"],
  "duties": ["岗位职责，每条一句、去掉 emoji，最多 4 条"],
  "requirements": ["任职要求，按重要程度排，每条一句，最多 4 条"],
  "notes": ["其他注意事项：加分项、转正、截止时间、投递时附什么，每条一句，没有就空数组"],
  "email": "投递邮箱，没有就 null",
  "subject": "帖子要求的邮件标题格式，没写就 null",
  "highlights": ["两条兜底匹配点，每条不超过 18 字，写岗位本身的亮点"]
 }}
所有文字用简体中文，中文和英文、数字之间留一个空格。"""

def extract(note):
    key, model = secrets()
    body = {"model": model, "reasoning": {"effort": "low"}, "max_tokens": 4000,
            "messages": [{"role": "system", "content": SYSTEM},
                         {"role": "user", "content": f"标题：{note['title']}\n话题：{'、'.join(note['tags'])}\n正文：\n{note['desc']}"}]}
    req = urllib.request.Request("https://openrouter.ai/api/v1/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=120) as r:
        text = json.load(r)["choices"][0]["message"]["content"]
    return json.loads(text[text.index("{"): text.rindex("}") + 1])

def swift_literal(note, d):
    def s(x): return "nil" if x is None else json.dumps(x, ensure_ascii=False)
    def arr(xs): return "[" + ", ".join(json.dumps(x, ensure_ascii=False) for x in xs) + "]"
    published = f"Date(timeIntervalSince1970: {note['time_ms'] / 1000:.0f})" if note.get("time_ms") else "nil"
    return f"""        JobPost(id: {s(note['note_id'])}, company: {s(d['company'])}, title: {s(d['job_title'])}, city: {s(d['location'] or '不限')}, type: {s(d['type'])}, grade: {s(d.get('grade'))}, role: {s(d['role'])},
                directions: {arr(d['directions'])},
                duties: {arr(d['duties'])},
                requirements: {arr(d['requirements'])},
                notes: {arr(d['notes'])},
                email: {s(d.get('email'))}, subject: {s(d.get('subject'))}, url: {s(note['url'])},
                highlights: {arr(d['highlights'])}, pool: .fresh, publishedAt: {published}),"""

if __name__ == "__main__":
    note = fetch_note(sys.argv[1])
    note["url"] = sys.argv[1]   # 「查看原帖」用用户给的原始分享链接，自己拼的链接在手机上可能打不开
    print("帖子：", note["title"], "|", datetime.datetime.fromtimestamp(note["time_ms"] / 1000) if note.get("time_ms") else "")
    result = extract(note)
    out = {"note": note, "extraction": result}
    if len(sys.argv) > 2:
        json.dump(out, open(sys.argv[2], "w"), ensure_ascii=False, indent=1)
    print(json.dumps(result, ensure_ascii=False, indent=1))
    if result.get("is_job_post"):
        print("\n// Swift：\n" + swift_literal(note, result["data"]))

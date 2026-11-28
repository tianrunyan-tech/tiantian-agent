# ──────────────────────────────────────────────────────────────
# Server/xhs_extract.py
#
# 读一条小红书帖子 + 用模型把它变成 App 里的岗位（JobPost）。
# 被 Server/job_service.py 调用；也可以单独跑，试一条链接：
#   python3 Server/xhs_extract.py <小红书链接>
# 提取规则参考 xhs-job-monitor 的 prompt contract：先判断是不是真实招聘帖（面经、中介、引流内推都不算），
# 再抽字段；传了天天的条件时，同时判断这个岗位符不符合。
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
    """读帖子网页（公开帖子 + 分享 / 搜索链接里的 xsec_token，不需要登录）"""
    req = urllib.request.Request(link, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=30) as r:
        final_url, html = r.geturl(), r.read().decode("utf-8", "ignore")
    m = re.search(r"window.__INITIAL_STATE__=(\{.*?\})</script>", html, re.S)
    if not m:
        raise ValueError("页面里没有帖子数据（可能需要登录或链接失效）")
    state = json.loads(m.group(1).replace("undefined", "null"))

    def walk(o):
        if isinstance(o, dict):
            if "desc" in o and ("title" in o or "noteId" in o):
                yield o
            for v in o.values():
                yield from walk(v)
        elif isinstance(o, list):
            for v in o:
                yield from walk(v)

    note = next(walk(state), None)
    if not note:
        raise ValueError("没找到帖子正文")
    note_id = note.get("noteId") or re.search(r"/item/([0-9a-f]+)", final_url).group(1)
    return {"note_id": note_id, "url": link, "title": note.get("title") or "", "desc": note.get("desc") or "",
            "time_ms": note.get("time"), "tags": [t.get("name") for t in note.get("tagList", []) if t.get("name")]}


SYSTEM = """你是招聘帖结构化提取器。只输出合法 JSON，不要代码块。
先按 xhs-job-monitor 的规则判断是否为真实招聘帖：面经、培训/中介营销、个人求职、只列一堆岗位类别没有具体 JD 的引流内推广告，都不是招聘帖（is_job_post=false，data=null）。
是招聘帖时输出：
{"is_job_post": true, "judgment_reason": "一句话理由",
 "matches": true 或 false（只在给了「天天的条件」时判断；没给条件就填 true。岗位要对得上；类型、城市、方向、其他要求只在帖子里写明了、而且和条件冲突时才算不符合，帖子没提到的不算冲突）,
 "match_reason": "一句话说明为什么符合 / 不符合",
 "data": {
  "company": "公司或团队名，帖子没写公司就用帖子里对团队的称呼",
  "job_title": "干净的岗位名，不带公司、部门、动词、修饰",
  "location": "城市，远程就写「远程」，没有就 null",
  "type": "实习 / 校招 / 社招 / 兼职 之一",
  "grade": "补充说明，如「26 届」「每周 4 天」，没有就 null",
  "role": "岗位大类，如 产品 / 算法 / 运营 / 设计 / 开发 / 数据",
  "directions": ["方向关键词，2-4 个"],
  "duties": ["岗位职责，每条一句、去掉 emoji，最多 4 条"],
  "requirements": ["任职要求，按重要程度排，每条一句，最多 4 条"],
  "notes": ["其他注意事项：加分项、转正、截止时间、投递时附什么，每条一句，没有就空数组"],
  "email": "投递邮箱，没有就 null",
  "subject": "帖子要求的邮件标题格式，没写就 null",
  "highlights": ["两条兜底匹配点，每条不超过 18 字，写岗位本身的亮点"]
 }}
所有文字用简体中文，中文和英文、数字之间留一个空格。"""


def extract(note, conditions=None):
    key, model = secrets()
    user = f"标题：{note['title']}\n话题：{'、'.join(note['tags'])}\n正文：\n{note['desc']}"
    if conditions:
        user = f"天天的条件：{conditions}\n\n" + user
    body = {"model": model, "reasoning": {"effort": "low"}, "max_tokens": 4000,
            "messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": user}]}
    req = urllib.request.Request("https://openrouter.ai/api/v1/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=120) as r:
        text = json.load(r)["choices"][0]["message"]["content"]
    return json.loads(text[text.index("{"): text.rindex("}") + 1])


def to_job_post(note, d):
    """App 里 JobPost 的 JSON 形状（Swift 那边直接 Decodable）"""
    return {
        "id": note["note_id"], "company": d.get("company") or "未写明公司", "title": d.get("job_title") or note["title"],
        "city": d.get("location") or "不限", "type": d.get("type") or "实习", "grade": d.get("grade"),
        "role": d.get("role") or "", "directions": d.get("directions") or [],
        "duties": d.get("duties") or [], "requirements": d.get("requirements") or [], "notes": d.get("notes") or [],
        "email": d.get("email"), "subject": d.get("subject"), "url": note["url"],
        "highlights": (d.get("highlights") or [])[:2],
        "publishedAt": (note["time_ms"] / 1000) if note.get("time_ms") else None,
    }


if __name__ == "__main__":
    note = fetch_note(sys.argv[1])
    print("帖子：", note["title"], "|", datetime.datetime.fromtimestamp(note["time_ms"] / 1000) if note.get("time_ms") else "")
    result = extract(note)
    print(json.dumps(result, ensure_ascii=False, indent=1))
    if result.get("is_job_post"):
        print(json.dumps(to_job_post(note, result["data"]), ensure_ascii=False, indent=1))

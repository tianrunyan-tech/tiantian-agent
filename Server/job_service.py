# ──────────────────────────────────────────────────────────────
# Server/job_service.py
#
# 本地岗位搜索服务：App 建跟进 / 定时检查时来这里要岗位，这里去小红书真的搜。
# 流程（复用 xhs-job-monitor）：
#   1. 按天天的条件拼搜索词（「算法实习」「AI 产品经理实习」……），用 xhs CLI 按最新排序搜
#   2. 只留发布时间在范围内、没推过的帖子
#   3. 逐条读帖子 + 模型提取（xhs_extract.py）：不是招聘帖、不符合条件的丢掉
#   4. 返回 App 的 JobPost JSON；提取结果按 note_id 缓存，同一条帖子不重复花钱
# 运行：python3 Server/job_service.py   （监听 127.0.0.1:8790，模拟器里的 App 直接访问）
# 测试：python3 Server/job_service.py --links <链接1,链接2>   跳过小红书搜索，把这几条帖子当作搜索结果（没登录时测后面的流程用）
# 前提：xhs-job-monitor 装在 ~/.claude/skills/xhs-job-monitor，并且 `xhs login --qrcode` 登录过小红书
# 接口：
#   GET  /health  → {"ok": true, "logged_in": true/false}
#   POST /search  {"role","job_types","cities","directions","company_pref","extras","days","exclude_ids","limit"}
#              → {"status": "ok" | "login_required" | "error", "posts": [JobPost...], "message": "..."}
# ──────────────────────────────────────────────────────────────
import json, os, sys, time, subprocess, threading
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.expanduser("~/.claude/skills/xhs-job-monitor/scripts"))
import xhs_extract                                   # noqa: E402
from adapters.xhs_cli import XhsCliAdapter, XhsCliError  # noqa: E402

PORT = 8790
CACHE = os.path.join(HERE, ".cache", "notes.json")
CLI_TIMEOUT = 40
lock = threading.Lock()
TEST_LINKS = []   # --links 传进来的测试帖子


class Xhs(XhsCliAdapter):
    """xhs-job-monitor 的 CLI 适配器，加超时：登录失效时 CLI 会去翻浏览器 cookie，可能一直卡住"""
    def _run_raw(self, args, capture_output=True):
        try:
            return subprocess.run([self.command] + args, check=False, capture_output=capture_output, text=True, timeout=CLI_TIMEOUT)
        except subprocess.TimeoutExpired:
            raise XhsCliError("auth_error", "xhs 命令超时（多半是登录失效）")
        except FileNotFoundError:
            raise XhsCliError("parse_error", "找不到 xhs 命令")


xhs = Xhs()


def load_cache():
    try:
        return json.load(open(CACHE))
    except Exception:
        return {}


def save_cache(c):
    os.makedirs(os.path.dirname(CACHE), exist_ok=True)
    json.dump(c, open(CACHE, "w"), ensure_ascii=False)


def keywords(req):
    """「算法」+「实习」→「算法实习」；方向取第一个拼一个更具体的；最多 3 个"""
    role = (req.get("role") or "").replace(" ", "")
    types = [t for t in req.get("job_types") or [] if t not in ("全职",)] or [""]
    out = []
    for t in types:
        out.append(role + ("实习" if t == "实习" else t))
    dirs = [d for d in req.get("directions") or [] if d]
    if dirs and dirs[0].replace(" ", "").lower() not in role.lower():   # 「AI」+「AI产品经理」不再拼
        out.append(dirs[0].replace(" ", "") + role + ("实习" if "实习" in types else ""))
    seen, res = set(), []
    for k in out:
        if k and k not in seen:
            seen.add(k)
            res.append(k)
    return res[:3]


def conditions_text(req):
    parts = [req.get("role") or ""]
    parts.append("、".join(req.get("job_types") or []) or "类型不限")
    parts.append("、".join(req.get("cities") or []) or "城市不限")
    parts.append(("、".join(req.get("directions")) + " 方向") if req.get("directions") else "方向不限")
    if req.get("company_pref"):
        parts.append(req["company_pref"])
    parts += req.get("extras") or []
    return " · ".join(p for p in parts if p)


def parse_time(s):
    try:
        return datetime.strptime(s, "%Y-%m-%d %H:%M").replace(tzinfo=timezone(timedelta(hours=8)))
    except Exception:
        return None


def search(req):
    days = int(req.get("days") or 14)
    limit = int(req.get("limit") or 10)
    exclude = set(req.get("exclude_ids") or [])
    since = datetime.now(timezone(timedelta(hours=8))) - timedelta(days=days)
    cond = conditions_text(req)

    # 1. 搜（测试模式：直接用 --links 给的帖子）
    candidates = {}
    if TEST_LINKS:
        from schemas import NoteSummary
        for link in TEST_LINKS:
            n = xhs_extract.fetch_note(link)
            if n["note_id"] not in exclude:
                candidates[n["note_id"]] = NoteSummary(note_id=n["note_id"], note_url=link, keyword="test", title=n["title"],
                                                       publish_time=datetime.fromtimestamp(n["time_ms"] / 1000).strftime("%Y-%m-%d %H:%M") if n.get("time_ms") else None)
    for kw in ([] if TEST_LINKS else keywords(req)):
        for page in (1, 2):
            try:
                notes = xhs.search(kw, sort="latest", note_type="image", page=page)
            except XhsCliError as e:
                # 登录失效时 xhs 的报错不一定说「登录」（有时只是 cookie 刷新失败的警告），所以再确认一次登录状态
                if e.category in ("auth_error", "captcha_required") or not xhs.is_authenticated():
                    return {"status": "login_required", "posts": [], "message": "小红书没登录，先运行 xhs login --qrcode"}
                return {"status": "error", "posts": [], "message": e.message}
            stop = False
            for n in notes:
                t = parse_time(n.publish_time or "")
                if t and t < since:
                    stop = True
                    continue
                if n.note_id not in exclude:
                    candidates.setdefault(n.note_id, n)
            if stop or not notes:
                break

    # 2. 读 + 提取（按发布时间从新到旧，最多处理 limit * 3 条，控制花费）
    cache = load_cache()
    ordered = sorted(candidates.values(), key=lambda n: n.publish_time or "", reverse=True)[: limit * 3]
    posts = []
    for n in ordered:
        key = f"{n.note_id}|{cond}"
        with lock:
            hit = cache.get(key)
        if hit is None:
            try:
                link = n.note_url
                note = xhs_extract.fetch_note(link)
                result = xhs_extract.extract(note, cond)
                hit = {"result": result, "note": note}
            except Exception as e:
                hit = {"error": str(e)}
            with lock:
                cache[key] = hit
                save_cache(cache)
        r = hit.get("result")
        if r and r.get("is_job_post") and r.get("matches") and r.get("data"):
            posts.append(xhs_extract.to_job_post(hit["note"], r["data"]))
        if len(posts) >= limit:
            break
    return {"status": "ok", "posts": posts, "message": f"搜了 {len(candidates)} 条，符合 {len(posts)} 条"}


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            try:
                ok = xhs.is_authenticated()
            except Exception:
                ok = False
            return self._send(200, {"ok": True, "logged_in": ok})
        self._send(404, {"error": "not found"})

    def do_POST(self):
        if self.path != "/search":
            return self._send(404, {"error": "not found"})
        req = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        started = time.time()
        res = search(req)
        print(f"[search] {keywords(req)} → {res['status']} {res.get('message','')} ({time.time()-started:.0f}s)", flush=True)
        self._send(200, res)

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    if "--links" in sys.argv:
        TEST_LINKS = sys.argv[sys.argv.index("--links") + 1].split(",")
        print("测试模式：不搜小红书，用这些帖子当搜索结果：", TEST_LINKS, flush=True)
    print(f"岗位搜索服务：http://127.0.0.1:{PORT}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()

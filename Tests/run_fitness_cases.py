# 跑健身用例：python3 Tests/run_fitness_cases.py [1,2,...]
# 每个用例从「已连接 B 站收藏夹」的干净状态开始（Tests/fitness_base_state.json），发一句话，记录 Agent 的回复、调用的工具、挑出的视频。
# 结果写到 Tests/case_results_fitness.json（不进 git）
import json, subprocess, time, os, sys
SIM = '04BB9E07-4A8F-4DF1-93E4-C70B96BBA6E7'; APP = 'com.tiantian.agent'
HERE = os.path.dirname(os.path.abspath(__file__))
cases = json.load(open(os.path.join(HERE, 'fitness_cases.json')))
base = json.load(open(os.path.join(HERE, 'fitness_base_state.json')))
only = [int(x) for x in sys.argv[1].split(',')] if len(sys.argv) > 1 else None
D = subprocess.check_output(['xcrun', 'simctl', 'get_app_container', SIM, APP, 'data']).decode().strip() + '/Documents'


def render(m):
    k = m['kind']
    if 'text' in k: return ('用户' if k['text']['role'] == 'user' else '助理') + '：' + k['text']['text']
    return '[' + list(k.keys())[0] + '] ' + json.dumps(list(k.values())[0], ensure_ascii=False)


out = []
for i, msg in enumerate(cases, 1):
    if only and i not in only: continue
    subprocess.run(['xcrun', 'simctl', 'terminate', SIM, APP], capture_output=True); time.sleep(1)
    json.dump(base, open(os.path.join(D, 'state.json'), 'w'), ensure_ascii=False)
    json.dump([msg], open(os.path.join(D, 'test_script.json'), 'w'), ensure_ascii=False)
    subprocess.run(['xcrun', 'simctl', 'launch', SIM, APP], capture_output=True)
    last = None; stable = 0; t0 = time.time()
    while time.time() - t0 < 300:
        time.sleep(3)
        try: s = json.load(open(os.path.join(D, 'state.json')))
        except Exception: continue
        msgs = s['messages']
        idx = [n for n, m in enumerate(msgs) if 'text' in m['kind'] and m['kind']['text']['role'] == 'user']
        snap = json.dumps(msgs, ensure_ascii=False)
        if idx and len(msgs) > idx[-1] + 1:
            stable = stable + 1 if snap == last else 0
            if stable >= 5: break
        last = snap
    s = json.load(open(os.path.join(D, 'state.json')))
    vids = {v['id']: v for v in s.get('favVideos', []) + s.get('foundVideos', [])}
    picked = []
    for m in s['messages']:
        if 'results' in m['kind']:
            for vid in m['kind']['results']['videoIds']:
                v = vids.get(vid, {})
                picked.append({'id': vid, 'title': v.get('title'), 'min': v.get('minutes'), 'plays': v.get('plays'),
                               'from': '搜索' if v.get('fromSearch') else '收藏', 'points': v.get('reasons')})
    calls = []
    for n, m in enumerate(s['apiHistory']):
        for c in (m.get('tool_calls') or []):
            res = s['apiHistory'][n + 1]['content'] if n + 1 < len(s['apiHistory']) else ''
            calls.append(c['function']['name'] + ' ' + c['function']['arguments'][:160] + ('  → ' + res[:120] if res.startswith('错误') else ''))
    out.append({'case': i, 'input': msg, 'messages': [render(m) for m in s['messages'][1:]], 'picked': picked,
                'goals': [{k: g.get(k) for k in ('title', 'days', 'time', 'videoIds', 'mode', 'summary')} for g in s['goals']],
                'calls': calls})
    print('case', i, 'done', flush=True)
json.dump(out, open(os.path.join(HERE, 'case_results_fitness.json'), 'w'), ensure_ascii=False, indent=1)
print('ALL DONE')

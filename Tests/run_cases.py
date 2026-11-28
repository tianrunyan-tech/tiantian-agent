# 跑对话测试用例：python3 Tests/run_cases.py Tests [1,8]（需要先在模拟器装好 Debug 版），结果写到 Tests/case_results_*.json
import json, subprocess, time, os, sys
SIM='04BB9E07-4A8F-4DF1-93E4-C70B96BBA6E7'; APP='com.tiantian.agent'
sp=sys.argv[1]
cases=json.load(open(os.path.join(sp,'cases.json')))
only=[int(x) for x in sys.argv[2].split(',')] if len(sys.argv)>2 else None
D=subprocess.check_output(['xcrun','simctl','get_app_container',SIM,APP,'data']).decode().strip()+'/Documents'
out=[]
def render(m):
    k=m['kind']
    if 'text' in k: return ('用户' if k['text']['role']=='user' else '助理')+'：'+k['text']['text']
    return '['+list(k.keys())[0]+'] '+json.dumps(list(k.values())[0],ensure_ascii=False)
for i,(m1,m2) in enumerate(cases,1):
    if only and i not in only: continue
    subprocess.run(['xcrun','simctl','terminate',SIM,APP],capture_output=True); time.sleep(1)
    for f in ['state.json']:
        try: os.remove(os.path.join(D,f))
        except FileNotFoundError: pass
    json.dump([m1,m2],open(os.path.join(D,'test_script.json'),'w'),ensure_ascii=False)
    subprocess.run(['xcrun','simctl','launch',SIM,APP],capture_output=True)
    last=None; stable=0; t0=time.time()
    while time.time()-t0<240:
        time.sleep(3)
        try: s=json.load(open(os.path.join(D,'state.json')))
        except Exception: continue
        msgs=s['messages']
        users=[m for m in msgs if 'text' in m['kind'] and m['kind']['text']['role']=='user']
        snap=json.dumps(msgs,ensure_ascii=False)
        idx=[n for n,m in enumerate(msgs) if 'text' in m['kind'] and m['kind']['text']['role']=='user']
        answered = len(idx)>=2 and any(not('text' in m['kind'] and m['kind']['text']['role']=='user') for m in msgs[idx[1]+1:])
        if answered:
            stable = stable+1 if snap==last else 0
            if stable>=4: break
        last=snap
    s=json.load(open(os.path.join(D,'state.json')))
    msgs=s['messages'][1:]
    out.append({'case':i,'messages':[render(m) for m in msgs],'trackings':s.get('trackings',[])})
    print('case',i,'done',flush=True)
json.dump(out,open(os.path.join(sp,'case_results_%s.json' % (sys.argv[2] if len(sys.argv)>2 else 'all')),'w'),ensure_ascii=False,indent=1)
print('ALL DONE')

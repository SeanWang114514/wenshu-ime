# -*- coding: utf-8 -*-
import io, urllib.request, json
REPO = r'D:/VibeCoding/wenshu-ime'
DICTS = [REPO + '/rime-sandbox/cn_dicts/8105.dict.yaml', REPO + '/rime-sandbox/cn_dicts/base.dict.yaml']
BIGRAM = REPO + '/rime-sandbox/predict-bigram.txt'

def load_dict():
    pool = {}
    for DICT in DICTS:
        started = False
        for line in io.open(DICT, encoding='utf-8'):
            if line.strip() == '...': started = True; continue
            if not started or line.startswith('#'): continue
            p = line.rstrip('\n').split('\t')
            if len(p) < 3 or len(p[0]) != 1: continue
            try: w = int(p[2])
            except: continue
            pool.setdefault(p[1].strip(), {})[p[0]] = max(w, pool.get(p[1].strip(), {}).get(p[0], 0))
    return {k: sorted(d.items(), key=lambda x: -x[1]) for k, d in pool.items()}

def load_bigram():
    allb = open(BIGRAM, 'rb').read(); nl1 = allb.find(b'\n'); _, n = allb[:nl1].decode('utf-8').split(); n=int(n)
    idx={}; pos=nl1+1
    for _ in range(n):
        nl=allb.find(b'\n',pos)
        if nl<0: break
        ch,off,ln=allb[pos:nl].decode('utf-8').split('\t'); idx[ch]=(int(off),int(ln)); pos=nl+1
    return allb,idx

def bucket(allb,idx,ch):
    e=idx.get(ch)
    if not e: return None
    off,ln=e; blob=allb[off:off+ln].decode('utf-8'); ts,_,rest=blob.partition('\t')
    try: total=int(ts)
    except: return None
    if total<=0: return None
    m={}
    for tok in rest.split(' '):
        if '=' in tok:
            s,c=tok.rsplit('=',1)
            try: m[s]=int(c)
            except: pass
    return total,m

def fetch(limit=120):
    url='https://api.tatoeba.org/unstable/sentences?lang=cmn&sort=random'+':20261213'+'&limit='+str(limit)
    req=urllib.request.Request(url,headers={'User-Agent':'wenshu-eval/1.0'})
    with urllib.request.urlopen(req,timeout=30) as r: data=json.load(r)
    return [it.get('text','') for it in data.get('data',[]) if it.get('text')]

def is_cjk(c):
    o=ord(c); return 0x4E00<=o<=0x9FFF or 0x3400<=o<=0x4DBF

def collect_cases(sents,pool,rev,allb,idx):
    cases=[]
    for sent in sents:
        prev=None
        for c in sent:
            if not is_cjk(c): prev=None; continue
            if prev is not None:
                gold,ctx=c,prev; best=None
                for py in rev.get(gold,[]):
                    lst=pool.get(py,[])
                    if len(lst)>=2 and (best is None or len(lst)>len(best)): best=lst
                if best:
                    nr=next((i for i,(ch,_) in enumerate(best) if ch==gold),None)
                    if nr is not None:
                        b=bucket(allb,idx,ctx)
                        scores=[]
                        for rank,(ch,wt) in enumerate(best):
                            sc=0.0
                            if b:
                                cc=b[1].get(ch)
                                if cc: sc=cc/b[0]
                            scores.append((sc,rank,ch))
                        cases.append((scores,nr,ctx,gold,best))
            prev=c
    return cases

def order_current(scores, STRONG_P):
    strong=[(s,r,ch) for (s,r,ch) in scores if s>=STRONG_P]
    strong.sort(key=lambda x:(-x[0], x[1]))
    picked=set(ch for _,_,ch in strong)
    return [ch for _,_,ch in strong]+[ch for (s,r,ch) in scores if ch not in picked]

def order_guard(scores, STRONG_P, margin, eps=1e-12):
    nt=max(scores,key=lambda x:(-x[1]))  # natural rank0 => r smallest => use -x[1]? need min r
    # natural top1 is the one with rank==0
    nt_score=[s for s,r,ch in scores if r==0][0]
    strong=[]
    for s,r,ch in scores:
        if s>=STRONG_P:
            if s > nt_score*(1.0+margin) or (nt_score<eps and s>=STRONG_P):
                strong.append((s,r,ch))
    strong.sort(key=lambda x:(-x[0],x[1]))
    picked=set(ch for _,_,ch in strong)
    return [ch for _,_,ch in strong]+[ch for (s,r,ch) in scores if ch not in picked]

def evaluate(cases,fn):
    total=len(cases); nat1=filt1=demote=promote=0; mrr=0.0
    for scores,nr,ctx,gold,best in cases:
        order=fn(scores); fr=order.index(gold)
        n_top=(nr==0); f_top=(fr==0)
        if n_top: nat1+=1
        if f_top: filt1+=1
        if n_top and not f_top: demote+=1
        if (not n_top) and f_top: promote+=1
        mrr+=1.0/(fr+1)
    return dict(total=total,nat1=nat1,filt1=filt1,demote=demote,promote=promote,mrr=(mrr/total if total else 0))

def main():
    pool=load_dict(); allb,idx=load_bigram()
    rev={}
    for py,lst in pool.items():
        for ch,_ in lst: rev.setdefault(ch,[]).append(py)
    sents=fetch(120); print('fetched sentences',len(sents),flush=True)
    cases=collect_cases(sents,pool,rev,allb,idx); print('cases',len(cases),flush=True)
    variants=[
        ('current STRONG_P=0.02', lambda s: order_current(s,0.02)),
        ('STRONG_P=0.05', lambda s: order_current(s,0.05)),
        ('STRONG_P=0.10', lambda s: order_current(s,0.10)),
        ('STRONG_P=0.20', lambda s: order_current(s,0.20)),
        ('guard 0.02 margin=0.5', lambda s: order_guard(s,0.02,0.5)),
        ('guard 0.02 margin=1.0', lambda s: order_guard(s,0.02,1.0)),
        ('guard 0.02 margin=2.0', lambda s: order_guard(s,0.02,2.0)),
        ('guard 0.05 margin=1.0', lambda s: order_guard(s,0.05,1.0)),
    ]
    for name,fn in variants:
        r=evaluate(cases,fn)
        print('%-26s top1=%d (%.4f) demote=%d promote=%d MRR=%.4f' % (name,r['filt1'],r['filt1']/r['total'],r['demote'],r['promote'],r['mrr']))
    r0=evaluate(cases,lambda s: order_current(s,0.02))
    print('natural top1=%d (%.4f)' % (r0['nat1'], r0['nat1']/r0['total']))
main()

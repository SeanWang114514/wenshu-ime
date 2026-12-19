# -*- coding: utf-8 -*-
"""FAITHFUL candidate-rerank evaluation for predict_filter (single-char pool).
Implements the real filter semantics: only candidates with score >= STRONG_P are
promoted (sorted by score desc), everything else keeps natural order.
Corpus fetched at runtime, NOT persisted."""
import io, urllib.request, json
REPO = r'D:/VibeCoding/wenshu-ime'
DICTS = [REPO + '/rime-sandbox/cn_dicts/8105.dict.yaml', REPO + '/rime-sandbox/cn_dicts/base.dict.yaml']
BIGRAM = REPO + '/rime-sandbox/predict-bigram.txt'
OUT = REPO + '/tests/eval_candidate_rerank_result.txt'
STRONG_P = 0.001  # must match predict_filter.lua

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

def filter_order(scores, strong_p):
    strong=[(s,r,ch) for (s,r,ch) in scores if s>=strong_p]
    strong.sort(key=lambda x:(-x[0], x[1]))
    picked=set(ch for _,_,ch in strong)
    return [ch for _,_,ch in strong]+[ch for (s,r,ch) in scores if ch not in picked]

def main():
    pool=load_dict(); allb,idx=load_bigram()
    rev={}
    for py,lst in pool.items():
        for ch,_ in lst: rev.setdefault(ch,[]).append(py)
    sents=fetch(120)
    total=nat1=filt1=stay=demote=promote=tn=0; mrr_n=mrr_f=0.0
    ex_p=[]; ex_d=[]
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
                        b=bucket(allb,idx,ctx); scores=[]
                        for rank,(ch,wt) in enumerate(best):
                            sc=0.0
                            if b:
                                cc=b[1].get(ch)
                                if cc: sc=cc/b[0]
                            scores.append((sc,rank,ch))
                        order=filter_order(scores,STRONG_P); fr=order.index(gold)
                        total+=1
                        n_top=nr==0; f_top=fr==0
                        if n_top: nat1+=1
                        if f_top: filt1+=1
                        if n_top and f_top: stay+=1
                        if n_top and not f_top: demote+=1
                        if (not n_top) and f_top: promote+=1
                        if (not n_top) and (not f_top): tn+=1
                        mrr_n+=1.0/(nr+1); mrr_f+=1.0/(fr+1)
                        if (not n_top) and f_top and len(ex_p)<8:
                            ex_p.append('%s+%s pool[%s] nat=%d->top1'%(ctx,gold,''.join(x for x,_ in best[:6]),nr))
                        if n_top and not f_top and len(ex_d)<8:
                            ex_d.append('%s+%s pool[%s] top1->%d'%(ctx,gold,''.join(x for x,_ in best[:6]),fr))
            prev=c
    L=[]
    L.append('FAITHFUL candidate-rerank evaluation (single-char, ambiguous pinyin pool>=2)')
    L.append('corpus: Tatoeba cmn 120 sentences sort=random:20261213, fetched at runtime, NOT persisted')
    L.append('pool: repo 8105.dict.yaml + base.dict.yaml single-char entries sharing exact pinyin')
    L.append('natural = dict-weight order; filter = predict_filter.lua semantics (score>=STRONG_P=%.3f promoted, rest natural)'%STRONG_P)
    L.append('score = P(next_char | last_committed_char) from repo predict-bigram.txt')
    L.append('cases=%d'%total)
    L.append('natural top1=%.4f  filtered top1=%.4f  delta=+%.1f pts (%d->%d)'%(nat1/total,filt1/total,100*(filt1-nat1)/total,nat1,filt1))
    L.append('MRR natural=%.4f  filtered=%.4f'%(mrr_n/total,mrr_f/total))
    L.append('confusion: retained=%d demoted=%d promoted=%d still_off=%d'%(stay,demote,promote,tn))
    L.append('examples promoted to top1:')
    L+=['  '+e for e in ex_p]
    L.append('examples demoted from top1:')
    L+=['  '+e for e in ex_d]
    txt='\n'.join(L); io.open(OUT,'w',encoding='utf-8').write(txt); print(txt)
main()

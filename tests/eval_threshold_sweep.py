# -*- coding: utf-8 -*-
import io, urllib.request, json
REPO=r'D:/VibeCoding/wenshu-ime'
DICTS=[REPO+'/rime-sandbox/cn_dicts/8105.dict.yaml',REPO+'/rime-sandbox/cn_dicts/base.dict.yaml']
BIGRAM=REPO+'/rime-sandbox/predict-bigram.txt'
def load_dict():
    pool={}
    for D in DICTS:
        st=False
        for line in io.open(D,encoding='utf-8'):
            if line.strip()=='...': st=True; continue
            if not st or line.startswith('#'): continue
            p=line.rstrip('\n').split('\t')
            if len(p)<3 or len(p[0])!=1: continue
            try: w=int(p[2])
            except: continue
            pool.setdefault(p[1].strip(),{})[p[0]]=max(w,pool.get(p[1].strip(),{}).get(p[0],0))
    return {k:sorted(d.items(),key=lambda x:-x[1]) for k,d in pool.items()}
def load_bigram():
    allb=open(BIGRAM,'rb').read(); nl1=allb.find(b'\n'); _,n=allb[:nl1].decode('utf-8').split(); n=int(n)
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
def order(scores,sp):
    strong=[(s,r,ch) for (s,r,ch) in scores if s>=sp]
    strong.sort(key=lambda x:(-x[0],x[1]))
    picked=set(ch for _,_,ch in strong)
    return [ch for _,_,ch in strong]+[ch for (s,r,ch) in scores if ch not in picked]
def main():
    pool=load_dict(); allb,idx=load_bigram()
    rev={}
    for py,lst in pool.items():
        for ch,_ in lst: rev.setdefault(ch,[]).append(py)
    sents=fetch(120)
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
                        b=bucket(allb,idx,ctx); sc=[]
                        for rank,(ch,wt) in enumerate(best):
                            v=0.0
                            if b:
                                cc=b[1].get(ch)
                                if cc: v=cc/b[0]
                            sc.append((v,rank,ch))
                        cases.append((sc,nr,gold))
            prev=c
    total=len(cases); nat1=sum(1 for _,nr,_ in cases if nr==0)
    print('cases',total,'natural top1',nat1,'(%.4f)'%(nat1/total))
    for sp in [0.0,0.002,0.005,0.008,0.01,0.015,0.02,0.03,0.05]:
        t1=t3=dem=pro=0; mrr=0.0
        for sc,nr,gold in cases:
            o=order(sc,sp); fr=o.index(gold)
            if fr==0: t1+=1
            if fr<3: t3+=1
            if nr==0 and fr!=0: dem+=1
            if nr!=0 and fr==0: pro+=1
            mrr+=1.0/(fr+1)
        print('STRONG_P=%-6s top1=%d(%.4f) top3=%.4f demote=%d promote=%d MRR=%.4f'%(sp,t1,t1/total,t3/total,dem,pro,mrr/total))
main()

import ctypes as c, os, pathlib, shutil, tempfile, time
root=pathlib.Path(os.environ['ProgramFiles'])/'Wenshu'; original=pathlib.Path(os.environ['APPDATA'])/'Wenshu'
class Traits(c.Structure): _fields_=[('size',c.c_int),*[(x,c.c_char_p) for x in ('shared','user','name','code','version','app')]]
class Composition(c.Structure): _fields_=[('length',c.c_int),('cursor_pos',c.c_int),('sel_start',c.c_int),('sel_end',c.c_int),('preedit',c.c_char_p)]
class Candidate(c.Structure): _fields_=[('text',c.c_char_p),('comment',c.c_char_p),('reserved',c.c_void_p)]
class Menu(c.Structure): _fields_=[('page_size',c.c_int),('page_no',c.c_int),('last',c.c_int),('highlighted',c.c_int),('num_candidates',c.c_int),('candidates',c.POINTER(Candidate)),('select_keys',c.c_char_p)]
class Context(c.Structure): _fields_=[('size',c.c_int),('composition',Composition),('menu',Menu),('preview',c.c_char_p),('select_labels',c.POINTER(c.c_char_p))]
class Commit(c.Structure): _fields_=[('size',c.c_int),('text',c.c_char_p)]
with os.add_dll_directory(str(root)), tempfile.TemporaryDirectory(prefix='wenshu-smoke-') as tmp:
    user=pathlib.Path(tmp)
    for name in ('build','lua','opencc','custom_phrase.txt','num_phrase.txt','vmenu-settings.txt'):
        p=original/name
        if p.is_dir(): shutil.copytree(p,user/name)
        elif p.is_file(): shutil.copy2(p,user/name)
    removed=os.environ.get('SMOKE_REMOVE')
    if removed:
        schema=user/'build'/'rime_ice.schema.yaml'
        text=schema.read_text(encoding='utf-8')
        needle='    - "'+removed+'"\n'
        assert needle in text, 'processor not found: '+removed
        schema.write_text(text.replace(needle,''),encoding='utf-8')

    lib=c.CDLL(str(root/'rime.dll'))
    def bind(name, ret, *args):
        f=getattr(lib,'Rime'+name); f.argtypes=args; f.restype=ret; return f
    traits=Traits(c.sizeof(Traits)-4,str(root/'data').encode(),tmp.encode(),b'Wenshu Smoke',b'wenshu',b'1',b'rime.wenshu_smoke')
    for name in ('Setup','Initialize'): bind(name,None,c.POINTER(Traits))(c.byref(traits))
    sid=0
    try:
        sid=bind('CreateSession',c.c_size_t)(); assert sid,'RimeCreateSession failed'
        assert bind('SelectSchema',c.c_int,c.c_size_t,c.c_char_p)(sid,b'rime_ice'),'rime_ice failed'
        bind('SetOption',None,c.c_size_t,c.c_char_p,c.c_int)(sid,b'ascii_mode',0)
        key=bind('ProcessKey',c.c_int,c.c_size_t,c.c_int,c.c_int)
        get=bind('GetContext',c.c_int,c.c_size_t,c.POINTER(Context)); free=bind('FreeContext',None,c.POINTER(Context))
        preedit=''
        for ch in 'nihao':
            assert key(sid,ord(ch),0),'key not consumed '+ch
            key(sid,ord(ch),1 << 30)  # RELEASE_MASK after Weasel modifier expansion
            ctx=Context();ctx.size=c.sizeof(Context)-4
            assert get(sid,c.byref(ctx)),'RimeGetContext failed'
            try:
                preedit=(ctx.composition.preedit or b'').decode()
                candidates=[ctx.menu.candidates[i].text.decode() for i in range(min(ctx.menu.num_candidates,5))] if ctx.menu.candidates else []
                print('AFTER='+ch+' PREEDIT='+ascii(preedit)+' CANDIDATES='+repr([ascii(x) for x in candidates]),flush=True)
            finally: free(c.byref(ctx))
        assert preedit=='ni hao' and candidates[0]=='你好','Pinyin composition/candidates missing'
        assert key(sid,ord(' '),0),'space not consumed'
        commit=Commit();commit.size=c.sizeof(Commit)-4
        assert bind('GetCommit',c.c_int,c.c_size_t,c.POINTER(Commit))(sid,c.byref(commit)),'space did not commit'
        try:
            text=commit.text.decode(); print('RIME_COMMIT='+ascii(text)); assert text=='你好'
        finally: bind('FreeCommit',c.c_int,c.POINTER(Commit))(c.byref(commit))
    finally:
        if sid: bind('DestroySession',c.c_int,c.c_size_t)(sid)
        bind('Finalize',None)()

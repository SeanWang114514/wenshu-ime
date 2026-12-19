import ctypes as c, os, sys
from pathlib import Path
sys.path.insert(0,"tests"); from test_engine_context import Engine
e=Engine("C:/Program Files/Wenshu/rime.dll",os.environ["APPDATA"]+"/Wenshu"); e.open()
buf=c.create_string_buffer(128); get=e.fn("get_property",c.c_int,[c.c_uint64,c.c_char_p,c.c_char_p,c.c_size_t]);
e.keys("a"); raw=e.fn("get_input",c.c_char_p,[c.c_uint64]); print("input",raw(e.sid)); print("presentation",get(e.sid,b"wenshu_presentation",buf,len(buf)),buf.value)
e.finish()

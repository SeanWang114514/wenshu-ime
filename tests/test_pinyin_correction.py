"""Real DLL Lua runtime with mock dictionary, covering bounded typo correction and quality guards."""
import ctypes
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HARNESS = r'''
package.path = "__LUA_DIR__/?.lua;" .. package.path
local responses, queries = {}, 0
local readings = { ["剪"]="jian", ["贴"]="tie", ["板"]="ban", ["忒"]="tei",
  ["帖"]="tie",
  ["见"]="jian", ["半"]="ban", ["甲"]="bac", ["乙"]="de", ["丙"]="acb", ["丁"]="de",
  ["目"]="mu", ["的"]="de", ["法"]="fa", ["案"]="an", ["烦"]="fan", ["啊"]="a",
  ["闸"]="zha", ["楼"]="lou", ["扎"]="zha", ["招"]="zhao", ["录"]="lu",
  ["宝"]="bao", ["座"]="zuo", ["把"]="ba", ["走"]="zou", ["哦"]="o" }
ReverseLookup = function() return {lookup=function(_, text) return readings[text] or "" end} end
Segment = function(start, finish) return {start=start,_end=finish} end
Set = function(value) return value end
Candidate = function(kind, start, finish, text, comment)
  return {type=kind,start=start,_end=finish,text=text,comment=comment}
end
Component = {Translator=function()
  return {query=function(_, spelling)
    queries = queries + 1
    local rows, index = responses[spelling] or {}, 0
    return {iter=function() return function() index=index+1; return rows[index] end end}
  end}
end}
local correction = require("pinyin_correction")
local function phrase(text, preedit, spelling, quality)
  return {type="phrase",start=0,_end=#spelling,text=text,preedit=preedit,quality=quality or 2.2}
end
local function sentence(text, preedit, spelling, quality)
  return {type="sentence",start=0,_end=#spelling,text=text,preedit=preedit,quality=quality or 0}
end
local function fixture()
  responses = {jiantieban={phrase("剪贴板", "jian tie ban", "jiantieban")}}
  queries = 0
  local raw = "jianteiban"
  local props = { ["prediction/captured"]="1", ["prediction/baseline_raw"]=raw,
    ["prediction/baseline_type"]="sentence", ["prediction/baseline_start"]="0",
    ["prediction/baseline_end"]=tostring(#raw), ["prediction/baseline_text"]="见忒半" }
  local ctx = {caret_pos=#raw, get_property=function(_, key) return props[key] or "" end,
    get_option=function() return false end}
  local list = {{type="sentence",start=0,_end=#raw,text="剪忒半",preedit="jian tei ban",quality=2},
    {type="phrase",start=0,_end=4,text="见",preedit="jian",quality=1}}
  return list, ctx, raw, {engine={context=ctx}}, props
end

-- 1. 基本换位纠错：原拼写不合法 → 唯一换位词典词置顶，原候选保留，查询有界。
local list,ctx,raw,env,props=fixture()
local out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="jiantieban" and out[1].text=="剪贴板")
assert(out[1].type=="pinyin_correction" and out[1].comment=="纠错→jiantieban")
assert(out[1].start==0 and out[1]._end==#raw and out[1].preedit==list[1].preedit)
assert(out[2]==list[1] and out[3]==list[2], "keep originals and identity")
assert(queries<=#raw, "bounded queries (orig + adjacent swaps)")

-- 2. 缓存命中不重复查询。
local previous=queries
correction.apply(list,ctx,raw,env)
assert(queries==previous, "cache plain values, not candidates")

-- 3. pins / 选择中 / 英文模式 / 光标不在末尾直接退出。
for _,key in ipairs({"nova_pins","nova_sel"}) do
  list,ctx,raw,env,props=fixture(); props[key]="1"
  out,spelling=correction.apply(list,ctx,raw,env)
  assert(out==list and spelling=="" and queries==0)
end
list,ctx,raw,env,props=fixture(); ctx.caret_pos=3
assert(correction.apply(list,ctx,raw,env)==list and queries==0)
list,ctx,raw,env,props=fixture(); ctx.get_option=function() return true end
assert(correction.apply(list,ctx,raw,env)==list and queries==0)

-- 4. 首候选类型：非文本候选拒绝；文本类/权重类接受。
for _,kind in ipairs({"raw","nova_block","num_live"}) do
  list,ctx,raw,env,props=fixture(); list[1].type=kind
  assert(correction.apply(list,ctx,raw,env)==list and queries==0)
end
for _,kind in ipairs({"phrase","sentence","custom_phrase","user_phrase","nova_weight"}) do
  list,ctx,raw,env,props=fixture(); list[1].type=kind
  out,spelling=correction.apply(list,ctx,raw,env)
  assert(spelling=="jiantieban" and out[1].text=="剪贴板", "base type "..kind.." accepted")
end

-- 5. baseline 元数据校验。
list,ctx,raw,env,props=fixture(); props["prediction/baseline_type"]="raw"
assert(correction.apply(list,ctx,raw,env)==list and queries==0)
list,ctx,raw,env,props=fixture(); props["prediction/baseline_raw"]="old"
assert(correction.apply(list,ctx,raw,env)==list and queries==0)
list,ctx,raw,env,props=fixture(); props["prediction/baseline_end"]="99"
assert(correction.apply(list,ctx,raw,env)==list and queries==0, "invalid captured range")
list,ctx,raw,env,props=fixture(); props["prediction/baseline_end"]="0"
assert(correction.apply(list,ctx,raw,env)==list and queries==0, "empty captured range")

-- 6. 原拼写本身是词典词：只有更常见的换位词典词才能顶掉。
list,ctx,raw,env,props=fixture()
responses.jianteiban={phrase("见忒半", "jian tei ban", "jianteiban", 2.2)}
responses.jiantieban[1].quality=2.1
assert(correction.apply(list,ctx,raw,env)==list, "rarer swap must not replace dictionary phrase")
env._correction_cache=nil
responses.jiantieban[1].quality=2.2
assert(correction.apply(list,ctx,raw,env)==list, "equal frequency must not replace")
env._correction_cache=nil
responses.jiantieban[1].quality=2.3
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="jiantieban" and out[1].text=="剪贴板", "more frequent swap wins")

-- 7. 换位结果必须是精确词典词：整句/错读音/部分覆盖/超出前瞻窗口都不算。
list,ctx,raw,env,props=fixture(); responses.jiantieban[1]=sentence("剪贴板", "jian tie ban", "jiantieban")
assert(correction.apply(list,ctx,raw,env)==list, "sentence-type swap ignored")
list,ctx,raw,env,props=fixture(); responses.jiantieban[1].preedit="jian tei ban"
assert(correction.apply(list,ctx,raw,env)==list, "reject wrong spelling")
list,ctx,raw,env,props=fixture(); responses.jiantieban[1].text="剪忒半"
assert(correction.apply(list,ctx,raw,env)==list, "reject fuzzy reading")
list,ctx,raw,env,props=fixture(); responses.jiantieban[1]._end=7
assert(correction.apply(list,ctx,raw,env)==list, "reject partial coverage")
list,ctx,raw,env,props=fixture()
local saved=responses.jiantieban[1]
responses.jiantieban={}
for index=1,16 do responses.jiantieban[index]=phrase("甲乙","a b","jiantieban") end
responses.jiantieban[17]=saved
assert(correction.apply(list,ctx,raw,env)==list, "query result cap")

-- 8. 多个换位拼写：同质量弃权，质量不同取更常见者。
list,ctx,raw,env,props=fixture()
raw="abcde"; ctx.caret_pos=#raw
props["prediction/baseline_raw"]=raw; props["prediction/baseline_end"]=tostring(#raw)
list[1]._end=#raw; list[1].text="剪忒半"; list[1].preedit="a b c d e"
responses={bacde={phrase("甲乙","bac de","bacde",2.2)},acbde={phrase("丙丁","acb de","acbde",2.2)}}
assert(correction.apply(list,ctx,raw,env)==list, "equal-quality spellings must abstain")
env._correction_cache=nil
responses.acbde[1].quality=2.3
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="acbde" and out[1].text=="丙丁", "higher-quality spelling wins")

-- 9. 原拼写是合法拼音但不是词典词：只接受足够常见的词典词。
list,ctx,raw,env,props=fixture()
raw="zhalou"; ctx.caret_pos=#raw
props["prediction/baseline_raw"]=raw; props["prediction/baseline_end"]=tostring(#raw)
list[1]={type="sentence",start=0,_end=#raw,text="扎楼",preedit="zha lou",quality=0}
responses={zhalou={sentence("扎楼","zha lou","zhalou")},
  zhaolu={phrase("招录","zhao lu","zhaolu",2.200276)}}
assert(correction.apply(list,ctx,raw,env)==list, "mediocre swap must not replace valid pinyin sentence")
env._correction_cache=nil
responses.zhaolu[1].quality=2.2005
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="zhaolu" and out[1].text=="招录", "common swap may replace plain pinyin sentence")

-- 9b. 3 字整句（引擎拼凑的碎片）可被任意换位词典词替换。
list,ctx,raw,env,props=fixture()
raw="bazouo"; ctx.caret_pos=#raw
props["prediction/baseline_raw"]=raw; props["prediction/baseline_end"]=tostring(#raw)
list[1]={type="sentence",start=0,_end=#raw,text="把走哦",preedit="ba zou o",quality=0}
responses={bazouo={sentence("把走哦","ba zou o","bazouo")},
  baozuo={phrase("宝座","bao zuo","baozuo",2.2003669)}}
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="baozuo" and out[1].text=="宝座", "three-char sentence fragment replaced by common word")

-- 9c. Nova 上下文改写后，纠错若只是退回原首候选则不覆盖 Nova。
list,ctx,raw,env,props=fixture()
responses.jiantieban={
  phrase("剪贴板", "jian tie ban", "jiantieban", 2.3),
  phrase("剪帖板", "jian tie ban", "jiantieban", 2.2),
}
list[1].text="剪帖板"; props["prediction/nova_text"]="剪帖板"; props["prediction/pre_native_top"]="剪贴板"
assert(correction.apply(list,ctx,raw,env)==list, "do not undo nova context rewrite with baseline top")
-- Nova 改写的词不是纠错拼写下的合法词典词时，纠错仍可覆盖。
env._correction_cache=nil
responses.jiantieban={phrase("剪贴板", "jian tie ban", "jiantieban", 2.3)}
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="jiantieban" and out[1].text=="剪贴板", "invalid nova rewrite does not block correction")
-- 原拼写是词典词且 Nova 已改写时，小幅质量差不得覆盖，明显更常见才覆盖。
list,ctx,raw,env,props=fixture()
responses.jianteiban={phrase("见忒半", "jian tei ban", "jianteiban", 2.2)}
responses.jiantieban={phrase("剪贴板", "jian tie ban", "jiantieban", 2.2003)}
list[1].text="剪帖板"; props["prediction/nova_text"]="剪帖板"; props["prediction/pre_native_top"]="剪贴板"
assert(correction.apply(list,ctx,raw,env)==list, "small quality delta must not override nova rewrite")
env._correction_cache=nil
responses.jiantieban[1].quality=2.2005
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="jiantieban" and out[1].text=="剪贴板", "large quality delta may override nova rewrite")
list,ctx,raw,env,props=fixture()
responses.jianteiban={phrase("见忒半", "jian tei ban", "jianteiban", 2.2)}
responses.jiantieban={phrase("剪贴板", "jian tie ban", "jiantieban", 2.2004)}
list[1].text="剪帖板"; props["prediction/nova_text"]="剪帖板"; props["prediction/pre_native_top"]="剪贴板"
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="jiantieban" and out[1].text=="剪贴板", "threshold boundary accepts correction")
list,ctx,raw,env,props=fixture()
responses.jiantieban={
  phrase("剪贴板", "jian tie ban", "jiantieban", 2.3),
  phrase("剪帖板", "jian tie ban", "jiantieban", 2.2),
}
list[1].text="剪帖板"; props["prediction/nova_text"]="剪帖板"; props["prediction/pre_native_top"]="剪贴板"
assert(correction.apply(list,ctx,raw,env)==list, "valid nova rewrite equal to baseline top is preserved")
props["prediction/nova_text"]="剪贴板"
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="jiantieban" and out[1].text=="剪贴板", "non-rewrite nova marker does not block correction")
props["prediction/nova_text"]=""
assert(correction.apply(list,ctx,raw,env,"剪帖板")==list, "fresh nova hint overrides stale property")
out,spelling=correction.apply(list,ctx,raw,env,"剪贴板")
assert(spelling=="jiantieban" and out[1].text=="剪贴板", "hint equal to baseline top is not a rewrite")

-- 10. 4 字母换位（mdue → mude 目的）。
list,ctx,raw,env,props=fixture()
raw="mdue"; ctx.caret_pos=#raw
props["prediction/baseline_raw"]=raw; props["prediction/baseline_end"]=tostring(#raw)
list[1]={type="sentence",start=0,_end=#raw,text="目睹阿",preedit="mu du e",quality=0}
responses={mude={phrase("目的","mu de","mude",2.2)}}
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="mude" and out[1].text=="目的", "four-letter transposition corrected")

-- 11. 部分匹配基线可被完整词典纠错替换，并保留原始整段预编辑。
list,ctx,raw,env,props=fixture()
list[1].type="phrase"; list[1]._end=4; list[1].text="见"; list[1].preedit="jian"
props["prediction/baseline_type"]="phrase"; props["prediction/baseline_end"]="4"
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="jiantieban" and out[1]._end==#raw and out[1].preedit==raw,
  "complete dictionary correction may replace partial match, with full original-input preedit")
assert(out[2]==list[1], "partial original remains selectable")

-- 12. 选中前缀后的活动片段。
list,ctx,raw,env,props=fixture()
raw="bushujianteiban"; ctx.caret_pos=#raw
props["prediction/baseline_raw"]=raw; props["prediction/baseline_start"]="5"
props["prediction/baseline_end"]=tostring(#raw)
ctx.composition={back=function() return {start=5,_end=#raw} end}
list[1].start=5; list[1]._end=#raw; list[2].start=5; list[2]._end=9
out,spelling=correction.apply(list,ctx,raw,env)
assert(spelling=="jiantieban" and out[1].start==5 and out[1]._end==#raw)

print("PASS pinyin correction: quality-aware swap selection, sentence/nova guards, four-letter typos, identity, cache, pins/ASCII, partial-match and selected-suffix recovery")
'''


def main():
    library = ctypes.CDLL(str(Path(sys.argv[1]).resolve()))
    library.luaL_newstate.restype = ctypes.c_void_p
    library.luaL_openlibs.argtypes = [ctypes.c_void_p]
    library.luaL_loadstring.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
    library.lua_pcallk.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int,
                                 ctypes.c_ssize_t, ctypes.c_void_p]
    library.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
    library.lua_tolstring.restype = ctypes.c_char_p
    library.lua_close.argtypes = [ctypes.c_void_p]
    state = library.luaL_newstate()
    library.luaL_openlibs(state)
    try:
        source = HARNESS.replace("__LUA_DIR__", (ROOT / "rime-sandbox/lua").as_posix())
        status = library.luaL_loadstring(state, source.encode("utf-8"))
        if status == 0:
            status = library.lua_pcallk(state, 0, 0, 0, 0, None)
        if status:
            raise AssertionError(library.lua_tolstring(state, -1, None).decode("utf-8"))
    finally:
        library.lua_close(state)


if __name__ == "__main__":
    main()

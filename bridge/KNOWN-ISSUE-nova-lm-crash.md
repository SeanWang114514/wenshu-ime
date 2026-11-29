# 已知问题：nova_lm_filter 在「非拼音 translator」上崩溃（0xc0000005）

状态：**已定位、有可用规避，未根治**（2026-11-29）

## 症状

现役 Nova 版 `rime.dll`（v1.0.5.1 / v1.0.5.2）+ `engine/filters` 启用 `nova_lm_filter` 时，
输入「不是拼音音节产生候选」的编码会直接崩掉 WeaselServer：

| 输入 | 结果 |
|---|---|
| `u` / `uu` / `us` | 不崩 |
| `uuu` / `uuid` | **崩**（`uus` 在第 3 键崩） |
| `uriyue` / `unvzi`（拆字，会真正出候选） | **崩** |
| `rq` / `zzzz` / `v3u` / 普通拼音 | 不崩 |

事件日志（Application / Application Error）签名，三次完全一致：

```
出错应用程序名称： WeaselServer.exe，版本： 0.17.4.0，时间戳： 0x6ad3169e
出错模块名称： rime.dll，版本： 1.16.0.0
异常代码： 0xc0000005
错误偏移： 0x000000000011a7e4   （1.0.5.1）
             0x000000000011aa74  （1.0.5.2）
```

## 现场（gdb attach，mingw gdb 可直接附 Medium 完整性的 WeaselServer）

```
SIGSEGV  rip = 基址+0x11a7e4   rcx = 0   rsi = <容器对象>   rdx = 0
```

崩在 `cmpb $0x0,0x8(%rcx)`，`rcx` 来自 `mov 0x10(%rsi),%rcx` —— 即对象的
`an<Translation>` 成员是**空指针**，读 `Translation::exhausted_`（Translation 基类 bool 在 +8）时 AV。

上下文形态（`.text` 节偏移，objdump 反汇编）：

```
18011aa70  mov 0x10(%rsi),%rcx
18011aa74  cmpb $0x0,0x8(%rcx)      <-- 崩这条，rcx = 0
18011aa78  jne 0x18011ab36
18011aa7e  mov (%rcx),%rax
18011aa80  call *0x10(%rax)         ; Peek()
```

同一对象还有第二个未防护点 `0x18011ab60`（`exhausted()` 的 cache 空、inner 空分支，崩在 `0x18011ab6e`）。
对象布局 `vptr@0 + exhausted_@8` + `an<Translation> translation_@0x10(16B)` +
`vector<an<Candidate>> cache_@0x20` —— 即 **PrefetchTranslation 家族**（Nova 的 fork 把
`CandidateQueue` 从 `list` 改成了 `vector`，所以 `0x20/0x28` 是 begin/end）。

## 判断

- 崩溃与按键本身无关，是「某个 prefetch translation 的内层 translation 为 null」。
- 拆 `nova_lm.cc`（nova-ime/nova-macos `nova-lm/nova_lm.cc`，1497 行）看，`NovaLmFilter::Apply`
  自己不构造 prefetch，只 `New<FifoTranslation>()` + `head->Append` + `return head + translation`；
  它对「没有 nova_tree 的方案/非音节输入」没有防护路径，触发的是上游 filter 链返回的 null translation。
- 开关实验：**只留 nova_lm_filter（nova_bridge 关掉、entity 关掉）也崩**；只留 nova_bridge 不崩
  → 崩溃开关就是 `nova_lm_filter` 本身被启用，但它不是唯一肇事者，是「它启用后链路里的空 translation 被读取」。
- 上游 v1.0.5.2 未修（release note 只提双拼内部编码 / GPT-2 换掉的首选回第 2 位）。

## 试过但放弃：二进制补丁

把 `0x11aa74` 起 14 字节（mov+cmp+jne）改成
`mov rcx,[rsi+0x10]; jmp rel32 → 代码洞`，洞内 `test rcx,rcx; je 退出; cmpb $0,0x8(%rcx); jne 退出; jmp 0x11aa7e`
（代码洞放 `.text` 尾部零区 RVA `0x3e1a74`，并把节表 `.text` VirtualSize 从 `0x3e0a74` 改成 `0x3e0c00`
才让加载器/objdump 认可该地址）。

结果：`uuid`/`uus`/`uuu` 仍崩，只是偏移从 `0x11aa74` 挪到 `0x11ab6e` —— **同一根因有多个未防护访问点**，
打地鼠，放弃。

## 规避（当前采用）

`rime_ice.custom.yaml` 的 `engine/filters` 里注释掉 `- nova_lm_filter`（保留 `lua_filter@*nova_bridge`）：

```yaml
    - lua_filter@*nova_bridge
    # - nova_lm_filter    # 非拼音 translator（u 拆字 / uuid）空指针崩溃，见本文件
```

然后 `WeaselServer.exe /q` → 删 `%APPDATA%Rime\build` → `WeaselDeployer.exe /deploy` → 重启 WeaselServer。

代价：GPT-2 整句打分 / 首候选重排关闭（`nova_lm/*` 参数保留，随时可恢复）。
实测结果：`uuid`/`uus`/`uuu` 不再崩、WeaselServer 不掉进程、`uriyue`→日月、`unvzi`→女子、
`ni`+空格→一，事件日志 0 条新崩溃。

## 下一步（想保住 GPT-2 的做法）

1. gdb attach + 在 `0x18011ab60` 下断点，`x/64gx $rsp` 找调用者，确认是哪个 filter / lua 把 null translation 传到 prefetch。
2. 若确认是 `nova_bridge.lua` 或 `nova_sentences.lua` 在非音节输入时返回 nil，改 lua 让它原样返回 `translation`，即可两者兼得。
3. 给 nova-ime 提 issue：附本文件的事件签名、RVA、`rcx=0`、复现输入 `uuid` / `uriyue`。

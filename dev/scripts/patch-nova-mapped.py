"""Patch the pinned Nova TreeLM header in an isolated Windows build."""
import hashlib
from pathlib import Path
import sys

header = Path(sys.argv[1])
if hashlib.sha256(header.read_bytes()).hexdigest() != '43678b085a8622c8f6b1aae20ee53409d9069183f52194e86573125a49ac0edc':
    raise ValueError('Unexpected tree_lm.h revision')
source = header.read_text(encoding='utf-8')
source = source.replace('#include <cstdlib>', '''#include <cstdlib>
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <io.h>''')
source = source.replace('class TreeLM {', '''class TreeLM {
  void *view_ = nullptr;
  size_t length_ = 0;

  bool map_weights(FILE *file) {
    HANDLE handle = reinterpret_cast<HANDLE>(_get_osfhandle(_fileno(file)));
    LARGE_INTEGER length;
    if (!GetFileSizeEx(handle, &length) || length.QuadPart <= 0 ||
        static_cast<uint64_t>(length.QuadPart) > SIZE_MAX) return false;
    HANDLE mapping = CreateFileMappingW(handle, nullptr, PAGE_READONLY, 0, 0, nullptr);
    if (!mapping) return false;
    view_ = MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, 0);
    CloseHandle(mapping);
    if (!view_) return false;
    length_ = static_cast<size_t>(length.QuadPart);
    wbuf_ = ggml_backend_cpu_buffer_from_ptr(view_, length_);
    return wbuf_ != nullptr;
  }
''')
source = source.replace('    if (be_) ggml_backend_free(be_);', '''    if (be_) ggml_backend_free(be_);
    if (view_) UnmapViewOfFile(view_);''')
start = source.index('    wbuf_ = ggml_backend_alloc_ctx_tensors')
end = source.index('    if (f) fclose(f);', start)
fallback = source[start:end].replace('    FILE *f = fopen(path.c_str(), "rb");\n    bool ok = f != nullptr;\n', '')
source = source[:start] + '''    FILE *f = fopen(path.c_str(), "rb");
    bool ok = f != nullptr;
    if (ok && !repack && map_weights(f)) {
      const size_t base = gguf_get_data_offset(g);
      for (int64_t index = 0; ok && index < nt; ++index) {
        const size_t offset = gguf_get_tensor_offset(g, index);
        if (base > length_ || offset > length_ - base ||
            ggml_nbytes(dst[index].first) > length_ - base - offset || (base + offset) % 16) {
          ok = false;
          break;
        }
        auto *address = static_cast<char *>(view_) + base + offset;
        for (auto *tensor : {dst[index].first, dst[index].second}) {
          if (tensor && ggml_backend_tensor_alloc(wbuf_, tensor, address) != GGML_STATUS_SUCCESS)
            ok = false;
        }
      }
    } else if (ok) {
''' + ''.join('  ' + line for line in fallback.splitlines(True)) + '    }\n' + source[end:]
header.write_text(source, encoding='utf-8', newline='\n')

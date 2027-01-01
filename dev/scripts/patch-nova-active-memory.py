"""Apply lazy KV commitment to the pinned, mapped Windows Nova build sources."""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path

HEADER_SHA256 = "3aa771b9877c571b5c717723d71e4e7f5a051a60832932d693b57eb569a4c25e"
NATIVE_SHA256 = "da794b569b578945b836bdcbc8b1c233eb6bbf568eb9d189383e91c777400b19"

KV_MEMBERS = '''  void *kv_view_ = nullptr;
  size_t kv_stride_ = 0;
  size_t page_size_ = 0;
  std::vector<size_t> kv_committed_;

  size_t kv_bytes_for(int cells) const {
    int capacity = std::min(128, cap_);
    while (capacity < cells) capacity = std::min(capacity * 2, cap_);
    const size_t bytes = static_cast<size_t>(capacity) * D_ * sizeof(ggml_fp16_t);
    return (bytes + page_size_ - 1) / page_size_ * page_size_;
  }

  bool commit_kv(int cells) {
    if (!kv_view_) return true;
    const size_t bytes = kv_bytes_for(cells);
    for (size_t index = 0; index < kv_committed_.size(); ++index) {
      const size_t committed = kv_committed_[index];
      if (bytes <= committed) continue;
      auto *address = static_cast<char *>(kv_view_) + index * kv_stride_ + committed;
      if (!VirtualAlloc(address, bytes - committed, MEM_COMMIT, PAGE_READWRITE)) return false;
      kv_committed_[index] = bytes;
    }
    return true;
  }

  void trim_kv(int cells) {
    if (!kv_view_) return;
    const size_t bytes = kv_bytes_for(cells);
    for (size_t index = 0; index < kv_committed_.size(); ++index) {
      const size_t committed = kv_committed_[index];
      if (committed < bytes * 4) continue;
      auto *address = static_cast<char *>(kv_view_) + index * kv_stride_ + bytes;
      if (VirtualFree(address, committed - bytes, MEM_DECOMMIT)) kv_committed_[index] = bytes;
    }
  }

  bool allocate_kv() {
    SYSTEM_INFO info;
    GetSystemInfo(&info);
    page_size_ = info.dwPageSize;
    const size_t tensor_bytes = ggml_nbytes(kc_[0]);
    kv_stride_ = (tensor_bytes + page_size_ - 1) / page_size_ * page_size_;
    const size_t bytes = kv_stride_ * 2 * L_;
    kv_view_ = VirtualAlloc(nullptr, bytes, MEM_RESERVE, PAGE_READWRITE);
    if (!kv_view_) return false;
    kv_committed_.assign(2 * L_, 0);
    if (!commit_kv(1)) return false;
    kbuf_ = ggml_backend_cpu_buffer_from_ptr(kv_view_, bytes);
    if (!kbuf_) return false;
    for (int layer = 0; layer < L_; ++layer) {
      for (int side = 0; side < 2; ++side) {
        auto *tensor = side ? vc_[layer] : kc_[layer];
        auto *address = static_cast<char *>(kv_view_) + (2 * layer + side) * kv_stride_;
        if (ggml_backend_tensor_alloc(kbuf_, tensor, address) != GGML_STATUS_SUCCESS) return false;
      }
    }
    return true;
  }
'''

MEMORY_INFO = '''
  std::string memory_info() const {
    size_t hidden = 0;
    size_t committed = 0;
    for (size_t bytes : kv_committed_) committed += bytes;
    for (const auto &node : nodes_) {
      hidden += (node.h.capacity() + node.e.capacity() + node.proj[0].capacity() + node.proj[1].capacity()) * sizeof(float);
    }
    return "mapped=" + std::to_string(length_) + " kv=" + std::to_string(ggml_backend_buffer_get_size(kbuf_)) +
           " kv_committed=" + std::to_string(committed) +
           " graph=" + std::to_string(ggml_gallocr_get_buffer_size(galloc_, 0)) +
           " metadata=" + std::to_string(meta_.capacity()) + " hidden=" + std::to_string(hidden) +
           " nodes=" + std::to_string(nodes_.size()) + " layers=" + std::to_string(L_) +
           " dim=" + std::to_string(D_) + " vocab=" + std::to_string(V_);
  }
'''


def replace_once(source, old, new):
    if source.count(old) != 1:
        raise ValueError(f"Unexpected patch anchor: {old[:80]}")
    return source.replace(old, new, 1)


def patch_header(source):
    edits = (
        ("  size_t length_ = 0;\n", "  size_t length_ = 0;\n" + KV_MEMBERS),
        ("    if (view_) UnmapViewOfFile(view_);", "    if (view_) UnmapViewOfFile(view_);\n    if (kv_view_) VirtualFree(kv_view_, 0, MEM_RELEASE);"),
        ("    kbuf_ = ggml_backend_alloc_ctx_tensors(kctx_, be_);", "    if (!allocate_kv()) return false;"),
        ("  int max_pos() const { return npos_; }\n", "  int max_pos() const { return npos_; }\n" + MEMORY_INFO),
        ("    if (done_ > keep) done_ = keep;", "    if (done_ > keep) done_ = keep;\n    trim_kv(keep);"),
        ("    if (pos >= npos_) return -1;", "    if (pos >= npos_) return -1;\n    if (!commit_kv(static_cast<int>(nodes_.size()) + 1)) return -1;"),
    )
    for old, new in edits:
        source = replace_once(source, old, new)
    return source


def patch_native(source):
    edits = (
        ("          prepare(*m);", "          if (!prepare(*m)) return translation;"),
        ("      bool ok = rewrite(*m, tree, sentences, &out, &info);", "      bool ok = rewrite(*m, tree, sentences, &out, &info);\n      if (debug_) ctx->set_property(\"nova_lm_memory\", m->lm.memory_info());"),
        ("  void prepare(Model &m) {", "  bool prepare(Model &m) {"),
        ("      if (common == want.size() && want.size() == context_.size()) return;", "      if (common == want.size() && want.size() == context_.size()) return true;"),
        ("    for (size_t i = common; i < want.size(); i++) parent = m.lm.add(parent, want[i]);", '''    for (size_t i = common; i < want.size(); i++) {
      parent = m.lm.add(parent, want[i]);
      if (parent < 0) {
        m.owner = nullptr;
        m.lm.truncate(0);
        context_.clear();
        tail_ = -1;
        reset_tree();
        return false;
      }
    }'''),
        ("    tail_ = parent;\n    reset_tree();", "    tail_ = parent;\n    reset_tree();\n    return true;"),
        ("    prepare(m);", "    if (!prepare(m)) return false;"),
    )
    for old, new in edits:
        source = replace_once(source, old, new)
    return source


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.output.resolve() or args.output.exists():
        raise ValueError("Supply a new output directory; never overwrite the reference source")
    results = {}
    for name, expected, patch in (("tree_lm.h", HEADER_SHA256, patch_header),
                                  ("nova_lm.cc", NATIVE_SHA256, patch_native)):
        path = args.source / name
        if hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            raise ValueError(f"Pinned baseline mismatch: {path}")
        results[name] = patch(path.read_text(encoding="utf-8"))
    args.output.mkdir(parents=True)
    for name, source in results.items():
        (args.output / name).write_text(source, encoding="utf-8", newline="\n")
        print(name, hashlib.sha256((args.output / name).read_bytes()).hexdigest())


if __name__ == "__main__":
    main()

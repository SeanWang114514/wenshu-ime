#define NOMINMAX
#include <windows.h>
#include <psapi.h>
#include <cstdint>
#include <cstdio>
#include <cstring>

static bool fail_commits = false;
static int commits_until_failure = -1;
static void *test_virtual_alloc(void *address, size_t bytes, DWORD allocation, DWORD protection) {
  if (allocation & MEM_COMMIT) {
    if (fail_commits || commits_until_failure == 0) return nullptr;
    if (commits_until_failure > 0) --commits_until_failure;
  }
  return VirtualAlloc(address, bytes, allocation, protection);
}

#define VirtualAlloc test_virtual_alloc
#include "tree_lm.h"
#undef VirtualAlloc

static size_t private_bytes() {
  PROCESS_MEMORY_COUNTERS_EX state{};
  state.cb = sizeof(state);
  if (!GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS *>(&state), sizeof(state)))
    return 0;
  return state.PrivateUsage;
}

int main(int count, char **arguments) {
  if (count != 2) return 2;
  nova_lm::TreeLM model;
  if (!model.load(arguments[1], 4, 2048, "", false, true)) return 3;
  uint64_t digest = 1469598103934665603ULL;
  for (int stage = 0; stage < 3; ++stage) {
    const int keep = stage ? 64 : 0;
    model.truncate(keep);
    const size_t trimmed = private_bytes();
    for (int index = keep; index < 2048; ++index) {
#ifdef TEST_LAZY_KV
      if (index == 128) {
        fail_commits = true;
        if (model.add((index - 1) / 2, 101) != -1 || model.size() != index) return 4;
        fail_commits = false;
        commits_until_failure = 12;
        if (model.add((index - 1) / 2, 101) != -1 || model.size() != index) return 7;
        commits_until_failure = -1;
      }
#endif
      const int parent = index ? (index - 1) / 2 : -1;
      if (model.add(parent, 101 + (index * 13) % 1000) != index) return 5;
      if ((index + 1) % 32 == 0) model.flush();
    }
    if (model.add(0, 101) != -1 || model.size() != 2048) return 6;
    for (int index = 0; index < model.size(); ++index) {
      const float value = model.logp(index, 101 + (index * 17) % 1000);
      uint32_t bits;
      std::memcpy(&bits, &value, sizeof(bits));
      digest = (digest ^ bits) * 1099511628211ULL;
    }
    std::printf("{\"stage\":%d,\"trimmed_private\":%zu,\"full_private\":%zu,\"digest\":\"%016llx\"}\n",
                stage, trimmed, private_bytes(), static_cast<unsigned long long>(digest));
    std::fflush(stdout);
  }
  return 0;
}

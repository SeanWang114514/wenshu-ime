#pragma once

#include <cmath>
#include <string>
#include <unordered_map>

namespace nova_lm {

template <class Compatible>
std::u32string joint_sentence(const std::u32string &current,
                             const std::unordered_map<std::u32string, float> &scored,
                             Compatible compatible) {
  auto baseline = scored.find(current);
  if (baseline == scored.end() || !std::isfinite(baseline->second)) return current;
  std::u32string selected = current;
  float highest = baseline->second;
  for (const auto &entry : scored) {
    if (entry.first.size() != current.size() || !std::isfinite(entry.second) ||
        entry.second <= baseline->second || !compatible(entry.first)) continue;
    if (entry.second > highest || (entry.second == highest && entry.first < selected)) {
      selected = entry.first;
      highest = entry.second;
    }
  }
  return selected;
}

}

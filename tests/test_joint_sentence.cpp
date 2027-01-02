#include "../dev/native/sentence_repick.h"
#include <cassert>
#include <iostream>
#include <limits>

int main() {
  using Scores = std::unordered_map<std::u32string, float>;
  auto allow = [](const std::u32string &) { return true; };
  Scores scores{{U"abcd", -10}, {U"xycd", -1}, {U"abzw", -2}};
  assert(nova_lm::joint_sentence(U"abcd", scores, allow) == U"xycd");
  assert(scores.find(U"xyzw") == scores.end());
  assert(nova_lm::joint_sentence(U"abcd", scores, [](const auto &text) {
    return text.substr(0, 2) == U"ab";
  }) == U"abzw");
  assert(nova_lm::joint_sentence(U"abcd", scores, [](const auto &) { return false; }) == U"abcd");
  scores[U"xycd"] = -10;
  scores[U"abzw"] = -10;
  assert(nova_lm::joint_sentence(U"abcd", scores, allow) == U"abcd");
  scores[U"xycd"] = -1;
  scores[U"abzw"] = -1;
  assert(nova_lm::joint_sentence(U"abcd", scores, allow) == U"abzw");
  scores[U"abzw"] = std::numeric_limits<float>::quiet_NaN();
  scores[U"xycd"] = std::numeric_limits<float>::infinity();
  scores[U"invalid-length"] = 0;
  assert(nova_lm::joint_sentence(U"abcd", scores, allow) == U"abcd");
  assert(nova_lm::joint_sentence(U"missing", scores, allow) == U"missing");
  std::cout << "joint sentence selection: PASS (7 checks)\n";
}

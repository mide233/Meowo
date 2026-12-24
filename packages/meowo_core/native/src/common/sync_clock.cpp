#include "common/sync_clock.h"

#include "common/util.h"

#include <algorithm>
#include <array>
#include <cstdio>
#include <mutex>
#include <random>
#include <stdexcept>

namespace meowo {

namespace {

std::mutex& rng_mutex() {
  static std::mutex m;
  return m;
}

std::mt19937_64& shared_rng() {
  static std::mt19937_64 rng([] {
    std::random_device rd;
    std::seed_seq seq{rd(), rd(), rd(), rd(), rd(), rd(), rd(), rd()};
    return std::mt19937_64(seq);
  }());
  return rng;
}

constexpr std::string_view kBase62 =
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
constexpr int kBase = 62;

int digit_value(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'A' && c <= 'Z') return 10 + (c - 'A');
  if (c >= 'a' && c <= 'z') return 36 + (c - 'a');
  return -1;
}

std::string midpoint_string(std::string_view a, std::string_view b) {
  // Finds a lexicographically strictly-between base-62 string (a < out < b).
  // Empty |b| means +infinity; empty |a| means -infinity (all zeros).
  if (!b.empty() && a >= b) return "";
  size_t i = 0;
  std::string out;
  const size_t max_len = std::max(a.size(), b.size()) + 4;
  const size_t limit = max_len + 32;
  out.reserve(max_len);

  while (out.size() < limit) {
    const int da = (i < a.size()) ? digit_value(a[i]) : 0;
    const int db = b.empty() ? kBase : ((i < b.size()) ? digit_value(b[i]) : 0);
    const int safe_a = std::clamp(da, 0, kBase - 1);
    const int safe_b = b.empty() ? kBase : std::clamp(db, 0, kBase - 1);

    if (safe_a == safe_b) {
      out.push_back(kBase62[static_cast<size_t>(safe_a)]);
      ++i;
      continue;
    }
    if (safe_b - safe_a > 1) {
      const int mid = safe_a + (safe_b - safe_a) / 2;
      out.push_back(kBase62[static_cast<size_t>(mid)]);
      return out;
    }
    // Adjacent digits: push safe_a and continue comparing against +infinity
    // (since b starts with safe_b > safe_a at index i, any suffix > a[i+1..]).
    out.push_back(kBase62[static_cast<size_t>(safe_a)]);
    ++i;
    while (out.size() < limit) {
      const int next_a = (i < a.size()) ? std::clamp(digit_value(a[i]), 0, kBase - 1) : 0;
      if (next_a < kBase - 1) {
        const int mid = next_a + (kBase - next_a) / 2;
        out.push_back(kBase62[static_cast<size_t>(mid)]);
        return out;
      }
      out.push_back(kBase62[static_cast<size_t>(kBase - 1)]);
      ++i;
    }
  }
  return "";
}

}  // namespace

std::string new_uuidv7() {
  uint64_t ms = static_cast<uint64_t>(std::max<int64_t>(0, now_ms()));
  uint64_t r1 = 0;
  uint64_t r2 = 0;
  {
    std::lock_guard<std::mutex> lock(rng_mutex());
    static uint64_t last_ms = 0;
    static uint16_t seq = 0;
    auto& rng = shared_rng();
    if (ms <= last_ms) {
      ms = last_ms;
      ++seq;
      if (seq >= 4096u) {
        ++ms;
        last_ms = ms;
        seq = 0;
      }
    } else {
      last_ms = ms;
      seq = static_cast<uint16_t>(rng() & 0x0FFFu);
    }
    r1 = (static_cast<uint64_t>(seq) << 52) | (rng() & 0x000FFFFFFFFFFFFFull);
    r2 = rng();
  }

  std::array<uint8_t, 16> bytes{};
  bytes[0] = static_cast<uint8_t>((ms >> 40) & 0xFFu);
  bytes[1] = static_cast<uint8_t>((ms >> 32) & 0xFFu);
  bytes[2] = static_cast<uint8_t>((ms >> 24) & 0xFFu);
  bytes[3] = static_cast<uint8_t>((ms >> 16) & 0xFFu);
  bytes[4] = static_cast<uint8_t>((ms >> 8) & 0xFFu);
  bytes[5] = static_cast<uint8_t>(ms & 0xFFu);

  // Version 7 (0111) + 12-bit monotonic sequence.
  bytes[6] = static_cast<uint8_t>(0x70u | ((r1 >> 60) & 0x0Fu));
  bytes[7] = static_cast<uint8_t>((r1 >> 52) & 0xFFu);

  // Variant RFC 4122 (10xxxxxx) + 62 random bits.
  bytes[8] = static_cast<uint8_t>(0x80u | ((r2 >> 56) & 0x3Fu));
  bytes[9] = static_cast<uint8_t>((r2 >> 48) & 0xFFu);
  bytes[10] = static_cast<uint8_t>((r2 >> 40) & 0xFFu);
  bytes[11] = static_cast<uint8_t>((r2 >> 32) & 0xFFu);
  bytes[12] = static_cast<uint8_t>((r2 >> 24) & 0xFFu);
  bytes[13] = static_cast<uint8_t>((r2 >> 16) & 0xFFu);
  bytes[14] = static_cast<uint8_t>((r2 >> 8) & 0xFFu);
  bytes[15] = static_cast<uint8_t>(r2 & 0xFFu);

  static constexpr char kHex[] = "0123456789abcdef";
  std::string out;
  out.reserve(36);
  for (size_t i = 0; i < 16; ++i) {
    if (i == 4 || i == 6 || i == 8 || i == 10) out.push_back('-');
    out.push_back(kHex[bytes[i] >> 4]);
    out.push_back(kHex[bytes[i] & 0x0Fu]);
  }
  return out;
}

HlcClock::HlcClock(std::string device_id, int64_t last_ms,
                   uint16_t last_counter)
    : device_id_(std::move(device_id)),
      last_ms_(std::max<int64_t>(0, last_ms)),
      last_counter_(last_counter) {
  if (device_id_.empty()) device_id_ = "local";
}

std::string HlcClock::format(int64_t ms, uint16_t counter,
                             std::string_view device_id) {
  const int64_t clamped_ms = std::clamp<int64_t>(ms, 0, 9999999999999ll);
  char buf[32];
  std::snprintf(buf, sizeof(buf), "%013lld-%04x-",
                static_cast<long long>(clamped_ms),
                static_cast<unsigned>(counter));
  std::string out(buf);
  out.append(device_id);
  return out;
}

bool HlcClock::parse(std::string_view hlc, int64_t& ms_out,
                     uint16_t& counter_out, std::string& device_out) {
  if (hlc.size() < 20 || hlc[13] != '-' || hlc[18] != '-') return false;
  int64_t ms = 0;
  for (size_t i = 0; i < 13; ++i) {
    if (hlc[i] < '0' || hlc[i] > '9') return false;
    ms = ms * 10 + (hlc[i] - '0');
  }
  uint32_t ctr = 0;
  for (size_t i = 14; i < 18; ++i) {
    const char c = hlc[i];
    uint32_t v = 0;
    if (c >= '0' && c <= '9') v = static_cast<uint32_t>(c - '0');
    else if (c >= 'a' && c <= 'f') v = static_cast<uint32_t>(10 + (c - 'a'));
    else if (c >= 'A' && c <= 'F') v = static_cast<uint32_t>(10 + (c - 'A'));
    else return false;
    ctr = (ctr << 4) | v;
  }
  ms_out = ms;
  counter_out = static_cast<uint16_t>(ctr);
  device_out = std::string(hlc.substr(19));
  return !device_out.empty();
}

std::string HlcClock::last_hlc() const {
  return format(last_ms_, last_counter_, device_id_);
}

std::string HlcClock::tick(int64_t physical_ms) {
  const int64_t pt = std::max<int64_t>(0, physical_ms);
  if (pt > last_ms_) {
    last_ms_ = pt;
    last_counter_ = 0;
  } else {
    if (last_counter_ == 0xFFFFu) {
      ++last_ms_;
      last_counter_ = 0;
    } else {
      ++last_counter_;
    }
  }
  return last_hlc();
}

std::string HlcClock::receive(std::string_view remote_hlc, int64_t physical_ms) {
  int64_t remote_ms = 0;
  uint16_t remote_ctr = 0;
  std::string remote_dev;
  if (!parse(remote_hlc, remote_ms, remote_ctr, remote_dev)) {
    return tick(physical_ms);
  }
  const int64_t pt = std::max<int64_t>(0, physical_ms);
  const int64_t next_ms = std::max({pt, last_ms_, remote_ms});
  if (next_ms == last_ms_ && next_ms == remote_ms) {
    const uint32_t c = std::max<uint32_t>(last_counter_, remote_ctr) + 1u;
    if (c > 0xFFFFu) {
      last_ms_ = next_ms + 1;
      last_counter_ = 0;
    } else {
      last_counter_ = static_cast<uint16_t>(c);
    }
  } else if (next_ms == last_ms_) {
    if (last_counter_ == 0xFFFFu) {
      last_ms_ = next_ms + 1;
      last_counter_ = 0;
    } else {
      ++last_counter_;
    }
  } else if (next_ms == remote_ms) {
    last_ms_ = remote_ms;
    if (remote_ctr == 0xFFFFu) {
      ++last_ms_;
      last_counter_ = 0;
    } else {
      last_counter_ = static_cast<uint16_t>(remote_ctr + 1u);
    }
  } else {
    last_ms_ = next_ms;
    last_counter_ = 0;
  }
  return last_hlc();
}

namespace frac_index {

std::string initial() { return "a0"; }

std::string key_for_index(int64_t index) {
  // Compact fixed-width sortable base-62 key starting at "a00000" for index 0,
  // giving > 900 million contiguous keys before needing midpoint subdivision.
  const int64_t clamped = std::max<int64_t>(0, index);
  std::string out(6, '0');
  out[0] = 'a';
  uint64_t v = static_cast<uint64_t>(clamped);
  for (int i = 5; i >= 1; --i) {
    out[static_cast<size_t>(i)] = kBase62[static_cast<size_t>(v % kBase)];
    v /= kBase;
  }
  return out;
}

std::string after(std::string_view key) {
  if (key.empty()) return initial();
  return midpoint_string(key, "");
}

std::string before(std::string_view key) {
  if (key.empty()) return initial();
  return midpoint_string("0", key);
}

std::string between(std::string_view a, std::string_view b) {
  if (a.empty() && b.empty()) return initial();
  if (a.empty()) return before(b);
  if (b.empty()) return after(a);
  if (a >= b) return after(a);
  return midpoint_string(a, b);
}

}  // namespace frac_index

}  // namespace meowo

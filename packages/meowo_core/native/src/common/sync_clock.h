#pragma once

#include <cstdint>
#include <string>
#include <string_view>

namespace meowo {

// RFC 9562 UUIDv7 generator (48-bit ms timestamp + version 7 + 74 random bits).
// Time-ordered, globally unique across offline devices.
std::string new_uuidv7();

// Hybrid Logical Clock (HLC): "<13-digit-ms>-<4-hex-counter>-<device_id>".
// Strictly lexicographically total-ordered across devices and monotonic on the
// local device even if the wall clock steps backward.
class HlcClock {
 public:
  explicit HlcClock(std::string device_id, int64_t last_ms = 0,
                    uint16_t last_counter = 0);

  const std::string& device_id() const { return device_id_; }
  int64_t last_ms() const { return last_ms_; }
  uint16_t last_counter() const { return last_counter_; }

  std::string last_hlc() const;
  std::string tick(int64_t physical_ms);
  std::string receive(std::string_view remote_hlc, int64_t physical_ms);

  static bool parse(std::string_view hlc, int64_t& ms_out,
                    uint16_t& counter_out, std::string& device_out);
  static std::string format(int64_t ms, uint16_t counter,
                            std::string_view device_id);

 private:
  std::string device_id_;
  int64_t last_ms_ = 0;
  uint16_t last_counter_ = 0;
};

// Base-62 lexicographic Fractional Indexing for ordered collections (pages,
// layers, elements, todo_lists, todo_items). Deleting item #0 never forces
// re-indexing items 1..N, and concurrent multi-device insertions stay ordered.
namespace frac_index {

std::string initial();
std::string after(std::string_view key);
std::string before(std::string_view key);
std::string between(std::string_view a, std::string_view b);
std::string key_for_index(int64_t index);

}  // namespace frac_index

}  // namespace meowo

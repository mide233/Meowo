#include "mupdf_reader.h"

#include "common/platform_fs.h"
#include "common/util.h"
#include "mupdf_sysfont.h"

#include <mupdf/fitz.h>
#include <mupdf/pdf.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <limits>
#include <memory>
#include <string>
#include <unordered_set>
#include <utility>
#include <vector>

namespace meowo {

namespace {

constexpr size_t kMaxOutlineNodes = 5000;
constexpr int kMaxOutlineDepth = 32;
constexpr size_t kMaxOutlineTitleBytes = 1024;
constexpr size_t kMaxOutlineUriBytes = 2048;
constexpr size_t kMaxLinkUriBytes = 2048;
constexpr size_t kMaxReaderCharsPerPage = 20000;
constexpr size_t kMaxReaderLinksPerPage = 2000;
constexpr size_t kMaxSearchMatches = 200;
constexpr size_t kMaxSearchQuadsPerMatch = 64;
constexpr size_t kMaxSnippetScalars = 160;
constexpr size_t kMaxSearchTextCharsPerPage = kMaxReaderCharsPerPage;
constexpr size_t kMaxSearchTextLinesPerPage = 4000;
constexpr size_t kMaxSearchTextBytesPerPage = 4ull * 1024ull * 1024ull;
constexpr int kMaxPageLabelPages = 5000;
constexpr size_t kMaxPageLabelBytes = 128;
constexpr size_t kMaxPageLabelBufferBytes = 1024;
constexpr int kMaxPageLabelTreeDepth = 32;
constexpr size_t kMaxPageLabelTreeNodes = 4096;
constexpr size_t kMaxPageLabelNumPairs = 4096;
constexpr int kMaxPageLabelStart = 1000000;

void copy_caught_message(fz_context* ctx, std::string& out) noexcept {
  try {
    const char* message = fz_caught_message(ctx);
    out.assign(message ? message : "MuPDF error");
  } catch (...) {
    try {
      out.clear();
    } catch (...) {
    }
  }
}

bool cancel_file_exists(const std::string& path) {
  if (path.empty()) return false;
  return path_exists_fast(path.c_str());
}

bool utf8_sequence_length_cstr(const char* p, size_t& length) {
  const unsigned char lead = static_cast<unsigned char>(p[0]);
  if (lead < 0x80u) {
    length = 1;
    return true;
  }
  size_t len = 0;
  if ((lead & 0xE0u) == 0xC0u) {
    len = 2;
  } else if ((lead & 0xF0u) == 0xE0u) {
    len = 3;
  } else if ((lead & 0xF8u) == 0xF0u) {
    len = 4;
  } else {
    length = 0;
    return false;
  }
  unsigned char second = 0;
  for (size_t i = 1; i < len; ++i) {
    const unsigned char byte = static_cast<unsigned char>(p[i]);
    if (byte == 0 || (byte & 0xC0u) != 0x80u) {
      length = 0;
      return false;
    }
    if (i == 1) second = byte;
  }
  bool valid = true;
  if (len == 2) {
    valid = lead >= 0xC2u;
  } else if (len == 3) {
    if (lead == 0xE0u) valid = second >= 0xA0u;
    else if (lead == 0xEDu) valid = second <= 0x9Fu;
  } else {
    if (lead > 0xF4u) valid = false;
    else if (lead == 0xF0u) valid = second >= 0x90u;
    else if (lead == 0xF4u) valid = second <= 0x8Fu;
  }
  length = valid ? len : 0;
  return valid;
}

double round_coord(double value) {
  if (!std::isfinite(value)) return 0.0;
  const double rounded = std::round(value * 10000.0) / 10000.0;
  if (!std::isfinite(rounded)) return 0.0;
  return rounded == 0.0 ? 0.0 : rounded;
}

bool quad_is_finite(const fz_quad& q) {
  return std::isfinite(q.ul.x) && std::isfinite(q.ul.y) &&
         std::isfinite(q.ur.x) && std::isfinite(q.ur.y) &&
         std::isfinite(q.ll.x) && std::isfinite(q.ll.y) &&
         std::isfinite(q.lr.x) && std::isfinite(q.lr.y);
}

void append_scalar(std::string& out, uint32_t cp) {
  if (cp <= 0 || cp > 0x10FFFFu || (cp >= 0xD800u && cp <= 0xDFFFu)) {
    out.append("\xEF\xBF\xBD");
    return;
  }
  if (cp < 0x80u) {
    out.push_back(static_cast<char>(cp));
  } else if (cp < 0x800u) {
    out.push_back(static_cast<char>(0xC0u | (cp >> 6)));
    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  } else if (cp < 0x10000u) {
    out.push_back(static_cast<char>(0xE0u | (cp >> 12)));
    out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  } else {
    out.push_back(static_cast<char>(0xF0u | (cp >> 18)));
    out.push_back(static_cast<char>(0x80u | ((cp >> 12) & 0x3Fu)));
    out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  }
}

std::string encode_stext_char(int c) {
  std::string out;
  if (c <= 0 || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)) {
    append_scalar(out, 0xFFFDu);
  } else {
    append_scalar(out, static_cast<uint32_t>(c));
  }
  return out;
}

bool is_fold_space_or_control(uint32_t cp) {
  if (cp < 0x20u || (cp >= 0x7Fu && cp <= 0x9Fu)) return true;
  if (cp == 0x20u || cp == 0xA0u || cp == 0x1680u) return true;
  if (cp >= 0x2000u && cp <= 0x200Au) return true;
  if (cp == 0x2028u || cp == 0x2029u || cp == 0x202Fu || cp == 0x205Fu) {
    return true;
  }
  return cp == 0x3000u;
}

void decode_scalar(const std::string& text, size_t limit, size_t& index,
                   uint32_t& cp) {
  const unsigned char lead = static_cast<unsigned char>(text[index]);
  size_t length = 1;
  if (lead < 0x80u) {
    cp = lead;
    ++index;
    return;
  }
  if ((lead & 0xE0u) == 0xC0u) {
    length = 2;
  } else if ((lead & 0xF0u) == 0xE0u) {
    length = 3;
  } else if ((lead & 0xF8u) == 0xF0u) {
    length = 4;
  } else {
    cp = 0xFFFDu;
    ++index;
    return;
  }
  if (index + length > limit) {
    cp = 0xFFFDu;
    ++index;
    return;
  }
  uint32_t value = 0;
  if (length == 2) value = lead & 0x1Fu;
  else if (length == 3) value = lead & 0x0Fu;
  else value = lead & 0x07u;
  for (size_t i = 1; i < length; ++i) {
    const unsigned char byte = static_cast<unsigned char>(text[index + i]);
    if ((byte & 0xC0u) != 0x80u) {
      cp = 0xFFFDu;
      ++index;
      return;
    }
    value = (value << 6) | (byte & 0x3Fu);
  }
  bool valid = true;
  if (length == 2) {
    valid = lead >= 0xC2u;
  } else if (length == 3) {
    if (lead == 0xE0u) valid = value >= 0x800u;
    else if (lead == 0xEDu) valid = value <= 0xD7FFu;
    else valid = true;
  } else {
    valid = value >= 0x10000u && value <= 0x10FFFFu;
  }
  if (!valid) {
    cp = 0xFFFDu;
    ++index;
    return;
  }
  cp = value;
  index += length;
}

std::string normalize_snippet(const std::string& text, size_t begin,
                              size_t end) {
  if (begin > end || end > text.size()) return {};
  std::string out;
  size_t count = 0;
  bool pending_space = false;
  bool has_output = false;
  size_t i = begin;
  while (i < end) {
    uint32_t cp = 0;
    decode_scalar(text, end, i, cp);
    if (is_fold_space_or_control(cp)) {
      if (has_output) pending_space = true;
      continue;
    }
    if (pending_space) {
      if (count >= kMaxSnippetScalars) break;
      out.push_back(' ');
      ++count;
      pending_space = false;
    }
    if (count >= kMaxSnippetScalars) break;
    append_scalar(out, cp);
    has_output = true;
    ++count;
  }
  return out;
}

bool is_page_label_control(uint32_t cp) {
  if (cp < 0x20u || (cp >= 0x7Fu && cp <= 0x9Fu)) return true;
  return cp == 0x2028u || cp == 0x2029u;
}

bool page_label_looks_like_filename(const std::string& label) {
  if (label.find('\\') != std::string::npos) return true;
  const size_t dot = label.rfind('.');
  if (dot == std::string::npos || dot == 0 || dot + 1 >= label.size()) {
    return false;
  }
  const size_t ext_len = label.size() - dot - 1;
  if (ext_len < 2 || ext_len > 5) return false;
  std::string ext;
  ext.reserve(ext_len);
  for (size_t i = dot + 1; i < label.size(); ++i) {
    const unsigned char c = static_cast<unsigned char>(label[i]);
    if (c >= 'A' && c <= 'Z') {
      ext.push_back(static_cast<char>(c - 'A' + 'a'));
    } else if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
      ext.push_back(static_cast<char>(c));
    } else {
      return false;
    }
  }
  static const char* const kFilenameExts[] = {
      "pdg",  "jpg",  "jpeg", "png",  "tif",  "tiff", "bmp",  "gif",  "webp",
      "jp2",  "j2k",  "pdf",  "djvu", "svg",  "eps",  "ps",   "html", "xhtml",
      "xml",  "txt",  "doc",  "docx", "rtf",  "odt",  "jfif", "heic", "avif",
      "ppm",  "pgm",  "pbm",  "raw",
  };
  for (const char* known : kFilenameExts) {
    if (ext == known) return true;
  }
  return false;
}

bool page_label_is_valid(const std::string& label) {
  if (label.empty() || label.size() > kMaxPageLabelBytes) return false;
  if (!is_valid_utf8(label)) return false;
  size_t index = 0;
  while (index < label.size()) {
    uint32_t cp = 0;
    decode_scalar(label, label.size(), index, cp);
    if (cp == 0 || is_page_label_control(cp)) return false;
  }
  if (page_label_looks_like_filename(label)) return false;
  return true;
}

bool validate_page_label_entry(fz_context* ctx, pdf_obj* raw) {
  if (!raw) return false;
  pdf_obj* dict = pdf_resolve_indirect(ctx, raw);
  if (!dict || !pdf_is_dict(ctx, dict)) return false;
  pdf_obj* style = pdf_dict_get(ctx, dict, PDF_NAME(S));
  if (style) {
    if (!pdf_is_name(ctx, style)) return false;
    const char* name = pdf_to_name(ctx, style);
    if (!name) return false;
    if (std::strcmp(name, "D") != 0 && std::strcmp(name, "R") != 0 &&
        std::strcmp(name, "r") != 0 && std::strcmp(name, "A") != 0 &&
        std::strcmp(name, "a") != 0) {
      return false;
    }
  }
  pdf_obj* prefix = pdf_dict_get(ctx, dict, PDF_NAME(P));
  if (prefix && !pdf_is_string(ctx, prefix)) return false;
  pdf_obj* start = pdf_dict_get(ctx, dict, PDF_NAME(St));
  if (start) {
    if (!pdf_is_int(ctx, start)) return false;
    const int int_value = pdf_to_int(ctx, start);
    const int64_t value = pdf_to_int64(ctx, start);
    if (value < 1 || value > kMaxPageLabelStart || int_value < 1 ||
        int_value > kMaxPageLabelStart) {
      return false;
    }
  }
  return true;
}

bool mark_indirect_object_seen(uint64_t* table, size_t table_size,
                               uint64_t key) {
  size_t slot = static_cast<size_t>((key ^ (key >> 33)) & (table_size - 1));
  for (size_t probe = 0; probe < table_size; ++probe) {
    if (table[slot] == 0) {
      table[slot] = key;
      return true;
    }
    if (table[slot] == key) return false;
    slot = (slot + 1) & (table_size - 1);
  }
  return false;
}

// Bounded iterative security preflight of /PageLabels before MuPDF is asked
// for any label. MuPDF's lookup walks /Kids recursively without cycle or depth
// protection, so malformed trees must be rejected here first.
bool page_labels_preflight(fz_context* ctx, fz_document* doc) {
  pdf_document* pdf = pdf_specifics(ctx, doc);
  if (!pdf) return false;
  constexpr size_t kStackCapacity = kMaxPageLabelTreeNodes + 1;
  constexpr size_t kSeenTableSize = 8192;
  std::unique_ptr<pdf_obj*[]> raw_stack(new pdf_obj*[kStackCapacity]);
  std::unique_ptr<int[]> depth_stack(new int[kStackCapacity]);
  std::unique_ptr<uint64_t[]> seen_keys(new uint64_t[kSeenTableSize]());

  size_t stack_size = 0;
  size_t total_nodes = 0;
  size_t pair_count = 0;
  bool valid = false;
  fz_var(stack_size);
  fz_var(total_nodes);
  fz_var(pair_count);
  fz_var(valid);
  fz_try(ctx) {
    pdf_obj* trailer = pdf_trailer(ctx, pdf);
    pdf_obj* root = pdf_dict_get(ctx, trailer, PDF_NAME(Root));
    pdf_obj* labels = pdf_dict_get(ctx, root, PDF_NAME(PageLabels));
    if (labels) {
      valid = true;
      raw_stack[stack_size] = labels;
      depth_stack[stack_size] = 0;
      ++stack_size;
      total_nodes = 1;
      while (valid && stack_size > 0) {
        --stack_size;
        pdf_obj* raw = raw_stack[stack_size];
        const int depth = depth_stack[stack_size];
        if (!raw || depth > kMaxPageLabelTreeDepth) {
          valid = false;
          break;
        }
        if (pdf_is_indirect(ctx, raw)) {
          const int num = pdf_to_num(ctx, raw);
          const int gen = pdf_to_gen(ctx, raw);
          if (num <= 0) {
            valid = false;
            break;
          }
          const uint64_t key =
              (static_cast<uint64_t>(static_cast<uint32_t>(num)) << 32) |
              static_cast<uint32_t>(gen);
          if (!mark_indirect_object_seen(seen_keys.get(), kSeenTableSize,
                                         key)) {
            valid = false;
            break;
          }
        }
        pdf_obj* node = pdf_resolve_indirect(ctx, raw);
        if (!node || !pdf_is_dict(ctx, node)) {
          valid = false;
          break;
        }
        pdf_obj* limits = pdf_dict_get(ctx, node, PDF_NAME(Limits));
        if (limits) {
          if (!pdf_is_array(ctx, limits) || pdf_array_len(ctx, limits) != 2 ||
              !pdf_is_int(ctx, pdf_array_get(ctx, limits, 0)) ||
              !pdf_is_int(ctx, pdf_array_get(ctx, limits, 1))) {
            valid = false;
            break;
          }
        }
        pdf_obj* kids = pdf_dict_get(ctx, node, PDF_NAME(Kids));
        if (kids) {
          if (!pdf_is_array(ctx, kids)) {
            valid = false;
            break;
          }
          const int kid_count = pdf_array_len(ctx, kids);
          if (kid_count < 0 ||
              static_cast<size_t>(kid_count) > kMaxPageLabelTreeNodes ||
              total_nodes + static_cast<size_t>(kid_count) >
                  kMaxPageLabelTreeNodes ||
              (kid_count > 0 && depth >= kMaxPageLabelTreeDepth)) {
            valid = false;
            break;
          }
          for (int i = 0; i < kid_count; ++i) {
            pdf_obj* kid = pdf_array_get(ctx, kids, i);
            if (!kid) {
              valid = false;
              break;
            }
            raw_stack[stack_size] = kid;
            depth_stack[stack_size] = depth + 1;
            ++stack_size;
            ++total_nodes;
          }
          if (!valid) break;
        }
        pdf_obj* nums = pdf_dict_get(ctx, node, PDF_NAME(Nums));
        if (nums) {
          if (!pdf_is_array(ctx, nums)) {
            valid = false;
            break;
          }
          const int nums_len = pdf_array_len(ctx, nums);
          if (nums_len < 0 || (nums_len & 1) != 0) {
            valid = false;
            break;
          }
          const size_t pairs = static_cast<size_t>(nums_len) / 2;
          if (pairs > kMaxPageLabelNumPairs ||
              pair_count > kMaxPageLabelNumPairs - pairs) {
            valid = false;
            break;
          }
          pair_count += pairs;
          int64_t previous_key = -1;
          for (int i = 0; i < nums_len; i += 2) {
            pdf_obj* key_obj = pdf_array_get(ctx, nums, i);
            if (!key_obj || !pdf_is_int(ctx, key_obj)) {
              valid = false;
              break;
            }
            const int64_t key = pdf_to_int64(ctx, key_obj);
            if (key < 0 || key > std::numeric_limits<int>::max() ||
                key <= previous_key) {
              valid = false;
              break;
            }
            previous_key = key;
            pdf_obj* label = pdf_array_get(ctx, nums, i + 1);
            if (!validate_page_label_entry(ctx, label)) {
              valid = false;
              break;
            }
          }
          if (!valid) break;
        }
      }
      if (valid && pair_count == 0) valid = false;
    }
  }
  fz_catch(ctx) {
    valid = false;
    fz_ignore_error(ctx);
  }
  return valid;
}

std::vector<std::string> read_pdf_page_labels(fz_context* ctx,
                                              fz_document* doc,
                                              int pageCount) {
  std::vector<std::string> labels;
  if (pageCount <= 0 || pageCount > kMaxPageLabelPages) return labels;
  bool has_custom_labels = false;
  try {
    has_custom_labels = page_labels_preflight(ctx, doc);
  } catch (...) {
    has_custom_labels = false;
  }
  if (!has_custom_labels) return labels;
  pdf_document* pdf = pdf_specifics(ctx, doc);
  if (!pdf) return labels;
  labels.reserve(static_cast<size_t>(pageCount));
  bool all_default = true;
  int index = 0;
  fz_var(all_default);
  fz_var(index);
  for (index = 0; index < pageCount; ++index) {
    char buffer[kMaxPageLabelBufferBytes] = {};
    bool call_ok = false;
    fz_var(buffer);
    fz_var(call_ok);
    fz_try(ctx) {
      pdf_page_label(ctx, pdf, index, buffer, sizeof(buffer));
      call_ok = true;
    }
    fz_catch(ctx) {
      call_ok = false;
      fz_ignore_error(ctx);
    }
    std::string label;
    if (call_ok) {
      buffer[sizeof(buffer) - 1] = '\0';
      const size_t length = strnlen(buffer, sizeof(buffer));
      if (length > 0 && length <= kMaxPageLabelBytes) {
        try {
          std::string candidate(buffer, length);
          if (page_label_is_valid(candidate)) label = std::move(candidate);
        } catch (...) {
          label.clear();
        }
      }
    }
    if (label.empty()) {
      label = std::to_string(index + 1);
    } else {
      const std::string default_label = std::to_string(index + 1);
      if (label != default_label) all_default = false;
    }
    labels.push_back(std::move(label));
  }
  if (all_default) labels.clear();
  return labels;
}

int resolve_internal_page(fz_context* ctx, fz_document* doc, const char* uri,
                          int pageCount) {
  if (!uri || !*uri || pageCount <= 0) return -1;
  int resolved = -1;
  fz_location loc{-1, -1};
  fz_var(resolved);
  fz_var(loc);
  fz_try(ctx) {
    loc = fz_resolve_link(ctx, doc, uri, nullptr, nullptr);
    if (loc.chapter >= 0 && loc.page >= 0) {
      const int number = fz_page_number_from_location(ctx, doc, loc);
      if (number >= 0 && number < pageCount) resolved = number;
    }
  }
  fz_catch(ctx) {
    resolved = -1;
    fz_ignore_error(ctx);
  }
  return resolved;
}

int location_to_page_number(fz_context* ctx, fz_document* doc,
                            fz_location loc, int pageCount) {
  int resolved = -1;
  fz_var(resolved);
  fz_try(ctx) {
    const int number = fz_page_number_from_location(ctx, doc, loc);
    if (number >= 0 && number < pageCount) resolved = number;
  }
  fz_catch(ctx) {
    resolved = -1;
    fz_ignore_error(ctx);
  }
  return resolved;
}

std::vector<MuPdfOutlineEntry> convert_outline(
    fz_context* ctx, fz_document* doc, fz_outline* root, int pageCount,
    std::unordered_set<const fz_outline*>& seen, size_t& node_count,
    int depth) {
  std::vector<MuPdfOutlineEntry> entries;
  if (!root || depth > kMaxOutlineDepth) return entries;
  for (fz_outline* current = root; current && node_count < kMaxOutlineNodes;
       current = current->next) {
    if (!seen.insert(current).second) break;
    ++node_count;
    MuPdfOutlineEntry entry;
    entry.title =
        sanitize_utf8_bounded(current->title, kMaxOutlineTitleBytes);
    const bool has_uri = current->uri && *current->uri;
    const bool external =
        has_uri && fz_is_external_link(ctx, current->uri) != 0;
    if (external) {
      entry.pageIndex = -1;
      entry.uri = sanitize_utf8_bounded(current->uri, kMaxOutlineUriBytes);
    } else if (has_uri) {
      int page = -1;
      if (current->page.chapter >= 0 && current->page.page >= 0) {
        page = location_to_page_number(ctx, doc, current->page, pageCount);
      }
      if (page >= 0) {
        entry.pageIndex = page;
        entry.uri.clear();
      } else {
        entry.pageIndex = -1;
        entry.uri = sanitize_utf8_bounded(current->uri, kMaxOutlineUriBytes);
      }
    } else {
      entry.pageIndex = -1;
    }
    if (depth < kMaxOutlineDepth && node_count < kMaxOutlineNodes) {
      entry.children =
          convert_outline(ctx, doc, current->down, pageCount, seen, node_count,
                          depth + 1);
    }
    entries.push_back(std::move(entry));
    if (node_count >= kMaxOutlineNodes) break;
  }
  return entries;
}

struct PdfSource {
  fz_context* ctx = nullptr;
  fz_document* doc = nullptr;
  bool opened = false;
  bool encrypted = false;
  std::string error;

  PdfSource() = default;
  PdfSource(const PdfSource&) = delete;
  PdfSource& operator=(const PdfSource&) = delete;

  ~PdfSource() {
    if (ctx && doc) {
      fz_drop_document(ctx, doc);
      doc = nullptr;
    }
    if (ctx) {
      fz_drop_context(ctx);
      ctx = nullptr;
    }
  }
};

constexpr size_t kReaderStoreBytes = 48ull * 1024ull * 1024ull;

void open_pdf_source_impl(PdfSource& source, const std::string& filePath,
                          const std::string& password,
                          const std::string& format) {
  source.ctx = fz_new_context(nullptr, meowo_mupdf_locks(), kReaderStoreBytes);
  if (!source.ctx) {
    source.error = "out of memory";
    return;
  }
  fz_context* ctx = source.ctx;
  const char* magic = (format == "epub") ? "book.epub" : "book.pdf";
  fz_document* doc = nullptr;
  bool encrypted = false;
  bool opened = false;
  fz_var(magic);
  fz_var(doc);
  fz_var(encrypted);
  fz_var(opened);
  fz_try(ctx) {
    fz_register_document_handlers(ctx);
    install_meowo_system_fonts(ctx);
    fz_stream* stm = fz_open_file(ctx, filePath.c_str());
    if (!stm) fz_throw(ctx, FZ_ERROR_SYSTEM, "unable to open source book file");
    fz_try(ctx) {
      doc = fz_open_document_with_stream(ctx, magic, stm);
    }
    fz_always(ctx) {
      fz_drop_stream(ctx, stm);
    }
    fz_catch(ctx) {
      fz_rethrow(ctx);
    }
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "unable to open source book");
    if (fz_needs_password(ctx, doc)) {
      if (password.empty() || !fz_authenticate_password(ctx, doc, password.c_str())) {
        encrypted = true;
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "source PDF is encrypted");
      }
    }
    if (format == "epub") {
      fz_layout_document(ctx, doc, 595.276f, 841.89f, 12.0f);
    }
    if (fz_count_pages(ctx, doc) <= 0) {
      fz_throw(ctx, FZ_ERROR_ARGUMENT, "source book has no pages");
    }
    opened = true;
  }
  fz_catch(ctx) {
    copy_caught_message(ctx, source.error);
    fz_ignore_error(ctx);
  }
  if (!opened) {
    source.encrypted = encrypted;
    if (doc) fz_drop_document(ctx, doc);
    return;
  }
  source.doc = doc;
  source.opened = true;
  source.encrypted = encrypted;
}

struct OwnedPage {
  fz_context* ctx = nullptr;
  fz_page** page = nullptr;
  fz_stext_page** stext = nullptr;
  fz_link** links = nullptr;

  ~OwnedPage() {
    if (links && *links) {
      fz_drop_link(ctx, *links);
      *links = nullptr;
    }
    if (stext && *stext) {
      fz_drop_stext_page(ctx, *stext);
      *stext = nullptr;
    }
    if (page && *page) {
      fz_drop_page(ctx, *page);
      *page = nullptr;
    }
  }
};

struct PageConversion {
  bool ok = false;
  std::string error;
  MuPdfPageReaderData data;
};

PageConversion read_reader_page(fz_context* ctx, fz_document* doc,
                                int pageIndex, int pageCount) {
  PageConversion result;
  result.data.index = pageIndex;
  fz_page* page = nullptr;
  fz_stext_page* stext = nullptr;
  fz_link* links = nullptr;
  fz_rect bounds = fz_empty_rect;
  bool loaded = false;
  fz_var(page);
  fz_var(stext);
  fz_var(links);
  fz_var(bounds);
  fz_var(loaded);
  OwnedPage owned{ctx, &page, &stext, &links};
  fz_try(ctx) {
    page = fz_load_page(ctx, doc, pageIndex);
    if (!page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "unable to load page");
    bounds = fz_bound_page(ctx, page);
    stext = fz_new_stext_page_from_page(ctx, page, nullptr);
    if (!stext) fz_throw(ctx, FZ_ERROR_ARGUMENT, "unable to extract text");
    links = fz_load_links(ctx, page);
    loaded = true;
  }
  fz_catch(ctx) {
    fz_ignore_error(ctx);
    loaded = false;
  }
  if (!loaded) {
    result.error = "page_reader_failed";
    return result;
  }

  const double width = static_cast<double>(bounds.x1) - bounds.x0;
  const double height = static_cast<double>(bounds.y1) - bounds.y0;
  if (!std::isfinite(width) || !std::isfinite(height) || !(width > 0.0) ||
      !(height > 0.0)) {
    result.error = "page_reader_failed";
    return result;
  }
  result.data.width = round_coord(width);
  result.data.height = round_coord(height);
  if (!(result.data.width > 0.0) || !(result.data.height > 0.0)) {
    result.error = "page_reader_failed";
    return result;
  }

  size_t char_count = 0;
  for (fz_stext_block* block = stext->first_block; block; block = block->next) {
    if (block->type != FZ_STEXT_BLOCK_TEXT) continue;
    for (fz_stext_line* line = block->u.t.first_line; line;
         line = line->next) {
      MuPdfTextLine out_line;
      double min_x = 0.0;
      double min_y = 0.0;
      double max_x = 0.0;
      double max_y = 0.0;
      bool has_bbox = false;
      double max_font = 0.0;
      for (fz_stext_char* ch = line->first_char; ch; ch = ch->next) {
        if (!quad_is_finite(ch->quad)) continue;
        if (char_count >= kMaxReaderCharsPerPage) {
          result.ok = false;
          result.error = "text_layer_too_large";
          return result;
        }
        MuPdfTextChar out_char;
        out_char.c = encode_stext_char(ch->c);
        const fz_point points[4] = {ch->quad.ul, ch->quad.ur, ch->quad.ll,
                                    ch->quad.lr};
        for (int i = 0; i < 4; ++i) {
          out_char.quad[i * 2] = round_coord(points[i].x);
          out_char.quad[i * 2 + 1] = round_coord(points[i].y);
          const double x = static_cast<double>(points[i].x);
          const double y = static_cast<double>(points[i].y);
          if (!has_bbox) {
            min_x = max_x = x;
            min_y = max_y = y;
            has_bbox = true;
          } else {
            min_x = std::min(min_x, x);
            min_y = std::min(min_y, y);
            max_x = std::max(max_x, x);
            max_y = std::max(max_y, y);
          }
        }
        out_line.text += out_char.c;
        out_line.chars.push_back(std::move(out_char));
        ++char_count;
        if (std::isfinite(ch->size) && ch->size > 0.0f) {
          max_font = std::max(max_font, static_cast<double>(ch->size));
        }
      }
      if (!out_line.chars.empty() && has_bbox) {
        out_line.bbox[0] = round_coord(min_x);
        out_line.bbox[1] = round_coord(min_y);
        out_line.bbox[2] = round_coord(max_x);
        out_line.bbox[3] = round_coord(max_y);
        out_line.fontSize = round_coord(max_font);
        result.data.lines.push_back(std::move(out_line));
      }
    }
  }

  size_t link_count = 0;
  for (fz_link* link = links; link; link = link->next) {
    ++link_count;
    if (link_count > kMaxReaderLinksPerPage) {
      result.ok = false;
      result.error = "text_layer_too_large";
      return result;
    }
    const float x0 = std::min(link->rect.x0, link->rect.x1);
    const float y0 = std::min(link->rect.y0, link->rect.y1);
    const float x1 = std::max(link->rect.x0, link->rect.x1);
    const float y1 = std::max(link->rect.y0, link->rect.y1);
    if (!std::isfinite(x0) || !std::isfinite(y0) || !std::isfinite(x1) ||
        !std::isfinite(y1)) {
      continue;
    }
    MuPdfLinkInfo out_link;
    out_link.rect[0] = round_coord(x0);
    out_link.rect[1] = round_coord(y0);
    out_link.rect[2] = round_coord(x1);
    out_link.rect[3] = round_coord(y1);
    out_link.uri = sanitize_utf8_bounded(link->uri, kMaxLinkUriBytes);
    out_link.external = fz_is_external_link(ctx, link->uri) != 0;
    out_link.pageIndex = -1;
    if (!out_link.external && link->uri && *link->uri) {
      out_link.pageIndex =
          resolve_internal_page(ctx, doc, link->uri, pageCount);
    }
    result.data.links.push_back(std::move(out_link));
  }

  result.ok = true;
  return result;
}

struct SearchToken {
  size_t offset = 0;
  size_t length = 0;
  double center_x = 0.0;
  double center_y = 0.0;
};

enum class SearchTextStatus { kOk, kCancelled, kTooLarge };

size_t utf8_encoded_length(int codepoint) {
  if (codepoint < 0) return 0;
  if (codepoint == '\r' || codepoint == '\n' || codepoint == '\t') return 1;
  if (codepoint < 0x20 || codepoint == 0x7F) return 0;
  if (codepoint > 0x10FFFF || (codepoint >= 0xD800 && codepoint <= 0xDFFF)) {
    return 0;
  }
  if (codepoint < 0x80) return 1;
  if (codepoint < 0x800) return 2;
  if (codepoint < 0x10000) return 3;
  return 4;
}

// Fast allocation-free preflight so pages with zero search hits skip building
// UTF-8 strings and SearchToken vectors while preserving exact limit semantics.
SearchTextStatus check_search_text_limits(fz_stext_page* stext,
                                          const std::string& cancel_path) {
  if (cancel_file_exists(cancel_path)) return SearchTextStatus::kCancelled;
  size_t char_count = 0;
  size_t line_count = 0;
  size_t byte_count = 0;
  for (fz_stext_block* block = stext->first_block; block; block = block->next) {
    if (block->type != FZ_STEXT_BLOCK_TEXT || !block->u.t.first_line) continue;
    for (fz_stext_line* line = block->u.t.first_line; line;
         line = line->next) {
      if ((line_count & 0x3Fu) == 0 && cancel_file_exists(cancel_path)) {
        return SearchTextStatus::kCancelled;
      }
      if (line_count >= kMaxSearchTextLinesPerPage) {
        return SearchTextStatus::kTooLarge;
      }
      ++line_count;
      for (fz_stext_char* ch = line->first_char; ch; ch = ch->next) {
        if ((char_count & 0xFFu) == 0 && cancel_file_exists(cancel_path)) {
          return SearchTextStatus::kCancelled;
        }
        if (char_count >= kMaxSearchTextCharsPerPage) {
          return SearchTextStatus::kTooLarge;
        }
        const size_t encoded_len = utf8_encoded_length(ch->c);
        if (encoded_len == 0) continue;
        if (byte_count + encoded_len + 1 > kMaxSearchTextBytesPerPage) {
          return SearchTextStatus::kTooLarge;
        }
        byte_count += encoded_len;
        ++char_count;
      }
      if (cancel_file_exists(cancel_path)) return SearchTextStatus::kCancelled;
      if (byte_count + 1 > kMaxSearchTextBytesPerPage) {
        return SearchTextStatus::kTooLarge;
      }
      byte_count += 1;
    }
    if (byte_count + 1 > kMaxSearchTextBytesPerPage) {
      return SearchTextStatus::kTooLarge;
    }
    byte_count += 1;
  }
  if (cancel_file_exists(cancel_path)) return SearchTextStatus::kCancelled;
  return SearchTextStatus::kOk;
}

SearchTextStatus build_search_text(fz_stext_page* stext,
                                   const std::string& cancel_path,
                                   std::string& text,
                                   std::vector<SearchToken>& tokens) {
  text.clear();
  tokens.clear();
  if (cancel_file_exists(cancel_path)) return SearchTextStatus::kCancelled;
  size_t char_count = 0;
  size_t line_count = 0;
  for (fz_stext_block* block = stext->first_block; block; block = block->next) {
    if (block->type != FZ_STEXT_BLOCK_TEXT || !block->u.t.first_line) continue;
    for (fz_stext_line* line = block->u.t.first_line; line;
         line = line->next) {
      if ((line_count & 0x3Fu) == 0 && cancel_file_exists(cancel_path)) {
        return SearchTextStatus::kCancelled;
      }
      if (line_count >= kMaxSearchTextLinesPerPage) {
        return SearchTextStatus::kTooLarge;
      }
      ++line_count;
      for (fz_stext_char* ch = line->first_char; ch; ch = ch->next) {
        if ((char_count & 0xFFu) == 0 && cancel_file_exists(cancel_path)) {
          return SearchTextStatus::kCancelled;
        }
        if (char_count >= kMaxSearchTextCharsPerPage) {
          return SearchTextStatus::kTooLarge;
        }
        const std::string encoded = encode_stext_char(ch->c);
        if (encoded.empty()) continue;
        if (text.size() + encoded.size() + 1 > kMaxSearchTextBytesPerPage) {
          return SearchTextStatus::kTooLarge;
        }
        const size_t offset = text.size();
        text += encoded;
        if (quad_is_finite(ch->quad)) {
          SearchToken token;
          token.offset = offset;
          token.length = encoded.size();
          token.center_x =
              (static_cast<double>(ch->quad.ul.x) + ch->quad.ur.x +
               ch->quad.ll.x + ch->quad.lr.x) /
              4.0;
          token.center_y =
              (static_cast<double>(ch->quad.ul.y) + ch->quad.ur.y +
               ch->quad.ll.y + ch->quad.lr.y) /
              4.0;
          tokens.push_back(token);
        }
        ++char_count;
      }
      if (cancel_file_exists(cancel_path)) {
        return SearchTextStatus::kCancelled;
      }
      if (text.size() + 1 > kMaxSearchTextBytesPerPage) {
        return SearchTextStatus::kTooLarge;
      }
      text.push_back('\n');
    }
    if (text.size() + 1 > kMaxSearchTextBytesPerPage) {
      return SearchTextStatus::kTooLarge;
    }
    text.push_back('\n');
  }
  if (cancel_file_exists(cancel_path)) return SearchTextStatus::kCancelled;
  return SearchTextStatus::kOk;
}

bool point_inside_hit(double x, double y, const fz_quad* quads, int count) {
  if (!quads || count <= 0) return false;
  const fz_point point{static_cast<float>(x), static_cast<float>(y)};
  for (int i = 0; i < count; ++i) {
    if (quad_is_finite(quads[i]) && fz_is_point_inside_quad(point, quads[i])) {
      return true;
    }
  }
  return false;
}

std::string build_snippet(const std::string& text,
                          const std::vector<SearchToken>& tokens,
                          const fz_quad* quads, int quad_count) {
  if (text.empty() || tokens.empty() || !quads || quad_count <= 0) return {};
  // Precompute overall AABB of all hit quads for O(1) broad-phase rejection
  // instead of calling fz_is_point_inside_quad on every character token.
  double qmin_x = std::numeric_limits<double>::infinity();
  double qmin_y = std::numeric_limits<double>::infinity();
  double qmax_x = -std::numeric_limits<double>::infinity();
  double qmax_y = -std::numeric_limits<double>::infinity();
  for (int i = 0; i < quad_count; ++i) {
    if (!quad_is_finite(quads[i])) continue;
    const fz_point pts[4] = {quads[i].ul, quads[i].ur, quads[i].ll, quads[i].lr};
    for (int k = 0; k < 4; ++k) {
      qmin_x = std::min(qmin_x, static_cast<double>(pts[k].x));
      qmin_y = std::min(qmin_y, static_cast<double>(pts[k].y));
      qmax_x = std::max(qmax_x, static_cast<double>(pts[k].x));
      qmax_y = std::max(qmax_y, static_cast<double>(pts[k].y));
    }
  }
  size_t first = std::numeric_limits<size_t>::max();
  size_t last = 0;
  for (size_t i = 0; i < tokens.size(); ++i) {
    const double cx = tokens[i].center_x;
    const double cy = tokens[i].center_y;
    if (cx < qmin_x || cx > qmax_x || cy < qmin_y || cy > qmax_y) continue;
    if (point_inside_hit(cx, cy, quads, quad_count)) {
      if (first == std::numeric_limits<size_t>::max()) first = i;
      last = i;
    }
  }
  size_t start_token = 0;
  size_t end_token = std::min(tokens.size() - 1, kMaxSnippetScalars - 1);
  if (first != std::numeric_limits<size_t>::max()) {
    const size_t match_length = last - first + 1;
    if (match_length >= kMaxSnippetScalars) {
      start_token = first;
      end_token = first + kMaxSnippetScalars - 1;
    } else {
      const size_t remaining = kMaxSnippetScalars - match_length;
      const size_t before = std::min(first, remaining / 2);
      start_token = first - before;
      const size_t after_available = tokens.size() - 1 - last;
      size_t after = std::min(after_available, remaining - before);
      const size_t leftover = remaining - before - after;
      if (leftover > 0 && start_token > 0) {
        const size_t extra_before = std::min(start_token, leftover);
        start_token -= extra_before;
      }
      end_token = last + after;
      if (end_token >= tokens.size()) end_token = tokens.size() - 1;
      if (end_token - start_token + 1 > kMaxSnippetScalars) {
        end_token = start_token + kMaxSnippetScalars - 1;
      }
    }
  }
  if (start_token >= tokens.size() || end_token >= tokens.size() ||
      start_token > end_token) {
    return {};
  }
  const size_t begin = tokens[start_token].offset;
  const size_t end = tokens[end_token].offset + tokens[end_token].length;
  return normalize_snippet(text, begin, end);
}

struct SearchCallbackState {
  const std::string* cancel_path = nullptr;
  int page_index = 0;
  fz_stext_page* stext = nullptr;
  std::string* page_text = nullptr;
  std::vector<SearchToken>* tokens = nullptr;
  bool text_built = false;
  bool too_large = false;
  std::vector<MuPdfSearchMatch> matches;
  bool truncated = false;
  bool cancelled = false;
  bool failed = false;
};

int search_hit_callback(fz_context*, void* opaque, int num_quads,
                        fz_quad* hit_bbox) {
  auto* state = static_cast<SearchCallbackState*>(opaque);
  if (!state) return 1;
  try {
    if (cancel_file_exists(*state->cancel_path)) {
      state->cancelled = true;
      return 1;
    }
    if (state->matches.size() >= kMaxSearchMatches) {
      state->truncated = true;
      return 1;
    }
    if (!state->text_built) {
      const SearchTextStatus build_status = build_search_text(
          state->stext, *state->cancel_path, *state->page_text, *state->tokens);
      if (build_status == SearchTextStatus::kCancelled) {
        state->cancelled = true;
        return 1;
      }
      if (build_status == SearchTextStatus::kTooLarge) {
        state->too_large = true;
        return 1;
      }
      state->text_built = true;
    }
    MuPdfSearchMatch match;
    match.pageIndex = state->page_index;
    if (hit_bbox && num_quads > 0) {
      for (int i = 0;
           i < num_quads && match.quads.size() < kMaxSearchQuadsPerMatch; ++i) {
        if (!quad_is_finite(hit_bbox[i])) continue;
        MuPdfQuad quad;
        quad.v[0] = round_coord(hit_bbox[i].ul.x);
        quad.v[1] = round_coord(hit_bbox[i].ul.y);
        quad.v[2] = round_coord(hit_bbox[i].ur.x);
        quad.v[3] = round_coord(hit_bbox[i].ur.y);
        quad.v[4] = round_coord(hit_bbox[i].ll.x);
        quad.v[5] = round_coord(hit_bbox[i].ll.y);
        quad.v[6] = round_coord(hit_bbox[i].lr.x);
        quad.v[7] = round_coord(hit_bbox[i].lr.y);
        match.quads.push_back(quad);
      }
    }
    match.snippet = build_snippet(*state->page_text, *state->tokens, hit_bbox,
                                  num_quads);
    state->matches.push_back(std::move(match));
  } catch (...) {
    state->failed = true;
    return 1;
  }
  return 0;
}

}  // namespace

std::string sanitize_utf8_bounded(const char* value, size_t max_bytes) {
  std::string out;
  if (!value || max_bytes == 0) return out;
  out.reserve(std::min<size_t>(max_bytes, 4096));
  size_t i = 0;
  while (value[i] != '\0') {
    size_t length = 0;
    if (utf8_sequence_length_cstr(value + i, length)) {
      if (out.size() + length > max_bytes) break;
      out.append(value + i, length);
      i += length;
    } else {
      if (out.size() + 3 > max_bytes) break;
      out.append("\xEF\xBF\xBD");
      ++i;
    }
  }
  return out;
}

MuPdfReaderInfoResult read_book_reader_info_doc(fz_context* ctx,
                                                fz_document* doc,
                                                int pageCount) {
  MuPdfReaderInfoResult result;
  if (!ctx || !doc) {
    result.opened = false;
    result.error = "Document is not open";
    return result;
  }
  result.opened = true;

  fz_outline* outline = nullptr;
  bool outline_loaded = false;
  fz_var(outline);
  fz_var(outline_loaded);
  fz_try(ctx) {
    outline = fz_load_outline(ctx, doc);
    outline_loaded = true;
  }
  fz_catch(ctx) {
    copy_caught_message(ctx, result.error);
    fz_ignore_error(ctx);
    outline_loaded = false;
    outline = nullptr;
  }
  if (outline_loaded && outline) {
    try {
      std::unordered_set<const fz_outline*> seen;
      size_t node_count = 0;
      result.outline =
          convert_outline(ctx, doc, outline, pageCount, seen, node_count, 1);
    } catch (...) {
      result.outline.clear();
      result.outline_failed = true;
    }
  } else if (!outline_loaded) {
    result.outline_failed = true;
  }
  if (outline) {
    fz_drop_outline(ctx, outline);
    outline = nullptr;
  }
  try {
    result.page_labels = read_pdf_page_labels(ctx, doc, pageCount);
  } catch (...) {
    result.page_labels.clear();
  }
  return result;
}

MuPdfPageReaderBatch read_book_reader_pages_doc(
    fz_context* ctx, fz_document* doc, const std::vector<int>& pageIndexes,
    int pageCount) {
  MuPdfPageReaderBatch batch;
  if (!ctx || !doc) {
    batch.status = MuPdfReaderOpenStatus::kOpenFailed;
    batch.error = "Document is not open";
    return batch;
  }
  batch.status = MuPdfReaderOpenStatus::kOk;
  for (const int index : pageIndexes) {
    PageConversion conversion = read_reader_page(ctx, doc, index, pageCount);
    if (conversion.ok) {
      batch.pages.push_back(std::move(conversion.data));
    } else {
      MuPdfPageReaderFailure failure;
      failure.index = index;
      failure.error = conversion.error == "text_layer_too_large"
                          ? "text_layer_too_large"
                          : "page_reader_failed";
      batch.failures.push_back(std::move(failure));
    }
  }
  return batch;
}

MuPdfBookSearchResult search_book_text_doc(
    fz_context* ctx, fz_document* doc, const std::string& query,
    const std::vector<int>& candidatePages, int pageCount,
    const std::string& cancelPath) {
  MuPdfBookSearchResult result;
  if (!ctx || !doc) {
    result.status = MuPdfReaderOpenStatus::kOpenFailed;
    result.error = "Document is not open";
    return result;
  }
  result.status = MuPdfReaderOpenStatus::kOk;
  if (cancel_file_exists(cancelPath)) {
    result.cancelled = true;
    return result;
  }

  SearchCallbackState state;
  state.cancel_path = &cancelPath;

  const auto scan_page = [&](int page_index) -> bool {
    if (page_index < 0 || page_index >= pageCount) return true;
    if (cancel_file_exists(cancelPath)) {
      result.cancelled = true;
      result.matches.clear();
      return false;
    }
    if (state.truncated || state.failed) return false;

    fz_page* page = nullptr;
    fz_stext_page* stext = nullptr;
    fz_link* links = nullptr;
    bool loaded = false;
    fz_var(page);
    fz_var(stext);
    fz_var(links);
    fz_var(loaded);
    OwnedPage owned{ctx, &page, &stext, &links};
    fz_try(ctx) {
      page = fz_load_page(ctx, doc, page_index);
      if (!page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "page load failed");
      stext = fz_new_stext_page_from_page(ctx, page, nullptr);
      if (!stext) fz_throw(ctx, FZ_ERROR_ARGUMENT, "text extraction failed");
      loaded = true;
    }
    fz_catch(ctx) {
      fz_ignore_error(ctx);
      loaded = false;
    }
    if (!loaded) {
      if (cancel_file_exists(cancelPath)) {
        result.cancelled = true;
        result.matches.clear();
        return false;
      }
      result.failure_code = "page_reader_failed";
      result.matches.clear();
      return false;
    }
    if (cancel_file_exists(cancelPath)) {
      result.cancelled = true;
      result.matches.clear();
      return false;
    }

    const SearchTextStatus limit_status =
        check_search_text_limits(stext, cancelPath);
    if (limit_status == SearchTextStatus::kCancelled) {
      result.cancelled = true;
      result.matches.clear();
      return false;
    }
    if (limit_status == SearchTextStatus::kTooLarge) {
      result.failure_code = "text_layer_too_large";
      result.matches.clear();
      return false;
    }
    std::string page_text;
    std::vector<SearchToken> tokens;
    state.page_index = page_index;
    state.stext = stext;
    state.page_text = &page_text;
    state.tokens = &tokens;
    state.text_built = false;
    state.too_large = false;

    const size_t matches_before_page = state.matches.size();
    bool search_ok = false;
    fz_var(search_ok);
    fz_try(ctx) {
      (void)fz_search_stext_page_cb(ctx, stext, query.c_str(),
                                    search_hit_callback, &state);
      search_ok = true;
    }
    fz_catch(ctx) {
      fz_ignore_error(ctx);
      search_ok = false;
    }
    if (state.too_large) {
      result.failure_code = "text_layer_too_large";
      result.matches.clear();
      return false;
    }
    if (!search_ok) {
      state.matches.resize(matches_before_page);
      if (cancel_file_exists(cancelPath)) {
        result.cancelled = true;
        result.matches.clear();
        return false;
      }
      result.failure_code = "page_reader_failed";
      result.matches.clear();
      return false;
    }
    return !(state.cancelled || state.truncated || state.failed);
  };

  if (!candidatePages.empty()) {
    for (int p : candidatePages) {
      if (!scan_page(p)) break;
    }
  } else {
    for (int p = 0; p < pageCount; ++p) {
      if (!scan_page(p)) break;
    }
  }

  if (!result.failure_code.empty()) {
    result.failed = true;
    return result;
  }
  if (state.cancelled || cancel_file_exists(cancelPath)) {
    result.cancelled = true;
    result.matches.clear();
    return result;
  }
  result.truncated = state.truncated;
  result.failed = state.failed;
  result.matches = std::move(state.matches);
  return result;
}

std::string extract_book_page_text_doc(
    fz_context* ctx, fz_document* doc, int pageIndex, size_t maxBytes,
    bool* ok, bool* truncated) {
  if (ok) *ok = false;
  if (truncated) *truncated = false;
  if (!ctx || !doc || pageIndex < 0 || maxBytes == 0) return {};
  fz_page* page = nullptr;
  fz_stext_page* stext = nullptr;
  fz_link* links = nullptr;
  bool loaded = false;
  fz_var(page);
  fz_var(stext);
  fz_var(links);
  fz_var(loaded);
  OwnedPage owned{ctx, &page, &stext, &links};
  fz_try(ctx) {
    page = fz_load_page(ctx, doc, pageIndex);
    if (page) {
      stext = fz_new_stext_page_from_page(ctx, page, nullptr);
      loaded = (stext != nullptr);
    }
  }
  fz_catch(ctx) {
    fz_ignore_error(ctx);
    loaded = false;
  }
  if (!loaded || !stext) return {};
  if (ok) *ok = true;

  std::string out;
  out.reserve(std::min<size_t>(maxBytes, 8192));
  for (fz_stext_block* block = stext->first_block; block; block = block->next) {
    if (block->type != FZ_STEXT_BLOCK_TEXT) continue;
    for (fz_stext_line* line = block->u.t.first_line; line; line = line->next) {
      for (fz_stext_char* ch = line->first_char; ch; ch = ch->next) {
        const std::string enc = encode_stext_char(ch->c);
        if (enc.empty()) continue;
        if (out.size() + enc.size() + 2 > maxBytes) {
          if (truncated) *truncated = true;
          return out;
        }
        out.append(enc);
      }
      if (out.size() + 1 <= maxBytes) out.push_back('\n');
    }
    if (out.size() + 1 <= maxBytes) out.push_back('\n');
  }
  return out;
}

MuPdfReaderInfoResult read_pdf_reader_info(const std::string& filePath,
                                           int pageCount,
                                           const std::string& password,
                                           const std::string& format) {
  PdfSource source;
  open_pdf_source_impl(source, filePath, password, format);
  if (!source.opened) {
    MuPdfReaderInfoResult r;
    r.opened = false;
    r.encrypted = source.encrypted;
    r.error = source.error;
    return r;
  }
  return read_book_reader_info_doc(source.ctx, source.doc, pageCount);
}

MuPdfPageReaderBatch read_pdf_reader_pages(const std::string& filePath,
                                           const std::vector<int>& pageIndexes,
                                           int pageCount,
                                           const std::string& password,
                                           const std::string& format) {
  PdfSource source;
  open_pdf_source_impl(source, filePath, password, format);
  if (!source.opened) {
    MuPdfPageReaderBatch b;
    b.status = source.encrypted ? MuPdfReaderOpenStatus::kEncrypted
                                : MuPdfReaderOpenStatus::kOpenFailed;
    b.error = source.error;
    return b;
  }
  return read_book_reader_pages_doc(source.ctx, source.doc, pageIndexes,
                                    pageCount);
}

MuPdfBookSearchResult search_pdf_book_text(const std::string& filePath,
                                           const std::string& query,
                                           int pageCount,
                                           const std::string& cancelPath,
                                           const std::string& password,
                                           const std::string& format) {
  PdfSource source;
  open_pdf_source_impl(source, filePath, password, format);
  if (!source.opened) {
    MuPdfBookSearchResult r;
    r.status = source.encrypted ? MuPdfReaderOpenStatus::kEncrypted
                                : MuPdfReaderOpenStatus::kOpenFailed;
    r.error = source.error;
    return r;
  }
  return search_book_text_doc(source.ctx, source.doc, query, {}, pageCount,
                              cancelPath);
}

}  // namespace meowo

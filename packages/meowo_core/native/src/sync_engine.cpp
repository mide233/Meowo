#include "sync_engine.h"

#include "common/error.h"
#include "common/sha256.h"
#include "common/sync_clock.h"
#include "memo_tags.h"
#include "workspace.h"

#include <algorithm>
#include <cstring>
#include <random>
#include <unordered_set>

namespace meowo {

namespace {

constexpr char kEncMagic[8] = {'M', 'W', 'E', 'N', 'C', '0', '0', '1'};
constexpr size_t kEncNonceBytes = 16;
constexpr size_t kEncTagBytes = 32;

std::string hex_encode(const uint8_t* data, size_t size) {
  static constexpr char kHex[] = "0123456789abcdef";
  std::string out(size * 2, '0');
  for (size_t i = 0; i < size; ++i) {
    out[i * 2] = kHex[data[i] >> 4];
    out[i * 2 + 1] = kHex[data[i] & 0x0Fu];
  }
  return out;
}

std::vector<uint8_t> hex_decode(std::string_view hex) {
  if ((hex.size() & 1u) != 0) {
    throw CoreError("bad_request", "Odd-length hex string in sync delta");
  }
  auto nibble = [](char c) -> uint8_t {
    if (c >= '0' && c <= '9') return static_cast<uint8_t>(c - '0');
    if (c >= 'a' && c <= 'f') return static_cast<uint8_t>(10 + (c - 'a'));
    if (c >= 'A' && c <= 'F') return static_cast<uint8_t>(10 + (c - 'A'));
    throw CoreError("bad_request", "Invalid hex character in sync delta");
  };
  std::vector<uint8_t> out(hex.size() / 2);
  for (size_t i = 0; i < out.size(); ++i) {
    out[i] = static_cast<uint8_t>((nibble(hex[i * 2]) << 4) |
                                  nibble(hex[i * 2 + 1]));
  }
  return out;
}

void xor_keystream(const std::string& key, const uint8_t nonce[kEncNonceBytes],
                   uint8_t* buf, size_t len) {
  uint64_t counter = 0;
  size_t off = 0;
  while (off < len) {
    uint8_t input[kEncNonceBytes + 8];
    std::memcpy(input, nonce, kEncNonceBytes);
    for (int i = 0; i < 8; ++i) {
      input[kEncNonceBytes + i] =
          static_cast<uint8_t>((counter >> (i * 8)) & 0xFFu);
    }
    const auto ks = Sha256::hmac_bytes(key.data(), key.size(), input,
                                       sizeof(input));
    const size_t n = std::min<size_t>(32, len - off);
    for (size_t i = 0; i < n; ++i) buf[off + i] ^= ks[i];
    off += n;
    ++counter;
  }
}

bool constant_time_eq(const uint8_t* a, const uint8_t* b, size_t n) {
  uint8_t diff = 0;
  for (size_t i = 0; i < n; ++i) diff |= static_cast<uint8_t>(a[i] ^ b[i]);
  return diff == 0;
}

}  // namespace

// ---------------------------------------------------------------------------
// HmacStreamEnvelopeCipher (MWENC001)
// ---------------------------------------------------------------------------

HmacStreamEnvelopeCipher::HmacStreamEnvelopeCipher(std::string master_key)
    : key_(std::move(master_key)) {
  if (key_.empty()) {
    throw CoreError("bad_request", "E2EE master key cannot be empty");
  }
}

std::string HmacStreamEnvelopeCipher::remote_blob_id(
    std::string_view sha) const {
  return Sha256::hmac_hex(key_ + ":blob-id", sha);
}

std::vector<uint8_t> HmacStreamEnvelopeCipher::seal(
    const uint8_t* plaintext, size_t size, std::string_view aad) const {
  uint8_t nonce[kEncNonceBytes];
  std::random_device rd;
  for (size_t i = 0; i < kEncNonceBytes; ++i) {
    nonce[i] = static_cast<uint8_t>(rd() & 0xFFu);
  }
  const std::string enc_key = Sha256::hmac_hex(key_, "enc");
  const std::string mac_key = Sha256::hmac_hex(key_, "mac");

  std::vector<uint8_t> out(8 + kEncNonceBytes + size + kEncTagBytes);
  std::memcpy(out.data(), kEncMagic, 8);
  std::memcpy(out.data() + 8, nonce, kEncNonceBytes);
  if (size > 0) {
    std::memcpy(out.data() + 8 + kEncNonceBytes, plaintext, size);
    xor_keystream(enc_key, nonce, out.data() + 8 + kEncNonceBytes, size);
  }

  // Authenticate header + nonce + aad + ciphertext (Encrypt-then-MAC).
  std::vector<uint8_t> mac_in;
  mac_in.reserve(8 + kEncNonceBytes + aad.size() + size);
  mac_in.insert(mac_in.end(), out.begin(), out.begin() + 8 + kEncNonceBytes);
  mac_in.insert(mac_in.end(), aad.begin(), aad.end());
  mac_in.insert(mac_in.end(), out.begin() + 8 + kEncNonceBytes,
                out.begin() + 8 + kEncNonceBytes + static_cast<ptrdiff_t>(size));
  const auto tag =
      Sha256::hmac_bytes(mac_key.data(), mac_key.size(), mac_in.data(),
                         mac_in.size());
  std::memcpy(out.data() + 8 + kEncNonceBytes + size, tag.data(), kEncTagBytes);
  return out;
}

std::vector<uint8_t> HmacStreamEnvelopeCipher::open(
    const uint8_t* ciphertext, size_t size, std::string_view aad) const {
  if (!ciphertext || size < 8 + kEncNonceBytes + kEncTagBytes) {
    throw CoreError("decryption_failed", "Encrypted envelope is truncated");
  }
  if (std::memcmp(ciphertext, kEncMagic, 8) != 0) {
    throw CoreError("decryption_failed", "Unknown encrypted envelope magic");
  }
  const size_t body_len = size - 8 - kEncNonceBytes - kEncTagBytes;
  const uint8_t* nonce = ciphertext + 8;
  const uint8_t* body = ciphertext + 8 + kEncNonceBytes;
  const uint8_t* tag = body + body_len;

  const std::string enc_key = Sha256::hmac_hex(key_, "enc");
  const std::string mac_key = Sha256::hmac_hex(key_, "mac");

  std::vector<uint8_t> mac_in;
  mac_in.reserve(8 + kEncNonceBytes + aad.size() + body_len);
  mac_in.insert(mac_in.end(), ciphertext, ciphertext + 8 + kEncNonceBytes);
  mac_in.insert(mac_in.end(), aad.begin(), aad.end());
  mac_in.insert(mac_in.end(), body, body + body_len);
  const auto expected =
      Sha256::hmac_bytes(mac_key.data(), mac_key.size(), mac_in.data(),
                         mac_in.size());
  if (!constant_time_eq(expected.data(), tag, kEncTagBytes)) {
    throw CoreError("decryption_failed",
                    "Envelope authentication tag mismatch (wrong key or tampered)");
  }

  std::vector<uint8_t> plain(body, body + body_len);
  if (body_len > 0) xor_keystream(enc_key, nonce, plain.data(), body_len);
  return plain;
}

// ---------------------------------------------------------------------------
// MemorySyncTransport
// ---------------------------------------------------------------------------

void MemorySyncTransport::push_delta(const SyncDeltaPacket& packet) {
  deltas_.push_back(packet);
}

std::vector<SyncDeltaPacket> MemorySyncTransport::pull_deltas(
    const std::string& device_id, int64_t after_cursor) {
  std::vector<SyncDeltaPacket> out;
  for (size_t i = static_cast<size_t>(std::max<int64_t>(0, after_cursor));
       i < deltas_.size(); ++i) {
    if (deltas_[i].source_device_id != device_id) out.push_back(deltas_[i]);
  }
  return out;
}

void MemorySyncTransport::put_blob(const std::string& remote_id,
                                   const std::vector<uint8_t>& data) {
  blobs_[remote_id] = data;
}

std::optional<std::vector<uint8_t>> MemorySyncTransport::get_blob(
    const std::string& remote_id) {
  const auto it = blobs_.find(remote_id);
  if (it == blobs_.end()) return std::nullopt;
  return it->second;
}

// ---------------------------------------------------------------------------
// Delta Packing (`WHERE local_seq > since_local_seq`)
// ---------------------------------------------------------------------------

json pack_sync_delta(Database& db, const SyncMetaState& sync,
                     int64_t since_local_seq) {
  int64_t max_seq = since_local_seq;
  auto track = [&](int64_t s) {
    if (s > max_seq) max_seq = s;
  };

  json folders = json::array();
  {
    Statement s(
        db,
        "SELECT id, name, parent_id, created_at, updated_at, hlc, local_seq, "
        "deleted_at FROM folders WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(6));
      folders.push_back(json{
          {"id", s.column_text(0)},
          {"name", s.column_text(1)},
          {"parentId", s.is_null(2) ? json(nullptr) : json(s.column_text(2))},
          {"createdAt", s.column_int64(3)},
          {"updatedAt", s.column_int64(4)},
          {"hlc", s.column_text(5)},
          {"deletedAt", s.is_null(7) ? json(nullptr) : json(s.column_int64(7))},
      });
    }
  }

  json documents = json::array();
  {
    Statement s(
        db,
        "SELECT id, title, kind, folder_id, favorite, trashed_at, created_at, "
        "updated_at, paper_json, brushes_json, cover_json, book_format, "
        "source_blob, source_name, author, original_title, encrypted, "
        "page_count, outline_json, page_labels_json, hlc, local_seq, deleted_at "
        "FROM documents WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(21));
      documents.push_back(json{
          {"id", s.column_text(0)},
          {"title", s.column_text(1)},
          {"kind", s.column_text(2)},
          {"folderId", s.is_null(3) ? json(nullptr) : json(s.column_text(3))},
          {"favorite", s.column_int(4)},
          {"trashedAt", s.is_null(5) ? json(nullptr) : json(s.column_int64(5))},
          {"createdAt", s.column_int64(6)},
          {"updatedAt", s.column_int64(7)},
          {"paperJson", s.column_text(8)},
          {"brushesJson", s.column_text(9)},
          {"coverJson", s.is_null(10) ? json(nullptr) : json(s.column_text(10))},
          {"bookFormat", s.is_null(11) ? json(nullptr) : json(s.column_text(11))},
          {"sourceBlob", s.is_null(12) ? json(nullptr) : json(s.column_text(12))},
          {"sourceName", s.is_null(13) ? json(nullptr) : json(s.column_text(13))},
          {"author", s.column_text(14)},
          {"originalTitle", s.column_text(15)},
          {"encrypted", s.column_int(16)},
          {"pageCount", s.column_int(17)},
          {"outlineJson", s.is_null(18) ? json(nullptr) : json(s.column_text(18))},
          {"pageLabelsJson", s.is_null(19) ? json(nullptr) : json(s.column_text(19))},
          {"hlc", s.column_text(20)},
          {"deletedAt", s.is_null(22) ? json(nullptr) : json(s.column_int64(22))},
      });
    }
  }

  json pages = json::array();
  {
    const bool has_page_title = pages_has_title_column(db);
    Statement s(
        db,
        has_page_title
            ? "SELECT id, document_id, sort_key, page_index, width, height, "
              "background, is_note_page, source_index, margin_json, "
              "updated_at, hlc, local_seq, deleted_at, title "
              "FROM pages WHERE local_seq > ? ORDER BY local_seq ASC;"
            : "SELECT id, document_id, sort_key, page_index, width, height, "
              "background, is_note_page, source_index, margin_json, "
              "updated_at, hlc, local_seq, deleted_at, '' "
              "FROM pages WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(12));
      json page_delta{
          {"id", s.column_text(0)},
          {"documentId", s.column_text(1)},
          {"sortKey", s.column_text(2)},
          {"pageIndex", s.column_int(3)},
          {"width", s.column_double(4)},
          {"height", s.column_double(5)},
          {"background", s.column_text(6)},
          {"isNotePage", s.column_int(7)},
          {"sourceIndex", s.is_null(8) ? json(nullptr) : json(s.column_int(8))},
          {"marginJson", s.column_text(9)},
          {"updatedAt", s.column_int64(10)},
          {"hlc", s.column_text(11)},
          {"deletedAt", s.is_null(13) ? json(nullptr) : json(s.column_int64(13))},
      };
      if (!s.is_null(14)) {
        const std::string title = s.column_text(14);
        if (!title.empty()) page_delta["title"] = title;
      }
      pages.push_back(std::move(page_delta));
    }
  }

  json layers = json::array();
  {
    Statement s(
        db,
        "SELECT id, page_id, document_id, sort_key, layer_index, name, "
        "visible, locked, opacity, updated_at, hlc, local_seq, deleted_at "
        "FROM layers WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(11));
      layers.push_back(json{
          {"id", s.column_text(0)},
          {"pageId", s.column_text(1)},
          {"documentId", s.column_text(2)},
          {"sortKey", s.column_text(3)},
          {"layerIndex", s.column_int(4)},
          {"name", s.column_text(5)},
          {"visible", s.column_int(6)},
          {"locked", s.column_int(7)},
          {"opacity", s.column_double(8)},
          {"updatedAt", s.column_int64(9)},
          {"hlc", s.column_text(10)},
          {"deletedAt", s.is_null(12) ? json(nullptr) : json(s.column_int64(12))},
      });
    }
  }

  json elements = json::array();
  {
    Statement s(
        db,
        "SELECT id, layer_id, page_id, document_id, sort_key, element_index, "
        "kind, data_json, points_blob, blob_sha256, plain_text, updated_at, "
        "hlc, local_seq, deleted_at FROM elements WHERE local_seq > ? "
        "ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(13));
      json pb = nullptr;
      if (!s.is_null(8)) {
        const auto [ptr, len] = s.column_blob_view(8);
        pb = hex_encode(ptr, len);
      }
      elements.push_back(json{
          {"id", s.column_text(0)},
          {"layerId", s.column_text(1)},
          {"pageId", s.column_text(2)},
          {"documentId", s.column_text(3)},
          {"sortKey", s.column_text(4)},
          {"elementIndex", s.column_int(5)},
          {"kind", s.column_text(6)},
          {"dataJson", s.column_text(7)},
          {"pointsBlobHex", std::move(pb)},
          {"blobSha256", s.is_null(9) ? json(nullptr) : json(s.column_text(9))},
          {"plainText", s.column_text(10)},
          {"updatedAt", s.column_int64(11)},
          {"hlc", s.column_text(12)},
          {"deletedAt", s.is_null(14) ? json(nullptr) : json(s.column_int64(14))},
      });
    }
  }

  json memos = json::array();
  {
    Statement s(
        db,
        "SELECT id, basic_markdown, detail_markdown, source_doc_id, "
        "source_ref_json, pinned, created_at, updated_at, hlc, local_seq, "
        "deleted_at FROM memos WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(9));
      memos.push_back(json{
          {"id", s.column_text(0)},
          {"basicMarkdown", s.column_text(1)},
          {"detailMarkdown", s.column_text(2)},
          {"sourceDocId", s.is_null(3) ? json(nullptr) : json(s.column_text(3))},
          {"sourceRefJson", s.is_null(4) ? json(nullptr) : json(s.column_text(4))},
          {"pinned", s.column_int(5)},
          {"createdAt", s.column_int64(6)},
          {"updatedAt", s.column_int64(7)},
          {"hlc", s.column_text(8)},
          {"deletedAt", s.is_null(10) ? json(nullptr) : json(s.column_int64(10))},
      });
    }
  }

  json memo_attachments = json::array();
  {
    Statement s(
        db,
        "SELECT a.memo_id, a.slot, a.sort_order, a.blob_sha256, a.name, "
        "a.mime, a.size, a.is_image FROM memo_attachments a "
        "JOIN memos m ON m.id = a.memo_id WHERE m.local_seq > ? "
        "ORDER BY m.local_seq ASC, a.memo_id ASC, a.slot ASC, "
        "a.sort_order ASC, a.id ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      memo_attachments.push_back(json{
          {"memoId", s.column_text(0)},
          {"slot", s.column_text(1)},
          {"sortOrder", s.column_int64(2)},
          {"blobSha256", s.column_text(3)},
          {"name", s.column_text(4)},
          {"mime", s.column_text(5)},
          {"size", s.column_int64(6)},
          {"isImage", s.column_int(7) != 0},
      });
    }
  }

  json todo_items = json::array();
  {
    Statement s(
        db,
        "SELECT id, list_id, title, completed, completed_at, important, "
        "my_day_date, due_date, note, steps_json, source_doc_id, "
        "source_ref_json, recurrence_json, sort_key, sort_order, created_at, "
        "updated_at, hlc, local_seq, deleted_at FROM todo_items "
        "WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(18));
      todo_items.push_back(json{
          {"id", s.column_text(0)},
          {"listId", s.is_null(1) ? json(nullptr) : json(s.column_text(1))},
          {"title", s.column_text(2)},
          {"completed", s.column_int(3)},
          {"completedAt", s.is_null(4) ? json(nullptr) : json(s.column_int64(4))},
          {"important", s.column_int(5)},
          {"myDayDate", s.is_null(6) ? json(nullptr) : json(s.column_text(6))},
          {"dueDate", s.is_null(7) ? json(nullptr) : json(s.column_text(7))},
          {"note", s.column_text(8)},
          {"stepsJson", s.column_text(9)},
          {"sourceDocId", s.is_null(10) ? json(nullptr) : json(s.column_text(10))},
          {"sourceRefJson", s.is_null(11) ? json(nullptr) : json(s.column_text(11))},
          {"recurrenceJson", s.is_null(12) ? json(nullptr) : json(s.column_text(12))},
          {"sortKey", s.column_text(13)},
          {"sortOrder", s.column_int64(14)},
          {"createdAt", s.column_int64(15)},
          {"updatedAt", s.column_int64(16)},
          {"hlc", s.column_text(17)},
          {"deletedAt", s.is_null(19) ? json(nullptr) : json(s.column_int64(19))},
      });
    }
  }

  json outline_pages = json::array();
  if (table_exists(db, "outline_pages")) {
    Statement s(
        db,
        "SELECT id, document_id, parent_id, sort_key, title, icon, cover_json, "
        "content_markdown, pinned, is_template, archived_at, trashed_at, "
        "created_at, updated_at, hlc, local_seq, deleted_at "
        "FROM outline_pages WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(15));
      outline_pages.push_back(json{
          {"id", s.column_text(0)},
          {"documentId", s.column_text(1)},
          {"parentId", s.is_null(2) ? json(nullptr) : json(s.column_text(2))},
          {"sortKey", s.column_text(3)},
          {"title", s.column_text(4)},
          {"icon", s.column_text(5)},
          {"coverJson", s.is_null(6) ? json(nullptr) : json(s.column_text(6))},
          {"contentMarkdown", s.column_text(7)},
          {"pinned", s.column_int(8)},
          {"isTemplate", s.column_int(9)},
          {"archivedAt", s.is_null(10) ? json(nullptr) : json(s.column_int64(10))},
          {"trashedAt", s.is_null(11) ? json(nullptr) : json(s.column_int64(11))},
          {"createdAt", s.column_int64(12)},
          {"updatedAt", s.column_int64(13)},
          {"hlc", s.column_text(14)},
          {"deletedAt", s.is_null(16) ? json(nullptr) : json(s.column_int64(16))},
      });
    }
  }

  json bookmarks = json::array();
  {
    Statement s(
        db,
        "SELECT id, document_id, page_id, anchor_json, label, created_at, "
        "updated_at, hlc, local_seq, deleted_at FROM bookmarks "
        "WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(8));
      bookmarks.push_back(json{
          {"id", s.column_text(0)},
          {"documentId", s.column_text(1)},
          {"pageId", s.is_null(2) ? json(nullptr) : json(s.column_text(2))},
          {"anchorJson", s.is_null(3) ? json(nullptr) : json(s.column_text(3))},
          {"label", s.column_text(4)},
          {"createdAt", s.column_int64(5)},
          {"updatedAt", s.column_int64(6)},
          {"hlc", s.column_text(7)},
          {"deletedAt", s.is_null(9) ? json(nullptr) : json(s.column_int64(9))},
      });
    }
  }

  json reading_progress = json::array();
  {
    Statement s(
        db,
        "SELECT document_id, page_index, anchor_json, scroll_offset, zoom, "
        "updated_at, hlc, local_seq FROM reading_progress "
        "WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(7));
      reading_progress.push_back(json{
          {"documentId", s.column_text(0)},
          {"pageIndex", s.column_int(1)},
          {"anchorJson", s.is_null(2) ? json(nullptr) : json(s.column_text(2))},
          {"scrollOffset", s.column_double(3)},
          {"zoom", s.column_double(4)},
          {"updatedAt", s.column_int64(5)},
          {"hlc", s.column_text(6)},
      });
    }
  }

  json epub_annotations = json::array();
  {
    Statement s(
        db,
        "SELECT id, document_id, chapter_index, start_offset, end_offset, "
        "quote_prefix, quote_exact, quote_suffix, color, style, "
        "note_markdown, created_at, updated_at, hlc, local_seq, deleted_at "
        "FROM epub_annotations WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(14));
      epub_annotations.push_back(json{
          {"id", s.column_text(0)},
          {"documentId", s.column_text(1)},
          {"chapterIndex", s.column_int(2)},
          {"startOffset", s.column_int(3)},
          {"endOffset", s.column_int(4)},
          {"quotePrefix", s.column_text(5)},
          {"quoteExact", s.column_text(6)},
          {"quoteSuffix", s.column_text(7)},
          {"color", s.column_int64(8)},
          {"style", s.column_text(9)},
          {"noteMarkdown", s.column_text(10)},
          {"createdAt", s.column_int64(11)},
          {"updatedAt", s.column_int64(12)},
          {"hlc", s.column_text(13)},
          {"deletedAt", s.is_null(15) ? json(nullptr) : json(s.column_int64(15))},
      });
    }
  }

  json todo_lists = json::array();
  {
    Statement s(
        db,
        "SELECT id, name, color, icon, sort_key, sort_order, created_at, "
        "updated_at, hlc, local_seq, deleted_at FROM todo_lists "
        "WHERE local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(9));
      todo_lists.push_back(json{
          {"id", s.column_text(0)},
          {"name", s.column_text(1)},
          {"color", s.is_null(2) ? json(nullptr) : json(s.column_int64(2))},
          {"icon", s.is_null(3) ? json(nullptr) : json(s.column_text(3))},
          {"sortKey", s.column_text(4)},
          {"sortOrder", s.column_int64(5)},
          {"createdAt", s.column_int64(6)},
          {"updatedAt", s.column_int64(7)},
          {"hlc", s.column_text(8)},
          {"deletedAt", s.is_null(10) ? json(nullptr) : json(s.column_int64(10))},
      });
    }
  }

  json settings = json::array();
  {
    Statement s(
        db,
        "SELECT key, value, updated_at, hlc, local_seq FROM settings "
        "WHERE syncable = 1 AND local_seq > ? ORDER BY local_seq ASC;");
    s.bind_int64(1, since_local_seq);
    while (s.step_row()) {
      track(s.column_int64(4));
      settings.push_back(json{
          {"key", s.column_text(0)},
          {"value", s.column_text(1)},
          {"updatedAt", s.column_int64(2)},
          {"hlc", s.column_text(3)},
      });
    }
  }

  return json{
      {"deviceId", sync.device_id},
      {"fromSeq", since_local_seq},
      {"toSeq", max_seq},
      {"hlc", sync.hlc.last_hlc()},
      {"folders", std::move(folders)},
      {"documents", std::move(documents)},
      {"pages", std::move(pages)},
      {"layers", std::move(layers)},
      {"elements", std::move(elements)},
      {"memos", std::move(memos)},
      {"memoAttachments", std::move(memo_attachments)},
      {"todoLists", std::move(todo_lists)},
      {"todoItems", std::move(todo_items)},
      {"bookmarks", std::move(bookmarks)},
      {"readingProgress", std::move(reading_progress)},
      {"epubAnnotations", std::move(epub_annotations)},
      {"settings", std::move(settings)},
      {"outlinePages", std::move(outline_pages)},
  };
}

// ---------------------------------------------------------------------------
// Delta Application (Entity-level HLC LWW + Long-Text Conflict Copy)
// ---------------------------------------------------------------------------

void ensure_remote_blob_placeholder(Database& db, const std::string& sha,
                                    const std::string& kind,
                                    const std::string& mime = std::string(),
                                    int64_t size = 0) {
  if (!Sha256::is_valid_hex(sha)) return;
  for (char c : sha) {
    if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return;
  }
  const bool valid_kind = kind == "book_pdf" || kind == "book_epub" ||
                          kind == "image" || kind == "audio" ||
                          kind == "attachment";
  const std::string safe_kind = valid_kind ? kind : std::string("attachment");
  const std::string safe_mime =
      mime.empty() ? std::string("application/octet-stream") : mime;
  const int64_t now = now_ms();
  Statement st(
      db,
      "INSERT INTO blobs(sha256, size, mime, kind, local_state, remote_synced, "
      "pinned, last_accessed_at, created_at) "
      "VALUES(?, ?, ?, ?, 'remote', 1, 0, ?, ?) "
      "ON CONFLICT(sha256) DO UPDATE SET remote_synced=1;");
  st.bind_text_static(1, sha);
  st.bind_int64(2, std::max<int64_t>(0, size));
  st.bind_text_static(3, safe_mime);
  st.bind_text_static(4, safe_kind);
  st.bind_int64(5, now);
  st.bind_int64(6, now);
  st.step_done();
}

void ensure_remote_blobs_in_outline(Database& db,
                                    const std::string& markdown,
                                    const std::optional<std::string>& cover) {
  const std::string scheme = "meowo-blob://";
  size_t pos = 0;
  while ((pos = markdown.find(scheme, pos)) != std::string::npos) {
    const size_t start = pos + scheme.size();
    if (start + 64 <= markdown.size()) {
      const std::string sha = markdown.substr(start, 64);
      bool attachment = false;
      if (pos >= 2 && markdown[pos - 1] == '(' && markdown[pos - 2] == ']') {
        const size_t line_start = markdown.rfind('\n', pos - 2);
        const size_t search_from =
            (line_start == std::string::npos) ? 0 : line_start + 1;
        const size_t bracket = markdown.rfind('[', pos - 2);
        if (bracket != std::string::npos && bracket >= search_from) {
          const std::string_view label(markdown.data() + bracket,
                                       (pos - 2) - bracket + 1);
          if (label.rfind("[attachment:", 0) == 0) {
            attachment = true;
          }
        }
      }
      ensure_remote_blob_placeholder(db, sha,
                                     attachment ? "attachment" : "image");
    }
    pos = start;
  }
  if (cover) {
    for (size_t i = 0; i + 64 <= cover->size(); ++i) {
      if (i > 0) {
        const char prev = (*cover)[i - 1];
        if ((prev >= '0' && prev <= '9') || (prev >= 'a' && prev <= 'f')) {
          continue;
        }
      }
      const std::string cand = cover->substr(i, 64);
      bool hex = true;
      for (char c : cand) {
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
          hex = false;
          break;
        }
      }
      if (hex) {
        ensure_remote_blob_placeholder(db, cand, "image");
        i += 63;
      }
    }
  }
}

struct MemoAttachmentRow {
  std::string slot;
  int64_t sort_order = 0;
  std::string sha256;
  std::string name;
  std::string mime;
  int64_t size = 0;
  bool is_image = false;
};

bool is_lower_hex_sha256(const std::string& value) {
  if (value.size() != 64) return false;
  for (char c : value) {
    if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
  }
  return true;
}

bool json_flag_value(const json& obj, const char* key) {
  if (!obj.is_object() || !obj.contains(key)) return false;
  const auto& v = obj[key];
  if (v.is_boolean()) return v.get<bool>();
  if (v.is_number_integer()) return v.get<int64_t>() != 0;
  return false;
}

std::vector<MemoAttachmentRow> load_memo_attachments_tx(
    Database& db, const std::string& memo_id) {
  std::vector<MemoAttachmentRow> rows;
  Statement stmt(db,
                 "SELECT slot, sort_order, blob_sha256, name, mime, size, "
                 "is_image FROM memo_attachments WHERE memo_id = ? "
                 "ORDER BY CASE WHEN slot = 'basic' THEN 0 ELSE 1 END, "
                 "sort_order ASC, id ASC;");
  stmt.bind_text_static(1, memo_id);
  while (stmt.step_row()) {
    rows.push_back(MemoAttachmentRow{
        stmt.column_text(0), stmt.column_int64(1), stmt.column_text(2),
        stmt.column_text(3), stmt.column_text(4), stmt.column_int64(5),
        stmt.column_int(6) != 0});
  }
  return rows;
}

void replace_memo_attachments_tx(Database& db, const std::string& memo_id,
                                 const std::vector<MemoAttachmentRow>& rows) {
  Statement del(db, "DELETE FROM memo_attachments WHERE memo_id = ?;");
  del.bind_text_static(1, memo_id);
  del.step_done();
  if (rows.empty()) return;
  Statement chk(db, "SELECT 1 FROM blobs WHERE sha256 = ? LIMIT 1;");
  Statement ins(
      db,
      "INSERT INTO memo_attachments(id, memo_id, slot, sort_order, "
      "blob_sha256, name, mime, size, is_image) "
      "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?);");
  for (const auto& a : rows) {
    chk.reset();
    chk.bind_text_static(1, a.sha256);
    if (!chk.step_row()) {
      throw CoreError("asset_not_found",
                      "Memo references missing blob: " + a.sha256);
    }
    const std::string row_id = new_uuidv7();
    ins.reset();
    ins.bind_text_static(1, row_id);
    ins.bind_text_static(2, memo_id);
    ins.bind_text_static(3, a.slot);
    ins.bind_int64(4, a.sort_order);
    ins.bind_text_static(5, a.sha256);
    ins.bind_text_static(6, a.name);
    ins.bind_text_static(7, a.mime);
    ins.bind_int64(8, a.size);
    ins.bind_int(9, a.is_image ? 1 : 0);
    ins.step_done();
  }
}

SyncApplyStats apply_sync_delta(Database& db, SyncMetaState& sync,
                                const json& delta,
                                int64_t last_synced_local_seq) {
  if (!delta.is_object()) {
    throw CoreError("bad_request", "Sync delta must be a JSON object");
  }
  SyncApplyStats stats;
  Transaction tx(db);
  SyncMetaState next_sync = sync;

  if (delta.contains("hlc") && delta["hlc"].is_string()) {
    next_sync.hlc.receive(delta["hlc"].get_ref<const std::string&>(), now_ms());
    const std::string last_hlc = next_sync.hlc.last_hlc();
    Statement persist(
        db,
        "INSERT INTO local_meta(key, value) VALUES('hlc_last', ?) "
        "ON CONFLICT(key) DO UPDATE SET value = excluded.value;");
    persist.bind_text_static(1, last_hlc);
    persist.step_done();
  }

  // Note: applied remote rows get `local_seq = 0` so they are NOT re-pushed
  // back to the server in an echo loop; conflict copies created locally get
  // a fresh `next_sync_stamp` so both devices receive the preserved copy!

  // 1. Folders (two-pass parent linking with cycle detection so out-of-order
  //    parent/child batches never violate FOREIGN KEY constraints).
  if (delta.contains("folders") && delta["folders"].is_array()) {
    Statement sel(db, "SELECT hlc FROM folders WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO folders(id, name, parent_id, created_at, updated_at, hlc, "
        "local_seq, deleted_at) VALUES(?, ?, NULL, ?, ?, ?, 0, ?) "
        "ON CONFLICT(id) DO UPDATE SET name=excluded.name, "
        "parent_id=NULL, updated_at=excluded.updated_at, "
        "hlc=excluded.hlc, local_seq=0, deleted_at=excluded.deleted_at;");
    struct PendingFolderParent {
      std::string id;
      std::optional<std::string> parent_id;
    };
    std::vector<PendingFolderParent> pending_folder_parents;
    for (const auto& f : delta["folders"]) {
      const std::string id = f.at("id").get<std::string>();
      const std::string rhlc = f.at("hlc").get<std::string>();
      sel.reset();
      sel.bind_text_static(1, id);
      if (sel.step_row() && sel.column_text(0) >= rhlc) {
        ++stats.skipped_stale;
        continue;
      }
      ups.reset();
      ups.bind_text_static(1, id);
      ups.bind_text(2, f.value("name", ""));
      ups.bind_int64(3, f.value("createdAt", int64_t{0}));
      ups.bind_int64(4, f.value("updatedAt", int64_t{0}));
      ups.bind_text_static(5, rhlc);
      if (f.contains("deletedAt") && f["deletedAt"].is_number_integer())
        ups.bind_int64(6, f["deletedAt"].get<int64_t>());
      else
        ups.bind_null(6);
      ups.step_done();
      std::optional<std::string> pid;
      if (f.contains("parentId") && f["parentId"].is_string()) {
        const std::string s = f["parentId"].get<std::string>();
        if (!s.empty()) pid = s;
      }
      pending_folder_parents.push_back(PendingFolderParent{id, std::move(pid)});
      ++stats.applied_rows;
    }
    Statement chk_parent(db, "SELECT 1 FROM folders WHERE id = ? LIMIT 1;");
    Statement walk_parent(
        db, "SELECT parent_id FROM folders WHERE id = ? LIMIT 1;");
    Statement upd_parent(db, "UPDATE folders SET parent_id = ? WHERE id = ?;");
    for (const auto& pf : pending_folder_parents) {
      if (!pf.parent_id || *pf.parent_id == pf.id) continue;
      chk_parent.reset();
      chk_parent.bind_text_static(1, *pf.parent_id);
      if (!chk_parent.step_row()) continue;
      bool creates_cycle = false;
      bool reached_root = false;
      std::string cur = *pf.parent_id;
      for (int steps = 0; steps < 256; ++steps) {
        if (cur == pf.id) {
          creates_cycle = true;
          break;
        }
        walk_parent.reset();
        walk_parent.bind_text_static(1, cur);
        if (!walk_parent.step_row() || walk_parent.is_null(0)) {
          reached_root = true;
          break;
        }
        cur = walk_parent.column_text(0);
      }
      if (creates_cycle || !reached_root) continue;
      upd_parent.reset();
      upd_parent.bind_text_static(1, *pf.parent_id);
      upd_parent.bind_text_static(2, pf.id);
      upd_parent.step_done();
    }
  }

  // 2. Documents
  if (delta.contains("documents") && delta["documents"].is_array()) {
    Statement folder_chk(db, "SELECT 1 FROM folders WHERE id = ? LIMIT 1;");
    Statement sel(db, "SELECT hlc FROM documents WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO documents(id, title, kind, folder_id, favorite, "
        "trashed_at, last_opened_at, created_at, updated_at, paper_json, "
        "brushes_json, cover_json, book_format, source_blob, source_name, "
        "author, original_title, encrypted, page_count, outline_json, "
        "page_labels_json, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, "
        "?, ?, 0, ?) "
        "ON CONFLICT(id) DO UPDATE SET title=excluded.title, "
        "kind=excluded.kind, folder_id=excluded.folder_id, "
        "favorite=excluded.favorite, trashed_at=excluded.trashed_at, "
        "updated_at=excluded.updated_at, paper_json=excluded.paper_json, "
        "brushes_json=excluded.brushes_json, cover_json=excluded.cover_json, "
        "book_format=excluded.book_format, source_blob=excluded.source_blob, "
        "source_name=excluded.source_name, author=excluded.author, "
        "original_title=excluded.original_title, encrypted=excluded.encrypted, "
        "page_count=excluded.page_count, outline_json=excluded.outline_json, "
        "page_labels_json=excluded.page_labels_json, hlc=excluded.hlc, "
        "local_seq=0, deleted_at=excluded.deleted_at;");
    for (const auto& d : delta["documents"]) {
      const std::string id = d.at("id").get<std::string>();
      const std::string rhlc = d.at("hlc").get<std::string>();
      sel.reset();
      sel.bind_text_static(1, id);
      if (sel.step_row() && sel.column_text(0) >= rhlc) {
        ++stats.skipped_stale;
        continue;
      }
      ups.reset();
      ups.bind_text_static(1, id);
      ups.bind_text(2, d.value("title", "Untitled"));
      ups.bind_text(3, d.value("kind", "paged"));
      if (d.contains("folderId") && d["folderId"].is_string()) {
        const std::string folder_id = d["folderId"].get<std::string>();
        folder_chk.reset();
        folder_chk.bind_text_static(1, folder_id);
        if (folder_chk.step_row())
          ups.bind_text(4, folder_id);
        else
          ups.bind_null(4);
      } else {
        ups.bind_null(4);
      }
      ups.bind_int(5, d.value("favorite", 0));
      if (d.contains("trashedAt") && d["trashedAt"].is_number_integer())
        ups.bind_int64(6, d["trashedAt"].get<int64_t>());
      else
        ups.bind_null(6);
      ups.bind_int64(7, d.value("createdAt", int64_t{0}));
      ups.bind_int64(8, d.value("updatedAt", int64_t{0}));
      ups.bind_text(9, d.value("paperJson", "{}"));
      ups.bind_text(10, d.value("brushesJson", "{}"));
      if (d.contains("coverJson") && d["coverJson"].is_string())
        ups.bind_text(11, d["coverJson"].get<std::string>());
      else
        ups.bind_null(11);
      if (d.contains("bookFormat") && d["bookFormat"].is_string())
        ups.bind_text(12, d["bookFormat"].get<std::string>());
      else
        ups.bind_null(12);
      if (d.contains("sourceBlob") && d["sourceBlob"].is_string()) {
        const std::string source_blob = d["sourceBlob"].get<std::string>();
        if (!Sha256::is_valid_hex(source_blob)) {
          throw CoreError("bad_request", "Invalid document sourceBlob hash");
        }
        const std::string fmt = d.value("bookFormat", "");
        const std::string blob_kind = fmt == "epub"   ? "book_epub"
                                      : fmt == "pdf"  ? "book_pdf"
                                                      : "attachment";
        ensure_remote_blob_placeholder(db, source_blob, blob_kind);
        ups.bind_text(13, source_blob);
      } else {
        ups.bind_null(13);
      }
      if (d.contains("sourceName") && d["sourceName"].is_string())
        ups.bind_text(14, d["sourceName"].get<std::string>());
      else
        ups.bind_null(14);
      ups.bind_text(15, d.value("author", ""));
      ups.bind_text(16, d.value("originalTitle", ""));
      ups.bind_int(17, d.value("encrypted", 0));
      ups.bind_int(18, d.value("pageCount", 0));
      if (d.contains("outlineJson") && d["outlineJson"].is_string())
        ups.bind_text(19, d["outlineJson"].get<std::string>());
      else
        ups.bind_null(19);
      if (d.contains("pageLabelsJson") && d["pageLabelsJson"].is_string())
        ups.bind_text(20, d["pageLabelsJson"].get<std::string>());
      else
        ups.bind_null(20);
      ups.bind_text_static(21, rhlc);
      if (d.contains("deletedAt") && d["deletedAt"].is_number_integer())
        ups.bind_int64(22, d["deletedAt"].get<int64_t>());
      else
        ups.bind_null(22);
      ups.step_done();
      ++stats.applied_rows;
    }
  }

  // 3. Pages (HLC LWW resolution)
  std::unordered_set<std::string> docs_to_renumber_pages;
  if (delta.contains("pages") && delta["pages"].is_array()) {
    Statement doc_chk(db, "SELECT 1 FROM documents WHERE id = ? LIMIT 1;");
    Statement sel(db, "SELECT hlc, document_id FROM pages WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO pages(id, document_id, sort_key, page_index, width, "
        "height, background, is_note_page, source_index, margin_json, "
        "title, updated_at, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?) "
        "ON CONFLICT(id) DO UPDATE SET document_id=excluded.document_id, "
        "sort_key=excluded.sort_key, page_index=excluded.page_index, "
        "width=excluded.width, height=excluded.height, "
        "background=excluded.background, is_note_page=excluded.is_note_page, "
        "source_index=excluded.source_index, margin_json=excluded.margin_json, "
        "title=excluded.title, updated_at=excluded.updated_at, "
        "hlc=excluded.hlc, local_seq=0, deleted_at=excluded.deleted_at;");
    for (const auto& p : delta["pages"]) {
      const std::string id = p.at("id").get<std::string>();
      const std::string doc_id = p.at("documentId").get<std::string>();
      const std::string rhlc = p.at("hlc").get<std::string>();

      doc_chk.reset();
      doc_chk.bind_text_static(1, doc_id);
      if (!doc_chk.step_row()) {
        ++stats.skipped_stale;
        continue;
      }

      sel.reset();
      sel.bind_text_static(1, id);
      if (sel.step_row() &&
          (sel.column_text(0) >= rhlc || sel.column_text(1) != doc_id)) {
        ++stats.skipped_stale;
        continue;
      }

      ups.reset();
      ups.bind_text_static(1, id);
      ups.bind_text_static(2, doc_id);
      ups.bind_text(3, p.value("sortKey", "a00000"));
      ups.bind_int(4, p.value("pageIndex", 0));
      ups.bind_double(5, p.value("width", 595.276));
      ups.bind_double(6, p.value("height", 841.89));
      ups.bind_text(7, p.value("background", "blank"));
      ups.bind_int(8, p.value("isNotePage", 0));
      if (p.contains("sourceIndex") && p["sourceIndex"].is_number_integer())
        ups.bind_int(9, p["sourceIndex"].get<int>());
      else
        ups.bind_null(9);
      ups.bind_text(10, p.value("marginJson", "{}"));
      ups.bind_text(11, p.value("title", ""));
      ups.bind_int64(12, p.value("updatedAt", int64_t{0}));
      ups.bind_text_static(13, rhlc);
      if (p.contains("deletedAt") && p["deletedAt"].is_number_integer())
        ups.bind_int64(14, p["deletedAt"].get<int64_t>());
      else
        ups.bind_null(14);
      ups.step_done();
      docs_to_renumber_pages.insert(doc_id);
      ++stats.applied_rows;
    }
  }

  // 3b. Reading progress
  if (delta.contains("readingProgress") &&
      delta["readingProgress"].is_array()) {
    Statement doc_chk(db, "SELECT 1 FROM documents WHERE id = ? LIMIT 1;");
    Statement sel(
        db, "SELECT hlc FROM reading_progress WHERE document_id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO reading_progress(document_id, page_index, anchor_json, "
        "scroll_offset, zoom, updated_at, hlc, local_seq) "
        "VALUES(?, ?, ?, ?, ?, ?, ?, 0) "
        "ON CONFLICT(document_id) DO UPDATE SET "
        "page_index=excluded.page_index, anchor_json=excluded.anchor_json, "
        "scroll_offset=excluded.scroll_offset, zoom=excluded.zoom, "
        "updated_at=excluded.updated_at, hlc=excluded.hlc, local_seq=0;");
    for (const auto& rp : delta["readingProgress"]) {
      const std::string doc_id = rp.at("documentId").get<std::string>();
      const std::string rhlc = rp.at("hlc").get<std::string>();
      doc_chk.reset();
      doc_chk.bind_text_static(1, doc_id);
      if (!doc_chk.step_row()) {
        ++stats.skipped_stale;
        continue;
      }
      sel.reset();
      sel.bind_text_static(1, doc_id);
      if (sel.step_row() && sel.column_text(0) >= rhlc) {
        ++stats.skipped_stale;
        continue;
      }
      ups.reset();
      ups.bind_text_static(1, doc_id);
      ups.bind_int(2, rp.value("pageIndex", 0));
      if (rp.contains("anchorJson") && rp["anchorJson"].is_string())
        ups.bind_text(3, rp["anchorJson"].get<std::string>());
      else
        ups.bind_null(3);
      ups.bind_double(4, rp.value("scrollOffset", 0.0));
      ups.bind_double(5, rp.value("zoom", 1.0));
      ups.bind_int64(6, rp.value("updatedAt", int64_t{0}));
      ups.bind_text_static(7, rhlc);
      ups.step_done();
      ++stats.applied_rows;
    }
  }

  // 3c. Bookmarks
  if (delta.contains("bookmarks") && delta["bookmarks"].is_array()) {
    Statement doc_chk(db, "SELECT 1 FROM documents WHERE id = ? LIMIT 1;");
    Statement page_chk(
        db, "SELECT 1 FROM pages WHERE id = ? AND document_id = ? LIMIT 1;");
    Statement sel(
        db, "SELECT hlc, document_id FROM bookmarks WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO bookmarks(id, document_id, page_id, anchor_json, label, "
        "created_at, updated_at, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, ?, ?, ?, ?, ?, ?, 0, ?) "
        "ON CONFLICT(id) DO UPDATE SET document_id=excluded.document_id, "
        "page_id=excluded.page_id, anchor_json=excluded.anchor_json, "
        "label=excluded.label, created_at=excluded.created_at, "
        "updated_at=excluded.updated_at, hlc=excluded.hlc, local_seq=0, "
        "deleted_at=excluded.deleted_at;");
    for (const auto& b : delta["bookmarks"]) {
      const std::string id = b.at("id").get<std::string>();
      const std::string doc_id = b.at("documentId").get<std::string>();
      const std::string rhlc = b.at("hlc").get<std::string>();
      doc_chk.reset();
      doc_chk.bind_text_static(1, doc_id);
      if (!doc_chk.step_row()) {
        ++stats.skipped_stale;
        continue;
      }
      sel.reset();
      sel.bind_text_static(1, id);
      if (sel.step_row() &&
          (sel.column_text(0) >= rhlc || sel.column_text(1) != doc_id)) {
        ++stats.skipped_stale;
        continue;
      }
      std::optional<std::string> page_id;
      if (b.contains("pageId") && b["pageId"].is_string()) {
        const std::string pid = b["pageId"].get<std::string>();
        page_chk.reset();
        page_chk.bind_text_static(1, pid);
        page_chk.bind_text_static(2, doc_id);
        if (page_chk.step_row()) page_id = pid;
      }
      const bool has_anchor =
          b.contains("anchorJson") && b["anchorJson"].is_string();
      if (!page_id && !has_anchor) {
        ++stats.skipped_stale;
        continue;
      }
      ups.reset();
      ups.bind_text_static(1, id);
      ups.bind_text_static(2, doc_id);
      ups.bind_text_optional(3, page_id);
      if (has_anchor)
        ups.bind_text(4, b["anchorJson"].get<std::string>());
      else
        ups.bind_null(4);
      ups.bind_text(5, b.value("label", ""));
      ups.bind_int64(6, b.value("createdAt", int64_t{0}));
      ups.bind_int64(7, b.value("updatedAt", int64_t{0}));
      ups.bind_text_static(8, rhlc);
      if (b.contains("deletedAt") && b["deletedAt"].is_number_integer())
        ups.bind_int64(9, b["deletedAt"].get<int64_t>());
      else
        ups.bind_null(9);
      ups.step_done();
      ++stats.applied_rows;
    }
  }

  // 3d. EPUB annotations
  if (delta.contains("epubAnnotations") &&
      delta["epubAnnotations"].is_array()) {
    Statement doc_chk(db, "SELECT 1 FROM documents WHERE id = ? LIMIT 1;");
    Statement sel(
        db,
        "SELECT hlc, document_id FROM epub_annotations WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO epub_annotations(id, document_id, chapter_index, "
        "start_offset, end_offset, quote_prefix, quote_exact, quote_suffix, "
        "color, style, note_markdown, created_at, updated_at, hlc, local_seq, "
        "deleted_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?) "
        "ON CONFLICT(id) DO UPDATE SET document_id=excluded.document_id, "
        "chapter_index=excluded.chapter_index, start_offset=excluded.start_offset, "
        "end_offset=excluded.end_offset, quote_prefix=excluded.quote_prefix, "
        "quote_exact=excluded.quote_exact, quote_suffix=excluded.quote_suffix, "
        "color=excluded.color, style=excluded.style, "
        "note_markdown=excluded.note_markdown, created_at=excluded.created_at, "
        "updated_at=excluded.updated_at, hlc=excluded.hlc, local_seq=0, "
        "deleted_at=excluded.deleted_at;");
    for (const auto& a : delta["epubAnnotations"]) {
      const std::string id = a.at("id").get<std::string>();
      const std::string doc_id = a.at("documentId").get<std::string>();
      const std::string rhlc = a.at("hlc").get<std::string>();
      doc_chk.reset();
      doc_chk.bind_text_static(1, doc_id);
      if (!doc_chk.step_row()) {
        ++stats.skipped_stale;
        continue;
      }
      sel.reset();
      sel.bind_text_static(1, id);
      if (sel.step_row() &&
          (sel.column_text(0) >= rhlc || sel.column_text(1) != doc_id)) {
        ++stats.skipped_stale;
        continue;
      }
      const std::string style = a.value("style", "highlight") == "underline"
                                    ? "underline"
                                    : "highlight";
      ups.reset();
      ups.bind_text_static(1, id);
      ups.bind_text_static(2, doc_id);
      ups.bind_int(3, a.value("chapterIndex", 0));
      ups.bind_int(4, a.value("startOffset", 0));
      ups.bind_int(5, a.value("endOffset", 0));
      ups.bind_text(6, a.value("quotePrefix", ""));
      ups.bind_text(7, a.value("quoteExact", ""));
      ups.bind_text(8, a.value("quoteSuffix", ""));
      ups.bind_int64(9, a.value("color", int64_t{0}));
      ups.bind_text_static(10, style);
      ups.bind_text(11, a.value("noteMarkdown", ""));
      ups.bind_int64(12, a.value("createdAt", int64_t{0}));
      ups.bind_int64(13, a.value("updatedAt", int64_t{0}));
      ups.bind_text_static(14, rhlc);
      if (a.contains("deletedAt") && a["deletedAt"].is_number_integer())
        ups.bind_int64(15, a["deletedAt"].get<int64_t>());
      else
        ups.bind_null(15);
      ups.step_done();
      ++stats.applied_rows;
    }
  }

  // 4. Layers
  std::unordered_set<std::string> pages_to_renumber_layers;
  if (delta.contains("layers") && delta["layers"].is_array()) {
    Statement page_owner(
        db, "SELECT document_id FROM pages WHERE id = ? LIMIT 1;");
    Statement sel(
        db, "SELECT hlc, page_id, document_id FROM layers WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO layers(id, page_id, document_id, sort_key, layer_index, "
        "name, visible, locked, opacity, updated_at, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?) "
        "ON CONFLICT(id) DO UPDATE SET page_id=excluded.page_id, "
        "document_id=excluded.document_id, sort_key=excluded.sort_key, "
        "layer_index=excluded.layer_index, name=excluded.name, "
        "visible=excluded.visible, locked=excluded.locked, "
        "opacity=excluded.opacity, updated_at=excluded.updated_at, "
        "hlc=excluded.hlc, local_seq=0, deleted_at=excluded.deleted_at;");
    for (const auto& l : delta["layers"]) {
      const std::string id = l.at("id").get<std::string>();
      const std::string rhlc = l.at("hlc").get<std::string>();
      const std::string page_id = l.at("pageId").get<std::string>();
      const std::string doc_id = l.at("documentId").get<std::string>();
      page_owner.reset();
      page_owner.bind_text_static(1, page_id);
      if (!page_owner.step_row() ||
          page_owner.column_text(0) != doc_id) {
        ++stats.skipped_stale;
        continue;
      }
      sel.reset();
      sel.bind_text_static(1, id);
      if (sel.step_row() &&
          (sel.column_text(0) >= rhlc || sel.column_text(1) != page_id ||
           sel.column_text(2) != doc_id)) {
        ++stats.skipped_stale;
        continue;
      }
      ups.reset();
      ups.bind_text_static(1, id);
      ups.bind_text_static(2, page_id);
      ups.bind_text_static(3, doc_id);
      ups.bind_text(4, l.value("sortKey", "a00000"));
      ups.bind_int(5, l.value("layerIndex", 0));
      ups.bind_text(6, l.value("name", ""));
      ups.bind_int(7, l.value("visible", 1));
      ups.bind_int(8, l.value("locked", 0));
      ups.bind_double(9, l.value("opacity", 1.0));
      ups.bind_int64(10, l.value("updatedAt", int64_t{0}));
      ups.bind_text_static(11, rhlc);
      if (l.contains("deletedAt") && l["deletedAt"].is_number_integer())
        ups.bind_int64(12, l["deletedAt"].get<int64_t>());
      else
        ups.bind_null(12);
      ups.step_done();
      pages_to_renumber_layers.insert(page_id);
      ++stats.applied_rows;
    }
  }

  // 5. Elements (different UUIDv7 strokes merge conflict-free as a union;
  //    order materialized deterministically from Fractional `sort_key`!)
  std::unordered_set<std::string> layers_to_renumber;
  if (delta.contains("elements") && delta["elements"].is_array()) {
    Statement layer_owner(
        db, "SELECT document_id, page_id FROM layers WHERE id = ? LIMIT 1;");
    Statement sel(
        db,
        "SELECT hlc, document_id, layer_id FROM elements WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO elements(id, layer_id, page_id, document_id, sort_key, "
        "element_index, kind, data_json, points_blob, blob_sha256, plain_text, "
        "updated_at, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?) "
        "ON CONFLICT(id) DO UPDATE SET layer_id=excluded.layer_id, "
        "page_id=excluded.page_id, document_id=excluded.document_id, "
        "sort_key=excluded.sort_key, element_index=excluded.element_index, "
        "kind=excluded.kind, data_json=excluded.data_json, "
        "points_blob=excluded.points_blob, blob_sha256=excluded.blob_sha256, "
        "plain_text=excluded.plain_text, updated_at=excluded.updated_at, "
        "hlc=excluded.hlc, local_seq=0, deleted_at=excluded.deleted_at;");
    for (const auto& e : delta["elements"]) {
      const std::string id = e.at("id").get<std::string>();
      const std::string lid = e.at("layerId").get<std::string>();
      const std::string page_id = e.at("pageId").get<std::string>();
      const std::string doc_id = e.at("documentId").get<std::string>();
      const std::string elem_kind = e.value("kind", "stroke");
      const std::string rhlc = e.at("hlc").get<std::string>();
      layer_owner.reset();
      layer_owner.bind_text_static(1, lid);
      if (!layer_owner.step_row() ||
          layer_owner.column_text(0) != doc_id ||
          layer_owner.column_text(1) != page_id) {
        ++stats.skipped_stale;
        continue;
      }
      sel.reset();
      sel.bind_text_static(1, id);
      std::string old_layer_id;
      if (sel.step_row()) {
        if (sel.column_text(0) >= rhlc || sel.column_text(1) != doc_id) {
          ++stats.skipped_stale;
          continue;
        }
        old_layer_id = sel.column_text(2);
      }
      std::optional<std::string> elem_blob_sha;
      if (e.contains("blobSha256") && e["blobSha256"].is_string()) {
        const std::string sha = e["blobSha256"].get<std::string>();
        if (!Sha256::is_valid_hex(sha)) {
          throw CoreError("bad_request", "Invalid element blobSha256 hash");
        }
        ensure_remote_blob_placeholder(
            db, sha, elem_kind == "image" ? "image" : "attachment");
        elem_blob_sha = sha;
      }
      std::vector<uint8_t> pts_blob;
      bool has_pb = false;
      if (e.contains("pointsBlobHex") && e["pointsBlobHex"].is_string()) {
        pts_blob = hex_decode(e["pointsBlobHex"].get_ref<const std::string&>());
        has_pb = true;
      }
      ups.reset();
      ups.bind_text_static(1, id);
      ups.bind_text_static(2, lid);
      ups.bind_text_static(3, page_id);
      ups.bind_text(4, e.at("documentId").get<std::string>());
      ups.bind_text(5, e.value("sortKey", "a00000"));
      ups.bind_int(6, e.value("elementIndex", 0));
      ups.bind_text(7, e.value("kind", "stroke"));
      ups.bind_text(8, e.value("dataJson", "{}"));
      if (has_pb) ups.bind_blob_static(9, pts_blob.data(), pts_blob.size());
      else ups.bind_null(9);
      if (elem_blob_sha)
        ups.bind_text(10, *elem_blob_sha);
      else
        ups.bind_null(10);
      ups.bind_text(11, e.value("plainText", ""));
      ups.bind_int64(12, e.value("updatedAt", int64_t{0}));
      ups.bind_text_static(13, rhlc);
      if (e.contains("deletedAt") && e["deletedAt"].is_number_integer())
        ups.bind_int64(14, e["deletedAt"].get<int64_t>());
      else
        ups.bind_null(14);
      ups.step_done();
      if (!old_layer_id.empty() && old_layer_id != lid) {
        layers_to_renumber.insert(old_layer_id);
      }
      layers_to_renumber.insert(lid);
      ++stats.applied_rows;
    }
  }

  // 6. Memos (with automatic Conflict Copy on concurrent offline edits!)
  if (delta.contains("memos") && delta["memos"].is_array()) {
    const bool has_attachment_delta =
        delta.contains("memoAttachments") &&
        delta["memoAttachments"].is_array();
    std::unordered_map<std::string, std::vector<MemoAttachmentRow>>
        remote_attachments;
    if (has_attachment_delta) {
      for (const auto& a : delta["memoAttachments"]) {
        if (!a.is_object()) {
          throw CoreError("bad_request",
                          "Memo attachment in sync delta must be an object");
        }
        const std::string memo_id = a.value("memoId", "");
        const std::string slot = a.value("slot", "");
        const std::string sha = a.value("blobSha256", "");
        if (memo_id.empty() || (slot != "basic" && slot != "detail") ||
            !is_lower_hex_sha256(sha)) {
          throw CoreError("bad_request",
                          "Invalid memo attachment in sync delta");
        }
        remote_attachments[memo_id].push_back(MemoAttachmentRow{
            slot,
            a.value("sortOrder", int64_t{0}),
            sha,
            a.value("name", "attachment"),
            a.value("mime", "application/octet-stream"),
            std::max<int64_t>(0, a.value("size", int64_t{0})),
            json_flag_value(a, "isImage"),
        });
      }
    }

    Statement doc_chk(db, "SELECT 1 FROM documents WHERE id = ? LIMIT 1;");
    Statement sel(
        db,
        "SELECT hlc, local_seq, basic_markdown, detail_markdown, deleted_at "
        "FROM memos WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO memos(id, basic_markdown, detail_markdown, source_doc_id, "
        "source_ref_json, pinned, created_at, updated_at, hlc, local_seq, "
        "deleted_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?) "
        "ON CONFLICT(id) DO UPDATE SET basic_markdown=excluded.basic_markdown, "
        "detail_markdown=excluded.detail_markdown, "
        "source_doc_id=excluded.source_doc_id, "
        "source_ref_json=excluded.source_ref_json, pinned=excluded.pinned, "
        "created_at=excluded.created_at, updated_at=excluded.updated_at, "
        "hlc=excluded.hlc, local_seq=0, deleted_at=excluded.deleted_at;");
    for (const auto& m : delta["memos"]) {
      const std::string id = m.at("id").get<std::string>();
      const std::string rhlc = m.at("hlc").get<std::string>();
      const std::string rbasic = m.value("basicMarkdown", "");
      const std::string rdetail = m.value("detailMarkdown", "");
      const bool remote_deleted =
          m.contains("deletedAt") && m["deletedAt"].is_number_integer();

      const auto remote_it = remote_attachments.find(id);
      const std::vector<MemoAttachmentRow> remote_rows =
          remote_it == remote_attachments.end()
              ? std::vector<MemoAttachmentRow>{}
              : remote_it->second;
      sel.reset();
      sel.bind_text_static(1, id);
      std::string loser_basic;
      std::string loser_detail;
      bool has_conflict = false;
      bool remote_wins = true;
      bool local_deleted = false;
      if (sel.step_row()) {
        const std::string lhlc = sel.column_text(0);
        const int64_t lseq = sel.column_int64(1);
        const std::string lbasic = sel.column_text(2);
        const std::string ldetail = sel.column_text(3);
        local_deleted = !sel.is_null(4);
        const bool local_dirty = (lseq > last_synced_local_seq);
        bool attachment_changed = false;
        if (local_dirty && has_attachment_delta && !local_deleted &&
            !remote_deleted) {
          auto normalize_rows = [](std::vector<MemoAttachmentRow> rows) {
            std::sort(rows.begin(), rows.end(),
                      [](const MemoAttachmentRow& a,
                         const MemoAttachmentRow& b) {
                        if (a.slot != b.slot) return a.slot < b.slot;
                        if (a.sort_order != b.sort_order) {
                          return a.sort_order < b.sort_order;
                        }
                        if (a.sha256 != b.sha256) return a.sha256 < b.sha256;
                        if (a.name != b.name) return a.name < b.name;
                        if (a.mime != b.mime) return a.mime < b.mime;
                        if (a.size != b.size) return a.size < b.size;
                        return a.is_image < b.is_image;
                      });
            return rows;
          };
          const auto local_attachments =
              normalize_rows(load_memo_attachments_tx(db, id));
          const auto remote_sorted = normalize_rows(remote_rows);
          attachment_changed =
              local_attachments.size() != remote_sorted.size();
          if (!attachment_changed) {
            for (size_t i = 0; i < local_attachments.size(); ++i) {
              const auto& a = local_attachments[i];
              const auto& b = remote_sorted[i];
              if (a.slot != b.slot || a.sort_order != b.sort_order ||
                  a.sha256 != b.sha256 || a.name != b.name ||
                  a.mime != b.mime || a.size != b.size ||
                  a.is_image != b.is_image) {
                attachment_changed = true;
                break;
              }
            }
          }
        }
        const bool content_or_attach_diff =
            lbasic != rbasic || ldetail != rdetail || attachment_changed;
        if (local_dirty && content_or_attach_diff) {
          if (rhlc > lhlc) {
            remote_wins = true;
            if (!local_deleted) {
              has_conflict = true;
              loser_basic = lbasic;
              loser_detail = ldetail;
            }
          } else {
            remote_wins = false;
            if (!remote_deleted) {
              has_conflict = true;
              loser_basic = rbasic;
              loser_detail = rdetail;
            }
          }
        } else if (lhlc >= rhlc) {
          ++stats.skipped_stale;
          continue;
        }
      }

      if (!remote_deleted && (remote_wins || has_conflict)) {
        ensure_remote_blobs_in_outline(db, rbasic, std::nullopt);
        ensure_remote_blobs_in_outline(db, rdetail, std::nullopt);
        for (const auto& a : remote_rows) {
          ensure_remote_blob_placeholder(
              db, a.sha256, a.is_image ? "image" : "attachment", a.mime, a.size);
        }
      }

      std::vector<MemoAttachmentRow> local_loser_attachments;
      if (has_conflict && remote_wins && has_attachment_delta) {
        local_loser_attachments = load_memo_attachments_tx(db, id);
      }

      if (remote_wins) {
        ups.reset();
        ups.bind_text_static(1, id);
        ups.bind_text_static(2, rbasic);
        ups.bind_text_static(3, rdetail);
        if (m.contains("sourceDocId") && m["sourceDocId"].is_string()) {
          const std::string sdoc = m["sourceDocId"].get<std::string>();
          doc_chk.reset();
          doc_chk.bind_text_static(1, sdoc);
          if (doc_chk.step_row())
            ups.bind_text(4, sdoc);
          else
            ups.bind_null(4);
        } else {
          ups.bind_null(4);
        }
        if (m.contains("sourceRefJson") && m["sourceRefJson"].is_string())
          ups.bind_text(5, m["sourceRefJson"].get<std::string>());
        else
          ups.bind_null(5);
        ups.bind_int(6, m.value("pinned", 0));
        ups.bind_int64(7, m.value("createdAt", int64_t{0}));
        ups.bind_int64(8, m.value("updatedAt", int64_t{0}));
        ups.bind_text_static(9, rhlc);
        if (remote_deleted)
          ups.bind_int64(10, m["deletedAt"].get<int64_t>());
        else
          ups.bind_null(10);
        ups.step_done();
        if (remote_deleted) {
          replace_memo_attachments_tx(db, id, {});
          Statement del_tags(db, "DELETE FROM memo_tags WHERE memo_id = ?;");
          del_tags.bind_text_static(1, id);
          del_tags.step_done();
        } else {
          if (has_attachment_delta) {
            replace_memo_attachments_tx(db, id, remote_rows);
          }
          sync_memo_tags_for_memo(db, id, rbasic, rdetail);
        }
        ++stats.applied_rows;
      }

      if (has_conflict) {
        const std::string cid = new_uuidv7();
        const int64_t now = now_ms();
        const SyncStamp cstamp = next_sync_stamp(db, next_sync, now);
        Statement cins(
            db,
            "INSERT INTO memos(id, basic_markdown, detail_markdown, "
            "source_doc_id, source_ref_json, pinned, created_at, updated_at, "
            "hlc, local_seq, deleted_at) "
            "VALUES(?, ?, ?, NULL, NULL, 0, ?, ?, ?, ?, NULL);");
        cins.bind_text_static(1, cid);
        cins.bind_text(2, "[Conflict Copy] " + loser_basic);
        cins.bind_text_static(3, loser_detail);
        cins.bind_int64(4, now);
        cins.bind_int64(5, now);
        cins.bind_text_static(6, cstamp.hlc);
        cins.bind_int64(7, cstamp.local_seq);
        cins.step_done();
        if (has_attachment_delta) {
          replace_memo_attachments_tx(
              db, cid,
              remote_wins ? local_loser_attachments : remote_rows);
        }
        sync_memo_tags_for_memo(db, cid, "[Conflict Copy] " + loser_basic,
                                loser_detail);
        ++stats.conflict_copies;
      }
    }
  }

  // 7. Todo lists
  if (delta.contains("todoLists") && delta["todoLists"].is_array()) {
    Statement sel(db, "SELECT hlc FROM todo_lists WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO todo_lists(id, name, color, icon, sort_key, sort_order, "
        "created_at, updated_at, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?) "
        "ON CONFLICT(id) DO UPDATE SET name=excluded.name, "
        "color=excluded.color, icon=excluded.icon, sort_key=excluded.sort_key, "
        "sort_order=excluded.sort_order, created_at=excluded.created_at, "
        "updated_at=excluded.updated_at, hlc=excluded.hlc, local_seq=0, "
        "deleted_at=excluded.deleted_at;");
    for (const auto& l : delta["todoLists"]) {
      const std::string id = l.at("id").get<std::string>();
      const std::string rhlc = l.at("hlc").get<std::string>();
      sel.reset();
      sel.bind_text_static(1, id);
      if (sel.step_row() && sel.column_text(0) >= rhlc) {
        ++stats.skipped_stale;
        continue;
      }
      ups.reset();
      ups.bind_text_static(1, id);
      ups.bind_text(2, l.value("name", ""));
      if (l.contains("color") && l["color"].is_number_integer())
        ups.bind_int64(3, l["color"].get<int64_t>());
      else
        ups.bind_null(3);
      if (l.contains("icon") && l["icon"].is_string())
        ups.bind_text(4, l["icon"].get<std::string>());
      else
        ups.bind_null(4);
      ups.bind_text(5, l.value("sortKey", "a00000"));
      ups.bind_int64(6, l.value("sortOrder", int64_t{0}));
      ups.bind_int64(7, l.value("createdAt", int64_t{0}));
      ups.bind_int64(8, l.value("updatedAt", int64_t{0}));
      ups.bind_text_static(9, rhlc);
      if (l.contains("deletedAt") && l["deletedAt"].is_number_integer())
        ups.bind_int64(10, l["deletedAt"].get<int64_t>());
      else
        ups.bind_null(10);
      ups.step_done();
      ++stats.applied_rows;
    }
  }

  // 7b. Todo items
  if (delta.contains("todoItems") && delta["todoItems"].is_array()) {
    Statement sel(db, "SELECT hlc FROM todo_items WHERE id = ? LIMIT 1;");
    Statement list_chk(
        db, "SELECT 1 FROM todo_lists WHERE id = ? LIMIT 1;");
    Statement doc_chk(
        db, "SELECT 1 FROM documents WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO todo_items(id, list_id, title, completed, completed_at, "
        "important, my_day_date, due_date, note, steps_json, source_doc_id, "
        "source_ref_json, recurrence_json, sort_key, sort_order, created_at, "
        "updated_at, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?) "
        "ON CONFLICT(id) DO UPDATE SET list_id=excluded.list_id, "
        "title=excluded.title, completed=excluded.completed, "
        "completed_at=excluded.completed_at, important=excluded.important, "
        "my_day_date=excluded.my_day_date, due_date=excluded.due_date, "
        "note=excluded.note, steps_json=excluded.steps_json, "
        "source_doc_id=excluded.source_doc_id, "
        "source_ref_json=excluded.source_ref_json, "
        "recurrence_json=excluded.recurrence_json, "
        "sort_key=excluded.sort_key, sort_order=excluded.sort_order, "
        "created_at=excluded.created_at, updated_at=excluded.updated_at, "
        "hlc=excluded.hlc, local_seq=0, deleted_at=excluded.deleted_at;");
    for (const auto& t : delta["todoItems"]) {
      const std::string id = t.at("id").get<std::string>();
      const std::string rhlc = t.at("hlc").get<std::string>();
      sel.reset();
      sel.bind_text_static(1, id);
      if (sel.step_row() && sel.column_text(0) >= rhlc) {
        ++stats.skipped_stale;
        continue;
      }
      ups.reset();
      ups.bind_text_static(1, id);
      if (t.contains("listId") && t["listId"].is_string()) {
        const std::string list_id = t["listId"].get<std::string>();
        list_chk.reset();
        list_chk.bind_text_static(1, list_id);
        if (list_chk.step_row())
          ups.bind_text(2, list_id);
        else
          ups.bind_null(2);
      } else {
        ups.bind_null(2);
      }
      ups.bind_text(3, t.value("title", ""));
      ups.bind_int(4, t.value("completed", 0));
      if (t.contains("completedAt") && t["completedAt"].is_number_integer())
        ups.bind_int64(5, t["completedAt"].get<int64_t>());
      else
        ups.bind_null(5);
      ups.bind_int(6, t.value("important", 0));
      if (t.contains("myDayDate") && t["myDayDate"].is_string())
        ups.bind_text(7, t["myDayDate"].get<std::string>());
      else
        ups.bind_null(7);
      if (t.contains("dueDate") && t["dueDate"].is_string())
        ups.bind_text(8, t["dueDate"].get<std::string>());
      else
        ups.bind_null(8);
      ups.bind_text(9, t.value("note", ""));
      ups.bind_text(10, t.value("stepsJson", "[]"));
      if (t.contains("sourceDocId") && t["sourceDocId"].is_string()) {
        const std::string sdoc = t["sourceDocId"].get<std::string>();
        doc_chk.reset();
        doc_chk.bind_text_static(1, sdoc);
        if (doc_chk.step_row())
          ups.bind_text(11, sdoc);
        else
          ups.bind_null(11);
      } else {
        ups.bind_null(11);
      }
      if (t.contains("sourceRefJson") && t["sourceRefJson"].is_string())
        ups.bind_text(12, t["sourceRefJson"].get<std::string>());
      else
        ups.bind_null(12);
      if (t.contains("recurrenceJson") && t["recurrenceJson"].is_string())
        ups.bind_text(13, t["recurrenceJson"].get<std::string>());
      else
        ups.bind_null(13);
      ups.bind_text(14, t.value("sortKey", "a00000"));
      ups.bind_int64(15, t.value("sortOrder", int64_t{0}));
      ups.bind_int64(16, t.value("createdAt", int64_t{0}));
      ups.bind_int64(17, t.value("updatedAt", int64_t{0}));
      ups.bind_text_static(18, rhlc);
      if (t.contains("deletedAt") && t["deletedAt"].is_number_integer())
        ups.bind_int64(19, t["deletedAt"].get<int64_t>());
      else
        ups.bind_null(19);
      ups.step_done();
      ++stats.applied_rows;
    }
  }

  // 8. Outline pages (two-pass parent linking + blob sync + Conflict Copy)
  if (table_exists(db, "outline_pages") &&
      delta.contains("outlinePages") && delta["outlinePages"].is_array()) {
    Statement doc_chk(db, "SELECT 1 FROM documents WHERE id = ? LIMIT 1;");
    Statement sel(
        db,
        "SELECT hlc, local_seq, title, content_markdown, document_id, icon, "
        "cover_json, pinned, is_template, archived_at, trashed_at, created_at, "
        "deleted_at "
        "FROM outline_pages WHERE id = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO outline_pages(id, document_id, parent_id, sort_key, title, "
        "icon, cover_json, content_markdown, pinned, is_template, archived_at, "
        "trashed_at, created_at, updated_at, hlc, local_seq, deleted_at, word_count, excerpt) "
        "VALUES(?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?) "
        "ON CONFLICT(id) DO UPDATE SET document_id=excluded.document_id, "
        "parent_id=NULL, sort_key=excluded.sort_key, title=excluded.title, "
        "icon=excluded.icon, cover_json=excluded.cover_json, "
        "content_markdown=excluded.content_markdown, pinned=excluded.pinned, "
        "is_template=excluded.is_template, archived_at=excluded.archived_at, "
        "trashed_at=excluded.trashed_at, created_at=excluded.created_at, "
        "updated_at=excluded.updated_at, hlc=excluded.hlc, local_seq=0, "
        "deleted_at=excluded.deleted_at, word_count=excluded.word_count, "
        "excerpt=excluded.excerpt;");
    struct PendingOutlineParent {
      std::string id;
      std::string doc_id;
      std::optional<std::string> parent_id;
    };
    std::vector<PendingOutlineParent> pending_parents;
    std::unordered_set<std::string> touched_outline_docs;
    for (const auto& op : delta["outlinePages"]) {
      const std::string id = op.at("id").get<std::string>();
      const std::string doc_id = op.at("documentId").get<std::string>();
      doc_chk.reset();
      doc_chk.bind_text_static(1, doc_id);
      if (!doc_chk.step_row()) {
        ++stats.skipped_stale;
        continue;
      }
      const std::string rhlc = op.at("hlc").get<std::string>();
      const std::string rtitle = op.value("title", "");
      const std::string rmd = op.value("contentMarkdown", "");
      const bool remote_deleted =
          op.contains("deletedAt") && op["deletedAt"].is_number_integer();
      const std::optional<std::string> rcov =
          (op.contains("coverJson") && op["coverJson"].is_string())
              ? std::optional<std::string>(op["coverJson"].get<std::string>())
              : std::nullopt;
      std::string rsk = op.value("sortKey", frac_index::initial());
      if (rsk.empty() || rsk == "0") rsk = frac_index::initial();
      const std::string ricon = op.value("icon", "");
      const bool rpinned = op.value("pinned", 0) != 0;
      const bool ris_tpl = op.value("isTemplate", 0) != 0;
      const std::optional<int64_t> rarchived =
          (op.contains("archivedAt") && op["archivedAt"].is_number_integer())
              ? std::optional<int64_t>(op["archivedAt"].get<int64_t>())
              : std::nullopt;
      const std::optional<int64_t> rtrashed =
          (op.contains("trashedAt") && op["trashedAt"].is_number_integer())
              ? std::optional<int64_t>(op["trashedAt"].get<int64_t>())
              : std::nullopt;
      const int64_t rcreated = op.value("createdAt", int64_t{0});

      sel.reset();
      sel.bind_text_static(1, id);
      std::string loser_title;
      std::string loser_md;
      std::string loser_icon;
      std::optional<std::string> loser_cover;
      bool loser_pinned = false;
      bool loser_is_tpl = false;
      std::optional<int64_t> loser_archived;
      std::optional<int64_t> loser_trashed;
      int64_t loser_created = 0;
      bool has_conflict = false;
      bool remote_wins = true;
      const bool exists = sel.step_row();
      if (exists && sel.column_text(4) != doc_id) {
        ++stats.skipped_stale;
        continue;
      }
      if (exists) {
        const std::string lhlc = sel.column_text(0);
        const int64_t lseq = sel.column_int64(1);
        const std::string ltitle = sel.column_text(2);
        const std::string lmd = sel.column_text(3);
        const std::string licon = sel.column_text(5);
        const std::optional<std::string> lcov =
            sel.is_null(6) ? std::nullopt
                           : std::optional<std::string>(sel.column_text(6));
        const bool lpinned = sel.column_int(7) != 0;
        const bool lis_tpl = sel.column_int(8) != 0;
        const std::optional<int64_t> larchived =
            sel.is_null(9) ? std::nullopt
                           : std::optional<int64_t>(sel.column_int64(9));
        const std::optional<int64_t> ltrashed =
            sel.is_null(10) ? std::nullopt
                            : std::optional<int64_t>(sel.column_int64(10));
        const int64_t lcreated = sel.column_int64(11);
        const bool local_deleted = !sel.is_null(12);
        const bool local_dirty = (lseq > last_synced_local_seq);
        const bool meta_diff = ltitle != rtitle || lmd != rmd ||
                               licon != ricon || lcov != rcov ||
                               lpinned != rpinned || lis_tpl != ris_tpl ||
                               larchived != rarchived ||
                               ltrashed != rtrashed;
        if (local_dirty && meta_diff) {
          if (rhlc > lhlc) {
            remote_wins = true;
            if (!local_deleted) {
              has_conflict = true;
              loser_title = ltitle;
              loser_md = lmd;
              loser_icon = licon;
              loser_cover = lcov;
              loser_pinned = lpinned;
              loser_is_tpl = lis_tpl;
              loser_archived = larchived;
              loser_trashed = ltrashed;
              loser_created = lcreated;
            }
          } else {
            remote_wins = false;
            if (!remote_deleted) {
              has_conflict = true;
              loser_title = rtitle;
              loser_md = rmd;
              loser_icon = ricon;
              loser_cover = rcov;
              loser_pinned = rpinned;
              loser_is_tpl = ris_tpl;
              loser_archived = rarchived;
              loser_trashed = rtrashed;
              loser_created = rcreated;
            }
          }
        } else if (lhlc >= rhlc) {
          ++stats.skipped_stale;
          continue;
        }
      }

      if (remote_wins) {
        ups.reset();
        ups.bind_text_static(1, id);
        ups.bind_text_static(2, doc_id);
        ups.bind_text_static(3, rsk);
        ups.bind_text_static(4, rtitle);
        ups.bind_text(5, op.value("icon", ""));
        ups.bind_text_optional(6, rcov);
        ups.bind_text_static(7, rmd);
        ups.bind_int(8, op.value("pinned", 0));
        ups.bind_int(9, op.value("isTemplate", 0));
        if (op.contains("archivedAt") && op["archivedAt"].is_number_integer())
          ups.bind_int64(10, op["archivedAt"].get<int64_t>());
        else
          ups.bind_null(10);
        if (op.contains("trashedAt") && op["trashedAt"].is_number_integer())
          ups.bind_int64(11, op["trashedAt"].get<int64_t>());
        else
          ups.bind_null(11);
        ups.bind_int64(12, op.value("createdAt", int64_t{0}));
        ups.bind_int64(13, op.value("updatedAt", int64_t{0}));
        ups.bind_text_static(14, rhlc);
        if (remote_deleted)
          ups.bind_int64(15, op["deletedAt"].get<int64_t>());
        else
          ups.bind_null(15);
        const std::string rexcerpt = make_outline_excerpt(rmd);
        ups.bind_int(16, count_outline_words(rmd));
        ups.bind_text_static(17, rexcerpt);
        ups.step_done();
        const std::optional<std::string> rp =
            (op.contains("parentId") && op["parentId"].is_string())
                ? std::optional<std::string>(op["parentId"].get<std::string>())
                : std::nullopt;
        pending_parents.push_back(PendingOutlineParent{id, doc_id, rp});
        ensure_remote_blobs_in_outline(
            db, remote_deleted ? std::string() : rmd,
            remote_deleted ? std::nullopt : rcov);
        sync_outline_page_blobs(
            db, id, doc_id, remote_deleted ? "" : rmd,
            remote_deleted ? std::nullopt : rcov);
        touched_outline_docs.insert(doc_id);
        ++stats.applied_rows;
      }

      if (has_conflict) {
        const std::string cid = new_uuidv7();
        const int64_t now = now_ms();
        const SyncStamp cstamp = next_sync_stamp(db, next_sync, now);
        const std::string ctitle =
            truncate_utf8("[Conflict Copy] " + loser_title, 300);
        Statement cins(
            db,
            "INSERT INTO outline_pages(id, document_id, parent_id, sort_key, "
            "title, icon, cover_json, content_markdown, pinned, is_template, "
            "archived_at, trashed_at, created_at, updated_at, hlc, local_seq, "
            "deleted_at, word_count, excerpt) VALUES(?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?);");
        cins.bind_text_static(1, cid);
        cins.bind_text_static(2, doc_id);
        cins.bind_text(3, frac_index::after(rsk));
        cins.bind_text_static(4, ctitle);
        cins.bind_text_static(5, loser_icon);
        cins.bind_text_optional(6, loser_cover);
        cins.bind_text_static(7, loser_md);
        cins.bind_int(8, loser_pinned ? 1 : 0);
        cins.bind_int(9, loser_is_tpl ? 1 : 0);
        if (loser_archived)
          cins.bind_int64(10, *loser_archived);
        else
          cins.bind_null(10);
        if (loser_trashed)
          cins.bind_int64(11, *loser_trashed);
        else
          cins.bind_null(11);
        cins.bind_int64(12, loser_created);
        cins.bind_int64(13, now);
        cins.bind_text_static(14, cstamp.hlc);
        cins.bind_int64(15, cstamp.local_seq);
        const std::string cexcerpt = make_outline_excerpt(loser_md);
        cins.bind_int(16, count_outline_words(loser_md));
        cins.bind_text_static(17, cexcerpt);
        cins.step_done();
        ensure_remote_blobs_in_outline(db, loser_md, loser_cover);
        sync_outline_page_blobs(db, cid, doc_id, loser_md, loser_cover);
        touched_outline_docs.insert(doc_id);
        ++stats.conflict_copies;
      }
    }

    // Pass 2: link parent_id safely with cycle detection.
    Statement chk_parent(
        db,
        "SELECT 1 FROM outline_pages WHERE id = ? AND document_id = ? LIMIT 1;");
    Statement walk_parent(
        db, "SELECT parent_id FROM outline_pages WHERE id = ? LIMIT 1;");
    Statement upd_parent(
        db, "UPDATE outline_pages SET parent_id = ? WHERE id = ?;");
    for (const auto& pp : pending_parents) {
      if (!pp.parent_id || pp.parent_id->empty() || *pp.parent_id == pp.id) {
        continue;
      }
      chk_parent.reset();
      chk_parent.bind_text_static(1, *pp.parent_id);
      chk_parent.bind_text_static(2, pp.doc_id);
      if (!chk_parent.step_row()) continue;
      bool creates_cycle = false;
      bool reached_root = false;
      std::string cur = *pp.parent_id;
      for (int steps = 0; steps < 256; ++steps) {
        if (cur == pp.id) {
          creates_cycle = true;
          break;
        }
        walk_parent.reset();
        walk_parent.bind_text_static(1, cur);
        if (!walk_parent.step_row() || walk_parent.is_null(0)) {
          reached_root = true;
          break;
        }
        cur = walk_parent.column_text(0);
      }
      if (creates_cycle || !reached_root) continue;
      upd_parent.reset();
      upd_parent.bind_text_static(1, *pp.parent_id);
      upd_parent.bind_text_static(2, pp.id);
      upd_parent.step_done();
    }
    for (const auto& doc_id : touched_outline_docs) {
      recompute_outline_doc_page_count(db, doc_id);
    }
  }

  // 8b. Syncable settings
  if (delta.contains("settings") && delta["settings"].is_array()) {
    Statement sel(
        db, "SELECT hlc, syncable FROM settings WHERE key = ? LIMIT 1;");
    Statement ups(
        db,
        "INSERT INTO settings(key, value, syncable, updated_at, hlc, local_seq) "
        "VALUES(?, ?, 1, ?, ?, 0) "
        "ON CONFLICT(key) DO UPDATE SET value=excluded.value, "
        "syncable=1, updated_at=excluded.updated_at, hlc=excluded.hlc, "
        "local_seq=0;");
    for (const auto& st : delta["settings"]) {
      const std::string key = st.at("key").get<std::string>();
      const std::string rhlc = st.at("hlc").get<std::string>();
      sel.reset();
      sel.bind_text_static(1, key);
      if (sel.step_row() &&
          (sel.column_int(1) == 0 || sel.column_text(0) >= rhlc)) {
        ++stats.skipped_stale;
        continue;
      }
      const std::string value = st.value("value", "");
      if (key.rfind("audioNotes.", 0) == 0) {
        for (const auto& sha : BlobStore::parse_audio_note_blob_refs(value)) {
          ensure_remote_blob_placeholder(db, sha, "audio");
        }
      }
      ups.reset();
      ups.bind_text(1, key);
      ups.bind_text(2, value);
      ups.bind_int64(3, st.value("updatedAt", int64_t{0}));
      ups.bind_text_static(4, rhlc);
      ups.step_done();
      ++stats.applied_rows;
    }
  }

  // Re-materialize contiguous integer indexes from Fractional `sort_key` for
  // any touched documents/layers so multi-device inserts stay deterministically
  // ordered everywhere!
  for (const auto& doc_id : docs_to_renumber_pages) {
    Statement q(
        db,
        "SELECT id FROM pages WHERE document_id = ? AND deleted_at IS NULL "
        "ORDER BY sort_key ASC, id ASC;");
    q.bind_text_static(1, doc_id);
    std::vector<std::string> ids;
    while (q.step_row()) ids.push_back(q.column_text(0));
    Statement u(db, "UPDATE pages SET page_index = ? WHERE id = ?;");
    for (size_t i = 0; i < ids.size(); ++i) {
      u.reset();
      u.bind_int64(1, static_cast<int64_t>(i));
      u.bind_text_static(2, ids[i]);
      u.step_done();
    }
    Statement uc(db, "UPDATE documents SET page_count = ? WHERE id = ?;");
    uc.bind_int64(1, static_cast<int64_t>(ids.size()));
    uc.bind_text_static(2, doc_id);
    uc.step_done();
  }
  for (const auto& pid : pages_to_renumber_layers) {
    Statement q(
        db,
        "SELECT id FROM layers WHERE page_id = ? AND deleted_at IS NULL "
        "ORDER BY sort_key ASC, id ASC;");
    q.bind_text_static(1, pid);
    std::vector<std::string> ids;
    while (q.step_row()) ids.push_back(q.column_text(0));
    Statement u(db, "UPDATE layers SET layer_index = ? WHERE id = ?;");
    for (size_t i = 0; i < ids.size(); ++i) {
      u.reset();
      u.bind_int64(1, static_cast<int64_t>(i));
      u.bind_text_static(2, ids[i]);
      u.step_done();
    }
  }
  for (const auto& lid : layers_to_renumber) {
    Statement q(
        db,
        "SELECT id FROM elements WHERE layer_id = ? AND deleted_at IS NULL "
        "ORDER BY sort_key ASC, id ASC;");
    q.bind_text_static(1, lid);
    std::vector<std::string> ids;
    while (q.step_row()) ids.push_back(q.column_text(0));
    Statement u(db, "UPDATE elements SET element_index = ? WHERE id = ?;");
    for (size_t i = 0; i < ids.size(); ++i) {
      u.reset();
      u.bind_int64(1, static_cast<int64_t>(i));
      u.bind_text_static(2, ids[i]);
      u.step_done();
    }
  }

  const auto has_nonempty_array = [&](const char* key) {
    if (!delta.contains(key) || !delta[key].is_array()) return false;
    return !delta[key].empty();
  };
  const bool has_derived_changes =
      has_nonempty_array("documents") || has_nonempty_array("pages") ||
      has_nonempty_array("layers") || has_nonempty_array("elements") ||
      has_nonempty_array("memos") || has_nonempty_array("todoItems") ||
      has_nonempty_array("outlinePages") ||
      has_nonempty_array("epubAnnotations");
  if (has_derived_changes &&
      (stats.applied_rows > 0 || stats.conflict_copies > 0)) {
    rebuild_all_derived_indexes(db);
  }
  tx.commit();
  sync = std::move(next_sync);
  return stats;
}

// ---------------------------------------------------------------------------
// Workspace JSON Sync Ops
// ---------------------------------------------------------------------------

json Workspace::sync_pack_delta(const json& request) {
  const int64_t since_seq =
      int64_field(request, "sinceLocalSeq", 0, 0,
                  std::numeric_limits<int64_t>::max());
  const SyncMetaState live_sync = load_sync_meta(*db_, true);
  return pack_sync_delta(*db_, live_sync, since_seq);
}

json Workspace::sync_apply_delta(const json& request) {
  require_writable();
  if (!request.contains("delta") || !request["delta"].is_object()) {
    throw CoreError("bad_request", "delta must be an object");
  }
  const int64_t last_synced =
      int64_field(request, "lastSyncedLocalSeq", 0, 0,
                  std::numeric_limits<int64_t>::max());
  const auto st =
      apply_sync_delta(*db_, sync_, request["delta"], last_synced);
  return json{
      {"appliedRows", st.applied_rows},
      {"skippedStale", st.skipped_stale},
      {"conflictCopies", st.conflict_copies},
  };
}

json Workspace::sync_status() {
  const SyncMetaState live_sync = load_sync_meta(*db_, true);
  return json{
      {"deviceId", live_sync.device_id},
      {"hlc", live_sync.hlc.last_hlc()},
      {"localSeq", live_sync.next_local_seq - 1},
  };
}

}  // namespace meowo

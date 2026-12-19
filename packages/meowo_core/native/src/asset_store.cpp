#include "asset_store.h"

#include "common/error.h"

#include <sqlite3.h>
#include <fcntl.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>
#include <fstream>
#include <system_error>
#include <unordered_map>
#include <utility>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr int64_t kMaxInMemoryAssetBytes = 64ll * 1024ll * 1024ll;

std::string mime_from_name(const fs::path& path) {
  std::string ext = path.extension().string();
  std::transform(ext.begin(), ext.end(), ext.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  if (ext == ".png") return "image/png";
  if (ext == ".jpg" || ext == ".jpeg") return "image/jpeg";
  if (ext == ".gif") return "image/gif";
  if (ext == ".bmp") return "image/bmp";
  if (ext == ".webp") return "image/webp";
  if (ext == ".svg") return "image/svg+xml";
  if (ext == ".tif" || ext == ".tiff") return "image/tiff";
  if (ext == ".pdf") return "application/pdf";
  if (ext == ".epub") return "application/epub+zip";
  if (ext == ".md" || ext == ".markdown") return "text/markdown";
  if (ext == ".txt") return "text/plain";
  if (ext == ".json") return "application/json";
  if (ext == ".csv") return "text/csv";
  if (ext == ".zip") return "application/zip";
  if (ext == ".doc") return "application/msword";
  if (ext == ".docx")
    return "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
  if (ext == ".xls") return "application/vnd.ms-excel";
  if (ext == ".xlsx")
    return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
  if (ext == ".ppt") return "application/vnd.ms-powerpoint";
  if (ext == ".pptx")
    return "application/vnd.openxmlformats-officedocument.presentationml.presentation";
  if (ext == ".mp3") return "audio/mpeg";
  if (ext == ".wav") return "audio/wav";
  if (ext == ".m4a") return "audio/mp4";
  if (ext == ".ogg") return "audio/ogg";
  if (ext == ".mp4") return "video/mp4";
  if (ext == ".webm") return "video/webm";
  if (ext == ".mov") return "video/quicktime";
  return "application/octet-stream";
}

bool contains_asset_link(const std::string& text, const std::string& asset_id) {
  return text.find("meowo://asset/" + asset_id) != std::string::npos;
}

struct ReferenceScanner {
  Database& db;
  std::unordered_map<std::string, json> refs;

  void add(const std::string& asset_id, json ref) {
    if (asset_id.empty()) return;
    auto& list = refs[asset_id];
    if (!list.is_array()) list = json::array();
    list.push_back(std::move(ref));
  }

  void scan_markdown(const std::string& markdown, const std::string& asset_id,
                     json base_ref) {
    if (asset_id.empty()) return;
    if (contains_asset_link(markdown, asset_id)) {
      base_ref["type"] = "markdown";
      add(asset_id, std::move(base_ref));
    }
  }

  void scan_element(const std::string& data_text, json base_ref) {
    const json data = json::parse(data_text, nullptr, false);
    if (data.is_discarded() || !data.is_object()) return;
    const std::string asset_id = json_string(data, "assetId");
    if (!asset_id.empty()) {
      json ref = base_ref;
      ref["type"] = data.value("type", "element");
      add(asset_id, std::move(ref));
    }
    if (data.contains("markdown") && data["markdown"].is_string()) {
      // Markdown mentions are found only through content scanning below.
    }
  }

  void scan_document() {
    {
      Statement doc(db, "SELECT book_json FROM document LIMIT 1;");
      if (doc.step_row() && !doc.is_null(0)) {
        const json book = json::parse(doc.column_text(0), nullptr, false);
        if (book.is_object()) {
          const std::string source = json_string(book, "assetId");
          if (!source.empty()) add(source, json{{"type", "book"}});
        }
      }
    }
    Statement pages(db,
                    "SELECT id, page_index, source_asset_id, body_json FROM pages "
                    "ORDER BY page_index;");
    while (pages.step_row()) {
      const std::string page_id = pages.column_text(0);
      const int page_index = pages.column_int(1);
      const std::string source_asset = pages.column_text(2);
      if (!pages.is_null(2) && !source_asset.empty()) {
        add(source_asset, json{{"type", "bookPage"},
                               {"pageId", page_id},
                               {"pageIndex", page_index}});
      }
      if (!pages.is_null(3)) {
        const json body = json::parse(pages.column_text(3), nullptr, false);
        if (body.is_object()) {
          const std::string markdown = json_string(body, "markdown");
          const std::string asset_id = json_string(body, "assetId");
          if (!asset_id.empty()) {
            add(asset_id, json{{"type", "body"},
                               {"pageId", page_id},
                               {"pageIndex", page_index}});
          }
          // Collect our own asset ids from known prefix links. We scan the
          // database for the full asset list once and match by prefix below.
          size_t pos = 0;
          static constexpr const char* kPrefix = "meowo://asset/";
          while ((pos = markdown.find(kPrefix, pos)) != std::string::npos) {
            pos += std::char_traits<char>::length(kPrefix);
            size_t end = pos;
            while (end < markdown.size() &&
                   (std::isalnum(static_cast<unsigned char>(markdown[end])) ||
                    markdown[end] == '-' || markdown[end] == '_')) {
              ++end;
            }
            add(markdown.substr(pos, end - pos),
                json{{"type", "markdown"}, {"pageId", page_id}, {"pageIndex", page_index}});
          }
          scan_markdown(markdown, asset_id, json::object());
        }
      }
    }

    Statement elements(
        db,
        "SELECT e.data_json, e.id, e.layer_id, p.id, p.page_index "
        "FROM elements e JOIN layers l ON l.id=e.layer_id "
        "JOIN pages p ON p.id=l.page_id ORDER BY p.page_index, l.layer_index, e.element_index;");
    while (elements.step_row()) {
      const std::string data_text = elements.column_text(0);
      const json data = json::parse(data_text, nullptr, false);
      if (data.is_discarded() || !data.is_object()) continue;
      json base{{"pageId", elements.column_text(3)},
                {"pageIndex", elements.column_int(4)},
                {"layerId", elements.column_text(2)},
                {"elementId", elements.column_text(1)}};
      const std::string asset_id = json_string(data, "assetId");
      if (!asset_id.empty()) {
        json ref = base;
        ref["type"] = json_string(data, "type", "element");
        add(asset_id, std::move(ref));
      }
      const std::string markdown = json_string(data, "markdown");
      if (!markdown.empty()) {
        size_t pos = 0;
        static constexpr const char* kPrefix = "meowo://asset/";
        while ((pos = markdown.find(kPrefix, pos)) != std::string::npos) {
          pos += std::char_traits<char>::length(kPrefix);
          size_t end = pos;
          while (end < markdown.size() &&
                 (std::isalnum(static_cast<unsigned char>(markdown[end])) ||
                  markdown[end] == '-' || markdown[end] == '_')) {
            ++end;
          }
          json ref = base;
          ref["type"] = "markdown";
          add(markdown.substr(pos, end - pos), std::move(ref));
        }
      }
    }
  }
};

json asset_row_metadata(Statement& stmt) {
  json meta{{"id", stmt.column_text(0)},
            {"name", stmt.column_text(1)},
            {"mime", stmt.column_text(2)},
            {"kind", stmt.column_text(3)},
            {"size", stmt.column_int64(4)}};
  return meta;
}

void validate_asset_size(int64_t size) {
  if (size < 0) throw CoreError("asset_invalid", "Asset size is invalid");
  if (static_cast<uint64_t>(size) > static_cast<uint64_t>(kMaxAssetBytes)) {
    throw CoreError("asset_too_large", "A single asset cannot exceed 512 MiB");
  }
}

}  // namespace

void save_asset_from_file(Database& db, const std::string& id,
                          const std::string& name, const std::string& mime,
                          const std::string& kind, const fs::path& source,
                          int64_t size) {
  validate_asset_size(size);
  if (!safe_id(id)) throw CoreError("asset_invalid", "Asset id is invalid");
  if (!path_entry_exists(source)) throw CoreError("file_not_found", "Source file not found");
  if (!is_regular_file_path(source)) {
    throw CoreError("file_unreadable", "Source path is not a regular file");
  }
  std::ifstream in(source, std::ios::binary);
  if (!in) throw CoreError("file_unreadable", "Unable to read source file");
  if (size == 0 && in.peek() != std::char_traits<char>::eof()) {
    throw CoreError("file_unreadable", "Source file changed while reading");
  }

  sqlite3_int64 rowid = 0;
  {
    Statement insert(
        db.get(),
        "INSERT INTO assets(id, name, mime, kind, size, bytes) "
        "VALUES(?, ?, ?, ?, ?, zeroblob(?)) "
        "ON CONFLICT(id) DO UPDATE SET name=excluded.name, mime=excluded.mime, "
        "kind=excluded.kind, size=excluded.size, bytes=excluded.bytes;");
    insert.bind_text(1, id);
    insert.bind_text(2, name);
    insert.bind_text(3, mime);
    insert.bind_text(4, kind);
    insert.bind_int64(5, size);
    insert.bind_int64(6, size);
    insert.step_done();

    Statement row(db.get(), "SELECT rowid FROM assets WHERE id=?;");
    row.bind_text(1, id);
    if (!row.step_row()) throw CoreError("storage_failed", "Asset row missing after insert");
    rowid = row.column_int64(0);
  }
  if (size == 0) return;

  sqlite3_blob* blob = nullptr;
  const int open_rc =
      sqlite3_blob_open(db.get(), "main", "assets", "bytes", rowid, 1, &blob);
  if (open_rc != SQLITE_OK) {
    throw CoreError("asset_write_failed",
                    std::string("Unable to open asset for writing: ") +
                        sqlite3_errmsg(db.get()));
  }
  std::vector<char> buffer(kAssetCopyChunkBytes);
  int64_t offset = 0;
  try {
    while (offset < size) {
      const int want = static_cast<int>(
          std::min<int64_t>(static_cast<int64_t>(kAssetCopyChunkBytes), size - offset));
      in.read(buffer.data(), want);
      if (in.gcount() != want) {
        throw CoreError("file_unreadable", "Source file ended before its declared size");
      }
      if (sqlite3_blob_write(blob, buffer.data(), want, static_cast<int>(offset)) !=
          SQLITE_OK) {
        throw CoreError("asset_write_failed",
                        std::string("Asset write failed: ") + sqlite3_errmsg(db.get()));
      }
      offset += want;
    }
    if (in.peek() != std::char_traits<char>::eof()) {
      throw CoreError("file_unreadable", "Source file grew while reading");
    }
  } catch (...) {
    sqlite3_blob_close(blob);
    throw;
  }
  const int close_rc = sqlite3_blob_close(blob);
  if (close_rc != SQLITE_OK) {
    throw CoreError("asset_write_failed",
                    std::string("Asset close failed: ") + sqlite3_errmsg(db.get()));
  }
}

json add_asset_file(Database& db, const fs::path& source, const std::string& name,
                    const std::string& mime, const std::string& kind) {
  if (!path_entry_exists(source)) throw CoreError("file_not_found", "Source file not found");
  int64_t size = 0;
  std::string size_error;
  if (!regular_file_size(source, size, size_error)) {
    throw CoreError("file_unreadable", "Unable to read source file: " + size_error);
  }
  validate_asset_size(size);
  std::string resolved_mime = mime.empty() ? mime_from_name(source) : mime;
  std::string resolved_kind = kind;
  if (resolved_kind.empty()) {
    resolved_kind = resolved_mime.rfind("image/", 0) == 0 ? "image" : "attachment";
  }
  const std::string clean_name = name.empty() ? source.filename().string() : name;
  const std::string id = new_id();
  Transaction tx(db);
  save_asset_from_file(db, id, clean_name, resolved_mime, resolved_kind, source, size);
  tx.commit();
  return json{{"id", id},
              {"name", clean_name},
              {"mime", resolved_mime},
              {"kind", resolved_kind},
              {"size", size}};
}

json get_asset_metadata(Database& db, const std::string& asset_id) {
  Statement stmt(db.get(),
                 "SELECT id, name, mime, kind, size FROM assets WHERE id=?;");
  stmt.bind_text(1, asset_id);
  if (!stmt.step_row()) throw CoreError("asset_not_found", "Asset not found");
  return asset_row_metadata(stmt);
}

bool asset_exists(Database& db, const std::string& asset_id) {
  Statement stmt(db.get(), "SELECT 1 FROM assets WHERE id=? LIMIT 1;");
  stmt.bind_text(1, asset_id);
  return stmt.step_row();
}

int64_t get_asset_size(Database& db, const std::string& asset_id) {
  Statement stmt(db.get(), "SELECT size FROM assets WHERE id=?;");
  stmt.bind_text(1, asset_id);
  if (!stmt.step_row()) throw CoreError("asset_not_found", "Asset not found");
  return stmt.column_int64(0);
}

void extract_asset_to_file(Database& db, const std::string& asset_id,
                           const fs::path& target) {
  if (target.empty()) throw CoreError("bad_request", "Target path is required");
  {
    std::error_code status_ec;
    const auto status = fs::symlink_status(target, status_ec);
    if (status_ec && status_ec != std::errc::no_such_file_or_directory &&
        status_ec != std::errc::not_a_directory) {
      throw CoreError("file_write_failed",
                      "Unable to inspect target path: " + status_ec.message());
    }
    if (!status_ec && fs::exists(status) && !fs::is_regular_file(status)) {
      throw CoreError("file_write_failed",
                      "Target exists and is not a regular file");
    }
  }
  sqlite3_int64 rowid = 0;
  int64_t size = 0;
  {
    Statement stmt(db.get(), "SELECT rowid, size FROM assets WHERE id=?;");
    stmt.bind_text(1, asset_id);
    if (!stmt.step_row()) throw CoreError("asset_not_found", "Asset not found");
    rowid = stmt.column_int64(0);
    size = stmt.column_int64(1);
  }
  validate_asset_size(size);
  ensure_directory(target.parent_path(), "file_write_failed");

  sqlite3_blob* blob = nullptr;
  if (sqlite3_blob_open(db.get(), "main", "assets", "bytes", rowid, 0, &blob) !=
      SQLITE_OK) {
    throw CoreError("asset_read_failed",
                    std::string("Unable to read asset: ") + sqlite3_errmsg(db.get()));
  }
  const int blob_size = sqlite3_blob_bytes(blob);
  if (blob_size != size) {
    sqlite3_blob_close(blob);
    throw CoreError("asset_corrupt", "Stored asset size does not match metadata");
  }
  const fs::path temp = target.string() + ".tmp-" + new_id();
  TempPath cleanup(temp);
  const int fd = ::open(temp.string().c_str(),
                        O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0644);
  if (fd < 0) {
    sqlite3_blob_close(blob);
    throw CoreError("file_write_failed",
                    "Unable to create target asset file: " +
                        std::string(std::strerror(errno)));
  }
  bool fd_closed = false;
  const auto close_fd = [&]() {
    if (!fd_closed) {
      ::close(fd);
      fd_closed = true;
    }
  };
  std::vector<char> buffer(kAssetCopyChunkBytes);
  int64_t offset = 0;
  try {
    while (offset < size) {
      const int want = static_cast<int>(
          std::min<int64_t>(static_cast<int64_t>(kAssetCopyChunkBytes), size - offset));
      if (sqlite3_blob_read(blob, buffer.data(), want, static_cast<int>(offset)) !=
          SQLITE_OK) {
        throw CoreError("asset_read_failed", "Unable to read asset chunk");
      }
      size_t written = 0;
      while (written < static_cast<size_t>(want)) {
        const ssize_t n =
            ::write(fd, buffer.data() + written, static_cast<size_t>(want) - written);
        if (n < 0) {
          if (errno == EINTR) continue;
          throw CoreError("file_write_failed",
                          "Unable to write asset file: " +
                              std::string(std::strerror(errno)));
        }
        if (n == 0) throw CoreError("file_write_failed", "Unable to write asset file");
        written += static_cast<size_t>(n);
      }
      offset += want;
    }
  } catch (...) {
    sqlite3_blob_close(blob);
    close_fd();
    throw;
  }
  const int close_rc = sqlite3_blob_close(blob);
  if (close_rc != SQLITE_OK) {
    close_fd();
    throw CoreError("asset_read_failed", "Unable to finish reading asset");
  }
  if (::close(fd) != 0) {
    fd_closed = true;
    throw CoreError("file_write_failed",
                    "Unable to finish writing target asset file");
  }
  fd_closed = true;
  std::string message;
  const PublishStatus status = publish_temp_file(temp, target, true, message);
  if (status == PublishStatus::kFailed) {
    throw CoreError("file_write_failed", "Unable to finalize asset file: " + message);
  }
  cleanup.release();
}

std::string load_asset_bytes(Database& db, const std::string& asset_id,
                             int64_t max_bytes) {
  sqlite3_int64 rowid = 0;
  int64_t size = 0;
  {
    Statement stmt(db.get(), "SELECT rowid, size FROM assets WHERE id=?;");
    stmt.bind_text(1, asset_id);
    if (!stmt.step_row()) throw CoreError("asset_not_found", "Asset not found");
    rowid = stmt.column_int64(0);
    size = stmt.column_int64(1);
  }
  validate_asset_size(size);
  if (size > max_bytes) {
    throw CoreError("asset_too_large", "Asset is too large to load into memory");
  }
  if (size == 0) return {};
  sqlite3_blob* blob = nullptr;
  if (sqlite3_blob_open(db.get(), "main", "assets", "bytes", rowid, 0, &blob) !=
      SQLITE_OK) {
    throw CoreError("asset_read_failed",
                    std::string("Unable to read asset: ") + sqlite3_errmsg(db.get()));
  }
  if (sqlite3_blob_bytes(blob) != size) {
    sqlite3_blob_close(blob);
    throw CoreError("asset_corrupt", "Stored asset size does not match metadata");
  }
  std::string out(static_cast<size_t>(size), '\0');
  int64_t offset = 0;
  while (offset < size) {
    const int want = static_cast<int>(
        std::min<int64_t>(static_cast<int64_t>(kMaxInMemoryAssetBytes), size - offset));
    if (sqlite3_blob_read(blob, out.data() + offset, want,
                          static_cast<int>(offset)) != SQLITE_OK) {
      sqlite3_blob_close(blob);
      throw CoreError("asset_read_failed", "Unable to read asset chunk");
    }
    offset += want;
  }
  sqlite3_blob_close(blob);
  return out;
}

json collect_asset_references(Database& db, const std::string& asset_id) {
  ReferenceScanner scanner{db, {}};
  scanner.scan_document();
  const auto found = scanner.refs.find(asset_id);
  if (found == scanner.refs.end()) return json::array();
  return found->second;
}

json list_document_assets(Database& db) {
  ReferenceScanner scanner{db, {}};
  scanner.scan_document();

  Statement stmt(db.get(),
                 "SELECT id, name, mime, kind, size FROM assets "
                 "WHERE kind NOT IN ('book_page', 'book_source') ORDER BY name;");
  json assets = json::array();
  while (stmt.step_row()) {
    json meta = asset_row_metadata(stmt);
    const std::string id = meta["id"];
    const auto found = scanner.refs.find(id);
    json refs = found == scanner.refs.end() ? json::array() : found->second;
    meta["referenced"] = !refs.empty();
    meta["referenceCount"] = refs.size();
    meta["references"] = std::move(refs);
    assets.push_back(std::move(meta));
  }
  return json{{"assets", assets}};
}

json delete_asset(Database& db, const std::string& asset_id) {
  if (asset_id.empty()) throw CoreError("bad_request", "Asset id is required");
  // Acquire the write lock before scanning references so no other connection
  // can add a new reference between the check and the DELETE.
  Transaction tx(db);
  const json meta = get_asset_metadata(db, asset_id);
  const std::string kind = meta.value("kind", "");
  if (kind == "book_page" || kind == "book_source") {
    throw CoreError("asset_protected", "Book internals cannot be deleted as attachments");
  }
  const json refs = collect_asset_references(db, asset_id);
  if (!refs.empty()) {
    throw CoreError("asset_in_use", "Asset is still referenced");
  }
  Statement stmt(db.get(), "DELETE FROM assets WHERE id=?;");
  stmt.bind_text(1, asset_id);
  stmt.step_done();
  tx.commit();
  return json{{"id", asset_id}, {"deleted", true}};
}

}  // namespace meowo

#include "common/zip_stream.h"

#include "common/error.h"
#include "common/platform_fs.h"
#include "common/sha256.h"
#include "common/util.h"

#include <zlib.h>

#include <algorithm>
#include <cctype>
#include <cstring>
#include <fstream>
#include <limits>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr uint16_t kFlagDataDescriptor = 0x0008u;
constexpr uint16_t kFlagUtf8 = 0x0800u;
constexpr uint16_t kVersionNeededZip64 = 45u;
constexpr uint32_t kSigLocalHeader = 0x04034B50u;
constexpr uint32_t kSigDataDescriptor = 0x08074B50u;
constexpr uint32_t kSigCentralHeader = 0x02014B50u;
constexpr uint32_t kSigZip64Eocd = 0x06064B50u;
constexpr uint32_t kSigZip64Locator = 0x07064B50u;
constexpr uint32_t kSigEocd = 0x06054B50u;
constexpr size_t kZipChunkBytes = 256ull * 1024ull;
constexpr uint64_t kMaxCentralDirBytes = 64ull * 1024ull * 1024ull;
constexpr size_t kMaxZipEntries = 200000;

void put_le16(std::vector<uint8_t>& buf, uint16_t v) {
  buf.push_back(static_cast<uint8_t>(v & 0xFFu));
  buf.push_back(static_cast<uint8_t>((v >> 8) & 0xFFu));
}

void put_le32(std::vector<uint8_t>& buf, uint32_t v) {
  buf.push_back(static_cast<uint8_t>(v & 0xFFu));
  buf.push_back(static_cast<uint8_t>((v >> 8) & 0xFFu));
  buf.push_back(static_cast<uint8_t>((v >> 16) & 0xFFu));
  buf.push_back(static_cast<uint8_t>((v >> 24) & 0xFFu));
}

void put_le64(std::vector<uint8_t>& buf, uint64_t v) {
  put_le32(buf, static_cast<uint32_t>(v & 0xFFFFFFFFull));
  put_le32(buf, static_cast<uint32_t>((v >> 32) & 0xFFFFFFFFull));
}

uint16_t get_le16(const uint8_t* p) {
  return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

uint32_t get_le32(const uint8_t* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) |
         (static_cast<uint32_t>(p[3]) << 24);
}

uint64_t get_le64(const uint8_t* p) {
  return static_cast<uint64_t>(get_le32(p)) |
         (static_cast<uint64_t>(get_le32(p + 4)) << 32);
}

std::string lower_ascii_str(std::string_view s) {
  std::string out(s);
  for (char& c : out) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return out;
}

bool has_suffix(std::string_view s, std::string_view suffix) {
  return s.size() >= suffix.size() &&
         s.compare(s.size() - suffix.size(), suffix.size(), suffix) == 0;
}

}  // namespace

// ---------------------------------------------------------------------------
// ZipWriter
// ---------------------------------------------------------------------------

struct ZipWriter::Impl {
  ExclusiveFile file;
};

ZipWriter::ZipWriter() = default;
ZipWriter::~ZipWriter() { abort(); }

void ZipWriter::open(const fs::path& temp_output_path, bool private_mode) {
  abort();
  impl_ = std::make_unique<Impl>();
  std::string err;
  if (!impl_->file.open_exclusive(temp_output_path, private_mode, err)) {
    impl_.reset();
    throw CoreError("storage_export_failed",
                    "Unable to create ZIP archive: " + err);
  }
  records_.clear();
  seen_names_.clear();
  offset_ = 0;
  finished_ = false;
}

void ZipWriter::abort() {
  if (impl_) {
    impl_->file.close_quietly();
    impl_.reset();
  }
  finished_ = true;
}

void ZipWriter::write_raw(const void* data, size_t size) {
  if (!impl_ || !impl_->file.is_open()) {
    throw CoreError("storage_export_failed", "ZIP writer is not open");
  }
  if (size == 0) return;
  std::string err;
  if (!impl_->file.write_all(data, size, err)) {
    throw CoreError("storage_export_failed",
                    "Unable to write ZIP archive: " + err);
  }
  offset_ += static_cast<uint64_t>(size);
}

void ZipWriter::write_local_header(std::string_view name, uint16_t method) {
  if (!ZipReader::is_safe_entry_name(name) || name.size() > 65535u) {
    throw CoreError("bad_request", "Invalid ZIP entry name");
  }
  std::vector<uint8_t> hdr;
  hdr.reserve(30 + name.size());
  put_le32(hdr, kSigLocalHeader);
  put_le16(hdr, kVersionNeededZip64);
  put_le16(hdr, kFlagDataDescriptor | kFlagUtf8);
  put_le16(hdr, method);
  put_le16(hdr, 0);  // mod time
  put_le16(hdr, 0);  // mod date
  put_le32(hdr, 0);  // crc32 in data descriptor
  put_le32(hdr, 0);  // comp size in data descriptor
  put_le32(hdr, 0);  // uncomp size in data descriptor
  put_le16(hdr, static_cast<uint16_t>(name.size()));
  put_le16(hdr, 0);  // extra len
  hdr.insert(hdr.end(), name.begin(), name.end());
  write_raw(hdr.data(), hdr.size());
}

void ZipWriter::write_data_descriptor(uint32_t crc, uint64_t comp_size,
                                      uint64_t uncomp_size) {
  // Always emit ZIP64 24-byte data descriptor (version needed >= 45).
  std::vector<uint8_t> dd;
  dd.reserve(24);
  put_le32(dd, kSigDataDescriptor);
  put_le32(dd, crc);
  put_le64(dd, comp_size);
  put_le64(dd, uncomp_size);
  write_raw(dd.data(), dd.size());
}

ZipCompression ZipWriter::smart_compression_for_mime(std::string_view mime,
                                                     std::string_view name) {
  const std::string lm = lower_ascii_str(mime);
  const std::string ln = lower_ascii_str(name);
  if (lm == "application/pdf" || lm == "application/epub+zip" ||
      lm == "image/png" || lm == "image/jpeg" || lm == "image/webp" ||
      lm == "image/gif" || lm == "audio/mp4" || lm == "audio/mpeg" ||
      lm == "audio/ogg" || lm == "audio/aac" || lm == "application/zip" ||
      has_suffix(ln, ".pdf") || has_suffix(ln, ".epub") ||
      has_suffix(ln, ".png") || has_suffix(ln, ".jpg") ||
      has_suffix(ln, ".jpeg") || has_suffix(ln, ".webp") ||
      has_suffix(ln, ".m4a") || has_suffix(ln, ".mp3") ||
      has_suffix(ln, ".ogg") || has_suffix(ln, ".zip")) {
    return ZipCompression::kStore;
  }
  return ZipCompression::kDeflate;
}

ZipWriteEntryStats ZipWriter::write_bytes(std::string_view entry_name,
                                          const void* data, size_t size,
                                          ZipCompression method) {
  if (!impl_ || finished_) {
    throw CoreError("storage_export_failed", "ZIP writer is not open");
  }
  if (!ZipReader::is_safe_entry_name(entry_name)) {
    throw CoreError("bad_request", "Unsafe ZIP entry name");
  }
  const std::string name(entry_name);
  if (seen_names_.count(name)) {
    throw CoreError("bad_request", "Duplicate ZIP entry name: " + name);
  }

  const uint64_t local_off = offset_;
  write_local_header(name, static_cast<uint16_t>(method));

  const auto* bytes = static_cast<const uint8_t*>(data);
  uint32_t crc = static_cast<uint32_t>(::crc32(0L, Z_NULL, 0));
  Sha256 sha;
  uint64_t comp_size = 0;

  if (size > 0) {
    crc = static_cast<uint32_t>(
        ::crc32(crc, bytes, static_cast<uInt>(size)));
    sha.update(bytes, size);
  }

  if (method == ZipCompression::kStore) {
    if (size > 0) write_raw(bytes, size);
    comp_size = static_cast<uint64_t>(size);
  } else {
    z_stream zs{};
    if (deflateInit2(&zs, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8,
                     Z_DEFAULT_STRATEGY) != Z_OK) {
      throw CoreError("storage_export_failed", "Unable to initialize deflate");
    }
    struct ZGuard {
      z_stream* s;
      ~ZGuard() { deflateEnd(s); }
    } zguard{&zs};

    std::vector<uint8_t> out(kZipChunkBytes);
    size_t in_pos = 0;
    int flush = Z_NO_FLUSH;
    do {
      const size_t avail = std::min(size - in_pos, kZipChunkBytes);
      zs.next_in =
          const_cast<Bytef*>(bytes ? (bytes + in_pos) : reinterpret_cast<const Bytef*>(""));
      zs.avail_in = static_cast<uInt>(avail);
      in_pos += avail;
      flush = (in_pos == size) ? Z_FINISH : Z_NO_FLUSH;
      do {
        zs.next_out = out.data();
        zs.avail_out = static_cast<uInt>(out.size());
        const int rc = deflate(&zs, flush);
        if (rc == Z_STREAM_ERROR) {
          throw CoreError("storage_export_failed", "Deflate stream error");
        }
        const size_t have = out.size() - zs.avail_out;
        if (have > 0) {
          write_raw(out.data(), have);
          comp_size += static_cast<uint64_t>(have);
        }
      } while (zs.avail_out == 0);
    } while (flush != Z_FINISH);
  }

  write_data_descriptor(crc, comp_size, static_cast<uint64_t>(size));

  const std::string sha_hex = sha.final_hex();
  seen_names_[name] = records_.size();
  records_.push_back(CentralRecord{name, static_cast<uint16_t>(method), crc,
                                   comp_size, static_cast<uint64_t>(size),
                                   local_off});

  return ZipWriteEntryStats{name, static_cast<uint64_t>(size), comp_size, crc,
                            sha_hex, method};
}

ZipWriteEntryStats ZipWriter::write_file(
    std::string_view entry_name, const fs::path& source_path,
    ZipCompression method, const std::function<bool()>& cancel_check) {
  if (!impl_ || finished_) {
    throw CoreError("storage_export_failed", "ZIP writer is not open");
  }
  if (!ZipReader::is_safe_entry_name(entry_name)) {
    throw CoreError("bad_request", "Unsafe ZIP entry name");
  }
  const std::string name(entry_name);
  if (seen_names_.count(name)) {
    throw CoreError("bad_request", "Duplicate ZIP entry name: " + name);
  }

  std::ifstream in(source_path, std::ios::binary);
  if (!in) {
    throw CoreError("file_not_found",
                    "Unable to open file for ZIP archiving: " +
                        source_path.string());
  }

  const uint64_t local_off = offset_;
  write_local_header(name, static_cast<uint16_t>(method));

  uint32_t crc = static_cast<uint32_t>(::crc32(0L, Z_NULL, 0));
  Sha256 sha;
  uint64_t uncomp_size = 0;
  uint64_t comp_size = 0;

  std::vector<uint8_t> in_buf(kZipChunkBytes);

  if (method == ZipCompression::kStore) {
    while (in) {
      if (cancel_check && cancel_check()) {
        throw CoreError("cancelled", "Operation cancelled");
      }
      in.read(reinterpret_cast<char*>(in_buf.data()),
              static_cast<std::streamsize>(in_buf.size()));
      const std::streamsize got = in.gcount();
      if (got > 0) {
        const size_t n = static_cast<size_t>(got);
        crc = static_cast<uint32_t>(::crc32(crc, in_buf.data(), static_cast<uInt>(n)));
        sha.update(in_buf.data(), n);
        write_raw(in_buf.data(), n);
        uncomp_size += static_cast<uint64_t>(n);
        comp_size += static_cast<uint64_t>(n);
      }
    }
    if (in.bad()) {
      throw CoreError("storage_export_failed", "I/O error reading source file");
    }
  } else {
    z_stream zs{};
    if (deflateInit2(&zs, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8,
                     Z_DEFAULT_STRATEGY) != Z_OK) {
      throw CoreError("storage_export_failed", "Unable to initialize deflate");
    }
    struct ZGuard {
      z_stream* s;
      ~ZGuard() { deflateEnd(s); }
    } zguard{&zs};

    std::vector<uint8_t> out_buf(kZipChunkBytes);
    bool eof = false;
    while (!eof) {
      if (cancel_check && cancel_check()) {
        throw CoreError("cancelled", "Operation cancelled");
      }
      in.read(reinterpret_cast<char*>(in_buf.data()),
              static_cast<std::streamsize>(in_buf.size()));
      const std::streamsize got = in.gcount();
      if (in.bad()) {
        throw CoreError("storage_export_failed", "I/O error reading source file");
      }
      eof = in.eof() || got == 0;
      if (got > 0) {
        const size_t n = static_cast<size_t>(got);
        crc = static_cast<uint32_t>(::crc32(crc, in_buf.data(), static_cast<uInt>(n)));
        sha.update(in_buf.data(), n);
        uncomp_size += static_cast<uint64_t>(n);
      }
      zs.next_in = in_buf.data();
      zs.avail_in = static_cast<uInt>(std::max<std::streamsize>(0, got));
      const int flush = eof ? Z_FINISH : Z_NO_FLUSH;
      do {
        zs.next_out = out_buf.data();
        zs.avail_out = static_cast<uInt>(out_buf.size());
        const int rc = deflate(&zs, flush);
        if (rc == Z_STREAM_ERROR) {
          throw CoreError("storage_export_failed", "Deflate stream error");
        }
        const size_t have = out_buf.size() - zs.avail_out;
        if (have > 0) {
          write_raw(out_buf.data(), have);
          comp_size += static_cast<uint64_t>(have);
        }
      } while (zs.avail_out == 0);
    }
  }

  write_data_descriptor(crc, comp_size, uncomp_size);

  const std::string sha_hex = sha.final_hex();
  seen_names_[name] = records_.size();
  records_.push_back(CentralRecord{name, static_cast<uint16_t>(method), crc,
                                   comp_size, uncomp_size, local_off});

  return ZipWriteEntryStats{name, uncomp_size, comp_size, crc, sha_hex, method};
}

uint64_t ZipWriter::finish() {
  if (!impl_ || finished_) {
    throw CoreError("storage_export_failed", "ZIP writer already finished");
  }

  const uint64_t cd_offset = offset_;
  for (const auto& rec : records_) {
    const bool need_uncomp64 = rec.uncompressed_size >= 0xFFFFFFFFull;
    const bool need_comp64 = rec.compressed_size >= 0xFFFFFFFFull;
    const bool need_off64 = rec.local_header_offset >= 0xFFFFFFFFull;
    std::vector<uint8_t> extra;
    if (need_uncomp64 || need_comp64 || need_off64) {
      std::vector<uint8_t> z64;
      if (need_uncomp64) put_le64(z64, rec.uncompressed_size);
      if (need_comp64) put_le64(z64, rec.compressed_size);
      if (need_off64) put_le64(z64, rec.local_header_offset);
      put_le16(extra, 0x0001u);  // ZIP64 extra field tag
      put_le16(extra, static_cast<uint16_t>(z64.size()));
      extra.insert(extra.end(), z64.begin(), z64.end());
    }

    std::vector<uint8_t> cd;
    cd.reserve(46 + rec.name.size() + extra.size());
    put_le32(cd, kSigCentralHeader);
    put_le16(cd, kVersionNeededZip64);
    put_le16(cd, kVersionNeededZip64);
    put_le16(cd, kFlagDataDescriptor | kFlagUtf8);
    put_le16(cd, rec.method);
    put_le16(cd, 0);
    put_le16(cd, 0);
    put_le32(cd, rec.crc32);
    put_le32(cd, need_comp64 ? 0xFFFFFFFFu
                             : static_cast<uint32_t>(rec.compressed_size));
    put_le32(cd, need_uncomp64 ? 0xFFFFFFFFu
                               : static_cast<uint32_t>(rec.uncompressed_size));
    put_le16(cd, static_cast<uint16_t>(rec.name.size()));
    put_le16(cd, static_cast<uint16_t>(extra.size()));
    put_le16(cd, 0);  // comment len
    put_le16(cd, 0);  // disk start
    put_le16(cd, 0);  // internal attrs
    put_le32(cd, 0);  // external attrs
    put_le32(cd, need_off64 ? 0xFFFFFFFFu
                            : static_cast<uint32_t>(rec.local_header_offset));
    cd.insert(cd.end(), rec.name.begin(), rec.name.end());
    cd.insert(cd.end(), extra.begin(), extra.end());
    write_raw(cd.data(), cd.size());
  }

  const uint64_t cd_size = offset_ - cd_offset;
  const uint64_t entry_count = static_cast<uint64_t>(records_.size());

  // Always write ZIP64 EOCD + ZIP64 Locator for uniform 64-bit cleanliness.
  const uint64_t z64_eocd_offset = offset_;
  std::vector<uint8_t> z64_eocd;
  z64_eocd.reserve(56);
  put_le32(z64_eocd, kSigZip64Eocd);
  put_le64(z64_eocd, 44);
  put_le16(z64_eocd, kVersionNeededZip64);
  put_le16(z64_eocd, kVersionNeededZip64);
  put_le32(z64_eocd, 0);
  put_le32(z64_eocd, 0);
  put_le64(z64_eocd, entry_count);
  put_le64(z64_eocd, entry_count);
  put_le64(z64_eocd, cd_size);
  put_le64(z64_eocd, cd_offset);
  write_raw(z64_eocd.data(), z64_eocd.size());

  std::vector<uint8_t> z64_loc;
  z64_loc.reserve(20);
  put_le32(z64_loc, kSigZip64Locator);
  put_le32(z64_loc, 0);
  put_le64(z64_loc, z64_eocd_offset);
  put_le32(z64_loc, 1);
  write_raw(z64_loc.data(), z64_loc.size());

  std::vector<uint8_t> eocd;
  eocd.reserve(22);
  put_le32(eocd, kSigEocd);
  put_le16(eocd, 0);
  put_le16(eocd, 0);
  put_le16(eocd, entry_count >= 0xFFFFu ? 0xFFFFu
                                        : static_cast<uint16_t>(entry_count));
  put_le16(eocd, entry_count >= 0xFFFFu ? 0xFFFFu
                                        : static_cast<uint16_t>(entry_count));
  put_le32(eocd, cd_size >= 0xFFFFFFFFull ? 0xFFFFFFFFu
                                          : static_cast<uint32_t>(cd_size));
  put_le32(eocd, cd_offset >= 0xFFFFFFFFull ? 0xFFFFFFFFu
                                            : static_cast<uint32_t>(cd_offset));
  put_le16(eocd, 0);
  write_raw(eocd.data(), eocd.size());

  std::string err;
  if (!impl_->file.sync_and_close(err)) {
    impl_.reset();
    finished_ = true;
    throw CoreError("storage_export_failed",
                    "Unable to sync ZIP archive: " + err);
  }
  impl_.reset();
  finished_ = true;
  return offset_;
}

// ---------------------------------------------------------------------------
// ZipReader
// ---------------------------------------------------------------------------

ZipReader::~ZipReader() { close(); }

void ZipReader::close() {
  path_.clear();
  file_size_ = 0;
  entries_.clear();
  index_.clear();
}

bool ZipReader::is_safe_entry_name(std::string_view name) {
  if (name.empty() || name.size() > 1024) return false;
  if (!is_valid_utf8_view(name)) return false;
  if (name.front() == '/' || name.back() == '/') return false;
  size_t seg_start = 0;
  for (size_t i = 0; i <= name.size(); ++i) {
    if (i < name.size()) {
      const char c = name[i];
      if (c == '\0' || c == '\\' || c == ':') return false;
      if (static_cast<unsigned char>(c) < 0x20u) return false;
    }
    if (i == name.size() || name[i] == '/') {
      const std::string_view seg = name.substr(seg_start, i - seg_start);
      if (seg.empty() || seg == "." || seg == "..") return false;
      seg_start = i + 1;
    }
  }
  return true;
}

void ZipReader::open(const fs::path& path) {
  close();
  int64_t sz = 0;
  std::string err;
  if (!regular_file_size(path, sz, err)) {
    throw CoreError("file_not_found", err);
  }
  if (sz < 22) {
    throw CoreError("invalid_document_format", "Archive is too small to be ZIP");
  }

  std::ifstream in(path, std::ios::binary);
  if (!in) {
    throw CoreError("file_not_found",
                    "Unable to open ZIP archive: " + path.string());
  }

  const uint64_t file_size = static_cast<uint64_t>(sz);
  const uint64_t tail_len = std::min<uint64_t>(file_size, 22ull + 65535ull);
  const uint64_t tail_start = file_size - tail_len;
  std::vector<uint8_t> tail(static_cast<size_t>(tail_len));
  in.seekg(static_cast<std::streamoff>(tail_start), std::ios::beg);
  in.read(reinterpret_cast<char*>(tail.data()),
          static_cast<std::streamsize>(tail_len));
  if (static_cast<uint64_t>(in.gcount()) != tail_len) {
    throw CoreError("invalid_document_format", "Unable to read ZIP trailer");
  }

  size_t eocd_pos = std::string::npos;
  for (size_t i = tail.size() - 22 + 1; i > 0; --i) {
    const size_t pos = i - 1;
    if (get_le32(&tail[pos]) == kSigEocd) {
      const uint16_t comment_len = get_le16(&tail[pos + 20]);
      if (pos + 22 + comment_len == tail.size()) {
        eocd_pos = pos;
        break;
      }
    }
  }
  if (eocd_pos == std::string::npos) {
    throw CoreError("invalid_document_format",
                    "Missing ZIP End of Central Directory");
  }

  uint64_t cd_size = get_le32(&tail[eocd_pos + 12]);
  uint64_t cd_offset = get_le32(&tail[eocd_pos + 16]);
  uint64_t expected_entries = get_le16(&tail[eocd_pos + 10]);

  // Check ZIP64 EOCD Locator immediately preceding EOCD.
  if (eocd_pos >= 20 && get_le32(&tail[eocd_pos - 20]) == kSigZip64Locator) {
    const uint64_t z64_eocd_off = get_le64(&tail[eocd_pos - 20 + 8]);
    if (file_size < 56 || z64_eocd_off > file_size - 56) {
      throw CoreError("invalid_document_format", "Corrupt ZIP64 EOCD offset");
    }
    uint8_t z64[56];
    in.clear();
    in.seekg(static_cast<std::streamoff>(z64_eocd_off), std::ios::beg);
    in.read(reinterpret_cast<char*>(z64), sizeof(z64));
    if (in.gcount() != sizeof(z64) || get_le32(z64) != kSigZip64Eocd) {
      throw CoreError("invalid_document_format", "Invalid ZIP64 EOCD record");
    }
    expected_entries = get_le64(z64 + 32);
    cd_size = get_le64(z64 + 40);
    cd_offset = get_le64(z64 + 48);
  }

  if (cd_size > kMaxCentralDirBytes || expected_entries > kMaxZipEntries ||
      cd_offset > file_size || cd_size > file_size - cd_offset) {
    throw CoreError("invalid_document_format",
                    "ZIP Central Directory out of bounds");
  }

  std::vector<uint8_t> cd(static_cast<size_t>(cd_size));
  in.clear();
  in.seekg(static_cast<std::streamoff>(cd_offset), std::ios::beg);
  in.read(reinterpret_cast<char*>(cd.data()),
          static_cast<std::streamsize>(cd_size));
  if (static_cast<uint64_t>(in.gcount()) != cd_size) {
    throw CoreError("invalid_document_format",
                    "Unable to read ZIP Central Directory");
  }

  size_t cursor = 0;
  while (cursor < cd.size()) {
    if (cursor + 46 > cd.size() || get_le32(&cd[cursor]) != kSigCentralHeader) {
      throw CoreError("invalid_document_format",
                      "Corrupt ZIP Central Directory entry");
    }
    const uint16_t method = get_le16(&cd[cursor + 10]);
    const uint32_t crc = get_le32(&cd[cursor + 16]);
    uint64_t comp_size = get_le32(&cd[cursor + 20]);
    uint64_t uncomp_size = get_le32(&cd[cursor + 24]);
    const uint16_t name_len = get_le16(&cd[cursor + 28]);
    const uint16_t extra_len = get_le16(&cd[cursor + 30]);
    const uint16_t comment_len = get_le16(&cd[cursor + 32]);
    uint64_t local_off = get_le32(&cd[cursor + 42]);

    const size_t next = cursor + 46 + name_len + extra_len + comment_len;
    if (next > cd.size()) {
      throw CoreError("invalid_document_format",
                      "Truncated ZIP Central Directory entry");
    }

    std::string name(reinterpret_cast<const char*>(&cd[cursor + 46]), name_len);
    if (!is_safe_entry_name(name)) {
      throw CoreError("invalid_document_format",
                      "Unsafe ZIP entry path: " + name);
    }

    // Parse ZIP64 extra field (tag 0x0001) if any 32-bit field overflowed.
    const size_t extra_start = cursor + 46 + name_len;
    size_t epos = 0;
    while (epos + 4 <= extra_len) {
      const uint16_t tag = get_le16(&cd[extra_start + epos]);
      const uint16_t sz_field = get_le16(&cd[extra_start + epos + 2]);
      epos += 4;
      if (epos + sz_field > extra_len) break;
      if (tag == 0x0001u) {
        size_t zpos = 0;
        if (uncomp_size == 0xFFFFFFFFull && zpos + 8 <= sz_field) {
          uncomp_size = get_le64(&cd[extra_start + epos + zpos]);
          zpos += 8;
        }
        if (comp_size == 0xFFFFFFFFull && zpos + 8 <= sz_field) {
          comp_size = get_le64(&cd[extra_start + epos + zpos]);
          zpos += 8;
        }
        if (local_off == 0xFFFFFFFFull && zpos + 8 <= sz_field) {
          local_off = get_le64(&cd[extra_start + epos + zpos]);
          zpos += 8;
        }
      }
      epos += sz_field;
    }

    if (method != 0 && method != 8) {
      throw CoreError("invalid_document_format",
                      "Unsupported ZIP compression method");
    }
    if (local_off >= file_size || comp_size > file_size) {
      throw CoreError("invalid_document_format",
                      "ZIP entry offset/size exceeds archive");
    }
    if (index_.count(name)) {
      throw CoreError("invalid_document_format",
                      "Duplicate ZIP entry name: " + name);
    }
    index_[name] = entries_.size();
    entries_.push_back(ZipReadEntry{std::move(name), method, crc, comp_size,
                                    uncomp_size, local_off});
    cursor = next;
  }

  if (entries_.size() != expected_entries) {
    throw CoreError("invalid_document_format", "ZIP entry count mismatch");
  }
  path_ = path;
  file_size_ = file_size;
}

const ZipReadEntry* ZipReader::find(std::string_view name) const {
  const auto it = index_.find(std::string(name));
  if (it == index_.end()) return nullptr;
  return &entries_[it->second];
}

void ZipReader::stream_entry(
    const ZipReadEntry& entry, uint64_t max_bytes,
    const std::function<void(const uint8_t*, size_t)>& sink,
    std::string& sha256_out,
    const std::function<bool()>& cancel_check) const {
  if (entry.uncompressed_size > max_bytes) {
    throw CoreError("invalid_document_format",
                    "ZIP entry exceeds allowed uncompressed size limit");
  }
  std::ifstream in(path_, std::ios::binary);
  if (!in) {
    throw CoreError("file_not_found", "Unable to reopen ZIP archive");
  }
  if (entry.local_header_offset + 30 > file_size_) {
    throw CoreError("invalid_document_format", "ZIP local header out of bounds");
  }
  uint8_t lh[30];
  in.seekg(static_cast<std::streamoff>(entry.local_header_offset), std::ios::beg);
  in.read(reinterpret_cast<char*>(lh), sizeof(lh));
  if (in.gcount() != sizeof(lh) || get_le32(lh) != kSigLocalHeader) {
    throw CoreError("invalid_document_format", "Invalid ZIP local file header");
  }
  const uint16_t l_name = get_le16(lh + 26);
  const uint16_t l_extra = get_le16(lh + 28);
  const uint64_t data_off = entry.local_header_offset + 30 + l_name + l_extra;
  if (l_name != entry.name.size() || data_off > file_size_ ||
      entry.compressed_size > file_size_ - data_off) {
    throw CoreError("invalid_document_format", "ZIP entry payload out of bounds");
  }
  std::string local_name(l_name, '\0');
  in.read(local_name.data(), l_name);
  if (static_cast<size_t>(in.gcount()) != l_name || local_name != entry.name) {
    throw CoreError("invalid_document_format",
                    "ZIP local header filename mismatch");
  }
  in.seekg(static_cast<std::streamoff>(data_off), std::ios::beg);

  uint32_t crc = static_cast<uint32_t>(::crc32(0L, Z_NULL, 0));
  Sha256 sha;
  uint64_t total_out = 0;
  std::vector<uint8_t> in_buf(kZipChunkBytes);

  if (entry.method == 0) {
    if (entry.compressed_size != entry.uncompressed_size) {
      throw CoreError("invalid_document_format",
                      "STORE ZIP entry size mismatch");
    }
    uint64_t rem = entry.compressed_size;
    while (rem > 0) {
      if (cancel_check && cancel_check()) {
        throw CoreError("cancelled", "Operation cancelled");
      }
      const size_t want = static_cast<size_t>(std::min<uint64_t>(rem, in_buf.size()));
      in.read(reinterpret_cast<char*>(in_buf.data()),
              static_cast<std::streamsize>(want));
      if (static_cast<size_t>(in.gcount()) != want) {
        throw CoreError("invalid_document_format", "Truncated ZIP STORE entry");
      }
      crc = static_cast<uint32_t>(::crc32(crc, in_buf.data(), static_cast<uInt>(want)));
      sha.update(in_buf.data(), want);
      if (sink) sink(in_buf.data(), want);
      total_out += want;
      rem -= want;
    }
  } else {
    z_stream zs{};
    if (inflateInit2(&zs, -15) != Z_OK) {
      throw CoreError("storage_failed", "Unable to initialize inflate");
    }
    struct ZGuard {
      z_stream* s;
      ~ZGuard() { inflateEnd(s); }
    } zguard{&zs};

    std::vector<uint8_t> out_buf(kZipChunkBytes);
    uint64_t rem = entry.compressed_size;
    bool stream_end = false;

    while (!stream_end) {
      if (cancel_check && cancel_check()) {
        throw CoreError("cancelled", "Operation cancelled");
      }
      if (zs.avail_in == 0) {
        if (rem == 0) {
          throw CoreError("invalid_document_format",
                          "Truncated DEFLATE stream in ZIP entry");
        }
        const size_t want =
            static_cast<size_t>(std::min<uint64_t>(rem, in_buf.size()));
        in.read(reinterpret_cast<char*>(in_buf.data()),
                static_cast<std::streamsize>(want));
        if (static_cast<size_t>(in.gcount()) != want) {
          throw CoreError("invalid_document_format",
                          "Truncated ZIP DEFLATE entry");
        }
        zs.next_in = in_buf.data();
        zs.avail_in = static_cast<uInt>(want);
        rem -= want;
      }

      zs.next_out = out_buf.data();
      zs.avail_out = static_cast<uInt>(out_buf.size());
      const int rc = inflate(&zs, Z_NO_FLUSH);
      if (rc != Z_OK && rc != Z_STREAM_END) {
        throw CoreError("invalid_document_format",
                        "Corrupt DEFLATE stream in ZIP entry");
      }
      const size_t have = out_buf.size() - zs.avail_out;
      if (have > 0) {
        total_out += static_cast<uint64_t>(have);
        if (total_out > max_bytes || total_out > entry.uncompressed_size) {
          throw CoreError("invalid_document_format",
                          "ZIP entry inflated beyond declared size");
        }
        crc = static_cast<uint32_t>(
            ::crc32(crc, out_buf.data(), static_cast<uInt>(have)));
        sha.update(out_buf.data(), have);
        if (sink) sink(out_buf.data(), have);
      }
      if (rc == Z_STREAM_END) stream_end = true;
    }
  }

  if (total_out != entry.uncompressed_size || crc != entry.crc32) {
    throw CoreError("invalid_document_format",
                    "ZIP entry checksum or size mismatch: " + entry.name);
  }
  sha256_out = sha.final_hex();
}

std::string ZipReader::read_entry_bytes(const ZipReadEntry& entry,
                                        size_t max_bytes,
                                        std::string* sha256_out) const {
  if (entry.uncompressed_size > max_bytes) {
    throw CoreError("invalid_document_format",
                    "ZIP entry too large to load into memory");
  }
  std::string out;
  out.reserve(static_cast<size_t>(entry.uncompressed_size));
  std::string sha;
  stream_entry(
      entry, static_cast<uint64_t>(max_bytes),
      [&](const uint8_t* ptr, size_t n) {
        out.append(reinterpret_cast<const char*>(ptr), n);
      },
      sha, {});
  if (sha256_out) *sha256_out = std::move(sha);
  return out;
}

uint64_t ZipReader::extract_entry_to_file(
    const ZipReadEntry& entry, const fs::path& temp_target, uint64_t max_bytes,
    std::string& sha256_out, const std::function<bool()>& cancel_check) const {
  ExclusiveFile out;
  std::string err;
  if (!out.open_exclusive(temp_target, true, err)) {
    throw CoreError("storage_failed",
                    "Unable to create extraction target: " + err);
  }
  stream_entry(
      entry, max_bytes,
      [&](const uint8_t* ptr, size_t n) {
        if (!out.write_all(ptr, n, err)) {
          out.close_quietly();
          throw CoreError("storage_failed", "Unable to write extracted entry: " + err);
        }
      },
      sha256_out, cancel_check);
  if (!out.sync_and_close(err)) {
    throw CoreError("storage_failed", "Unable to sync extracted entry: " + err);
  }
  return entry.uncompressed_size;
}

std::string ZipReader::verify_entry_sha256(
    const ZipReadEntry& entry, uint64_t max_bytes,
    const std::function<bool()>& cancel_check) const {
  std::string sha;
  stream_entry(entry, max_bytes, {}, sha, cancel_check);
  return sha;
}

}  // namespace meowo

#pragma once

#include "common/util.h"

#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <string>

namespace meowo {

// Cross-platform OS filesystem primitives isolating all POSIX and Win32
// syscalls into a single translation unit so business modules remain
// strictly portable across Linux, Android, and Windows.

class ExclusiveFile {
 public:
  ExclusiveFile() = default;
  ~ExclusiveFile();
  ExclusiveFile(const ExclusiveFile&) = delete;
  ExclusiveFile& operator=(const ExclusiveFile&) = delete;
  ExclusiveFile(ExclusiveFile&& other) noexcept;
  ExclusiveFile& operator=(ExclusiveFile&& other) noexcept;

  // Exclusively creates a new regular file at |path| (never follows symlinks,
  // fails if any entry already exists at |path|).
  bool open_exclusive(const std::filesystem::path& path, bool private_mode,
                      std::string& error);
  bool is_open() const;

  bool write_all(const void* data, size_t size, std::string& error);
  bool sync_and_close(std::string& error);
  bool close_only(std::string& error);
  void close_quietly();

 private:
#if defined(_WIN32)
  void* handle_ = nullptr;  // HANDLE (INVALID_HANDLE_VALUE stored as nullptr)
#else
  int fd_ = -1;
#endif
};

enum class LockStatus {
  kLocked,
  kContended,
  kReadOnlyFs,
  kError,
};

class AdvisoryFileLock {
 public:
  AdvisoryFileLock() = default;
  ~AdvisoryFileLock();
  AdvisoryFileLock(const AdvisoryFileLock&) = delete;
  AdvisoryFileLock& operator=(const AdvisoryFileLock&) = delete;
  AdvisoryFileLock(AdvisoryFileLock&& other) noexcept;
  AdvisoryFileLock& operator=(AdvisoryFileLock&& other) noexcept;

  LockStatus try_lock_exclusive(const std::filesystem::path& lock_path,
                                std::string& error);
  void unlock();

 private:
#if defined(_WIN32)
  void* handle_ = nullptr;
#else
  int fd_ = -1;
#endif
};

// Returns true when |candidate| resolves to |root| or a path inside it.
bool path_is_within_root(const std::filesystem::path& candidate,
                         const std::filesystem::path& root);

// Returns true when |candidate| targets workspace-managed state (the SQLite DB
// and sidecars, blobs/, tmp/, backups/, or the lock file) under |root|.
bool path_is_workspace_internal(const std::filesystem::path& candidate,
                                const std::filesystem::path& root);

// Fast existence probe safe to poll inside MuPDF callbacks (e.g. cancel flag).
bool path_exists_fast(const char* utf8_path);

// Best-effort directory metadata sync after atomic file publication.
void fsync_parent_dir_best_effort(const std::filesystem::path& target);

// Atomically replaces |target| with |temp| (caller has already verified that
// any existing |target| is a regular file).
PublishStatus publish_temp_file_replace_platform(
    const std::filesystem::path& temp, const std::filesystem::path& target,
    std::string& message);

// Atomically publishes |temp| to |target| only if |target| does not exist.
PublishStatus publish_temp_file_noreplace_platform(
    const std::filesystem::path& temp, const std::filesystem::path& target,
    std::string& message);

}  // namespace meowo

#include "common/platform_fs.h"

#include <algorithm>
#include <cerrno>
#include <cstring>
#include <system_error>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#if defined(__linux__)
#include <sys/syscall.h>
#include <linux/fs.h>
#endif
#endif

namespace fs = std::filesystem;

namespace meowo {

namespace {

#if defined(_WIN32)
std::wstring utf8_to_wide(const char* utf8) {
  if (!utf8 || !*utf8) return {};
  const int needed = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
  if (needed <= 1) return {};
  std::wstring out(static_cast<size_t>(needed - 1), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), needed);
  return out;
}

std::string win32_error_message(DWORD code) {
  char* msg = nullptr;
  const DWORD len = FormatMessageA(
      FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM |
          FORMAT_MESSAGE_IGNORE_INSERTS,
      nullptr, code, MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT),
      reinterpret_cast<LPSTR>(&msg), 0, nullptr);
  std::string out = (len > 0 && msg) ? std::string(msg, len)
                                     : ("Win32 error " + std::to_string(code));
  if (msg) LocalFree(msg);
  while (!out.empty() && (out.back() == '\r' || out.back() == '\n')) {
    out.pop_back();
  }
  return out;
}
#endif

}  // namespace

// ---------------------------------------------------------------------------
// ExclusiveFile
// ---------------------------------------------------------------------------

ExclusiveFile::~ExclusiveFile() { close_quietly(); }

#if defined(_WIN32)

ExclusiveFile::ExclusiveFile(ExclusiveFile&& other) noexcept
    : handle_(other.handle_) {
  other.handle_ = nullptr;
}

ExclusiveFile& ExclusiveFile::operator=(ExclusiveFile&& other) noexcept {
  if (this == &other) return *this;
  close_quietly();
  handle_ = other.handle_;
  other.handle_ = nullptr;
  return *this;
}

bool ExclusiveFile::is_open() const { return handle_ != nullptr; }

bool ExclusiveFile::open_exclusive(const fs::path& path, bool /*private_mode*/,
                                   std::string& error) {
  close_quietly();
  HANDLE h = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                         FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT,
                         nullptr);
  if (h == INVALID_HANDLE_VALUE) {
    error = win32_error_message(GetLastError());
    return false;
  }
  handle_ = h;
  return true;
}

bool ExclusiveFile::write_all(const void* data, size_t size,
                              std::string& error) {
  if (!handle_) {
    error = "File handle is closed";
    return false;
  }
  const auto* bytes = static_cast<const char*>(data);
  size_t offset = 0;
  while (offset < size) {
    const DWORD chunk = static_cast<DWORD>(
        std::min<size_t>(size - offset, 1024ull * 1024ull));
    DWORD written = 0;
    if (!WriteFile(static_cast<HANDLE>(handle_), bytes + offset, chunk,
                   &written, nullptr) ||
        written == 0) {
      error = win32_error_message(GetLastError());
      return false;
    }
    offset += static_cast<size_t>(written);
  }
  return true;
}

bool ExclusiveFile::sync_and_close(std::string& error) {
  if (!handle_) return true;
  HANDLE h = static_cast<HANDLE>(handle_);
  handle_ = nullptr;
  bool ok = FlushFileBuffers(h) != 0;
  DWORD err = ok ? 0 : GetLastError();
  if (!CloseHandle(h) && ok) {
    ok = false;
    err = GetLastError();
  }
  if (!ok) error = win32_error_message(err);
  return ok;
}

bool ExclusiveFile::close_only(std::string& error) {
  if (!handle_) return true;
  HANDLE h = static_cast<HANDLE>(handle_);
  handle_ = nullptr;
  if (!CloseHandle(h)) {
    error = win32_error_message(GetLastError());
    return false;
  }
  return true;
}

void ExclusiveFile::close_quietly() {
  if (!handle_) return;
  CloseHandle(static_cast<HANDLE>(handle_));
  handle_ = nullptr;
}

#else

ExclusiveFile::ExclusiveFile(ExclusiveFile&& other) noexcept : fd_(other.fd_) {
  other.fd_ = -1;
}

ExclusiveFile& ExclusiveFile::operator=(ExclusiveFile&& other) noexcept {
  if (this == &other) return *this;
  close_quietly();
  fd_ = other.fd_;
  other.fd_ = -1;
  return *this;
}

bool ExclusiveFile::is_open() const { return fd_ >= 0; }

bool ExclusiveFile::open_exclusive(const fs::path& path, bool private_mode,
                                   std::string& error) {
  close_quietly();
  const mode_t mode = private_mode ? 0600 : 0644;
  const int fd =
      ::open(path.string().c_str(),
             O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, mode);
  if (fd < 0) {
    error = std::strerror(errno);
    return false;
  }
  fd_ = fd;
  return true;
}

bool ExclusiveFile::write_all(const void* data, size_t size,
                              std::string& error) {
  if (fd_ < 0) {
    error = "File descriptor is closed";
    return false;
  }
  const auto* bytes = static_cast<const char*>(data);
  size_t offset = 0;
  while (offset < size) {
    const size_t chunk = std::min<size_t>(size - offset, 1024ull * 1024ull);
    const ssize_t n = ::write(fd_, bytes + offset, chunk);
    if (n < 0) {
      if (errno == EINTR) continue;
      error = std::strerror(errno);
      return false;
    }
    if (n == 0) {
      error = "Short write";
      return false;
    }
    offset += static_cast<size_t>(n);
  }
  return true;
}

bool ExclusiveFile::sync_and_close(std::string& error) {
  if (fd_ < 0) return true;
  const int fd = fd_;
  fd_ = -1;
  int failure = 0;
  while (::fsync(fd) != 0) {
    if (errno == EINTR) continue;
    failure = errno;
    break;
  }
  if (::close(fd) != 0 && failure == 0) failure = errno;
  if (failure != 0) {
    error = std::strerror(failure);
    return false;
  }
  return true;
}

bool ExclusiveFile::close_only(std::string& error) {
  if (fd_ < 0) return true;
  const int fd = fd_;
  fd_ = -1;
  if (::close(fd) != 0) {
    error = std::strerror(errno);
    return false;
  }
  return true;
}

void ExclusiveFile::close_quietly() {
  if (fd_ < 0) return;
  ::close(fd_);
  fd_ = -1;
}

#endif

// ---------------------------------------------------------------------------
// AdvisoryFileLock
// ---------------------------------------------------------------------------

AdvisoryFileLock::~AdvisoryFileLock() { unlock(); }

#if defined(_WIN32)

AdvisoryFileLock::AdvisoryFileLock(AdvisoryFileLock&& other) noexcept
    : handle_(other.handle_) {
  other.handle_ = nullptr;
}

AdvisoryFileLock& AdvisoryFileLock::operator=(AdvisoryFileLock&& other) noexcept {
  if (this == &other) return *this;
  unlock();
  handle_ = other.handle_;
  other.handle_ = nullptr;
  return *this;
}

LockStatus AdvisoryFileLock::try_lock_exclusive(const fs::path& lock_path,
                                                std::string& error) {
  unlock();
  HANDLE h = CreateFileW(
      lock_path.c_str(), GENERIC_READ | GENERIC_WRITE,
      FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_ALWAYS,
      FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (h == INVALID_HANDLE_VALUE) {
    const DWORD err = GetLastError();
    if (err == ERROR_ACCESS_DENIED || err == ERROR_WRITE_PROTECT) {
      return LockStatus::kReadOnlyFs;
    }
    error = win32_error_message(err);
    return LockStatus::kError;
  }
  OVERLAPPED ov{};
  if (!LockFileEx(h, LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY, 0,
                  MAXDWORD, MAXDWORD, &ov)) {
    const DWORD err = GetLastError();
    CloseHandle(h);
    if (err == ERROR_LOCK_VIOLATION) return LockStatus::kContended;
    error = win32_error_message(err);
    return LockStatus::kError;
  }
  handle_ = h;
  return LockStatus::kLocked;
}

void AdvisoryFileLock::unlock() {
  if (!handle_) return;
  HANDLE h = static_cast<HANDLE>(handle_);
  handle_ = nullptr;
  OVERLAPPED ov{};
  UnlockFileEx(h, 0, MAXDWORD, MAXDWORD, &ov);
  CloseHandle(h);
}

#else

AdvisoryFileLock::AdvisoryFileLock(AdvisoryFileLock&& other) noexcept
    : fd_(other.fd_) {
  other.fd_ = -1;
}

AdvisoryFileLock& AdvisoryFileLock::operator=(AdvisoryFileLock&& other) noexcept {
  if (this == &other) return *this;
  unlock();
  fd_ = other.fd_;
  other.fd_ = -1;
  return *this;
}

LockStatus AdvisoryFileLock::try_lock_exclusive(const fs::path& lock_path,
                                                std::string& error) {
  unlock();
  bool opened_readonly = false;
  int fd = ::open(lock_path.string().c_str(),
                  O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0644);
  if (fd < 0 && (errno == EACCES || errno == EROFS || errno == EPERM)) {
    const int orig_err = errno;
    fd = ::open(lock_path.string().c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0 && (errno == ENOENT || errno == EACCES || errno == EROFS)) {
      // Read-only directory where .meowo.lock doesn't exist yet (or cannot be
      // created): classify as kReadOnlyFs rather than fatal kError.
      return LockStatus::kReadOnlyFs;
    }
    if (fd < 0) {
      error = std::strerror(orig_err);
      return LockStatus::kError;
    }
    opened_readonly = true;
  }
  if (fd < 0) {
    error = std::strerror(errno);
    return LockStatus::kError;
  }
  if (opened_readonly) {
    ::close(fd);
    return LockStatus::kReadOnlyFs;
  }
  if (::flock(fd, LOCK_EX | LOCK_NB) == 0) {
    fd_ = fd;
    return LockStatus::kLocked;
  }
  const int err = errno;
  ::close(fd);
  if (err == EWOULDBLOCK || err == EAGAIN) {
    return LockStatus::kContended;
  }
  error = std::strerror(err);
  return LockStatus::kError;
}

void AdvisoryFileLock::unlock() {
  if (fd_ < 0) return;
  ::flock(fd_, LOCK_UN);
  ::close(fd_);
  fd_ = -1;
}

#endif

// ---------------------------------------------------------------------------
// Fast existence & atomic publish helpers
// ---------------------------------------------------------------------------

bool path_is_workspace_internal(const fs::path& candidate, const fs::path& root) {
  std::error_code ec1;
  std::error_code ec2;
  fs::path canon_cand = fs::weakly_canonical(candidate, ec1);
  if (ec1) canon_cand = candidate.lexically_normal();
  fs::path canon_root = fs::weakly_canonical(root, ec2);
  if (ec2) canon_root = root.lexically_normal();
  auto parts_equal = [](const fs::path& a, const fs::path& b) {
#ifdef _WIN32
    const std::string sa = a.string();
    const std::string sb = b.string();
    if (sa.size() != sb.size()) return false;
    for (size_t i = 0; i < sa.size(); ++i) {
      const unsigned char ca = static_cast<unsigned char>(sa[i]);
      const unsigned char cb = static_cast<unsigned char>(sb[i]);
      const unsigned char la = (ca >= 'A' && ca <= 'Z') ? ca + 32 : ca;
      const unsigned char lb = (cb >= 'A' && cb <= 'Z') ? cb + 32 : cb;
      if (la != lb) return false;
    }
    return true;
#else
    return a == b;
#endif
  };
  for (const char* managed_dir : {"blobs", "tmp", "backups"}) {
    const fs::path dir = canon_root / managed_dir;
    auto r_it = dir.begin();
    auto c_it = canon_cand.begin();
    bool within = true;
    for (; r_it != dir.end(); ++r_it, ++c_it) {
      if (c_it == canon_cand.end() || !parts_equal(*r_it, *c_it)) {
        within = false;
        break;
      }
    }
    if (within) return true;
  }
  if (!parts_equal(canon_cand.parent_path(), canon_root)) return false;
  std::string name = canon_cand.filename().string();
#ifdef _WIN32
  for (char& ch : name) {
    if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch + 32);
  }
#endif
  return name == ".meowo.lock" || name == "workspace.sqlite" ||
         name.rfind("workspace.sqlite-", 0) == 0;
}

bool path_is_within_root(const fs::path& candidate, const fs::path& root) {
  std::error_code ec1;
  std::error_code ec2;
  const fs::path canon_root = fs::weakly_canonical(root, ec1);
  const fs::path canon_cand = fs::weakly_canonical(candidate, ec2);
  if (ec1 || ec2) return false;
  auto r_it = canon_root.begin();
  auto c_it = canon_cand.begin();
  for (; r_it != canon_root.end(); ++r_it, ++c_it) {
    if (c_it == canon_cand.end() || *r_it != *c_it) return false;
  }
  return true;
}

bool path_exists_fast(const char* utf8_path) {
  if (!utf8_path || !*utf8_path) return false;
#if defined(_WIN32)
  const std::wstring wide = utf8_to_wide(utf8_path);
  if (wide.empty()) return false;
  return GetFileAttributesW(wide.c_str()) != INVALID_FILE_ATTRIBUTES;
#else
  struct stat status;
  return ::stat(utf8_path, &status) == 0;
#endif
}

void fsync_parent_dir_best_effort(const fs::path& target) {
#if defined(_WIN32)
  (void)target;
#else
  const fs::path dir =
      target.parent_path().empty() ? fs::path(".") : target.parent_path();
  const int dir_fd = ::open(dir.string().c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (dir_fd < 0) return;
  while (::fsync(dir_fd) != 0 && errno == EINTR) {
  }
  ::close(dir_fd);
#endif
}

PublishStatus publish_temp_file_replace_platform(const fs::path& temp,
                                                 const fs::path& target,
                                                 std::string& message) {
#if defined(_WIN32)
  if (MoveFileExW(temp.c_str(), target.c_str(),
                  MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    return PublishStatus::kOk;
  }
  message = win32_error_message(GetLastError());
  return PublishStatus::kFailed;
#else
  std::error_code ec;
  fs::rename(temp, target, ec);
  if (ec) {
    message = ec.message();
    return PublishStatus::kFailed;
  }
  fsync_parent_dir_best_effort(target);
  return PublishStatus::kOk;
#endif
}

PublishStatus publish_temp_file_noreplace_platform(const fs::path& temp,
                                                   const fs::path& target,
                                                   std::string& message) {
#if defined(_WIN32)
  if (MoveFileExW(temp.c_str(), target.c_str(), MOVEFILE_WRITE_THROUGH)) {
    return PublishStatus::kOk;
  }
  const DWORD err = GetLastError();
  if (err == ERROR_ALREADY_EXISTS || err == ERROR_FILE_EXISTS) {
    return PublishStatus::kExists;
  }
  message = win32_error_message(err);
  return PublishStatus::kFailed;
#else
  const std::string from = temp.string();
  const std::string to = target.string();
#if defined(__linux__) && defined(SYS_renameat2)
  if (::syscall(SYS_renameat2, AT_FDCWD, from.c_str(), AT_FDCWD, to.c_str(),
                RENAME_NOREPLACE) == 0) {
    fsync_parent_dir_best_effort(target);
    return PublishStatus::kOk;
  }
  const int err = errno;
  if (err == EEXIST) return PublishStatus::kExists;
  if (err != ENOSYS && err != EINVAL && err != EOPNOTSUPP) {
    message = std::strerror(err);
    return PublishStatus::kFailed;
  }
#endif
  if (::link(from.c_str(), to.c_str()) == 0) {
    ::unlink(from.c_str());
    fsync_parent_dir_best_effort(target);
    return PublishStatus::kOk;
  }
  const int link_err = errno;
  if (link_err == EEXIST) return PublishStatus::kExists;
  message = std::strerror(link_err);
  return PublishStatus::kFailed;
#endif
}

}  // namespace meowo

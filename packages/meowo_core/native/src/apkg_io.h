#pragma once

#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace meowo {

struct ApkgImportedCard {
  std::string front_markdown;
  std::string back_markdown;
  std::string deck;
};

struct ApkgImportBatch {
  std::vector<ApkgImportedCard> cards;
  int64_t skipped_count = 0;
};

struct ApkgExportCard {
  std::string id;
  std::string front_markdown;
  std::string back_markdown;
  std::string deck;
  int64_t created_at_ms = 0;
};

// Reads an Anki `.apkg` archive at |source_path| (regular file <= 128 MiB),
// extracts `collection.anki21` or `collection.anki2` into an exclusive temp
// file under |temp_dir| (<= 64 MiB), and converts up to |max_cards| cards into
// Meowo Markdown + LaTeX + Cloze drafts. Temp files are always cleaned up.
ApkgImportBatch read_apkg_file(const std::filesystem::path& source_path,
                               const std::filesystem::path& temp_dir,
                               const std::string& default_deck,
                               int64_t max_cards = 5000);

// Writes |cards| into a valid Anki-compatible `.apkg` ZIP archive at
// |temp_zip_path| (caller owns publishing |temp_zip_path| atomically via
// publish_temp_file). Uses |temp_dir| for the transient SQLite collection file
// and cleans it up before returning. Returns the final ZIP size in bytes.
int64_t write_apkg_file(const std::vector<ApkgExportCard>& cards,
                        const std::filesystem::path& temp_zip_path,
                        const std::filesystem::path& temp_dir);

}  // namespace meowo

#pragma once

#include "common/sqlite.h"

#include <cstdint>
#include <filesystem>
#include <string>

namespace meowo {

// Streams a deterministic Markdown notes export for one document directly from
// workspace.sqlite into a newly created exclusive temporary file at
// |temp_target|. Safe on read-only workspaces; never calls MuPDF or reads
// stroke/image/attachment blobs.
int64_t write_markdown_notes_export(Database& db,
                                    const std::string& document_id,
                                    const std::filesystem::path& temp_target);

}  // namespace meowo

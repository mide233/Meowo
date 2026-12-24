#pragma once

#include "common/sqlite.h"

#include <string>
#include <vector>

namespace meowo {

// Replaces memo_tags rows for one memo from its Markdown content.
void sync_memo_tags_for_memo(Database& db, const std::string& memo_id,
                             const std::string& basic_md,
                             const std::string& detail_md);

// Rebuilds all memo_tags rows from persisted memo Markdown.
void rebuild_all_memo_tags(Database& db);

}  // namespace meowo

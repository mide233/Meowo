#include "mupdf_sysfont.h"

#include <mupdf/ucdn.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>

namespace meowo {

namespace {

enum CjkSubfontIndex : int {
  kCjkJp = 0,
  kCjkKr = 1,
  kCjkSc = 2,
  kCjkTc = 3,
};

#if !defined(_WIN32)

fz_font* try_load_font_file(fz_context* ctx, const char* path, int index) {
  if (!ctx || !path || !*path) return nullptr;
  fz_font* font = nullptr;
  fz_var(font);
  fz_try(ctx) {
    if (fz_file_exists(ctx, path)) {
      font = fz_new_font_from_file(ctx, nullptr, path, index, 0);
    }
  }
  fz_catch(ctx) {
    fz_ignore_error(ctx);
    return nullptr;
  }
  return font;
}

std::string ascii_lower(const char* s) {
  std::string out;
  if (!s) return out;
  out.reserve(std::strlen(s));
  for (const unsigned char* p = reinterpret_cast<const unsigned char*>(s); *p;
       ++p) {
    out.push_back(static_cast<char>(std::tolower(*p)));
  }
  return out;
}

bool contains_ci(const std::string& haystack, const char* needle) {
  return haystack.find(needle) != std::string::npos;
}

#endif  // !defined(_WIN32)

#if defined(__ANDROID__)

fz_font* load_android_font(fz_context* ctx, const char* a, const char* b,
                           const char* c, int index) {
  static constexpr const char* kExts[] = {".ttf", ".otf", ".ttc"};
  char buf[512];
  for (const char* ext : kExts) {
    const int n = std::snprintf(buf, sizeof(buf), "/system/fonts/%s%s%s%s", a,
                                b, c, ext);
    if (n <= 0 || static_cast<size_t>(n) >= sizeof(buf)) continue;
    if (fz_font* font = try_load_font_file(ctx, buf, index)) return font;
  }
  return nullptr;
}

fz_font* load_android_cjk(fz_context* ctx, int subfont_index, int serif) {
  fz_font* font = nullptr;
  if (serif) {
    font = load_android_font(ctx, "NotoSerif", "CJK", "-Regular", subfont_index);
    if (!font) {
      font =
          load_android_font(ctx, "NotoSans", "CJK", "-Regular", subfont_index);
    }
  } else {
    font = load_android_font(ctx, "NotoSans", "CJK", "-Regular", subfont_index);
    if (!font) {
      font =
          load_android_font(ctx, "NotoSerif", "CJK", "-Regular", subfont_index);
    }
  }
  if (!font) font = load_android_font(ctx, "DroidSans", "Fallback", "", 0);
  return font;
}

fz_font* load_android_arabic(fz_context* ctx) {
  if (fz_font* f = load_android_font(ctx, "Noto", "NaskhArabic", "-Regular", 0))
    return f;
  if (fz_font* f = load_android_font(ctx, "Noto", "Naskh", "-Regular", 0))
    return f;
  if (fz_font* f = load_android_font(ctx, "Droid", "Naskh", "-Regular", 0))
    return f;
  if (fz_font* f = load_android_font(ctx, "NotoSerif", "Arabic", "-Regular", 0))
    return f;
  if (fz_font* f = load_android_font(ctx, "NotoSans", "Arabic", "-Regular", 0))
    return f;
  return load_android_font(ctx, "DroidSans", "Arabic", "-Regular", 0);
}

fz_font* load_android_stem(fz_context* ctx, const char* stem, int serif) {
  if (!stem || !*stem) return nullptr;
  if (serif) {
    if (fz_font* f = load_android_font(ctx, "NotoSerif", stem, "-Regular", 0))
      return f;
    if (fz_font* f = load_android_font(ctx, "NotoSerif", stem, "-VF", 0))
      return f;
  }
  if (fz_font* f = load_android_font(ctx, "NotoSans", stem, "-Regular", 0))
    return f;
  if (fz_font* f = load_android_font(ctx, "NotoSans", stem, "-VF", 0)) return f;
  if (!serif) {
    if (fz_font* f = load_android_font(ctx, "NotoSerif", stem, "-Regular", 0))
      return f;
    if (fz_font* f = load_android_font(ctx, "NotoSerif", stem, "-VF", 0))
      return f;
  }
  return load_android_font(ctx, "DroidSans", stem, "-Regular", 0);
}

fz_font* meowo_load_system_font(fz_context* ctx, const char* name, int bold,
                                int italic, int needs_exact_metrics) {
  if (needs_exact_metrics || !name || !*name) return nullptr;
  const std::string lower = ascii_lower(name);
  const char* style = (bold && italic) ? "-BoldItalic"
                      : bold           ? "-Bold"
                      : italic         ? "-Italic"
                                       : "-Regular";
  if (contains_ci(lower, "mono") || contains_ci(lower, "courier") ||
      contains_ci(lower, "consolas") || contains_ci(lower, "code")) {
    if (fz_font* f = load_android_font(ctx, "RobotoMono", "", style, 0))
      return f;
    if (fz_font* f = load_android_font(ctx, "DroidSansMono", "", "", 0))
      return f;
    return load_android_font(ctx, "CutiveMono", "", "", 0);
  }
  if (contains_ci(lower, "serif") || contains_ci(lower, "times") ||
      contains_ci(lower, "georgia") || contains_ci(lower, "charis") ||
      contains_ci(lower, "garamond")) {
    if (fz_font* f = load_android_font(ctx, "NotoSerif", "", style, 0))
      return f;
    return load_android_font(ctx, "DroidSerif", "", style, 0);
  }
  if (contains_ci(lower, "sans") || contains_ci(lower, "arial") ||
      contains_ci(lower, "helvetica") || contains_ci(lower, "roboto")) {
    if (fz_font* f = load_android_font(ctx, "Roboto", "", style, 0)) return f;
    return load_android_font(ctx, "DroidSans", "", "", 0);
  }
  return nullptr;
}

fz_font* meowo_load_cjk_font(fz_context* ctx, const char* name, int ordering,
                             int serif) {
  (void)name;
  switch (ordering) {
    case FZ_ADOBE_CNS:
      return load_android_cjk(ctx, kCjkTc, serif);
    case FZ_ADOBE_GB:
      return load_android_cjk(ctx, kCjkSc, serif);
    case FZ_ADOBE_JAPAN:
      return load_android_cjk(ctx, kCjkJp, serif);
    case FZ_ADOBE_KOREA:
      return load_android_cjk(ctx, kCjkKr, serif);
    default:
      return load_android_cjk(ctx, kCjkSc, serif);
  }
}

fz_font* meowo_load_fallback_font(fz_context* ctx, int script, int language,
                                  int serif, int bold, int italic) {
  (void)bold;
  (void)italic;
  switch (script) {
    case UCDN_SCRIPT_HANGUL:
      return load_android_cjk(ctx, kCjkKr, serif);
    case UCDN_SCRIPT_HIRAGANA:
    case UCDN_SCRIPT_KATAKANA:
      return load_android_cjk(ctx, kCjkJp, serif);
    case UCDN_SCRIPT_BOPOMOFO:
      return load_android_cjk(ctx, kCjkTc, serif);
    case UCDN_SCRIPT_HAN:
      switch (language) {
        case FZ_LANG_ja:
          return load_android_cjk(ctx, kCjkJp, serif);
        case FZ_LANG_ko:
          return load_android_cjk(ctx, kCjkKr, serif);
        case FZ_LANG_zh_Hans:
          return load_android_cjk(ctx, kCjkSc, serif);
        case FZ_LANG_zh_Hant:
        default:
          return load_android_cjk(ctx, kCjkTc, serif);
      }
    case UCDN_SCRIPT_ARABIC:
      return load_android_arabic(ctx);
    default: {
      const char* stem = fz_lookup_noto_stem_from_script(ctx, script, language);
      if (stem) return load_android_stem(ctx, stem, serif);
      return nullptr;
    }
  }
}

#elif !defined(_WIN32)

fz_font* try_linux_candidates(fz_context* ctx, const char* const* paths,
                              size_t count, int index) {
  for (size_t i = 0; i < count; ++i) {
    if (fz_font* f = try_load_font_file(ctx, paths[i], index)) return f;
  }
  return nullptr;
}

fz_font* load_linux_cjk(fz_context* ctx, int subfont_index, int serif) {
  static constexpr const char* kSerifCjk[] = {
      "/usr/share/fonts/opentype/noto/NotoSerifCJK-Regular.ttc",
      "/usr/share/fonts/noto-cjk/NotoSerifCJK-Regular.ttc",
      "/usr/share/fonts/google-noto-cjk/NotoSerifCJK-Regular.ttc",
      "/usr/share/fonts/truetype/noto/NotoSerifCJK-Regular.ttc",
      "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
      "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
      "/usr/share/fonts/google-noto-cjk/NotoSansCJK-Regular.ttc",
      "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc",
  };
  static constexpr const char* kSansCjk[] = {
      "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
      "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
      "/usr/share/fonts/google-noto-cjk/NotoSansCJK-Regular.ttc",
      "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc",
      "/usr/share/fonts/opentype/noto/NotoSerifCJK-Regular.ttc",
      "/usr/share/fonts/noto-cjk/NotoSerifCJK-Regular.ttc",
      "/usr/share/fonts/google-noto-cjk/NotoSerifCJK-Regular.ttc",
      "/usr/share/fonts/truetype/noto/NotoSerifCJK-Regular.ttc",
  };
  static constexpr const char* kFallbackCjk[] = {
      "/usr/share/fonts/truetype/wqy/wqy-zenhei.ttc",
      "/usr/share/fonts/truetype/wqy/wqy-microhei.ttc",
      "/usr/share/fonts/truetype/arphic/uming.ttc",
      "/usr/share/fonts/truetype/droid/DroidSansFallbackFull.ttf",
      "/usr/share/fonts/wenquanyi/wqy-zenhei/wqy-zenhei.ttc",
  };
  fz_font* f = serif ? try_linux_candidates(ctx, kSerifCjk,
                                            sizeof(kSerifCjk) / sizeof(kSerifCjk[0]),
                                            subfont_index)
                     : try_linux_candidates(ctx, kSansCjk,
                                            sizeof(kSansCjk) / sizeof(kSansCjk[0]),
                                            subfont_index);
  if (!f) {
    f = try_linux_candidates(
        ctx, kFallbackCjk, sizeof(kFallbackCjk) / sizeof(kFallbackCjk[0]), 0);
  }
  return f;
}

fz_font* load_linux_family(fz_context* ctx, const char* family, int bold,
                           int italic) {
  if (std::strcmp(family, "mono") == 0) {
    static constexpr const char* kMonoRegular[] = {
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf",
        "/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf",
        "/usr/share/fonts/TTF/DejaVuSansMono.ttf",
    };
    static constexpr const char* kMonoBold[] = {
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationMono-Bold.ttf",
        "/usr/share/fonts/truetype/noto/NotoSansMono-Bold.ttf",
        "/usr/share/fonts/TTF/DejaVuSansMono-Bold.ttf",
    };
    static constexpr const char* kMonoOblique[] = {
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Oblique.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationMono-Italic.ttf",
        "/usr/share/fonts/TTF/DejaVuSansMono-Oblique.ttf",
    };
    static constexpr const char* kMonoBoldOblique[] = {
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-BoldOblique.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationMono-BoldItalic.ttf",
        "/usr/share/fonts/TTF/DejaVuSansMono-BoldOblique.ttf",
    };
    if (bold && italic) {
      if (fz_font* f = try_linux_candidates(
              ctx, kMonoBoldOblique,
              sizeof(kMonoBoldOblique) / sizeof(kMonoBoldOblique[0]), 0))
        return f;
    }
    if (bold) {
      if (fz_font* f = try_linux_candidates(
              ctx, kMonoBold, sizeof(kMonoBold) / sizeof(kMonoBold[0]), 0))
        return f;
    }
    if (italic) {
      if (fz_font* f = try_linux_candidates(
              ctx, kMonoOblique, sizeof(kMonoOblique) / sizeof(kMonoOblique[0]),
              0))
        return f;
    }
    return try_linux_candidates(
        ctx, kMonoRegular, sizeof(kMonoRegular) / sizeof(kMonoRegular[0]), 0);
  }

  if (std::strcmp(family, "serif") == 0) {
    static constexpr const char* kSerifRegular[] = {
        "/usr/share/fonts/truetype/noto/NotoSerif-Regular.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSerif-Regular.ttf",
        "/usr/share/fonts/TTF/DejaVuSerif.ttf",
    };
    static constexpr const char* kSerifBold[] = {
        "/usr/share/fonts/truetype/noto/NotoSerif-Bold.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSerif-Bold.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSerif-Bold.ttf",
        "/usr/share/fonts/TTF/DejaVuSerif-Bold.ttf",
    };
    static constexpr const char* kSerifItalic[] = {
        "/usr/share/fonts/truetype/noto/NotoSerif-Italic.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSerif-Italic.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSerif-Italic.ttf",
    };
    static constexpr const char* kSerifBoldItalic[] = {
        "/usr/share/fonts/truetype/noto/NotoSerif-BoldItalic.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSerif-BoldItalic.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSerif-BoldItalic.ttf",
    };
    if (bold && italic) {
      if (fz_font* f = try_linux_candidates(
              ctx, kSerifBoldItalic,
              sizeof(kSerifBoldItalic) / sizeof(kSerifBoldItalic[0]), 0))
        return f;
    }
    if (bold) {
      if (fz_font* f = try_linux_candidates(
              ctx, kSerifBold, sizeof(kSerifBold) / sizeof(kSerifBold[0]), 0))
        return f;
    }
    if (italic) {
      if (fz_font* f = try_linux_candidates(
              ctx, kSerifItalic, sizeof(kSerifItalic) / sizeof(kSerifItalic[0]),
              0))
        return f;
    }
    return try_linux_candidates(
        ctx, kSerifRegular, sizeof(kSerifRegular) / sizeof(kSerifRegular[0]),
        0);
  }

  static constexpr const char* kSansRegular[] = {
      "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
      "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
      "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
      "/usr/share/fonts/TTF/DejaVuSans.ttf",
  };
  static constexpr const char* kSansBold[] = {
      "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",
      "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
      "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
      "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
  };
  static constexpr const char* kSansItalic[] = {
      "/usr/share/fonts/truetype/noto/NotoSans-Italic.ttf",
      "/usr/share/fonts/truetype/dejavu/DejaVuSans-Oblique.ttf",
      "/usr/share/fonts/truetype/liberation/LiberationSans-Italic.ttf",
  };
  static constexpr const char* kSansBoldItalic[] = {
      "/usr/share/fonts/truetype/noto/NotoSans-BoldItalic.ttf",
      "/usr/share/fonts/truetype/dejavu/DejaVuSans-BoldOblique.ttf",
      "/usr/share/fonts/truetype/liberation/LiberationSans-BoldItalic.ttf",
  };
  if (bold && italic) {
    if (fz_font* f = try_linux_candidates(
            ctx, kSansBoldItalic,
            sizeof(kSansBoldItalic) / sizeof(kSansBoldItalic[0]), 0))
      return f;
  }
  if (bold) {
    if (fz_font* f = try_linux_candidates(
            ctx, kSansBold, sizeof(kSansBold) / sizeof(kSansBold[0]), 0))
      return f;
  }
  if (italic) {
    if (fz_font* f = try_linux_candidates(
            ctx, kSansItalic, sizeof(kSansItalic) / sizeof(kSansItalic[0]), 0))
      return f;
  }
  return try_linux_candidates(ctx, kSansRegular,
                              sizeof(kSansRegular) / sizeof(kSansRegular[0]),
                              0);
}

fz_font* load_linux_noto_stem(fz_context* ctx, const char* stem, int serif) {
  if (!stem || !*stem) return nullptr;
  static constexpr const char* kDirs[] = {
      "/usr/share/fonts/truetype/noto",
      "/usr/share/fonts/noto",
      "/usr/share/fonts/google-noto",
  };
  const char* prefixes[2] = {serif ? "NotoSerif" : "NotoSans",
                             serif ? "NotoSans" : "NotoSerif"};
  char buf[512];
  for (const char* prefix : prefixes) {
    for (const char* dir : kDirs) {
      const int n = std::snprintf(buf, sizeof(buf), "%s/%s%s-Regular.ttf", dir,
                                  prefix, stem);
      if (n <= 0 || static_cast<size_t>(n) >= sizeof(buf)) continue;
      if (fz_font* f = try_load_font_file(ctx, buf, 0)) return f;
    }
  }
  return nullptr;
}

fz_font* meowo_load_system_font(fz_context* ctx, const char* name, int bold,
                                int italic, int needs_exact_metrics) {
  if (needs_exact_metrics || !name || !*name) return nullptr;
  const std::string lower = ascii_lower(name);
  if (contains_ci(lower, "mono") || contains_ci(lower, "courier") ||
      contains_ci(lower, "consolas") || contains_ci(lower, "code")) {
    return load_linux_family(ctx, "mono", bold, italic);
  }
  if (contains_ci(lower, "serif") || contains_ci(lower, "times") ||
      contains_ci(lower, "georgia") || contains_ci(lower, "charis") ||
      contains_ci(lower, "garamond")) {
    return load_linux_family(ctx, "serif", bold, italic);
  }
  if (contains_ci(lower, "sans") || contains_ci(lower, "arial") ||
      contains_ci(lower, "helvetica") || contains_ci(lower, "dejavu") ||
      contains_ci(lower, "liberation")) {
    return load_linux_family(ctx, "sans", bold, italic);
  }
  return nullptr;
}

fz_font* meowo_load_cjk_font(fz_context* ctx, const char* name, int ordering,
                             int serif) {
  (void)name;
  switch (ordering) {
    case FZ_ADOBE_CNS:
      return load_linux_cjk(ctx, kCjkTc, serif);
    case FZ_ADOBE_GB:
      return load_linux_cjk(ctx, kCjkSc, serif);
    case FZ_ADOBE_JAPAN:
      return load_linux_cjk(ctx, kCjkJp, serif);
    case FZ_ADOBE_KOREA:
      return load_linux_cjk(ctx, kCjkKr, serif);
    default:
      return load_linux_cjk(ctx, kCjkSc, serif);
  }
}

fz_font* meowo_load_fallback_font(fz_context* ctx, int script, int language,
                                  int serif, int bold, int italic) {
  switch (script) {
    case UCDN_SCRIPT_HANGUL:
      return load_linux_cjk(ctx, kCjkKr, serif);
    case UCDN_SCRIPT_HIRAGANA:
    case UCDN_SCRIPT_KATAKANA:
      return load_linux_cjk(ctx, kCjkJp, serif);
    case UCDN_SCRIPT_BOPOMOFO:
      return load_linux_cjk(ctx, kCjkTc, serif);
    case UCDN_SCRIPT_HAN:
      switch (language) {
        case FZ_LANG_ja:
          return load_linux_cjk(ctx, kCjkJp, serif);
        case FZ_LANG_ko:
          return load_linux_cjk(ctx, kCjkKr, serif);
        case FZ_LANG_zh_Hans:
          return load_linux_cjk(ctx, kCjkSc, serif);
        case FZ_LANG_zh_Hant:
        default:
          return load_linux_cjk(ctx, kCjkTc, serif);
      }
    default: {
      const char* stem = fz_lookup_noto_stem_from_script(ctx, script, language);
      if (stem) {
        if (fz_font* f = load_linux_noto_stem(ctx, stem, serif)) return f;
      }
      return load_linux_family(ctx, serif ? "serif" : "sans", bold, italic);
    }
  }
}

#endif

std::array<std::recursive_mutex, FZ_LOCK_MAX>& global_mupdf_mutexes() {
  static auto* mutexes = new std::array<std::recursive_mutex, FZ_LOCK_MAX>();
  return *mutexes;
}

void mupdf_lock_cb(void* /*user*/, int lock) {
  if (lock >= 0 && lock < FZ_LOCK_MAX) {
    global_mupdf_mutexes()[static_cast<size_t>(lock)].lock();
  }
}

void mupdf_unlock_cb(void* /*user*/, int lock) {
  if (lock >= 0 && lock < FZ_LOCK_MAX) {
    global_mupdf_mutexes()[static_cast<size_t>(lock)].unlock();
  }
}

}  // namespace

fz_locks_context* meowo_mupdf_locks() {
  static fz_locks_context locks = {nullptr, mupdf_lock_cb, mupdf_unlock_cb};
  return &locks;
}

void install_meowo_system_fonts(fz_context* ctx) {
  if (!ctx) return;
#if !defined(_WIN32)
  fz_install_load_system_font_funcs(ctx, meowo_load_system_font,
                                    meowo_load_cjk_font,
                                    meowo_load_fallback_font);
#endif
}

}  // namespace meowo

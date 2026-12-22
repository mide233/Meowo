cmake_minimum_required(VERSION 3.25)
project(meowo_core LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

if(ANDROID OR WIN32)
  add_library(meowo_sqlite3 STATIC ../../../third_party/sqlite3/sqlite3.c)
  target_include_directories(meowo_sqlite3 PUBLIC ../../../third_party/sqlite3)
  target_compile_definitions(meowo_sqlite3 PRIVATE
    SQLITE_THREADSAFE=1
    SQLITE_OMIT_LOAD_EXTENSION
    SQLITE_ENABLE_FTS5
    SQLITE_DEFAULT_MEMSTATUS=0
    SQLITE_USE_ALLOCA
    SQLITE_LIKE_DOESNT_MATCH_BLOBS)
  set_target_properties(meowo_sqlite3 PROPERTIES POSITION_INDEPENDENT_CODE ON)
  set(MEOWO_SQLITE_TARGET meowo_sqlite3)
else()
  find_package(SQLite3 REQUIRED)
  find_package(ZLIB REQUIRED)
  set(MEOWO_SQLITE_TARGET SQLite::SQLite3)
endif()

option(MEOWO_WITH_MUPDF "Render PDF/EPUB with MuPDF" ON)

set(MEOWO_CORE_SOURCES
  src/core.cpp
  src/workspace.cpp
  src/workspace_schema.cpp
  src/blob_store.cpp
  src/package_io.cpp
  src/sync_engine.cpp
  src/todo_memo_ops.cpp
  src/book_ops.cpp
  src/book_session_cache.cpp
  src/markdown_export.cpp
  src/vault_backup.cpp
  src/document_store.cpp
  src/common/platform_fs.cpp
  src/common/sha256.cpp
  src/common/sqlite.cpp
  src/common/sync_clock.cpp
  src/common/util.cpp
  src/common/zip_stream.cpp
)

add_library(meowo_core SHARED ${MEOWO_CORE_SOURCES})
target_include_directories(meowo_core
  PUBLIC include
  PRIVATE src ../../../third_party
)
target_link_libraries(meowo_core PRIVATE ${MEOWO_SQLITE_TARGET})
if(MSVC)
  target_compile_options(meowo_core PRIVATE /W4 /utf-8)
else()
  target_compile_options(meowo_core PRIVATE -Wall -Wextra -Wpedantic)
endif()
target_compile_definitions(meowo_core PRIVATE MEOWO_CORE_BUILD)

if(MEOWO_WITH_MUPDF)
  set(MEOWO_MUPDF_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../.tools/mupdf/mupdf-1.26.3-source"
      CACHE PATH "MuPDF source/build root")
  if(ANDROID)
    set(MEOWO_MUPDF_ANDROID_OBJ "${MEOWO_MUPDF_ROOT}/build/android/obj/local/arm64-v8a"
        CACHE PATH "MuPDF Android static library directory")
    set(MEOWO_MUPDF_LIBS
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_core.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_freetype.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_gumbo.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_harfbuzz.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_jbig2dec.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_lcms2.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_libjpeg.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_mujs.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_openjpeg.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_extract.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_brotli.a"
    )
  elseif(WIN32)
    set(MEOWO_MUPDF_WIN_LIB_DIR "${MEOWO_MUPDF_ROOT}/platform/win32/x64/Release"
        CACHE PATH "MuPDF Windows x64 static library directory")
    set(MEOWO_MUPDF_LIBS
      "${MEOWO_MUPDF_WIN_LIB_DIR}/libmupdf.lib"
      "${MEOWO_MUPDF_WIN_LIB_DIR}/libthirdparty.lib"
      "${MEOWO_MUPDF_WIN_LIB_DIR}/libresources.lib"
    )
  else()
    set(MEOWO_MUPDF_LIBS
      "${MEOWO_MUPDF_ROOT}/build/release/libmupdf.a"
      "${MEOWO_MUPDF_ROOT}/build/release/libmupdf-third.a"
    )
  endif()

  foreach(mupdf_lib IN LISTS MEOWO_MUPDF_LIBS)
    if(NOT EXISTS "${mupdf_lib}")
      message(FATAL_ERROR "MuPDF library not found: ${mupdf_lib}. Build MuPDF first or set MEOWO_MUPDF_ROOT.")
    endif()
  endforeach()

  target_sources(meowo_core PRIVATE src/mupdf_import.cpp src/mupdf_export.cpp
                                      src/mupdf_reader.cpp)
  target_include_directories(meowo_core PRIVATE "${MEOWO_MUPDF_ROOT}/include")
  target_compile_definitions(meowo_core PRIVATE MEOWO_HAS_MUPDF=1)
  if(ANDROID)
    target_link_libraries(meowo_core PRIVATE
      -Wl,--start-group ${MEOWO_MUPDF_LIBS} -Wl,--end-group z log)
  elseif(WIN32)
    target_link_libraries(meowo_core PRIVATE ${MEOWO_MUPDF_LIBS})
  else()
    target_link_libraries(meowo_core PRIVATE ${MEOWO_MUPDF_LIBS} ZLIB::ZLIB m pthread dl)
  endif()
elseif(NOT ANDROID AND NOT WIN32)
  target_link_libraries(meowo_core PRIVATE ZLIB::ZLIB)
endif()

set_target_properties(meowo_core PROPERTIES
  OUTPUT_NAME meowo_core
  LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}"
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}"
)

if(NOT ANDROID)
  enable_testing()
  find_package(GTest REQUIRED)

  add_executable(meowo_core_tests
    tests/helpers.cpp
    tests/storage_vnext_test.cpp
    tests/workspace_test.cpp
    tests/document_store_test.cpp
    tests/asset_store_test.cpp
    tests/book_import_test.cpp
    tests/book_export_test.cpp
    tests/mupdf_import_test.cpp
    tests/mupdf_export_test.cpp
    tests/book_reader_test.cpp
    tests/markdown_export_test.cpp
    tests/alpha23_overhaul_test.cpp
    tests/todo_memo_test.cpp
  )
  target_include_directories(meowo_core_tests PRIVATE ../../../third_party src tests)
  target_compile_definitions(meowo_core_tests PRIVATE
    MEOWO_TEST_FIXTURES_DIR="${CMAKE_CURRENT_SOURCE_DIR}/tests/fixtures")
  target_link_libraries(meowo_core_tests PRIVATE meowo_core GTest::gtest_main SQLite::SQLite3 ZLIB::ZLIB)
  target_compile_options(meowo_core_tests PRIVATE -Wall -Wextra -Wpedantic)
  if(MEOWO_WITH_MUPDF)
    target_include_directories(meowo_core_tests PRIVATE "${MEOWO_MUPDF_ROOT}/include")
    target_compile_definitions(meowo_core_tests PRIVATE MEOWO_HAS_MUPDF=1)
    target_link_libraries(meowo_core_tests PRIVATE ${MEOWO_MUPDF_LIBS} m pthread dl)
  endif()
  add_test(NAME meowo_core_tests COMMAND meowo_core_tests)

  add_executable(meowo_core_bench tests/bench.cpp)
  target_include_directories(meowo_core_bench PRIVATE ../../../third_party include)
  target_link_libraries(meowo_core_bench PRIVATE meowo_core ${MEOWO_SQLITE_TARGET})
  target_compile_options(meowo_core_bench PRIVATE -Wall -Wextra -Wpedantic)

  add_executable(meowo_stress_large_pdf tests/stress_pdf.cpp)
  target_include_directories(meowo_stress_large_pdf PRIVATE ../../../third_party include)
  target_link_libraries(meowo_stress_large_pdf PRIVATE meowo_core ${MEOWO_SQLITE_TARGET})
  target_compile_options(meowo_stress_large_pdf PRIVATE -Wall -Wextra -Wpedantic)
endif()

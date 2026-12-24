cmake_minimum_required(VERSION 3.25)
project(meowo_core LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)

option(MEOWO_WITH_MUPDF "Render PDF/EPUB with MuPDF" ON)
option(MEOWO_ENABLE_LTO "Enable LTO/ThinLTO on Release builds" ON)

set(MEOWO_LTO_FLAG "")
if(MEOWO_ENABLE_LTO AND NOT MSVC)
  if(CMAKE_CXX_COMPILER_ID MATCHES "Clang")
    set(MEOWO_LTO_FLAG "-flto=thin")
  elseif(CMAKE_CXX_COMPILER_ID STREQUAL "GNU")
    set(MEOWO_LTO_FLAG "-flto=auto")
  endif()
endif()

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
  if(NOT MSVC)
    target_compile_options(meowo_sqlite3 PRIVATE
      "$<$<OR:$<CONFIG:Release>,$<CONFIG:RelWithDebInfo>>:-ffunction-sections;-fdata-sections>"
    )
    if(MEOWO_LTO_FLAG)
      target_compile_options(meowo_sqlite3 PRIVATE "$<$<CONFIG:Release>:${MEOWO_LTO_FLAG}>")
    endif()
  endif()
  set_target_properties(meowo_sqlite3 PROPERTIES POSITION_INDEPENDENT_CODE ON)
  set(MEOWO_SQLITE_TARGET meowo_sqlite3)
else()
  find_package(SQLite3 REQUIRED)
  find_package(ZLIB REQUIRED)
  set(MEOWO_SQLITE_TARGET SQLite::SQLite3)
endif()

set(MEOWO_CORE_SOURCES
  src/core.cpp
  src/workspace.cpp
  src/workspace_schema.cpp
  src/blob_store.cpp
  src/package_io.cpp
  src/sync_engine.cpp
  src/todo_memo_ops.cpp
  src/outline_ops.cpp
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
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_openjpeg.a"
      "${MEOWO_MUPDF_ANDROID_OBJ}/libmupdf_thirdparty_brotli.a"
    )
    # Optional legacy archives when linking against an untrimmed MuPDF build
    # where FZ_ENABLE_JS / FZ_ENABLE_DOCX_OUTPUT were still enabled.
    foreach(opt_lib IN ITEMS
        libmupdf_thirdparty_mujs.a
        libmupdf_thirdparty_extract.a)
      if(EXISTS "${MEOWO_MUPDF_ANDROID_OBJ}/${opt_lib}")
        list(APPEND MEOWO_MUPDF_LIBS "${MEOWO_MUPDF_ANDROID_OBJ}/${opt_lib}")
      endif()
    endforeach()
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

  list(APPEND MEOWO_CORE_SOURCES
    src/mupdf_import.cpp
    src/mupdf_export.cpp
    src/mupdf_reader.cpp
    src/mupdf_sysfont.cpp
  )
endif()

# Compile core objects once so libmeowo_core.so can strictly hide all non-C-ABI
# symbols via meowo_core.map while meowo_core_tests links internal C++ objects
# cleanly.
add_library(meowo_core_obj OBJECT ${MEOWO_CORE_SOURCES})
target_include_directories(meowo_core_obj
  PUBLIC include
  PRIVATE src ../../../third_party
)
target_link_libraries(meowo_core_obj PRIVATE ${MEOWO_SQLITE_TARGET})
target_compile_definitions(meowo_core_obj PRIVATE MEOWO_CORE_BUILD)
if(MSVC)
  target_compile_options(meowo_core_obj PRIVATE /W4 /utf-8)
else()
  target_compile_options(meowo_core_obj PRIVATE
    -Wall -Wextra -Wpedantic
    "$<$<OR:$<CONFIG:Release>,$<CONFIG:RelWithDebInfo>>:-ffunction-sections;-fdata-sections>"
  )
  if(MEOWO_LTO_FLAG)
    target_compile_options(meowo_core_obj PRIVATE "$<$<CONFIG:Release>:${MEOWO_LTO_FLAG}>")
  endif()

  # Optimize cold JSON / control-plane translation units for size (-Os) while
  # keeping hot ink / SQLite / render paths at -O3.
  set_source_files_properties(
    src/workspace.cpp
    src/todo_memo_ops.cpp
    src/outline_ops.cpp
    src/package_io.cpp
    src/vault_backup.cpp
    src/sync_engine.cpp
    src/markdown_export.cpp
    PROPERTIES COMPILE_OPTIONS "$<$<CONFIG:Release>:-Os>"
  )
  set_source_files_properties(
    src/document_store.cpp
    src/book_session_cache.cpp
    src/common/sqlite.cpp
    PROPERTIES COMPILE_OPTIONS "$<$<CONFIG:Release>:-O3>"
  )
endif()

if(MEOWO_WITH_MUPDF)
  target_include_directories(meowo_core_obj PRIVATE "${MEOWO_MUPDF_ROOT}/include")
  target_compile_definitions(meowo_core_obj PRIVATE MEOWO_HAS_MUPDF=1)
endif()

add_library(meowo_core SHARED $<TARGET_OBJECTS:meowo_core_obj>)
target_include_directories(meowo_core PUBLIC include)
target_link_libraries(meowo_core PRIVATE ${MEOWO_SQLITE_TARGET})

if(MEOWO_WITH_MUPDF)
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

if(NOT MSVC AND NOT APPLE)
  set(MEOWO_VERSION_SCRIPT "${CMAKE_CURRENT_SOURCE_DIR}/meowo_core.map")
  target_link_options(meowo_core PRIVATE
    "$<$<OR:$<CONFIG:Release>,$<CONFIG:RelWithDebInfo>>:-Wl,--gc-sections>"
    "-Wl,--exclude-libs,ALL"
    "-Wl,--version-script=${MEOWO_VERSION_SCRIPT}"
  )
  set_property(TARGET meowo_core APPEND PROPERTY LINK_DEPENDS "${MEOWO_VERSION_SCRIPT}")
  if(MEOWO_LTO_FLAG)
    target_link_options(meowo_core PRIVATE "$<$<CONFIG:Release>:${MEOWO_LTO_FLAG}>")
  endif()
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
    $<TARGET_OBJECTS:meowo_core_obj>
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
    tests/outline_test.cpp
  )
  target_include_directories(meowo_core_tests PRIVATE include ../../../third_party src tests)
  target_compile_definitions(meowo_core_tests PRIVATE
    MEOWO_TEST_FIXTURES_DIR="${CMAKE_CURRENT_SOURCE_DIR}/tests/fixtures")
  target_link_libraries(meowo_core_tests PRIVATE GTest::gtest_main ${MEOWO_SQLITE_TARGET} ZLIB::ZLIB)
  target_compile_options(meowo_core_tests PRIVATE -Wall -Wextra -Wpedantic)
  if(MEOWO_LTO_FLAG)
    target_link_options(meowo_core_tests PRIVATE "$<$<CONFIG:Release>:${MEOWO_LTO_FLAG}>")
  endif()
  if(MEOWO_WITH_MUPDF)
    target_include_directories(meowo_core_tests PRIVATE "${MEOWO_MUPDF_ROOT}/include")
    target_compile_definitions(meowo_core_tests PRIVATE MEOWO_HAS_MUPDF=1)
    target_link_libraries(meowo_core_tests PRIVATE ${MEOWO_MUPDF_LIBS} m pthread dl)
  endif()
  add_test(NAME meowo_core_tests COMMAND meowo_core_tests)

  add_executable(meowo_core_bench tests/bench.cpp)
  target_include_directories(meowo_core_bench PRIVATE ../../../third_party include)
  target_compile_definitions(meowo_core_bench PRIVATE
    MEOWO_TEST_FIXTURES_DIR="${CMAKE_CURRENT_SOURCE_DIR}/tests/fixtures")
  target_link_libraries(meowo_core_bench PRIVATE meowo_core ${MEOWO_SQLITE_TARGET})
  target_compile_options(meowo_core_bench PRIVATE -Wall -Wextra -Wpedantic)

  add_executable(meowo_stress_large_pdf tests/stress_pdf.cpp)
  target_include_directories(meowo_stress_large_pdf PRIVATE ../../../third_party include)
  target_link_libraries(meowo_stress_large_pdf PRIVATE meowo_core ${MEOWO_SQLITE_TARGET})
  target_compile_options(meowo_stress_large_pdf PRIVATE -Wall -Wextra -Wpedantic)
endif()

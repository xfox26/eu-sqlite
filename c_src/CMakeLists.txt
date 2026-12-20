cmake_minimum_required(VERSION 3.16)

project(eusqlite
    VERSION 0.1.0
    LANGUAGES C
)

set(CMAKE_C_STANDARD 99)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS ON)

# Pinned official SQLite 3.x amalgamation (Public Domain; see RISK-040)
# Confirmed from https://www.sqlite.org/download.html
set(EUSQLITE_SQLITE_VERSION "3.55.0")
set(EUSQLITE_SQLITE_URL "https://www.sqlite.org/2026/sqlite-amalgamation-3550000.zip")
set(EUSQLITE_SQLITE_SHA3_256 "d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214")
set(EUSQLITE_SQLITE_SHA256 "c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782")
set(EUSQLITE_SQLITE_DIR "" CACHE PATH "Optional local path to an unpacked SQLite amalgamation directory for offline builds")

option(EUSQLITE_BUILD_TESTS "Build C smoke tests" ON)
option(EUSQLITE_ENABLE_ASAN "Enable AddressSanitizer and UndefinedBehaviorSanitizer" OFF)
option(EUSQLITE_ENABLE_TSAN "Enable ThreadSanitizer" OFF)

if(EUSQLITE_ENABLE_ASAN AND EUSQLITE_ENABLE_TSAN)
    message(FATAL_ERROR "EUSQLITE_ENABLE_ASAN and EUSQLITE_ENABLE_TSAN cannot be enabled simultaneously.")
endif()

if(EUSQLITE_SQLITE_DIR)
    if(NOT EXISTS "${EUSQLITE_SQLITE_DIR}/sqlite3.c" OR NOT EXISTS "${EUSQLITE_SQLITE_DIR}/sqlite3.h")
        message(FATAL_ERROR "EUSQLITE_SQLITE_DIR must contain sqlite3.c and sqlite3.h: ${EUSQLITE_SQLITE_DIR}")
    endif()
    set(SQLITE_SRC_DIR "${EUSQLITE_SQLITE_DIR}")
else()
    include(FetchContent)
    FetchContent_Declare(
        sqlite_amalgamation
        URL "${EUSQLITE_SQLITE_URL}"
        URL_HASH "SHA3_256=${EUSQLITE_SQLITE_SHA3_256}"
        DOWNLOAD_EXTRACT_TIMESTAMP TRUE
        SOURCE_SUBDIR eusqlite_skip_upstream_cmake
    )
    FetchContent_MakeAvailable(sqlite_amalgamation)
    set(SQLITE_SRC_DIR "${sqlite_amalgamation_SOURCE_DIR}")
endif()

# Shared sanitizer flags helper
set(EUSQLITE_SAN_FLAGS "")
if(EUSQLITE_ENABLE_ASAN)
    list(APPEND EUSQLITE_SAN_FLAGS -fsanitize=address,undefined -fno-omit-frame-pointer -g -O1)
elseif(EUSQLITE_ENABLE_TSAN)
    list(APPEND EUSQLITE_SAN_FLAGS -fsanitize=thread -fno-omit-frame-pointer -g -O1)
endif()

# Internal SQLite static object (hidden visibility so only EUSQLITE_API symbols are exported)
add_library(sqlite3_internal STATIC
    "${SQLITE_SRC_DIR}/sqlite3.c"
)
target_include_directories(sqlite3_internal PUBLIC "${SQLITE_SRC_DIR}")
target_compile_definitions(sqlite3_internal PUBLIC
    SQLITE_THREADSAFE=1
    SQLITE_ENABLE_FTS5
    SQLITE_ENABLE_RTREE
    SQLITE_ENABLE_MATH_FUNCTIONS
    SQLITE_ENABLE_DBSTAT_VTAB
    SQLITE_DEFAULT_WAL_SYNCHRONOUS=1
    SQLITE_DEFAULT_FOREIGN_KEYS=1
    SQLITE_DQS=0
)
if(NOT WIN32 AND NOT MSVC)
    # Keep all sqlite3_* symbols internal to libeusqlite.so (export only EUSQLITE_API).
    target_compile_definitions(sqlite3_internal PUBLIC
        "SQLITE_API=__attribute__((visibility(\"hidden\")))"
    )
    target_compile_options(sqlite3_internal PRIVATE -pthread)
endif()
if(MINGW)
    target_compile_definitions(sqlite3_internal PUBLIC _WIN32_WINNT=0x0600)
endif()
set_target_properties(sqlite3_internal PROPERTIES
    POSITION_INDEPENDENT_CODE ON
    C_VISIBILITY_PRESET hidden
)
if(EUSQLITE_SAN_FLAGS)
    target_compile_options(sqlite3_internal PRIVATE ${EUSQLITE_SAN_FLAGS})
endif()

# Self-contained shared library: libeusqlite.so (Linux) / eusqlite.dll (Windows)
add_library(eusqlite SHARED
    eusqlite.c
)
target_include_directories(eusqlite
    PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}"
    PRIVATE "${SQLITE_SRC_DIR}"
)
target_compile_definitions(eusqlite PRIVATE EUSQLITE_EXPORTS)
target_link_libraries(eusqlite PRIVATE sqlite3_internal)

set_target_properties(eusqlite PROPERTIES
    OUTPUT_NAME "eusqlite"
    PREFIX "${CMAKE_SHARED_LIBRARY_PREFIX}"
    C_STANDARD 11
    C_STANDARD_REQUIRED ON
    C_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
    VERSION "${PROJECT_VERSION}"
    SOVERSION "${PROJECT_VERSION_MAJOR}"
)

if(MSVC)
    target_compile_options(eusqlite PRIVATE /W4)
else()
    target_compile_options(eusqlite PRIVATE -Wall -Wextra -Wpedantic)
endif()

if(WIN32)
    # Canonical bundle name is eusqlite.dll (no lib prefix on MinGW)
    set_target_properties(eusqlite PROPERTIES PREFIX "")
    if(MINGW)
        target_compile_definitions(eusqlite PRIVATE _WIN32_WINNT=0x0600)
        target_link_options(eusqlite PRIVATE -static-libgcc -Wl,--kill-at)
    endif()
else()
    target_compile_options(eusqlite PRIVATE -pthread)
    target_link_options(eusqlite PRIVATE -pthread)
    target_link_libraries(eusqlite PRIVATE m dl)
endif()

if(EUSQLITE_SAN_FLAGS)
    target_compile_options(eusqlite PRIVATE ${EUSQLITE_SAN_FLAGS})
    target_link_options(eusqlite PRIVATE ${EUSQLITE_SAN_FLAGS})
endif()

if(EUSQLITE_BUILD_TESTS)
    enable_testing()
    add_executable(test_smoke test_smoke.c)
    target_include_directories(test_smoke PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
    target_link_libraries(test_smoke PRIVATE eusqlite)
    if(NOT MSVC)
        target_compile_options(test_smoke PRIVATE -Wall -Wextra -Wpedantic)
    endif()
    if(WIN32 AND MINGW)
        target_link_options(test_smoke PRIVATE -static-libgcc)
    elseif(NOT WIN32)
        target_compile_options(test_smoke PRIVATE -pthread)
        target_link_options(test_smoke PRIVATE -pthread)
    endif()
    if(EUSQLITE_SAN_FLAGS)
        target_compile_options(test_smoke PRIVATE ${EUSQLITE_SAN_FLAGS})
        target_link_options(test_smoke PRIVATE ${EUSQLITE_SAN_FLAGS})
    endif()
    add_test(NAME test_smoke COMMAND test_smoke)

    add_executable(test_threads test_threads.c)
    target_include_directories(test_threads PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
    target_link_libraries(test_threads PRIVATE eusqlite)
    set_target_properties(test_threads PROPERTIES
        C_STANDARD 11
        C_STANDARD_REQUIRED ON
    )
    if(NOT MSVC)
        target_compile_options(test_threads PRIVATE -Wall -Wextra -Wpedantic)
    endif()
    if(WIN32 AND MINGW)
        target_link_options(test_threads PRIVATE -static-libgcc)
    elseif(NOT WIN32)
        target_compile_options(test_threads PRIVATE -pthread)
        target_link_options(test_threads PRIVATE -pthread)
    endif()
    if(EUSQLITE_SAN_FLAGS)
        target_compile_options(test_threads PRIVATE ${EUSQLITE_SAN_FLAGS})
        target_link_options(test_threads PRIVATE ${EUSQLITE_SAN_FLAGS})
    endif()
    add_test(NAME test_threads COMMAND test_threads)
endif()

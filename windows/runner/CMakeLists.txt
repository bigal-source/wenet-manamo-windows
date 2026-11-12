cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# sqflite_common_ffi 2.3.x loads sqlite3.dll from beside the executable in
# release builds. Copy the DLL shipped with the resolved Pub package so it is
# included in both the Release folder and the MSIX package.
if(DEFINED ENV{PUB_CACHE} AND NOT "$ENV{PUB_CACHE}" STREQUAL "")
  file(TO_CMAKE_PATH "$ENV{PUB_CACHE}" DART_PUB_CACHE)
else()
  file(TO_CMAKE_PATH "$ENV{LOCALAPPDATA}/Pub/Cache" DART_PUB_CACHE)
endif()

file(GLOB SQLITE3_DLL_CANDIDATES
  LIST_DIRECTORIES false
  "${DART_PUB_CACHE}/hosted/pub.dev/sqflite_common_ffi-*/lib/src/windows/sqlite3.dll"
)
if(NOT SQLITE3_DLL_CANDIDATES)
  message(FATAL_ERROR
    "sqlite3.dll was not found in the Pub cache. Run 'flutter pub get' before building.")
endif()
if(CMAKE_VERSION VERSION_GREATER_EQUAL "3.18")
  list(SORT SQLITE3_DLL_CANDIDATES COMPARE NATURAL ORDER DESCENDING)
else()
  list(SORT SQLITE3_DLL_CANDIDATES ORDER DESCENDING)
endif()
list(GET SQLITE3_DLL_CANDIDATES 0 SQLITE3_DLL_PATH)

add_custom_command(TARGET ${BINARY_NAME} POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "${SQLITE3_DLL_PATH}"
    "$<TARGET_FILE_DIR:${BINARY_NAME}>/sqlite3.dll"
  COMMENT "Copying sqlite3.dll for sqflite_common_ffi"
  VERBATIM
)

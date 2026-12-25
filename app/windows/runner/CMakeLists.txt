cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Link the same compiled runner into the app and the desktop tests.
add_library(runner_common OBJECT
  "core.cpp"
  "display.cpp"
  "files.cpp"
  "pill_drawing.cpp"
  "pill_state.cpp"
  "pill_window.cpp"
  "player.cpp"
  "result_window.cpp"
  "texts.cpp"
  "tray.cpp"
  "window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)
apply_standard_settings(runner_common)
target_compile_features(runner_common PUBLIC cxx_std_20)
target_compile_options(runner_common PUBLIC /utf-8)
target_compile_options(runner_common PRIVATE /MP)
target_compile_definitions(runner_common PUBLIC NOMINMAX)
target_include_directories(runner_common PUBLIC
  "${CMAKE_CURRENT_SOURCE_DIR}" "${CMAKE_SOURCE_DIR}" "${REPOSITORY}/crates/bridge/include")
target_link_libraries(runner_common PUBLIC
  flutter flutter_wrapper_app "${CORE_DIR}/offhand_bridge.dll.lib"
  d2d1 dwmapi dwrite icu shcore uxtheme windowsapp)
add_dependencies(runner_common flutter_assemble)

add_executable(${BINARY_NAME} WIN32 "main.cpp")
add_executable(runner_test EXCLUDE_FROM_ALL "../test/runner_test.cpp")
foreach(target IN ITEMS ${BINARY_NAME} runner_test)
  apply_standard_settings(${target})
  target_link_libraries(${target} PRIVATE runner_common)
  target_sources(${target} PRIVATE "Runner.rc" "runner.exe.manifest")
  target_compile_definitions(${target} PRIVATE
    "FLUTTER_VERSION=\"${FLUTTER_VERSION}\""
    "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}"
    "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}"
    "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}"
    "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")
endforeach()
target_link_libraries(runner_test PRIVATE gdiplus)

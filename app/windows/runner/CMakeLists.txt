cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "core.cpp"
  "files.cpp"
  "main.cpp"
  "pill_drawing.cpp"
  "pill_state.cpp"
  "pill_window.cpp"
  "player.cpp"
  "texts.cpp"
  "tray.cpp"
  "window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})
target_compile_features(${BINARY_NAME} PRIVATE cxx_std_20)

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
target_link_libraries(${BINARY_NAME} PRIVATE "${CORE_DIR}/offhand_bridge.dll.lib")
target_link_libraries(${BINARY_NAME} PRIVATE d2d1 dwmapi dwrite icu shcore windowsapp)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
target_include_directories(${BINARY_NAME} PRIVATE "${REPOSITORY}/crates/bridge/include")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Shows the pill in every state and clicks on it. Only CI builds this.
add_executable(pill_test EXCLUDE_FROM_ALL
  "../test/pill_test.cpp"
  "pill_drawing.cpp"
  "pill_state.cpp"
  "pill_window.cpp"
  "texts.cpp"
  "runner.exe.manifest"
)
apply_standard_settings(pill_test)
target_compile_features(pill_test PRIVATE cxx_std_20)
target_compile_definitions(pill_test PRIVATE NOMINMAX)
target_include_directories(pill_test PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}" "${REPOSITORY}/crates/bridge/include")
target_link_libraries(pill_test PRIVATE
  "${CORE_DIR}/offhand_bridge.dll.lib"
  d2d1 dwrite gdiplus icu shcore windowsapp)

# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(skilldeck LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "SkillDeck")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  # Read sources as UTF-8. Otherwise MSVC uses the system code page, and on
  # Chinese Windows plugin sources raise C4819, which /WX turns into C2220.
  target_compile_options(${TARGET} PRIVATE /utf-8)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Flutter forwards DART_DEFINES as a comma-separated list of base64 values.
# U0tJTExERUNLX0VOVj1zdGFnaW5n is SKILLDECK_ENV=staging. The generated config
# publishes its version variables with PARENT_SCOPE, so it is read inside a
# function: included at the top level it warns that there is no parent scope.
# FLUTTER_ROOT is passed back for the CLI build below.
function(skilldeck_detect_staging result)
  include("${FLUTTER_MANAGED_DIR}/ephemeral/generated_config.cmake")
  set(staging OFF)
  foreach(setting IN LISTS FLUTTER_TOOL_ENVIRONMENT)
    if(setting MATCHES "^DART_DEFINES=([^,]*,)*U0tJTExERUNLX0VOVj1zdGFnaW5n(,|$)")
      set(staging ON)
    endif()
  endforeach()
  set(${result} ${staging} PARENT_SCOPE)
  set(FLUTTER_ROOT "${FLUTTER_ROOT}" PARENT_SCOPE)
endfunction()
skilldeck_detect_staging(SKILLDECK_STAGING)

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)

# === SkillDeck CLI ===
# Agents drive SkillDeck through the skilldeck CLI (ADR-0111). It ships in a
# cli\ subfolder, never beside SkillDeck.exe: Windows file names are
# case-insensitive, so skilldeck.exe there would overwrite the App. The App
# copies it to %USERPROFILE%\.skilldeck\bin on launch so Agents have a stable
# path. A compile failure fails the build, so a
# release never ships without it.
set(SKILLDECK_CLI_PACKAGE "${CMAKE_CURRENT_SOURCE_DIR}/../../packages/skilldeck_cli")
set(SKILLDECK_CLI_EXE "${CMAKE_BINARY_DIR}/skilldeck_cli/skilldeck.exe")
set(SKILLDECK_DART "${FLUTTER_ROOT}/bin/cache/dart-sdk/bin/dart.exe")
file(GLOB_RECURSE SKILLDECK_CLI_SOURCES CONFIGURE_DEPENDS
  "${SKILLDECK_CLI_PACKAGE}/bin/*.dart"
  "${SKILLDECK_CLI_PACKAGE}/lib/*.dart")
add_custom_command(
  OUTPUT "${SKILLDECK_CLI_EXE}"
  # The CLI lockfile pins pub.dev even when the App resolves through a mirror.
  COMMAND "${CMAKE_COMMAND}" -E env PUB_HOSTED_URL=https://pub.dev
    "${SKILLDECK_DART}" --suppress-analytics pub get --enforce-lockfile
  COMMAND "${SKILLDECK_DART}" --suppress-analytics compile exe
    bin/skilldeck.dart -o "${SKILLDECK_CLI_EXE}"
  WORKING_DIRECTORY "${SKILLDECK_CLI_PACKAGE}"
  DEPENDS ${SKILLDECK_CLI_SOURCES}
    "${SKILLDECK_CLI_PACKAGE}/pubspec.yaml"
    "${SKILLDECK_CLI_PACKAGE}/pubspec.lock"
  COMMENT "Compiling the skilldeck CLI"
  VERBATIM)
add_custom_target(skilldeck_cli DEPENDS "${SKILLDECK_CLI_EXE}")
add_dependencies(${BINARY_NAME} skilldeck_cli)
install(FILES "${SKILLDECK_CLI_EXE}" DESTINATION "${CMAKE_INSTALL_PREFIX}/cli"
  COMPONENT Runtime)

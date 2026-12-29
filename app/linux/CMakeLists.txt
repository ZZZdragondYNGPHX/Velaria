# Project-level configuration.
cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "velaria")
# The unique GTK application identifier for this application. See:
# https://wiki.gnome.org/HowDoI/ChooseApplicationID
set(APPLICATION_ID "app.velaria.velaria")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(SET CMP0063 NEW)

# Load bundled libraries from the lib/ directory relative to the binary.
set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")

# Root filesystem for cross-building.
if(FLUTTER_TARGET_PLATFORM_SYSROOT)
  set(CMAKE_SYSROOT ${FLUTTER_TARGET_PLATFORM_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH ${CMAKE_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
  set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
endif()

# Define build configuration options.
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE "Debug" CACHE
    STRING "Flutter build mode" FORCE)
  set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
    "Debug" "Profile" "Release")
endif()

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_14)
  target_compile_options(${TARGET} PRIVATE -Wall -Werror)
  target_compile_options(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:-O3>")
  target_compile_definitions(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:NDEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# System-level dependencies.
find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Only the install-generated bundle's copy of the executable will launch
# correctly, since the resources must in the right relative locations. To avoid
# people trying to run the unbundled copy, put it in a subdirectory instead of
# the default top-level location.
set_target_properties(${BINARY_NAME}
  PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/intermediates_do_not_run"
)


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# By default, "installing" just makes a relocatable bundle in the build
# directory.
set(BUILD_BUNDLE_DIR "${PROJECT_BINARY_DIR}/bundle")
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

# Start with a clean build bundle directory every time.
install(CODE "
  file(REMOVE_RECURSE \"${BUILD_BUNDLE_DIR}/\")
  " COMPONENT Runtime)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}/lib")
set(INSTALL_BUNDLE_TOOLS_DIR "${CMAKE_INSTALL_PREFIX}/tools")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

foreach(bundled_library ${PLUGIN_BUNDLED_LIBRARIES})
  install(FILES "${bundled_library}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endforeach(bundled_library)

# Keep the small WAV playback path with the application. The shared GStreamer
# runtime remains a system library; users do not need to install codec packs.
find_program(GST_INSPECT gst-inspect-1.0 REQUIRED)
set(AUDIO_PLUGIN_RECORDS "")
foreach(audio_plugin wavparse autodetect pulseaudio audiofx)
  execute_process(COMMAND "${GST_INSPECT}" --plugin "${audio_plugin}"
    RESULT_VARIABLE plugin_result OUTPUT_VARIABLE plugin_info)
  string(REGEX MATCH "Filename[ \t]+([^\r\n]+)" plugin_filename "${plugin_info}")
  if(NOT plugin_result EQUAL 0 OR NOT EXISTS "${CMAKE_MATCH_1}")
    message(FATAL_ERROR "Build dependency missing: GStreamer ${audio_plugin} (gst-plugins-good).")
  endif()
  install(FILES "${CMAKE_MATCH_1}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}/gstreamer-1.0"
    COMPONENT Runtime)
  string(REGEX MATCH "Version[ \t]+([0-9.]+)" plugin_version "${plugin_info}")
  if(AUDIO_PLUGIN_RECORDS)
    string(APPEND AUDIO_PLUGIN_RECORDS ",\n")
  endif()
  string(APPEND AUDIO_PLUGIN_RECORDS "  {\"name\": \"${audio_plugin}\", \"version\": \"${CMAKE_MATCH_1}\"}")
endforeach(audio_plugin)
file(WRITE "${CMAKE_BINARY_DIR}/audio-plugins.json" "[\n${AUDIO_PLUGIN_RECORDS}\n]\n")
install(FILES "${CMAKE_BINARY_DIR}/audio-plugins.json" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# record_linux captures a PCM stream with these client tools. Copy the real
# executable behind parecord's usual pacat symlink under the requested name.
set(AUDIO_TOOL_RECORDS "")
foreach(audio_tool parecord pactl)
  find_program(AUDIO_TOOL_${audio_tool} NAMES "${audio_tool}" REQUIRED)
  get_filename_component(audio_tool_binary "${AUDIO_TOOL_${audio_tool}}" REALPATH)
  execute_process(COMMAND "${AUDIO_TOOL_${audio_tool}}" --version
    RESULT_VARIABLE tool_result OUTPUT_VARIABLE tool_info)
  string(REGEX MATCH "^[^ \r\n]+[ \t]+([0-9]+\\.[0-9]+(\\.[0-9]+)?(-[0-9]+-g[0-9a-f]+)?)" tool_version "${tool_info}")
  if(NOT tool_result EQUAL 0 OR NOT tool_version)
    message(FATAL_ERROR "Build dependency missing: PulseAudio ${audio_tool} client tool.")
  endif()
  install(PROGRAMS "${audio_tool_binary}" DESTINATION "${INSTALL_BUNDLE_TOOLS_DIR}"
    RENAME "${audio_tool}" COMPONENT Runtime)
  if(AUDIO_TOOL_RECORDS)
    string(APPEND AUDIO_TOOL_RECORDS ",\n")
  endif()
  string(APPEND AUDIO_TOOL_RECORDS "  {\"name\": \"${audio_tool}\", \"version\": \"${CMAKE_MATCH_1}\"}")
endforeach(audio_tool)
file(WRITE "${CMAKE_BINARY_DIR}/audio-tools.json" "[\n${AUDIO_TOOL_RECORDS}\n]\n")
install(FILES "${CMAKE_BINARY_DIR}/audio-tools.json" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Build only the offline H.264/AAC decoder path. Its FFmpeg SONAMEs are distinct
# from the host's libraries; a system GPL build cannot satisfy these imports.
if(DEFINED ENV{VELARIA_FRONTEND_BUILD})
  set(VIDEO_CODECS_ROOT "$ENV{VELARIA_FRONTEND_BUILD}/video-codecs")
else()
  get_filename_component(WORKSPACE_PARENT "${CMAKE_SOURCE_DIR}/../../.." ABSOLUTE)
  set(VIDEO_CODECS_ROOT "${WORKSPACE_PARENT}/VelariaBuild/frontend/video-codecs")
endif()
execute_process(COMMAND bash "${CMAKE_SOURCE_DIR}/../../scripts/app/build_video_codecs.sh"
  RESULT_VARIABLE video_build_result OUTPUT_VARIABLE video_build_output
  ERROR_VARIABLE video_build_error)
if(NOT video_build_result EQUAL 0)
  message(FATAL_ERROR "Video codecs could not be built. See ${VIDEO_CODECS_ROOT}/build.log\n${video_build_output}\n${video_build_error}")
endif()
set(VIDEO_PREFIX "${VIDEO_CODECS_ROOT}/prefix")
file(GLOB VIDEO_LIBRARIES "${VIDEO_PREFIX}/lib/lib*-vela-video.so*")
install(FILES ${VIDEO_LIBRARIES} DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)
install(FILES
  "${VIDEO_PREFIX}/lib/gstreamer-1.0/libgstlibav.so"
  "${VIDEO_PREFIX}/lib/gstreamer-1.0/libgstisomp4.so"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}/gstreamer-1.0" COMPONENT Runtime)
install(DIRECTORY "${VIDEO_PREFIX}/share/velaria/"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}/video-codecs" COMPONENT Runtime)

set(VIDEO_PLUGIN_RECORDS "")
foreach(video_plugin coreelements app playback typefindfunctions videoconvertscale videoparsersbad audioconvert audioresample)
  execute_process(COMMAND "${GST_INSPECT}" --plugin "${video_plugin}"
    RESULT_VARIABLE plugin_result OUTPUT_VARIABLE plugin_info)
  string(REGEX MATCH "Filename[ \t]+([^\r\n]+)" plugin_filename "${plugin_info}")
  if(NOT plugin_result EQUAL 0 OR NOT EXISTS "${CMAKE_MATCH_1}")
    message(FATAL_ERROR "Build dependency missing: GStreamer ${video_plugin}.")
  endif()
  install(FILES "${CMAKE_MATCH_1}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}/gstreamer-1.0"
    COMPONENT Runtime)
  string(REGEX MATCH "Version[ \t]+([0-9.]+)" plugin_version "${plugin_info}")
  set(video_plugin_version "${CMAKE_MATCH_1}")
  string(REGEX MATCH "Source module[ \t]+([^\r\n]+)" plugin_source "${plugin_info}")
  if(VIDEO_PLUGIN_RECORDS)
    string(APPEND VIDEO_PLUGIN_RECORDS ",\n")
  endif()
  string(APPEND VIDEO_PLUGIN_RECORDS "  {\"name\": \"${video_plugin}\", \"version\": \"${video_plugin_version}\", \"source\": \"${CMAKE_MATCH_1}\"}")
endforeach()
file(WRITE "${CMAKE_BINARY_DIR}/video-plugins.json" "[\n${VIDEO_PLUGIN_RECORDS}\n]\n")
install(FILES "${CMAKE_BINARY_DIR}/video-plugins.json"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/linux/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# 随应用安装本机服务库。开发时通过 VELARIA_NATIVE_LIBRARY 指定已构建的库，
# 构建产物位于源码目录外；未指定时应用在运行时按环境变量加载。
if(DEFINED ENV{VELARIA_NATIVE_LIBRARY} AND EXISTS "$ENV{VELARIA_NATIVE_LIBRARY}")
  install(FILES "$ENV{VELARIA_NATIVE_LIBRARY}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
if(NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

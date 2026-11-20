cmake_minimum_required(VERSION 3.14)
project(comicnotes_editorial_native LANGUAGES CXX)
cmake_policy(VERSION 3.14...3.25)

# Only the SDK loader is linked. EPUB uses the system's Evergreen runtime.
include(FetchContent)
FetchContent_Declare(
  manjian_webview2_sdk
  URL https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/1.0.2903.40/microsoft.web.webview2.1.0.2903.40.nupkg
  DOWNLOAD_NAME microsoft.web.webview2.1.0.2903.40.zip
  URL_HASH SHA256=ef128016dd1e51c59178c827ed5b8aa3322c57afa8675d930f8109505542ad74
)
FetchContent_MakeAvailable(manjian_webview2_sdk)

if(CMAKE_GENERATOR_PLATFORM MATCHES "^[Aa][Rr][Mm]64")
  set(WEBVIEW2_ARCH arm64)
else()
  set(WEBVIEW2_ARCH x64)
endif()
set(WEBVIEW2_NATIVE "${manjian_webview2_sdk_SOURCE_DIR}/build/native")

set(PLUGIN_NAME comicnotes_editorial_native_plugin)
add_library(${PLUGIN_NAME} SHARED
  comic_notes_editorial_plugin_c_api.cpp
  editorial_service.cpp
  epub_service.cpp
  pdf_service.cpp
  text_recognition.cpp
)
apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_STANDARD 20)
target_compile_options(${PLUGIN_NAME} PRIVATE /EHsc /utf-8)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL NOMINMAX)
target_include_directories(${PLUGIN_NAME}
  INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include"
  PRIVATE "${WEBVIEW2_NATIVE}/include"
)
target_link_libraries(${PLUGIN_NAME} PRIVATE
  flutter flutter_wrapper_plugin
  advapi32 bcrypt ole32 shlwapi version windowsapp
  "${WEBVIEW2_NATIVE}/${WEBVIEW2_ARCH}/WebView2LoaderStatic.lib"
)

install(FILES
  "${manjian_webview2_sdk_SOURCE_DIR}/LICENSE.txt"
  "${manjian_webview2_sdk_SOURCE_DIR}/NOTICE.txt"
  DESTINATION "$<TARGET_FILE_DIR:${BINARY_NAME}>/licenses/WebView2"
  COMPONENT Runtime
)

set(comicnotes_editorial_native_bundled_libraries "" PARENT_SCOPE)

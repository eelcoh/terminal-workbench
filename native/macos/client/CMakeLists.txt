cmake_minimum_required(VERSION 3.22)
project(BandMacClient LANGUAGES C CXX OBJCXX)

# Band's native macOS client. It shares the runtime, the session service and
# libghostty-vt with the Qt client; nothing here is built on Linux.
set(CMAKE_OBJCXX_STANDARD 20)
set(CMAKE_OBJCXX_STANDARD_REQUIRED ON)
set(VT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../.local/runtime-vt")
if(NOT EXISTS "${VT_ROOT}/lib/libghostty-vt.a")
    message(FATAL_ERROR "libghostty-vt is missing in ${VT_ROOT}; run `just runtime-build` first")
endif()

set(APPKIT_SOURCES main.mm AppDelegate.mm Applications.mm Commands.mm SidebarController.mm StripController.mm SessionService.mm
    HostPanes.mm SSHSession.mm SSHWorkspaceStore.mm ViewState.mm Workspace.mm Pane.mm PaneCard.mm TerminalView.mm)
add_executable(band-mac ${APPKIT_SOURCES}
    Settings.c ../../../clients/shared/search_bridge.c)
target_include_directories(band-mac PRIVATE "${VT_ROOT}/include" "${CMAKE_CURRENT_SOURCE_DIR}/../../../clients/shared")
# The bundled terminal fonts, from the checkout until the app is packaged.
target_compile_definitions(band-mac PRIVATE BAND_FONTS_DIR="${CMAKE_CURRENT_SOURCE_DIR}/../../../fonts")
set_source_files_properties(${APPKIT_SOURCES}
    PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
target_compile_options(band-mac PRIVATE -Wall -Wno-unused-function)
target_link_libraries(band-mac PRIVATE "${VT_ROOT}/lib/libghostty-vt.a"
    "-framework AppKit" "-framework CoreText" "-framework QuartzCore")

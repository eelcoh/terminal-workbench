cmake_minimum_required(VERSION 3.22)
project(BandMacClient LANGUAGES CXX OBJCXX)

# Band's native macOS client. It shares the runtime, the session service and
# libghostty-vt with the Qt client; nothing here is built on Linux.
set(CMAKE_OBJCXX_STANDARD 20)
set(CMAKE_OBJCXX_STANDARD_REQUIRED ON)
set(VT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../.local/runtime-vt")
if(NOT EXISTS "${VT_ROOT}/lib/libghostty-vt.a")
    message(FATAL_ERROR "libghostty-vt is missing in ${VT_ROOT}; run `just runtime-build` first")
endif()

add_executable(band-mac
    main.mm AppDelegate.mm SidebarController.mm StripController.mm Workspace.mm PaneCard.mm TerminalView.mm)
target_include_directories(band-mac PRIVATE "${VT_ROOT}/include")
target_compile_options(band-mac PRIVATE -fobjc-arc -Wall -Wno-unused-function)
target_link_libraries(band-mac PRIVATE "${VT_ROOT}/lib/libghostty-vt.a"
    "-framework AppKit" "-framework CoreText" "-framework QuartzCore")

cmake_minimum_required(VERSION 3.22)
project(WorkbenchInputProbe LANGUAGES C CXX)
include_directories("${CMAKE_CURRENT_SOURCE_DIR}/../../clients/shared")
if(APPLE)
    enable_language(OBJCXX)
endif()
set(CMAKE_CXX_STANDARD 17)
# The QML export script feeds the Mac bundler. Linux exercises module copying,
# without making a standalone Linux distribution or relocating ELF libraries.
if(UNIX AND NOT APPLE)
    set(QT_DEPLOY_FORCE_ADJUST_RPATHS OFF)
endif()
find_package(Qt6 6.8 REQUIRED COMPONENTS Quick QuickControls2)
qt_standard_project_setup()
qt_add_executable(workbench-input-probe main.cpp)
qt_add_resources(workbench-input-probe "probe" PREFIX "/" FILES Main.qml)
target_link_libraries(workbench-input-probe PRIVATE Qt6::Quick Qt6::QuickControls2)
set_target_properties(workbench-input-probe PROPERTIES
    MACOSX_BUNDLE TRUE
    MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.eelcoh.band.input-probe"
    MACOSX_BUNDLE_BUNDLE_NAME "Workbench Input Probe")

option(BAND_TERMINAL_PROBE "Build the isolated runtime terminal host" OFF)
if(BAND_TERMINAL_PROBE)
    find_package(Qt6 6.8 REQUIRED COMPONENTS Network QuickDialogs2)
    set(VT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../.local/runtime-vt")
    if(NOT EXISTS "${VT_ROOT}/lib/libghostty-vt.a")
        message(FATAL_ERROR "Run just runtime-build to prepare the pinned Ghostty VT library")
    endif()
    qt_add_executable(workbench-text-bench text_bench.cpp terminal_bench_fixture.cpp terminal_text.cpp)
    target_compile_definitions(workbench-text-bench PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-text-bench PRIVATE -Wall -Wextra)
    target_include_directories(workbench-text-bench PRIVATE "${VT_ROOT}/include")
    target_link_libraries(workbench-text-bench PRIVATE Qt6::Gui "${VT_ROOT}/lib/libghostty-vt.a")
    qt_add_resources(workbench-text-bench "bench_font" PREFIX "/"
        BASE "${CMAKE_CURRENT_SOURCE_DIR}/../.."
        FILES "../../fonts/fira-code/FiraCode-Regular.ttf" "../../fonts/fira-code/OFL.txt")
    set_target_properties(workbench-text-bench PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE TRUE
        MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.eelcoh.band.raster-benchmark"
        MACOSX_BUNDLE_BUNDLE_NAME "Workbench Raster Benchmark")
    qt_add_executable(workbench-scene-bench scene_bench.cpp terminal_bench_fixture.cpp terminal_text.cpp)
    target_compile_definitions(workbench-scene-bench PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-scene-bench PRIVATE -Wall -Wextra)
    target_include_directories(workbench-scene-bench PRIVATE "${VT_ROOT}/include")
    target_link_libraries(workbench-scene-bench PRIVATE Qt6::Quick "${VT_ROOT}/lib/libghostty-vt.a")
    qt_add_resources(workbench-scene-bench "scene_font" PREFIX "/"
        BASE "${CMAKE_CURRENT_SOURCE_DIR}/../.."
        FILES "../../fonts/fira-code/FiraCode-Regular.ttf" "../../fonts/fira-code/OFL.txt")
    set_target_properties(workbench-scene-bench PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE TRUE
        MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.eelcoh.band.scene-benchmark"
        MACOSX_BUNDLE_BUNDLE_NAME "Workbench Scene Benchmark")
    qt_add_executable(workbench-text-probe text_main.cpp terminal_text.cpp terminal_text_test.cpp)
    target_compile_definitions(workbench-text-probe PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-text-probe PRIVATE -Wall -Wextra)
    target_include_directories(workbench-text-probe PRIVATE "${VT_ROOT}/include")
    target_link_libraries(workbench-text-probe PRIVATE Qt6::Gui "${VT_ROOT}/lib/libghostty-vt.a")
    qt_add_resources(workbench-text-probe "text_font" PREFIX "/"
        BASE "${CMAKE_CURRENT_SOURCE_DIR}/../.."
        FILES "../../fonts/fira-code/FiraCode-Regular.ttf" "../../fonts/fira-code/OFL.txt")
    set_target_properties(workbench-text-probe PROPERTIES MACOSX_BUNDLE TRUE
        MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.eelcoh.band.text-probe"
        MACOSX_BUNDLE_BUNDLE_NAME "Workbench Text Proof")
    qt_add_executable(workbench-terminal-probe terminal_main.cpp terminal_item.cpp terminal_item.h terminal_search.cpp terminal_search.h ${CMAKE_CURRENT_SOURCE_DIR}/../../clients/shared/search_bridge.c theme_bridge.c terminal_accessibility.cpp terminal_accessibility.h terminal_accessibility_test.cpp terminal_composition.cpp terminal_composition_test.cpp terminal_composition.h terminal_text.cpp terminal_text.h)
    qt_add_resources(workbench-terminal-probe "terminal" PREFIX "/" FILES Terminal.qml Pair.qml)
    # Ghostty formatter structs have an emit field; avoid Qt keyword macros.
    target_compile_definitions(workbench-terminal-probe PRIVATE QT_NO_KEYWORDS)
    qt_add_resources(workbench-terminal-probe "terminal_font" PREFIX "/"
        BASE "${CMAKE_CURRENT_SOURCE_DIR}/../.."
        FILES "../../fonts/fira-code/FiraCode-Regular.ttf" "../../fonts/fira-code/OFL.txt")
    target_compile_options(workbench-terminal-probe PRIVATE -Wall -Wextra)
    target_include_directories(workbench-terminal-probe PRIVATE "${VT_ROOT}/include")
    target_link_libraries(workbench-terminal-probe PRIVATE Qt6::Quick Qt6::QuickControls2 Qt6::Network "${VT_ROOT}/lib/libghostty-vt.a")
    set_target_properties(workbench-terminal-probe PROPERTIES MACOSX_BUNDLE TRUE
        MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.eelcoh.band.terminal-probe"
        MACOSX_BUNDLE_BUNDLE_NAME "Workbench Terminal Probe")
    if(APPLE)
        set(workbench_deployment_images "../../native/macos/deployment_images.cpp")
        set(band_window_title "../../native/macos/window_title.mm" "../../native/macos/system_symbol.mm")
    else()
        set(workbench_deployment_images "../../native/linux/deployment_images.cpp")
        set(band_window_title "../../native/linux/window_title.cpp" "../../native/linux/system_symbol.cpp")
    endif()
    qt_add_executable(band-ui window_cutout.cpp window_cutout.h ui_apps.cpp ui_apps.h ui_welcome.h ui_worktrees.cpp ui_worktrees.h ui_hosts.cpp ui_hosts.h ui_runtime_info.cpp ui_runtime_info.h ui_agent_info.cpp ui_agent_info.h ui_workspace_appearance.cpp ui_workspace_appearance.h creation_defaults.cpp creation_bridge.c view_defaults.cpp view_bridge.c app_definitions.cpp app_bridge.c ui_appearance.cpp ui_appearance.h ui_configuration.cpp ui_configuration.h ui_startup_check.cpp ui_startup_check.h ui_build_info.cpp ui_build_info.h deployment_check.cpp ${workbench_deployment_images} window_title.h ${band_window_title} ui_display_report.cpp ui_display_report.h ui_catalog_feed.cpp ui_catalog_feed.h ui_main.cpp ui_view_state.cpp ui_view_state.h ui_shortcuts.cpp ui_shortcuts.h shortcut_bridge.c ui_fonts.cpp ui_fonts.h font_bridge.c ui_lifecycle.cpp ui_lifecycle.h chrome_icon.cpp chrome_icon.h ui_session.cpp ui_session.h runtime_facts.cpp runtime_facts.h ui_themes.cpp ui_themes.h theme_store.cpp theme_store.h terminal_item.cpp terminal_item.h terminal_search.cpp terminal_search.h ${CMAKE_CURRENT_SOURCE_DIR}/../../clients/shared/search_bridge.c theme_bridge.c
        terminal_accessibility.cpp terminal_composition.cpp terminal_text.cpp)
    target_compile_definitions(band-ui PRIVATE QT_NO_KEYWORDS)
    target_compile_options(band-ui PRIVATE -Wall -Wextra)
    target_include_directories(band-ui PRIVATE "${VT_ROOT}/include" "${CMAKE_CURRENT_SOURCE_DIR}")
    target_link_libraries(band-ui PRIVATE Qt6::Quick Qt6::QuickControls2 Qt6::QuickDialogs2 Qt6::Network "${VT_ROOT}/lib/libghostty-vt.a")
    if(APPLE)
        target_link_libraries(band-ui PRIVATE "-framework AppKit")
    endif()
    qt_add_resources(band-ui "ui" PREFIX "/" FILES Ui.qml Design.qml SurfaceShadow.qml Gallery.qml AppleMenus.qml PaneHeader.qml SidebarWorkspace.qml SidebarPane.qml TopBar.qml TerminalInformation.qml ContextSearch.qml AgentInformation.qml Configuration.qml About.qml NavigationPanel.qml ShortcutSettings.qml FontSettings.qml CommandPalette.qml WorkbenchActions.qml ThemePicker.qml ChromeButton.qml ChromeMenu.qml ChromeMenuItem.qml KeyChips.qml SettingsCard.qml SettingsRow.qml Welcome.qml TerminalSearch.qml AppCatalog.qml apps-catalog.json band-icon.png)
    qt_add_resources(band-ui "ui_font" PREFIX "/"
        BASE "${CMAKE_CURRENT_SOURCE_DIR}/../.."
        FILES "../../fonts/jetbrains-mono/JetBrainsMono-Regular.ttf" "../../fonts/jetbrains-mono/OFL.txt" "../../fonts/adwaita-sans/AdwaitaSans-Regular.ttf" "../../fonts/adwaita-sans/OFL.txt" "../../fonts/fira-code/FiraCode-Regular.ttf" "../../fonts/fira-code/OFL.txt")
    # Include runtime-selected imports in Qt's deployment scan as well.
    qt_add_resources(band-ui "deployment_imports" PREFIX "/deployment"
        BASE "${CMAKE_CURRENT_SOURCE_DIR}/../../native/macos/qt-deployment"
        FILES "../../native/macos/qt-deployment/Imports.qml")
    qt_generate_deploy_script(TARGET band-ui
        OUTPUT_SCRIPT workbench_qml_deploy_script
        CONTENT "qt_deploy_qml_imports(TARGET band-ui PLUGINS_FOUND workbench_qml_plugins)\n")
    file(GENERATE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/workbench-qml-deploy.txt"
        CONTENT "${workbench_qml_deploy_script}\n")
    set_target_properties(band-ui PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE TRUE
        MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.eelcoh.Band"
        MACOSX_BUNDLE_BUNDLE_NAME "Band")
    qt_add_executable(workbench-qml-deployment-probe qml_deployment_probe.cpp deployment_check.cpp ${workbench_deployment_images})
    target_include_directories(workbench-qml-deployment-probe PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
    target_link_libraries(workbench-qml-deployment-probe PRIVATE Qt6::Quick Qt6::QuickControls2 Qt6::QuickDialogs2)
    target_compile_options(workbench-qml-deployment-probe PRIVATE -Wall -Wextra)
    set_target_properties(workbench-qml-deployment-probe PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-build-info-test ui_build_info_test.cpp ui_build_info.cpp ui_build_info.h)
    target_link_libraries(workbench-build-info-test PRIVATE Qt6::Gui)
    target_compile_options(workbench-build-info-test PRIVATE -Wall -Wextra)
    set_target_properties(workbench-build-info-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-catalog-test ui_catalog_feed_test.cpp ui_catalog_feed.cpp ui_catalog_feed.h)
    target_compile_definitions(workbench-catalog-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-catalog-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-catalog-test PRIVATE Qt6::Network)
    set_target_properties(workbench-catalog-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-hosts-test ui_hosts_test.cpp ui_hosts.cpp ui_hosts.h)
    target_compile_definitions(workbench-hosts-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-hosts-test PRIVATE -Wall -Wextra -Werror)
    target_link_libraries(workbench-hosts-test PRIVATE Qt6::Network)
    set_target_properties(workbench-hosts-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-worktrees-test ui_worktrees_test.cpp ui_worktrees.cpp ui_worktrees.h)
    target_compile_definitions(workbench-worktrees-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-worktrees-test PRIVATE -Wall -Wextra -Werror)
    target_link_libraries(workbench-worktrees-test PRIVATE Qt6::Core)
    set_target_properties(workbench-worktrees-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-apps-test ui_apps_test.cpp ui_apps.cpp ui_apps.h)
    target_compile_definitions(workbench-apps-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-apps-test PRIVATE -Wall -Wextra -Werror)
    target_link_libraries(workbench-apps-test PRIVATE Qt6::Core)
    set_target_properties(workbench-apps-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-view-state-test ui_view_state_test.cpp ui_view_state.cpp ui_view_state.h)
    target_compile_definitions(workbench-view-state-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-view-state-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-view-state-test PRIVATE Qt6::Core)
    set_target_properties(workbench-view-state-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-search-test terminal_search_test.cpp terminal_search.cpp terminal_search.h ${CMAKE_CURRENT_SOURCE_DIR}/../../clients/shared/search_bridge.c)
    target_compile_definitions(workbench-search-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-search-test PRIVATE -Wall -Wextra)
    target_include_directories(workbench-search-test PRIVATE "${VT_ROOT}/include")
    target_link_libraries(workbench-search-test PRIVATE Qt6::Core "${VT_ROOT}/lib/libghostty-vt.a")
    set_target_properties(workbench-search-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-scroll-test terminal_scroll_test.cpp)
    target_compile_options(workbench-scroll-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-scroll-test PRIVATE Qt6::Core)
    set_target_properties(workbench-scroll-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-shortcuts-test ui_shortcuts_test.cpp ui_shortcuts.cpp ui_shortcuts.h shortcut_bridge.c)
    target_compile_definitions(workbench-shortcuts-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-shortcuts-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-shortcuts-test PRIVATE Qt6::Gui)
    set_target_properties(workbench-shortcuts-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-configuration-test creation_defaults.cpp creation_bridge.c view_defaults.cpp view_bridge.c app_definitions.cpp app_bridge.c ui_appearance.cpp ui_appearance.h ui_themes.cpp ui_themes.h theme_store.cpp theme_store.h theme_bridge.c ui_configuration_test.cpp ui_configuration.cpp ui_configuration.h ui_fonts.cpp ui_fonts.h ui_shortcuts.cpp ui_shortcuts.h font_bridge.c shortcut_bridge.c)
    target_compile_definitions(workbench-configuration-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-configuration-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-configuration-test PRIVATE Qt6::Gui Qt6::Network)
    set_target_properties(workbench-configuration-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-workspace-appearance-test ui_workspace_appearance_test.cpp ui_workspace_appearance.cpp ui_workspace_appearance.h ui_view_state.cpp ui_view_state.h ui_themes.cpp ui_themes.h theme_store.cpp theme_store.h theme_bridge.c)
    target_compile_definitions(workbench-workspace-appearance-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-workspace-appearance-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-workspace-appearance-test PRIVATE Qt6::Gui Qt6::Network)
    set_target_properties(workbench-workspace-appearance-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-fonts-test ui_fonts_test.cpp ui_fonts.cpp ui_fonts.h font_bridge.c)
    target_compile_definitions(workbench-fonts-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-fonts-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-fonts-test PRIVATE Qt6::Core)
    set_target_properties(workbench-fonts-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-lifecycle-test ui_lifecycle_test.cpp ui_lifecycle.cpp ui_lifecycle.h)
    target_compile_definitions(workbench-lifecycle-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-lifecycle-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-lifecycle-test PRIVATE Qt6::Core Qt6::Network)
    set_target_properties(workbench-lifecycle-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-runtime-facts-test runtime_facts_test.cpp runtime_facts.cpp runtime_facts.h)
    target_compile_definitions(workbench-runtime-facts-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-runtime-facts-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-runtime-facts-test PRIVATE Qt6::Core Qt6::Network)
    set_target_properties(workbench-runtime-facts-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-theme-import-test ui_themes_test.cpp ui_themes.cpp ui_themes.h theme_store.cpp theme_store.h theme_bridge.c)
    target_compile_definitions(workbench-theme-import-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-theme-import-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-theme-import-test PRIVATE Qt6::Gui Qt6::Network)
    set_target_properties(workbench-theme-import-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-live-bench live_bench.cpp terminal_item.cpp terminal_item.h terminal_search.cpp terminal_search.h ${CMAKE_CURRENT_SOURCE_DIR}/../../clients/shared/search_bridge.c theme_bridge.c
        terminal_accessibility.cpp terminal_accessibility.h terminal_composition.cpp terminal_composition.h
        terminal_text.cpp terminal_text.h)
    target_compile_definitions(workbench-live-bench PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-live-bench PRIVATE -Wall -Wextra)
    target_include_directories(workbench-live-bench PRIVATE "${VT_ROOT}/include")
    target_link_libraries(workbench-live-bench PRIVATE Qt6::Quick Qt6::Network "${VT_ROOT}/lib/libghostty-vt.a")
    qt_add_resources(workbench-live-bench "live_font" PREFIX "/"
        BASE "${CMAKE_CURRENT_SOURCE_DIR}/../.."
        FILES "../../fonts/fira-code/FiraCode-Regular.ttf" "../../fonts/fira-code/OFL.txt")
    set_target_properties(workbench-live-bench PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE TRUE
        MACOSX_BUNDLE_GUI_IDENTIFIER "io.github.eelcoh.band.live-benchmark"
        MACOSX_BUNDLE_BUNDLE_NAME "Workbench Live Terminal Benchmark")
endif()


# Finder entry point of Band.app; no Qt dependency, so it can report a broken bundle.
if(APPLE AND BAND_TERMINAL_PROBE)
    add_executable(band-launcher EXCLUDE_FROM_ALL ../../native/macos/launcher.c)
    target_compile_options(band-launcher PRIVATE -Wall -Wextra -Werror)
    set_target_properties(band-launcher PROPERTIES MACOSX_BUNDLE FALSE)
endif()


# Select deployment tools from the same Qt installation as the viewer.
if(TARGET Qt6::qtpaths)
    file(GENERATE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/workbench-qt-tools.txt"
        CONTENT "$<TARGET_FILE:Qt6::qtpaths>\n${Qt6_VERSION}\n")
endif()

if(BAND_TERMINAL_PROBE)
    qt_add_executable(workbench-runtime-info-test ui_runtime_info_test.cpp ui_runtime_info.cpp ui_runtime_info.h)
    target_compile_definitions(workbench-runtime-info-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-runtime-info-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-runtime-info-test PRIVATE Qt6::Gui Qt6::Network)
    set_target_properties(workbench-runtime-info-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
    qt_add_executable(workbench-agent-info-test ui_agent_info_test.cpp ui_agent_info.cpp ui_agent_info.h)
    target_compile_definitions(workbench-agent-info-test PRIVATE QT_NO_KEYWORDS)
    target_compile_options(workbench-agent-info-test PRIVATE -Wall -Wextra)
    target_link_libraries(workbench-agent-info-test PRIVATE Qt6::Gui)
    set_target_properties(workbench-agent-info-test PROPERTIES EXCLUDE_FROM_ALL TRUE MACOSX_BUNDLE FALSE)
endif()

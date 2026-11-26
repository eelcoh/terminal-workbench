// Qt candidate: client presentation around disposable or explicitly saved sessions.
#include "window_title.h"
#include "terminal_item.h"
#include "deployment_check.h"
#include "ui_build_info.h"
#include "ui_agent_info.h"
#include "ui_runtime_info.h"
#include "ui_configuration.h"
#include "ui_workspace_appearance.h"
#include "ui_startup_check.h"
#include "chrome_icon.h"
#include "window_cutout.h"
#include <QFontDatabase>
#include <QClipboard>
#include "ui_session.h"
#include "ui_display_report.h"
#include "ui_themes.h"
#include "ui_fonts.h"
#include "ui_view_state.h"
#include "ui_welcome.h"
#include "ui_worktrees.h"
#include "ui_hosts.h"
#include "ui_shortcuts.h"
#include "ui_apps.h"
#include <pwd.h>
#include <unistd.h>
#include <QDir>
#include <QQmlContext>
#include <QJSValue>
#include "terminal_accessibility.h"
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QFile>
#include <QFileInfo>
#include <QSaveFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonArray>
#include <QTimer>
#include <QTemporaryDir>
#include <QWheelEvent>
#include <QQmlError>
#include <cstdio>
#include <memory>

static QVariantList listProperty(QObject *object,const char *name) {
    const auto value=object->property(name);
    return value.metaType()==QMetaType::fromType<QJSValue>() ? value.value<QJSValue>().toVariant().toList() : value.toList();
}
int main(int argc,char **argv) {
    QGuiApplication app(argc,argv);
    app.setApplicationName("Band");
    app.setDesktopFileName("io.github.eelcoh.Band");
    QQuickStyle::setStyle("Basic");
    const int interfaceFont=QFontDatabase::addApplicationFont(":/fonts/adwaita-sans/AdwaitaSans-Regular.ttf");
    const auto interfaceFamilies=QFontDatabase::applicationFontFamilies(interfaceFont);
    if(!interfaceFamilies.isEmpty()) {QFont font(interfaceFamilies.first());font.setPixelSize(14);app.setFont(font);}
    else std::fputs("Qt UI: bundled interface font unavailable; using platform fallback\n",stderr);
    QQuickWindow::setTextRenderType(QQuickWindow::NativeTextRendering);
    qmlRegisterType<ChromeIcon>("Workbench.Probe",1,0,"ChromeIcon");
    qmlRegisterType<WindowCutout>("Workbench.Probe",1,0,"WindowCutout");
    // Type sizes, spacing, radii, lines and timings shared by every component.
    qmlRegisterSingletonType(QUrl(QStringLiteral("qrc:/Design.qml")),"Band.Design",1,0,"Design");
    const auto args=app.arguments();
    const bool checking=args.value(1)=="--check-deployment";
    QJsonObject modules,configuration;
    std::unique_ptr<QTemporaryDir> checkDirectory;
    QFile config;
    if(checking) {
        modules=deploymentCheck(args.value(2));
        checkDirectory=std::make_unique<QTemporaryDir>(QDir::tempPath()+"/wb-client-check-XXXXXX");
        if(!checkDirectory->isValid()){std::fputs("Qt UI: cannot create private client check directory\n",stderr);return 1;}
        configuration=clientCheckConfiguration(checkDirectory->path());
    } else {
        if(argc<2)return 2;
        config.setFileName(QString::fromLocal8Bit(argv[1]));if(!config.open(QIODevice::ReadOnly))return 2;
        configuration=QJsonDocument::fromJson(config.readAll()).object();
        if(!configuration["catalog"].isObject() || configuration["state"].toString().isEmpty())return 2;
    }
    if(!checking && args.contains("--remove-launch-config")) {
        config.close();
        if(!QFile::remove(config.fileName()))std::fputs("Qt preview: could not remove launch configuration\n",stderr);
    }
    UiBuildInfo buildInfo(configuration);
    UiSession session(configuration);
    UiRuntimeInfo runtimeInfo(configuration["state"].toString(),configuration["runtime"].toString());
    UiViewState view(configuration["view_state"].toString());
    UiWelcome welcome(configuration["welcome_marker"].toString());
    UiWorktrees worktrees;
#if defined(Q_OS_MACOS)
    constexpr bool apple=true;
#else
    constexpr bool apple=false;
#endif
    // Installed monospaced families, offered beside the bundled fonts; listed only when needed.
    const auto installedFonts=[]{QStringList result;for(const auto &family:QFontDatabase::families())if(!QFontDatabase::isPrivateFamily(family) && QFontDatabase::isFixedPitch(family))result.append(family);return result;};
    UiFonts fonts(configuration["preferences"].toString(),apple,nullptr,configuration["font_overrides"].toString(),installedFonts);
    UiShortcuts shortcuts(configuration["preferences"].toString(),apple,nullptr,configuration["shortcut_overrides"].toString());
    if(!shortcuts.error().isEmpty())std::fprintf(stderr,"Qt UI shortcut settings: %s\n",qPrintable(shortcuts.error()));
    if(!fonts.error().isEmpty())std::fprintf(stderr,"Qt UI font settings: %s\n",qPrintable(fonts.error()));
    UiThemes themes(configuration["theme_store"].toString(QDir(configuration["state"].toString()).filePath("theme-imports")),nullptr,nullptr,15000,configuration["theme_directory"].toString());
    // Band's saved default theme lives beside its font and shortcut settings.
    const auto fontOverrides=configuration["font_overrides"].toString();
    UiAppearance appearance(configuration["preferences"].toString(),apple,themes,nullptr,fontOverrides.isEmpty()?QString():QFileInfo(fontOverrides).dir().filePath("appearance.json"));
    // Band's host list sits in ui/, beside the per-platform font and shortcut folders.
    QString hostsPath;
    if(!fontOverrides.isEmpty()){QDir ui=QFileInfo(fontOverrides).dir();ui.cdUp();hostsPath=ui.filePath("hosts.json");}
    UiHosts hosts(hostsPath,args.contains("--test-report") && qEnvironmentVariableIsSet("BAND_TEST_SSH_CONFIG") ? qEnvironmentVariable("BAND_TEST_SSH_CONFIG") : QDir::home().filePath(".ssh/config"));
    UiConfiguration settings(fonts,shortcuts,!checking,nullptr,&appearance,apple);
    // Apps run through the login shell; check them with the same one.
    QString shell=qEnvironmentVariable("SHELL");
    if(!QFileInfo(shell).isExecutable()){const auto *account=getpwuid(getuid());shell=account && account->pw_shell ? QString::fromLocal8Bit(account->pw_shell) : QStringLiteral("/bin/sh");}
    UiApps apps(apple,shell,nullptr,QStringLiteral("/run/ostree-booted"),QStringLiteral(":/apps-catalog.json"),QDir(configuration["state"].toString()).filePath("qt/app-sources.json"));
    UiAgentInfo agentInfo;
    UiWorkspaceAppearance workspaceAppearance(QDir(configuration["state"].toString()).filePath("qt/workspace-appearance"),!checking);
    UiWorkspaceAppearance terminalAppearance(QDir(configuration["state"].toString()).filePath("qt/terminal-appearance"),!checking,nullptr,true);
    qmlRegisterType<TerminalItem>("Workbench.Probe",1,0,"TerminalItem");installTerminalAccessibility();
    QStringList startupWarnings;
    QQmlApplicationEngine engine;
    QObject::connect(&engine,&QQmlEngine::warnings,&app,[&](const QList<QQmlError> &errors){for(const auto &error:errors){if(checking)startupWarnings.append(error.toString());std::fprintf(stderr,"Qt UI: %s\n",qPrintable(error.toString()));}});
    if(checking) {
        engine.setInitialProperties({{"visible",false}});
        if(!args.value(2).isEmpty())engine.setImportPathList({args.value(2),"qrc:/qt-project.org/imports","qrc:/qt/qml"});
    }
    engine.rootContext()->setContextProperty("testFolderDialogs",args.contains("--test-report"));
    engine.rootContext()->setContextProperty("studyBuild",&buildInfo);
    UiWindowTitle titleChrome;engine.rootContext()->setContextProperty("titleChrome",&titleChrome);
    engine.rootContext()->setContextProperty("studyAgentInfo",&agentInfo);
    engine.rootContext()->setContextProperty("studyRuntimeInfo",&runtimeInfo);
    engine.rootContext()->setContextProperty("studyConfiguration",&settings);
    engine.rootContext()->setContextProperty("studyView",&view);
    engine.rootContext()->setContextProperty("studyAppearance",&appearance);
    engine.rootContext()->setContextProperty("studyWelcome",&welcome);
    engine.rootContext()->setContextProperty("studyWorktrees",&worktrees);
    engine.rootContext()->setContextProperty("studyHosts",&hosts);
    engine.rootContext()->setContextProperty("studyWorkspaceAppearance",&workspaceAppearance);
    engine.rootContext()->setContextProperty("studyTerminalAppearance",&terminalAppearance);
    engine.rootContext()->setContextProperty("studyThemes",&themes);
    engine.rootContext()->setContextProperty("studyFonts",&fonts);
    engine.rootContext()->setContextProperty("studyShortcuts",&shortcuts);
    if(args.contains("--test-report") && qEnvironmentVariableIsSet("BAND_TEST_HOMEBREW_INSTALLER"))apps.setHomebrewInstaller(qEnvironmentVariable("BAND_TEST_HOMEBREW_INSTALLER"));
    engine.rootContext()->setContextProperty("studyApps",&apps);
    engine.rootContext()->setContextProperty("studySession",&session);engine.load(QUrl("qrc:/Ui.qml"));
    if(checking) {
        const auto report=completeClientCheck(modules,engine,startupWarnings);
        std::fputs(QJsonDocument(report).toJson().constData(),stdout);
        return report["qml_ok"].toBool()?0:1;
    }
    if(engine.rootObjects().isEmpty()){std::fputs("Qt UI: no root window was created\n",stderr);return 1;}
    auto *window=qobject_cast<QQuickWindow *>(engine.rootObjects().first());if(!window){std::fputs("Qt UI: root object is not a window\n",stderr);return 1;}
    const auto displayReport=qEnvironmentVariable("BAND_DISPLAY_REPORT");
    if(!displayReport.isEmpty()) {
        new UiDisplayReport(window,displayReport);
        std::fprintf(stderr,"Qt display report: %s\n",qPrintable(QFileInfo(displayReport).absoluteFilePath()));
    }
    QObject::connect(&app,&QCoreApplication::aboutToQuit,window,[window]{QMetaObject::invokeMethod(window,"persistView");});
    // Explicit test-only snapshots; no user terminal content is recorded by default.
    const int reportIndex=args.indexOf("--test-report");QTimer reporter;
    if(reportIndex>=0 && reportIndex+1<args.size()) {
        const auto path=args[reportIndex+1];reporter.setInterval(80);
        QObject::connect(&reporter,&QTimer::timeout,&app,[&,path] {
            QJsonArray panes;
            const auto items=listProperty(window,"terminalItems"),labels=listProperty(window,"overviewLabels");
            for(const auto &value:items) {
                auto *item=qobject_cast<TerminalItem *>(value.value<QObject *>());if(!item)continue;
                const auto *caption=panes.size()<labels.size() ? qobject_cast<QQuickItem *>(labels[panes.size()].value<QObject *>()) : nullptr;
                const auto life=item->parentItem()->property("lifecycle").toMap();
                const auto actionPoint=[item](const QString &name){const auto *button=item->parentItem()->findChild<QQuickItem *>(name);if(!button)return QJsonArray();const auto p=button->mapToScene(QPointF(button->width()/2,button->height()/2));return QJsonArray{p.x(),p.y()};};
                const auto *exitedClose=item->parentItem()->findChild<QQuickItem *>("terminalCloseExited"+QString::number(panes.size()));
                const auto size=item->terminalGridSize();const auto position=item->mapToScene(QPointF(item->width()/2,item->height()/2));
                const auto cell=item->cellSize();
                const auto bounds=item->parentItem()->mapRectToScene(item->parentItem()->boundingRect());
                const auto *layoutButton=item->parentItem()->findChild<QQuickItem *>("paneLayoutButton");
                const auto layoutPoint=layoutButton->mapToScene(QPointF(layoutButton->width()/2,layoutButton->height()/2));
                const QSize geometry(qBound(1,int((item->width()-16)/cell.width()),1000),qBound(1,int((item->height()-16)/cell.height()),1000));
                panes.append(QJsonObject{{"ready",item->ready()},{"status",item->status()},{"text",item->viewportText()},
                    {"cursor",item->cursorPresentation()},
                    {"attachment",item->attachment()},{"attachment_attempts",double(item->connectionAttempts())},{"lifecycle",QJsonObject::fromVariantMap(life)},
                    {"instance",QString::number(quintptr(item),16)},
                    {"app",item->parentItem()->property("appId").toString()},{"ended",item->parentItem()->property("ended").toBool()},{"app_message",[item,&panes]{const auto *label=item->parentItem()->findChild<QQuickItem *>("terminalLifecycleMessage"+QString::number(panes.size()));return label ? label->property("text").toString() : QString();}()},
                    {"app_output",[item,&panes]{const auto *edit=item->parentItem()->findChild<QQuickItem *>("appOutput"+QString::number(panes.size()));return edit && edit->isVisible() ? edit->property("text").toString() : QString();}()},
                    {"primary_action",actionPoint("terminalPrimary"+QString::number(panes.size()))},
                    {"check_action",actionPoint("terminalCheck"+QString::number(panes.size()))},
                    {"exited_close_action",actionPoint("terminalCloseExited"+QString::number(panes.size()))},
                    {"header_actions",[item]{const auto *row=item->parentItem()->findChild<QQuickItem *>("paneActions");return row && row->isVisible();}()},
                    {"focus_glow",[item]{const auto *glow=item->parentItem()->findChild<QQuickItem *>("paneFocusGlow");return glow && glow->isVisible();}()},
                    {"width_action",actionPoint("paneWidthButton")},{"full_action",actionPoint("paneFullButton")},{"close_action",actionPoint("paneCloseButton")},
                    {"dimmed",[item]{const auto *veil=item->parentItem()->findChild<QQuickItem *>("paneDim");return veil && veil->isVisible();}()},
                    {"exited_close_visible",exitedClose && exitedClose->isVisible()},
                    {"reconnect_action",actionPoint("terminalReconnect"+QString::number(panes.size()))},
                    {"header",[item]{const auto *name=item->parentItem()->findChild<QQuickItem *>("paneName");const auto *place=item->parentItem()->findChild<QQuickItem *>("paneTitle");
                        return QJsonArray{name && name->isVisible() ? name->property("text").toString() : QString(),place ? place->property("text").toString() : QString()};}()},
                    {"caption",caption ? caption->property("text").toString() : QString()},{"caption_visible",caption && caption->isVisible()},
                    {"facts",QJsonObject::fromVariantMap(item->property("runtimeFacts").toMap())},{"visible",item->parentItem()->isVisible()},
                    {"selection",item->accessibleSnapshot().selectionStart>=0},
                    {"identity",item->property("stableIdentity").toString()},{"layout_button",QJsonArray{layoutPoint.x(),layoutPoint.y()}},
                    {"workspace",item->property("workspaceIndex").toInt()},{"ordinal",item->property("orderInWorkspace").toInt()},
                    {"theme",item->themeIndex()},{"background",item->backgroundColor().name()},
                    {"own_colors",[&]{const auto *mark=item->parentItem()->findChild<QQuickItem *>("terminalOwnColors"+item->property("stableIdentity").toString());
                        if(!mark || !mark->isVisible())return QJsonValue(false);const auto p=mark->mapToScene(QPointF(mark->width()/2,mark->height()/2));return QJsonValue(QJsonArray{p.x(),p.y()});}()},
                    {"sample_green",item->cellForeground(1,2).name()},{"sample_red",item->cellForeground(1,0).name()},{"sample_rgb",item->cellForeground(1,1).name()},
                    {"font",QJsonObject::fromVariantMap(item->textFont())},{"columns",size.width()},{"rows",size.height()},{"geometry_ready",size==geometry},{"focus",item->hasActiveFocus()},
                    {"left",bounds.left()},{"top",bounds.top()},{"right",bounds.right()},{"bottom",bounds.bottom()},
                    {"x",position.x()},{"y",position.y()},{"rasterized_rows",double(item->rasterizedRows())}});
            }
            const auto *searchPopup=window->findChild<QObject *>("terminalSearchPopup");
            const auto *searchController=searchPopup ? searchPopup->property("controller").value<QObject *>() : nullptr;
            const auto center=[window](const char *name){const QQuickItem *item=window->findChild<QQuickItem *>(name);
                if(!item) { QList<QQuickItem *> items{window->contentItem()};while(!items.isEmpty()) {auto *candidate=items.takeLast();if(candidate->objectName()==QLatin1String(name)){item=candidate;break;}items.append(candidate->childItems());} }
                if(!item)return QJsonArray();
                const auto point=item->mapToScene(QPointF(item->width()/2,item->height()/2));return QJsonArray{point.x(),point.y()};};
            // The search field while it shows, otherwise the button that opens it.
            const auto *navigationField=window->findChild<QQuickItem *>("navigationFilter");
            const auto navigationSearch=center(navigationField && navigationField->isVisible() ? "navigationFilter" : "navigationSearchButton");
            const auto box=[window](const char *name){const auto *item=window->findChild<QQuickItem *>(name);const auto rect=item->mapRectToScene(item->boundingRect());return QJsonArray{rect.left(),rect.top(),rect.right(),rect.bottom()};};
            QJsonArray folderChoices;QJsonArray folderAccept;QJsonArray folderList;QJsonArray navigationAgents;QJsonArray navigationPanes;QJsonArray keyChips;QJsonArray welcomeApps;QJsonArray navigationHosts;QJsonArray navigationHostPanes;QJsonArray navigationWorkspaces;bool folderMoving=false;
            // Sidebar pane rows by kind (agents, apps, hosts), in order, and the first agent's details button.
            QJsonArray navigationAgentPoints;QJsonArray navigationAppPoints;QJsonArray navigationAgentInfo;
            // Observe the installed fallback controls; no test actions enter production QML.
            QList<QQuickItem *> pending{window->contentItem()};
            while(!pending.isEmpty()) {
                auto *item=pending.takeLast();
                if(!item->isVisible())continue;
                pending.append(item->childItems());
                const auto point=item->mapToScene(QPointF(item->width()/2,item->height()/2));
                bool unclipped=true;
                for(auto *parent=item->parentItem();parent;parent=parent->parentItem())
                    if(parent->clip() && !parent->mapRectToScene(parent->boundingRect()).contains(point)) {unclipped=false;break;}
                if(unclipped && navigationAgentInfo.isEmpty() && item->objectName().startsWith("navigationAgentInfo") && item->isVisible())navigationAgentInfo=QJsonArray{point.x(),point.y()};
                if(unclipped && item->objectName()=="keyChips")keyChips.append(item->property("keys").toString());
                if(unclipped && item->objectName().startsWith("navigationWorkspace") && item->objectName()!="navigationWorkspaces")navigationWorkspaces.append(item->property("text").toString());
                if(unclipped && item->objectName().startsWith("hostChoice"))navigationHosts.append(item->property("hint").toString());
                if(unclipped && item->objectName().startsWith("navigationPane") && item->isVisible()) {
                    const auto kind=item->property("kind").toString();const auto hint=item->property("hint").toString();
                    if(kind=="agent"){navigationAgents.append(hint);navigationAgentPoints.append(QJsonArray{point.x(),point.y()});}
                    else if(kind=="app")navigationAppPoints.append(QJsonArray{point.x(),point.y()});
                    else if(kind=="host")navigationHostPanes.append(hint);
                }
                if(unclipped && item->objectName().startsWith("welcomeApp"))welcomeApps.append(item->property("hint").toString());
                if(unclipped && item->objectName().startsWith("navigationPane"))navigationPanes.append(QJsonObject{{"name",item->objectName()},{"hint",item->property("hint").toString()},{"kind",item->property("kind").toString()},{"selected",item->property("selected").toBool()},{"focus",item->hasActiveFocus()},{"point",QJsonArray{point.x(),point.y()}}});
                if(item->objectName()=="folderDialogListView") {folderList=QJsonArray{point.x(),point.y()};folderMoving=item->property("moving").toBool();}
                if(unclipped && item->objectName().startsWith("folderDialogDelegate"))folderChoices.append(QJsonObject{{"name",item->property("fileName").toString()},{"selected",item->property("highlighted").toBool()},{"point",QJsonArray{point.x(),point.y()}}});
                if(item->property("text").toString()=="Choose folder" && item->inherits("QQuickAbstractButton"))folderAccept=QJsonArray{point.x(),point.y()};
            }
            const QJsonObject data{{"configuration_open",window->property("configurationOpen").toBool()},
                {"creation_directory",settings.workspaceDirectory()},{"creation_width",settings.terminalWidth()},{"pane_widths",QJsonArray::fromVariantList(listProperty(window,"widths"))},{"workspace_appearance_error",workspaceAppearance.error()},{"terminal_appearance_error",terminalAppearance.error()},{"appearance_terminal",window->property("appearanceTerminal").toString()},{"appearance_note",window->property("appearanceNote").toString()},{"workspace_appearance_directory",workspaceAppearance.directory()},{"configuration_error",settings.error()},{"configuration_status",settings.status()},
                {"configuration_menu",center("configurationMenuItem")},{"configuration_reload",center("configurationReload")},{"configuration_close",center("configurationClose")},
                {"runtime_info_open",window->property("runtimeInfoOpen").toBool()},{"runtime_info_target",window->property("runtimeInfoTarget").toString()},
                {"runtime_info_report",QJsonObject::fromVariantMap(runtimeInfo.report())},
                {"runtime_info_ownership",window->findChild<QObject *>("terminalInformation")->property("ownership").toString()},
                {"runtime_info_clipboard_matches",!runtimeInfo.diagnostics().isEmpty() && QGuiApplication::clipboard()->text()==runtimeInfo.diagnostics()},
                {"runtime_info_copy",center("terminalInfoCopy")},{"runtime_info_refresh",center("terminalInfoRefresh")},{"runtime_info_expand",center("terminalInfoExpand")},
                {"runtime_info_menu",center("terminalInfoMenuItem")},{"agent_info_runtime",center("agentInfoRuntime")},
                {"agent_info_open",window->property("agentInfoOpen").toBool()},{"agent_info_target",window->property("agentInfoTarget").toString()},
                {"agent_info_details",window->findChild<QObject *>("agentInformation") ? QJsonObject::fromVariantMap(window->findChild<QObject *>("agentInformation")->property("information").toMap()):QJsonObject()},
                {"agent_info_copy",center("agentInfoCopy")},{"agent_info_menu",center("agentInfoMenuItem")},{"navigation_agent_info",navigationAgentInfo},
                {"agent_launcher_clipboard_matches",QStringList{"band-codex","band-claude","band-copilot","band-pi"}.contains(QGuiApplication::clipboard()->text())},
                {"about_open",window->property("aboutOpen").toBool()},
                {"about_menu",center("aboutMenuItem")},{"about_copy",center("aboutCopy")},{"about_details",center("aboutDetails")},{"about_close",center("aboutClose")},
                {"about_clipboard_matches",window->property("aboutOpen").toBool() && QGuiApplication::clipboard()->text()==buildInfo.diagnostics()},
                {"about_summary",buildInfo.summary()},{"about_details_ready",window->property("aboutDetailsReady").toBool()},
                {"shortcut_sequences",QJsonObject::fromVariantMap(shortcuts.sequences())},
                {"shortcut_error",shortcuts.error()},{"shortcut_labels",QJsonObject::fromVariantMap(shortcuts.labels())},
                {"font_settings_open",window->property("fontSettingsOpen").toBool()},
                {"forwarding_armed",window->property("forwardingArmed").toBool()},{"forward_menu",center("forwardKeyMenuItem")},{"forward_cancel",center("cancelForwardKey")},
                {"shortcut_settings_open",window->property("shortcutSettingsOpen").toBool()},
                {"shortcut_recording",window->property("shortcutRecording").toBool()},
                {"shortcut_edit_error",shortcuts.editError()},{"shortcut_draft_labels",QJsonObject::fromVariantMap(shortcuts.draftLabels())},
                {"shortcut_settings_menu",center("shortcutSettingsMenuItem")},{"shortcut_record",center("shortcutRecord")},
                {"shortcut_apply",center("shortcutApply")},{"shortcut_cancel",center("shortcutCancel")},
                {"shortcut_clear",center("shortcutClear")},{"shortcut_reset",center("shortcutReset")},
                {"font_edit_error",fonts.editError()},{"font_preferences",QJsonObject::fromVariantMap(fonts.current())},
                {"font_defaults",QJsonObject::fromVariantMap(fonts.defaults())},
                {"font_menu_item",center("fontSettingsMenuItem")},{"font_plus",center("fontPlus")},{"font_minus",center("fontMinus")},
                {"font_fira",center("fontFira")},{"font_jetbrains",center("fontJetBrains")},{"font_installed",QJsonArray::fromStringList(fonts.installedFamilies())},{"font_installed_search",center("fontInstalledSearch")},{"font_apply",center("fontApply")},{"font_defaults_button",center("fontDefaults")},
                {"commands_open",window->property("commandsOpen").toBool()},
                {"welcome_open",window->property("welcomeOpen").toBool()},{"gallery_open",[window]{const auto *item=window->findChild<QQuickItem *>("gallery");return item && item->isVisible();}()},{"gallery_close",center("galleryClose")},{"help_open",window->property("helpOpen").toBool()},{"running_apps",QJsonArray::fromVariantList(listProperty(window,"runningApps"))},
                {"worktree_repository",worktrees.repository()},{"worktree_busy",worktrees.busy()},{"worktree_error",worktrees.error()},{"workspace_branch_input",center("workspaceBranchInput")},
                {"title_integrated",window->property("titleIntegrated").toBool()},{"window_frameless",window->flags().testFlag(Qt::FramelessWindowHint)},
                {"window_buttons",[window]{const auto *row=window->findChild<QQuickItem *>("windowButtons");return row && row->isVisible();}()},{"window_minimize",center("windowMinimize")},{"welcome_step",[window]{const auto *item=window->findChild<QQuickItem *>("welcome");return item ? item->property("step").toInt() : -1;}()},
                {"welcome_continue",center("welcomeContinue")},{"welcome_theme_1",center("welcomeTheme1")},{"welcome_use_configured",center("welcomeUseConfigured")},
                {"default_theme",settings.themeIndex()},{"default_theme_saved",appearance.saved()},{"welcome_back",center("welcomeBack")},{"welcome_browse",center("welcomeBrowse")},{"welcome_sidebar_pinned",center("welcomeSidebar")},
                {"command_first_row",center("commandRow0")},{"reduced_motion",window->property("reducedMotion").toBool()},
                {"command_current",window->property("commandCurrent").toInt()},
                {"command_search_focus",window->property("commandSearchFocus").toBool()},
                {"command_matches",QJsonArray::fromVariantList(listProperty(window,"commandMatches"))},
                {"commands_menu_item",center("commandsMenuItem")},
                {"confirmation_cancel_focus",window->findChild<QQuickItem *>("cancelTerminalAction")->hasActiveFocus()},{"terminal_action_open",window->property("terminalActionOpen").toBool()},
                {"terminal_action_ready",window->findChild<QObject *>("terminalActionDialog")->property("opened").toBool()},
                {"terminal_action_kind",window->property("actionKind").toString()},{"terminal_action_target",window->property("actionTarget").toString()},{"workspace_removal_context",window->property("workspaceRemovalContext").toString()},
                {"remove_workspace_0",center("removeWorkspace0")},{"remove_workspace_1",center("removeWorkspace1")},{"remove_workspace_3",center("removeWorkspace3")},
                {"confirm_terminal_action_enabled",window->findChild<QQuickItem *>("confirmTerminalAction")->isEnabled()},{"session_stop_item",center("sessionStopMenuItem")},{"session_stop_ids",QJsonArray::fromVariantList(listProperty(window,"stopTargets"))},{"session_stop_valid",window->property("stopTargetsValid").toBool()},
                {"terminal_close_item",center("terminalCloseMenuItem")},{"takeover_workspace_item",center("takeoverWorkspaceMenuItem")},{"confirm_terminal_action",center("confirmTerminalAction")},{"cancel_terminal_action",center("cancelTerminalAction")},
                {"view_enabled",view.enabled()},{"view_error",view.error()},{"window_width",window->width()},{"interface_font",app.font().family()},
                {"chrome_boxes",QJsonObject{{"workspace",box("workspaceButton")},{"indicators",box("indicatorRow")},{"count",box("focusedCount")},{"add",box("newTerminalButton")},{"overview",box("overviewButton")}}},
                {"workspaces_button",center("workspacesButton")},
                {"workspace",window->property("workspace").toInt()},
                {"move_notice",window->property("moveNotice").toString()},
                {"indicator_slots",window->property("indicatorSlots").toInt()},
                {"agents_only",window->property("agentsOnly").toBool()},{"needs_only",window->property("needsOnly").toBool()},
                {"overview_search",center("overviewSearch")},{"overview_search_focus",window->property("overviewSearchFocused").toBool()},
                {"overview_columns",window->property("overviewColumns").toInt()},{"overview_clear_filters",center("overviewClearFilters")},{"overview_matches",window->property("overviewMatches").toInt()},{"waiting_count",window->property("waitingCount").toInt()},
                {"waiting_identities",QJsonArray::fromVariantList(listProperty(window,"waitingIdentities"))},{"workspace_waiting_counts",QJsonArray::fromVariantList(listProperty(window,"workspaceWaitingCounts"))},{"overview_groups",QJsonArray::fromVariantList(listProperty(window,"overviewGroupTops"))},
                {"agent_filter_button",center("overviewAgentFilter")},{"state_filter_button",center("overviewStateFilter")},{"agents_button",center("agentsButton")},
                {"agents_visible",window->findChild<QQuickItem *>("agentsButton") && window->findChild<QQuickItem *>("agentsButton")->isVisible()},
                {"navigation_hidden",window->property("navigationHidden").toBool()},
                {"app_entries",QJsonArray::fromVariantList(apps.entries())},{"apps_checking",apps.checking()},
                {"apps_button",center("appsButton")},{"shells_button",center("shellsButton")},{"apps_visible",window->findChild<QQuickItem *>("appsButton") && window->findChild<QQuickItem *>("appsButton")->isVisible()},
                {"catalog_open",window->property("appCatalogOpen").toBool()},{"catalog_current",window->property("appCatalogCurrent").toString()},{"catalog_count",window->property("appCatalogCount").toInt()},
                {"catalog_action",center("appCatalogAction")},{"catalog_setup",center("appCatalogSetup")},{"catalog_action_text",[&]{const auto *item=window->findChild<QQuickItem *>("appCatalogAction");return item ? item->property("text").toString() : QString();}()},
                {"catalog_detail",[&]{const auto *item=window->findChild<QQuickItem *>("appCatalogDetail");return item ? item->property("text").toString() : QString();}()},
                {"add_applications",center("addApplicationsButton")},{"sources_button",center("appSourcesButton")},{"sources_open",window->property("appSourcesOpen").toBool()},{"homebrew_install",center("homebrewInstall")},
                {"source_toggle_brew",center("appSourceToggle_brew")},{"source_toggle_dnf",center("appSourceToggle_dnf")},{"source_toggle_copr",center("appSourceToggle_copr")},{"source_choice_copr",center("appSourceChoice_copr")},{"source_choice_brew",center("appSourceChoice_brew")},
                {"app_sources",QJsonArray::fromVariantList(apps.sources())},{"homebrew",QJsonObject::fromVariantMap(apps.homebrew())},
                {"navigation_first_app",navigationAppPoints.size()>0?navigationAppPoints.at(0):QJsonValue(QJsonArray())},{"navigation_second_app",navigationAppPoints.size()>1?navigationAppPoints.at(1):QJsonValue(QJsonArray())},{"navigation_third_app",navigationAppPoints.size()>2?navigationAppPoints.at(2):QJsonValue(QJsonArray())},
                {"selected",window->property("selected").toInt()},{"overview",window->property("overview").toBool()},
                {"drop_allowed",window->property("dropAllowed").toBool()},
                {"drag_slot",window->property("dragSlot").toInt()},{"drop_space",window->property("dropSpace").toInt()},{"drop_position",window->property("dropPosition").toInt()},
                {"content_y",window->findChild<QQuickItem *>("deck")->property("contentY").toDouble()},
                {"content_x",window->findChild<QQuickItem *>("deck")->property("contentX").toDouble()},
                {"navigation_default",window->property("navigationOverride").isNull()},{"motion_default",window->property("motionOverride").isNull()},
                {"managed_navigation_pinned",settings.navigationPinned()},{"managed_reduced_motion",settings.reducedMotion()},{"managed_dim_unfocused",settings.dimUnfocused()},
                {"configuration_view_defaults",center("configurationViewDefaults")},
                {"catalog_notice",session.catalogNotice()},{"busy",session.busy()},{"error",session.error()},
                {"workspace_count",listProperty(window,"spaces").size()},
                {"appearance_open",window->property("appearanceOpen").toBool()},
                {"application_menu_open",window->property("applicationMenuOpen").toBool()},
                {"layout_menu_open",window->property("layoutMenuOpen").toBool()},
                {"move_right_item",center("moveRightMenuItem")},
                {"theme_search_focus",window->property("themeSearchFocus").toBool()},
                {"theme_apply_button",center("workspaceThemeApply")},{"theme_default_button",center("workspaceThemeDefault")},{"theme_default_index",settings.themeIndex()},{"workspace_themes",QJsonArray::fromVariantList(listProperty(window,"workspaceThemes"))},{"theme_search_field",center("themeSearch")},{"theme_help_button",center("themeHelpButton")},{"theme_help_open",window->property("themeHelpOpen").toBool()},
                {"theme_matches",window->property("themeMatchCount").toInt()},
                {"theme_directory",themes.themesPath()},{"theme_directory_status",themes.directoryStatus()},{"theme_catalog_count",themes.catalog().size()},
                {"chrome_background",window->color().name()},
                {"application_menu_button",center("applicationMenuButton")},{"appearance_menu_item",center("appearanceMenuItem")},{"terminal_colors_menu",center("terminalColorsMenuItem")},
                {"rename_workspace_item",center("renameWorkspaceMenuItem")},{"workspace_folder_item",center("workspaceFolderMenuItem")},
                {"workspace_form_mode",window->property("workspaceFormMode").toString()},
                {"workspace_names",QJsonArray::fromVariantList(listProperty(window,"spaces"))},
                {"workspace_directories",QJsonArray::fromVariantList(listProperty(window,"directories"))},
                {"folder_focus",window->property("folderFocused").toBool()},
                {"folder_browser_open",window->property("folderBrowserOpen").toBool()},
                {"folder_browser_location",window->property("folderBrowserLocation").toUrl().toLocalFile()},
                {"folder_choices",folderChoices},{"folder_accept",folderAccept},{"folder_list",folderList},{"folder_list_moving",folderMoving},
                {"folder_browser_selection",window->property("folderBrowserSelection").toUrl().toLocalFile()},
                {"browse_folder_button",center("browseWorkspaceFolderButton")},
                {"name_input",window->findChild<QQuickItem *>("workspaceNameInput")->property("text").toString()},
                {"folder_input",window->findChild<QQuickItem *>("workspaceFolderInput")->property("text").toString()},
                {"form_submit_enabled",window->findChild<QQuickItem *>("submitWorkspaceButton")->isEnabled()},
                {"creation_open",window->property("creationOpen").toBool()},
                {"navigation_pinned",window->property("navigationPinned").toBool()},{"navigation_docked",window->property("navigationDocked").toBool()},
                {"navigation_agent_labels",navigationAgents},{"navigation_panes",navigationPanes},{"key_chips",keyChips},{"welcome_apps",welcomeApps},{"navigation_hosts",navigationHosts},{"navigation_host_panes",navigationHostPanes},{"hosts_button",center("hostsButton")},{"host_choice_0",center("hostChoice0")},{"add_host_button",center("addHostButton")},{"host_chooser_open",window->property("hostChooserOpen").toBool()},{"focus_item",window->activeFocusItem()?window->activeFocusItem()->objectName():QString()},{"focus_chain",[window]{QString chain;for(auto *item=window->activeFocusItem();item;item=item->parentItem())chain+=QString(item->metaObject()->className())+":"+item->objectName()+(item->isVisible()?"":"(hidden)")+" < ";return chain;}()},{"new_host_button",center("newHostButton")},{"remove_host_1",center("removeHost1")},
                {"host_dialog_open",window->property("hostDialogOpen").toBool()},{"host_suggestion_0",center("hostSuggestion0")},{"save_host_button",center("saveHostButton")},{"saved_hosts",QJsonArray::fromVariantList(hosts.saved())},{"host_reachability",QJsonObject::fromVariantMap(hosts.reachability())},{"navigation_workspace_rows",navigationWorkspaces},{"title_workspace_button",center("workspaceButton")},{"navigation_filter",navigationSearch},{"expand_workspace_0",center("expandWorkspace0")},{"expand_workspace_1",center("expandWorkspace1")},{"navigation_section",window->property("navigationSection").toString()},{"navigation_pin",center("navigationPin")},
                {"navigation_search",navigationSearch},{"kind_filter_button",center("kindFilterButton")},{"kind_menu_open",window->property("kindMenuOpen").toBool()},{"new_button",center("newButton")},{"new_menu_open",window->property("newMenuOpen").toBool()},{"navigation_search_focus",window->property("navigationSearchFocused").toBool()},
                {"navigation_matches",QJsonArray::fromVariantList(listProperty(window,"navigationMatches"))},
                
                {"navigation_agents",center("navigationAgents")},{"navigation_agent_indices",QJsonArray::fromVariantList(listProperty(window,"agentIndices"))},
                {"navigation_first_agent",navigationAgentPoints.isEmpty()?QJsonValue(QJsonArray()):navigationAgentPoints.at(0)},{"navigation_workspace_1",center("navigationWorkspace1")},
                {"drawer_open",window->property("drawerOpen").toBool()},{"name_focus",window->property("nameFocused").toBool()},
                {"new_workspace_button",center("newWorkspaceButton")},
                {"terminal_search_match_case",center("terminalSearchMatchCase")},{"terminal_search_whole_word",center("terminalSearchWholeWord")},
                {"terminal_search_open",window->property("terminalSearchOpen").toBool()},{"terminal_search_focus",window->property("terminalSearchFocused").toBool()},
                {"terminal_search_state",searchController ? QJsonObject::fromVariantMap(searchController->property("state").toMap()) : QJsonObject()},
                {"terminal_search_next",center("terminalSearchNext")},{"terminal_search_close",center("terminalSearchClose")},
                {"panes",panes},{"platform",QGuiApplication::platformName()}};
            QSaveFile report(path);if(report.open(QIODevice::WriteOnly)){report.write(QJsonDocument(data).toJson());report.commit();}
            // Inject only through the window so tests exercise QML gesture arbitration too.
            QFile wheelRequest(path+".wheel");
            if(wheelRequest.open(QIODevice::ReadOnly)) {
                const auto request=QJsonDocument::fromJson(wheelRequest.read(4096)).object();
                const int index=request["pane"].toInt();
                if(index>=0 && index<items.size()) {
                    auto *item=qobject_cast<TerminalItem *>(items[index].value<QObject *>());
                    if(item) {
                        auto *source=request["deck"].toBool()?window->findChild<QQuickItem *>("deck"):item;
                        const auto local=source->mapToScene(QPointF(source->width()/2,source->height()/2));
                        const auto phase=[&](Qt::ScrollPhase value){QWheelEvent event(local,window->mapToGlobal(local),QPoint(),QPoint(),Qt::NoButton,Qt::NoModifier,value,false);QCoreApplication::sendEvent(window,&event);};
                        if(request["begin"].toBool())phase(Qt::ScrollBegin);
                        const auto delta=[&request](const char *key){const auto values=request[key].toArray();return QPoint(qBound(-120,values[0].toInt(),120),qBound(-120,values[1].toInt(),120));};
                        for(int count=qBound(1,request["count"].toInt(1),200);count>0;--count) {
                            QWheelEvent event(local,window->mapToGlobal(local),delta("pixel"),delta("angle"),Qt::NoButton,Qt::NoModifier,Qt::ScrollUpdate,request["inverted"].toBool());
                            QCoreApplication::sendEvent(window,&event);
                        }
                        if(request["end"].toBool())phase(Qt::ScrollEnd);
                    }
                }
                wheelRequest.close();QFile::remove(path+".wheel");
            }
            if(QFile::exists(path+".capture")) {
                const auto image=window->grabWindow();
                if(image.save(path+".png")) {
                    QJsonArray cursors;
                    for(const auto &value:items) {
                        auto *item=qobject_cast<TerminalItem *>(value.value<QObject *>());if(!item)continue;
                        const auto rect=item->mapRectToScene(item->caret());
                        const qreal sx=qreal(image.width())/window->width(),sy=qreal(image.height())/window->height();
                        const QRect pixels=QRect(qRound(rect.x()*sx),qRound(rect.y()*sy),qRound(rect.width()*sx),qRound(rect.height()*sy)).intersected(image.rect());
                        int cursor=0,background=0;
                        for(int y=pixels.top();y<=pixels.bottom();++y)for(int x=pixels.left();x<=pixels.right();++x) {
                            const auto color=image.pixelColor(x,y);
                            if(color==item->cursorColor())++cursor;
                            if(color==item->backgroundColor())++background;
                        }
                        cursors.append(QJsonObject{{"cursor_pixels",cursor},{"background_pixels",background},{"area",pixels.width()*pixels.height()}});
                    }
                    QSaveFile metrics(path+".cursor.json");if(metrics.open(QIODevice::WriteOnly)){metrics.write(QJsonDocument(cursors).toJson());metrics.commit();}
                    QFile::remove(path+".capture");
                }
            }
        });reporter.start();
    }
    return app.exec();
}

#pragma once

// Curated launchers shared by AppKit and Qt. Package names were checked
// against Homebrew, Fedora 44, Debian and Arch (2026-11-07). Empty names
// mean that the manager did not have that package.
typedef struct {
    const char *id, *name, *command, *description, *section;
    const char *brew, *dnf, *apt, *pacman, *copr;
} BandCuratedApp;

static const BandCuratedApp band_curated_apps[] = {
    {"lazygit", "Lazygit", "lazygit", "Git in the terminal: stage, commit, rebase", "Development", "lazygit", "", "lazygit", "lazygit", "dejan/lazygit"},
    {"lazydocker", "Lazydocker", "lazydocker", "Containers, images and logs", "Docker/LXC/K8s", "lazydocker", "", "", "lazydocker", ""},
    {"btop", "btop", "btop", "Processes, CPU, memory, disks and network", "Dashboards", "btop", "btop", "btop", "btop", ""},
    {"htop", "htop", "htop", "Interactive process viewer", "Dashboards", "htop", "htop", "htop", "htop", ""},
    {"yazi", "Yazi", "yazi", "File manager with previews", "File Managers", "yazi", "", "", "yazi", "lihaohong/yazi"},
    {"neovim", "Neovim", "nvim", "Editor", "Editors", "neovim", "neovim", "neovim", "neovim", ""},
    {"k9s", "k9s", "k9s", "Kubernetes clusters", "Docker/LXC/K8s", "k9s", "k9s", "", "k9s", ""},
    {"tig", "tig", "tig", "Git history browser", "Development", "tig", "tig", "tig", "tig", ""},
    {"ncdu", "ncdu", "ncdu", "Disk usage by folder", "Miscellaneous", "ncdu", "ncdu", "ncdu", "ncdu", ""},
    {"gitui", "GitUI", "gitui", "Git in the terminal, keyboard first", "Development", "gitui", "gitui", "", "gitui", ""},
};

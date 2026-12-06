export const THEMES = {
  atlas: {
    id: 'atlas',
    label: 'Atlas',
    bg: '#141312',
    bgDim: '#0d0c0b',
    surface: '#1f1d1b',
    surfaceElevated: '#2b2825',
    border: '#3d3833',
    text: '#ede1cb',
    muted: '#b8aa96',
    accent: '#e85d1a',
    green: '#8eb07c',
    aqua: '#6bb3a8',
    blue: '#6fa3b8',
    yellow: '#dfa447',
    purple: '#c28ab0',
    red: '#e0644c',
  },
  everforest: {
    id: 'everforest',
    label: 'Everforest',
    bg: '#232a2e',
    bgDim: '#1e2428',
    surface: '#2d353b',
    surfaceElevated: '#343f44',
    border: '#475258',
    text: '#d3c6aa',
    muted: '#a3b0a2',
    accent: '#a7c080',
    green: '#a7c080',
    aqua: '#83c092',
    blue: '#7fbbb3',
    yellow: '#dbbc7f',
    purple: '#d699b6',
    red: '#e67e80',
  },
  'tokyo-night': {
    id: 'tokyo-night',
    label: 'Tokyo Night',
    bg: '#16161e',
    bgDim: '#121218',
    surface: '#1a1b26',
    surfaceElevated: '#292e42',
    border: '#414868',
    text: '#c0caf5',
    muted: '#9aa5ce',
    accent: '#7aa2f7',
    green: '#9ece6a',
    aqua: '#73daca',
    blue: '#7aa2f7',
    yellow: '#e0af68',
    purple: '#bb9af7',
    red: '#f7768e',
  },
  nord: {
    id: 'nord',
    label: 'Nord',
    bg: '#242933',
    bgDim: '#1e222a',
    surface: '#2e3440',
    surfaceElevated: '#3b4252',
    border: '#4c566a',
    text: '#d8dee9',
    muted: '#aeb7c7',
    accent: '#88c0d0',
    green: '#a3be8c',
    aqua: '#8fbcbb',
    blue: '#81a1c1',
    yellow: '#ebcb8b',
    purple: '#b48ead',
    red: '#bf616a',
  },
};

export const LAYERS = [
  {
    id: 'cloud',
    label: 'Cloud and External Fabric',
    y: 4.1,
    explodedY: 5.8,
    width: 11.4,
    depth: 7.4,
    colorKey: 'blue',
  },
  {
    id: 'brain',
    label: 'Second Brain and AI Intelligence',
    y: 1.4,
    explodedY: 2.0,
    width: 11.4,
    depth: 7.4,
    colorKey: 'purple',
  },
  {
    id: 'dotfiles',
    label: 'Dotfiles Control Plane',
    y: -1.4,
    explodedY: -2.0,
    width: 11.4,
    depth: 7.4,
    colorKey: 'accent',
  },
  {
    id: 'macos',
    label: 'Local macOS Runtime and Workspace',
    y: -4.1,
    explodedY: -5.8,
    width: 11.4,
    depth: 7.4,
    colorKey: 'green',
  },
];

export const CONDUIT_KINDS = {
  symlink: { label: 'Symlink and XDG wiring', colorKey: 'aqua', dash: false },
  git: { label: 'Git commit, rebase, push', colorKey: 'blue', dash: false },
  backup: { label: 'Rsync mirror and Git bundle', colorKey: 'yellow', dash: true },
  ai: { label: 'Hooks, MCP, and capture', colorKey: 'purple', dash: false },
  theme: { label: 'Theme and palette cascade', colorKey: 'accent', dash: false },
  vpn: { label: 'WireGuard and Network Share SMB', colorKey: 'green', dash: true },
};

export const NODES = [
  {
    id: 'github',
    layer: 'cloud',
    pos: [-3.4, -0.9],
    shape: 'dual-monolith',
    colorKey: 'blue',
    shortLabel: 'GitHub Remotes',
    title: 'GitHub Remotes (Public and Private)',
    summary:
      'Dual-repository origin split: public gmarques-x/dotfiles for macOS setup and private gmarques-x/second-brain for knowledge, agents, and session history.',
    why: 'Separating public machine automation from private notes and agent rules lets fresh Macs clone dotfiles unauthenticated first, then authenticate with gh and SSH for the private vault.',
    paths: [
      'gmarques-x/dotfiles (public, CI ubuntu-latest)',
      'gmarques-x/second-brain (private)',
      '~/.ssh/config.d/github',
    ],
    commands: ['gh auth login', 'dots-sync'],
    cameraOffset: [4.2, 2.4, 5.2],
  },
  {
    id: 'onedrive',
    layer: 'cloud',
    pos: [0.3, 1.3],
    shape: 'vault-stack',
    colorKey: 'yellow',
    shortLabel: 'OneDrive CloudStorage',
    title: 'OneDrive CloudStorage Mirror',
    summary:
      'Holds shared SSH keys in dot-ssh/ plus a readable Markdown vault/ mirror and an atomic second-brain.bundle outside the live .git folder.',
    why: 'Keeping .git out of OneDrive File Provider prevents placeholder dehydration and conflicted git objects while still making notes browsable anywhere and restorable offline (ADR-0001).',
    paths: [
      '~/Library/CloudStorage/OneDrive-Personal/dot-ssh/',
      '~/Library/CloudStorage/OneDrive-Personal/second-brain/vault/',
      '~/Library/CloudStorage/OneDrive-Personal/second-brain/second-brain.bundle',
    ],
    commands: ['second-brain-backup --status', 'second-brain-backup --merge-onedrive'],
    cameraOffset: [4.5, 2.5, 5.0],
  },
  {
    id: 'homelab',
    layer: 'cloud',
    pos: [3.6, -1.0],
    shape: 'hex-relay',
    colorKey: 'green',
    shortLabel: 'Lab VPN and Network Share',
    title: 'Lab VPN and LAN Network Share',
    summary:
      'Standalone Swift/WireGuard menu bar app (lab-vpn repo) paired with a prompted LAN SMB share mounted to ~/network-share with zero IPs stored in Git.',
    why: 'Keeping lab-vpn independent and prompting for the network-share IP at install time keeps the public dotfiles repository completely free of private LAN addresses.',
    paths: [
      '~/Developer/lab-vpn/ (standalone repo)',
      '~/Applications/Lab VPN.app',
      'smb://guest:@<prompted-ip>/network-share -> ~/network-share',
    ],
    commands: ['dots-doctor'],
    cameraOffset: [4.2, 2.4, 5.0],
  },
  {
    id: 'vault',
    layer: 'brain',
    pos: [0.0, 0.0],
    shape: 'para-core',
    colorKey: 'purple',
    shortLabel: 'Second Brain Vault',
    title: 'Second Brain Vault (Developer PARA)',
    summary:
      'Local Git-backed Markdown vault at ~/Developer/second-brain organized into Inbox, Projects, Areas, Resources, Sessions, and shared agent configuration.',
    why: 'Running the vault on local SSD gives Obsidian, ripgrep, and AI agents instant zero-latency search and clean Git commits without cloud sync locking.',
    paths: [
      '~/Developer/second-brain/00-Inbox/',
      '~/Developer/second-brain/01-Projects/<repo>/',
      '~/Developer/second-brain/02-Areas/ and 03-Resources/',
      '~/Developer/second-brain/04-Sessions/YYYY-MM/',
      '~/Developer/second-brain/agents/',
    ],
    commands: ['second-brain-sync --scan-developer'],
    cameraOffset: [4.8, 2.6, 5.4],
  },
  {
    id: 'agents',
    layer: 'brain',
    pos: [-3.6, 1.2],
    shape: 'neural-octa',
    colorKey: 'purple',
    shortLabel: 'Antigravity and Claude',
    title: 'Antigravity, agy CLI, and Claude Runtime',
    summary:
      'Global AI configuration dynamically symlinked from second-brain/agents/ into ~/.gemini/, ~/.gemini/config/, and ~/.claude/, with merged hooks and scoped MCP.',
    why: 'Storing rules, custom subagents, skills, and hooks inside the private vault keeps AI behavior versioned and identical across Antigravity Desktop, agy CLI, and Claude Code.',
    paths: [
      '~/.gemini/GEMINI.md -> second-brain/agents/GEMINI.md',
      '~/.gemini/config/{rules,skills,agents}/',
      '~/.gemini/config/hooks.json (second-brain-auto + impeccable)',
      '~/.gemini/config/mcp_config.json (second-brain + blender)',
      '~/.claude/CLAUDE.md',
    ],
    commands: ['bash bin/apply-app-configs'],
    cameraOffset: [4.4, 2.3, 4.8],
  },
  {
    id: 'obsidian',
    layer: 'brain',
    pos: [3.4, 1.4],
    shape: 'crystal-facet',
    colorKey: 'aqua',
    shortLabel: 'Obsidian Graph',
    title: 'Obsidian Vault and Live Styling',
    summary:
      'Visualizes and edits the local Second Brain using Dashboard.md, Second Brain Map.canvas, Second Brain.base, and live theme snippets.',
    why: 'Because the vault stays local and bin/theme writes .obsidian/snippets/dotfiles-theme.css directly, Obsidian updates its palette immediately alongside your terminal.',
    paths: [
      '~/Developer/second-brain/Dashboard.md',
      '~/Developer/second-brain/.obsidian/snippets/dotfiles-theme.css',
      '~/Library/Application Support/obsidian/obsidian.json',
    ],
    commands: ['theme atlas', 'theme everforest-dark'],
    cameraOffset: [4.2, 2.2, 4.8],
  },
  {
    id: 'sync-daemon',
    layer: 'brain',
    pos: [1.9, -1.7],
    shape: 'orbital-ring',
    colorKey: 'yellow',
    shortLabel: 'Sync and Backup Daemon',
    title: 'Second Brain Hooks and LaunchAgent',
    summary:
      'Combines SessionStart/Stop hooks (second-brain-sync.py) with a WatchPaths + 5-minute LaunchAgent (second-brain-backup) and merge-first anti-downgrade guards.',
    why: 'Every repo in ~/Developer is auto-indexed into 01-Projects, completed AI sessions are logged with secret redaction, and newer OneDrive bundles are merged before overwriting (ADR-0002).',
    paths: [
      '~/Library/LaunchAgents/com.gmarques.second-brain-backup.plist',
      '~/.local/bin/second-brain-backup',
      '~/.local/bin/second-brain-sync',
      '~/.local/state/dotfiles/second-brain-backup.log',
    ],
    commands: [
      'second-brain-backup --status',
      'second-brain-sync --scan-developer',
    ],
    cameraOffset: [4.2, 2.3, 4.8],
  },
  {
    id: 'installer',
    layer: 'dotfiles',
    pos: [-3.5, -1.2],
    shape: 'command-tower',
    colorKey: 'accent',
    shortLabel: 'Zen TUI Installer',
    title: 'Zen TUI Bootstrapper (install.sh)',
    summary:
      '10-step idempotent installer pairing install.sh with bin/install-tui.py: live sub-task tree, Brewfile picker, and a RAM-only Unix-socket SUDO_ASKPASS modal.',
    why: 'Homebrew 7.0+ resets sudo timestamps on startup, so an AF_UNIX socket inside RAM captures your password once in a masked modal without ever writing credentials to disk (ADR-0002).',
    paths: [
      'install.sh',
      'bin/install-tui.py',
      'Brewfile and Brewfile.apps',
      '~/.local/state/dotfiles/last-install.log',
    ],
    commands: ['./install.sh --demo', './install.sh', './install.sh --plain'],
    cameraOffset: [4.4, 2.3, 5.0],
  },
  {
    id: 'xdg-hub',
    layer: 'dotfiles',
    pos: [0.0, -0.2],
    shape: 'routing-hub',
    colorKey: 'aqua',
    shortLabel: 'XDG Symlink Hub',
    title: 'XDG Config Router and Safe Seeding',
    summary:
      'Keeps ~/ down to four dotfiles by routing tools into ~/.config/* and ~/.local/bin/*, while safely seeding GUI apps without clobbering existing preferences.',
    why: 'Moving configs to XDG links means editing ~/.config/zsh or ~/.config/nvim edits the dotfiles repo directly, while legacy files are archived under ~/.local/state/dotfiles/backup/.',
    paths: [
      '~/.zshenv -> ~/Developer/dotfiles/zsh/.zshenv',
      '~/.config/{zsh,ghostty,starship,git,nvim,yazi,atuin}/',
      '~/.local/bin/{theme,dots-sync,dots-doctor}',
      'macos/app-configs.sh',
    ],
    commands: ['bash bin/apply-app-configs', 'bash tests/app-configs.test.sh'],
    cameraOffset: [4.6, 2.4, 5.2],
  },
  {
    id: 'theme-engine',
    layer: 'dotfiles',
    pos: [-1.4, 1.8],
    shape: 'prism-engine',
    colorKey: 'accent',
    shortLabel: '24-Theme Engine',
    title: 'Unified 24-Theme and Wallpaper Switcher',
    summary:
      'Applies 24 palettes across 7 families (Atlas, Everforest, Tokyo Night, Nord, Catppuccin, Gruvbox, Rose Pine) to terminal, editor, GUI, and macOS surfaces.',
    why: 'One command coordinates Ghostty, Zsh, Starship, Neovim, VS Code, Antigravity, Obsidian, Mailspring, Finder accent tint, and per-Space wallpapers simultaneously.',
    paths: [
      'bin/theme and bin/theme-tui.py',
      'themes/*.sh and wallpapers/*',
      'bin/{antigravity,mailspring,chrome,vscode}-theme.py + theme.d/*',
      '~/.local/state/dotfiles/theme',
    ],
    commands: ['theme', 'theme atlas', 'theme wallpaper list'],
    cameraOffset: [4.2, 2.2, 4.8],
  },
  {
    id: 'dots-sync',
    layer: 'dotfiles',
    pos: [3.4, -0.9],
    shape: 'bridge-arch',
    colorKey: 'blue',
    shortLabel: 'dots-sync and Doctor',
    title: 'Bidirectional Sync, Doctor, and CI',
    summary:
      'dots-sync commits, rebases, pushes, and selectively applies changes for both dotfiles and second-brain; dots-doctor audits symlinks, bundles, and TCC state.',
    why: 'Differential change detection skips Brewfile or macOS steps unless their files changed, keeping cross-Mac synchronization fast and verifiable against tests/run-all.sh.',
    paths: [
      'bin/dots-sync',
      'bin/dots-doctor',
      'tests/run-all.sh',
      '.github/workflows/ci.yml',
    ],
    commands: ['dots-sync --dry-run', 'dots-doctor', 'bash tests/run-all.sh'],
    cameraOffset: [4.4, 2.3, 4.8],
  },
  {
    id: 'terminal-stack',
    layer: 'macos',
    pos: [-3.1, 0.8],
    shape: 'terminal-slab',
    colorKey: 'green',
    shortLabel: 'Ghostty, Zsh, Neovim',
    title: 'Terminal and CLI Toolchain',
    summary:
      'Ghostty terminal running modular zsh/conf.d/00..98, Starship prompt, LazyVim Neovim, Yazi file manager, Atuin history, fzf, zoxide, eza, bat, delta, and lazygit.',
    why: 'Live shells reload theme colors at the next prompt via 05-theme.zsh and preserve Ghostty shell integration across dots-sync and exec zsh.',
    paths: [
      'ghostty/ and starship/',
      'zsh/conf.d/{00-ghostty,05-theme,20-aliases,40-tools,90-prompt}.zsh',
      'nvim/, vim/, yazi/, atuin/, git/',
    ],
    commands: ['dots-sync', 'finder', 'lg'],
    cameraOffset: [4.4, 2.4, 5.0],
  },
  {
    id: 'macos-os',
    layer: 'macos',
    pos: [0.3, -1.5],
    shape: 'system-plinth',
    colorKey: 'green',
    shortLabel: 'macOS System Layer',
    title: 'macOS Preferences, Debloat, and Windowing',
    summary:
      'Configures Dock, Finder sidebar (via Swift), trackpad, Hyperkey (Caps Lock to Ctrl+Opt+Shift+Cmd), Rectangle tiling, Thor launcher, BetterCmdTab, and disables 15 Apple background agents.',
    why: 'Automation runs without disabling SIP: macos/agents.sh disables user-domain Siri, suggestions, and ad daemons while preserving system integrity.',
    paths: [
      'macos/{settings,debloat,agents}.sh',
      'macos/sidebar.swift',
      'hyperkey/, rectangle/, thor/',
    ],
    commands: ['macos/settings.sh', 'macos/agents.sh status'],
    cameraOffset: [4.4, 2.3, 5.0],
  },
  {
    id: 'workspace-apps',
    layer: 'macos',
    pos: [3.3, 0.9],
    shape: 'studio-blocks',
    colorKey: 'aqua',
    shortLabel: 'Developer and GUI Apps',
    title: 'Developer Repos and Themed GUI Apps',
    summary:
      'Projects under ~/Developer/* alongside VS Code, Google Chrome, Mailspring (compiled LESS theme), and conditional Blender MCP automation on localhost:9876.',
    why: 'Every repo in ~/Developer/* is automatically discovered by second-brain-sync and linked back into 01-Projects, closing the loop between code and knowledge.',
    paths: [
      '~/Developer/<repo>/',
      '~/.config/vscode/settings.json',
      '~/Library/Application Support/Mailspring/packages/dotfiles-theme/',
      'Blender MCP (localhost:9876 via uv)',
    ],
    commands: ['second-brain-sync --scan-developer', 'dots-doctor'],
    cameraOffset: [4.3, 2.3, 5.0],
  },
];

export const CONDUITS = [
  {
    id: 'c-github-installer',
    from: 'github',
    to: 'installer',
    kind: 'git',
    label: 'Clones dotfiles and pulls private second-brain',
    flows: ['overview', 'bootstrap'],
    arcLift: 0.4,
  },
  {
    id: 'c-onedrive-installer',
    from: 'onedrive',
    to: 'installer',
    kind: 'backup',
    label: 'Restores dot-ssh and offline Second Brain bundle',
    flows: ['overview', 'bootstrap'],
    arcLift: 0.5,
  },
  {
    id: 'c-installer-xdg',
    from: 'installer',
    to: 'xdg-hub',
    kind: 'symlink',
    label: 'Creates XDG directories and symlinks ~/.config/*',
    flows: ['overview', 'bootstrap'],
    arcLift: 0.35,
  },
  {
    id: 'c-installer-macos',
    from: 'installer',
    to: 'macos-os',
    kind: 'symlink',
    label: 'Applies defaults, Finder sidebar, debloat, and Login Items',
    flows: ['overview', 'bootstrap'],
    arcLift: 0.4,
  },
  {
    id: 'c-installer-theme',
    from: 'installer',
    to: 'theme-engine',
    kind: 'theme',
    label: 'Launches Zen theme picker (theme --select-once)',
    flows: ['overview', 'bootstrap'],
    arcLift: 0.35,
  },
  {
    id: 'c-xdg-terminal',
    from: 'xdg-hub',
    to: 'terminal-stack',
    kind: 'symlink',
    label: 'Symlinks Ghostty, Zsh, Starship, Neovim, Yazi, and Atuin',
    flows: ['overview', 'bootstrap'],
    arcLift: 0.35,
  },
  {
    id: 'c-xdg-macos',
    from: 'xdg-hub',
    to: 'macos-os',
    kind: 'symlink',
    label: 'Seeds Rectangle, Hyperkey, Thor, and BetterCmdTab',
    flows: ['overview', 'bootstrap'],
    arcLift: 0.35,
  },
  {
    id: 'c-xdg-agents',
    from: 'xdg-hub',
    to: 'agents',
    kind: 'symlink',
    label: 'Links rules, skills, subagents, and merges hooks.json',
    flows: ['overview', 'bootstrap', 'brain-loop'],
    arcLift: 0.4,
  },
  {
    id: 'c-workspace-daemon',
    from: 'workspace-apps',
    to: 'sync-daemon',
    kind: 'ai',
    label: 'Scans ~/Developer/* into 01-Projects/ on change',
    flows: ['overview', 'brain-loop'],
    arcLift: 0.45,
  },
  {
    id: 'c-agents-daemon',
    from: 'agents',
    to: 'sync-daemon',
    kind: 'ai',
    label: 'SessionStart injects context; Stop logs to 04-Sessions/',
    flows: ['overview', 'brain-loop'],
    arcLift: 0.4,
  },
  {
    id: 'c-daemon-vault',
    from: 'sync-daemon',
    to: 'vault',
    kind: 'ai',
    label: 'Indexes project notes and redacted session logs atomically',
    flows: ['overview', 'brain-loop'],
    arcLift: 0.35,
  },
  {
    id: 'c-vault-agents',
    from: 'vault',
    to: 'agents',
    kind: 'ai',
    label: 'Feeds AGENTS.md, ADRs, overview.md, and skills to agents',
    flows: ['overview', 'brain-loop'],
    arcLift: 0.35,
  },
  {
    id: 'c-vault-obsidian',
    from: 'vault',
    to: 'obsidian',
    kind: 'ai',
    label: 'Local SSD Markdown vault with graph, canvas, and bases',
    flows: ['overview', 'brain-loop'],
    arcLift: 0.35,
  },
  {
    id: 'c-dotssync-github',
    from: 'dots-sync',
    to: 'github',
    kind: 'git',
    label: 'Commits, rebases, and pushes both dotfiles and second-brain',
    flows: ['overview', 'sync-backup'],
    arcLift: 0.5,
  },
  {
    id: 'c-dotssync-daemon',
    from: 'dots-sync',
    to: 'sync-daemon',
    kind: 'backup',
    label: 'Triggers immediate Second Brain backup pass after sync',
    flows: ['overview', 'sync-backup'],
    arcLift: 0.4,
  },
  {
    id: 'c-daemon-onedrive',
    from: 'sync-daemon',
    to: 'onedrive',
    kind: 'backup',
    label: 'Rsyncs vault/ and builds atomic second-brain.bundle',
    flows: ['overview', 'sync-backup'],
    arcLift: 0.45,
  },
  {
    id: 'c-onedrive-github',
    from: 'onedrive',
    to: 'github',
    kind: 'git',
    label: 'Merge-first recovery reconciles unpushed notes before push',
    flows: ['overview', 'sync-backup'],
    arcLift: 0.35,
  },
  {
    id: 'c-homelab-macos',
    from: 'homelab',
    to: 'macos-os',
    kind: 'vpn',
    label: 'WireGuard tunnel unlocks LAN network-share SMB mount',
    flows: ['overview', 'sync-backup'],
    arcLift: 0.55,
  },
  {
    id: 'c-theme-terminal',
    from: 'theme-engine',
    to: 'terminal-stack',
    kind: 'theme',
    label: 'Updates Ghostty, Zsh, Starship, Neovim, Yazi, and fzf live',
    flows: ['overview', 'theme-cascade'],
    arcLift: 0.35,
  },
  {
    id: 'c-theme-obsidian',
    from: 'theme-engine',
    to: 'obsidian',
    kind: 'theme',
    label: 'Writes .obsidian/snippets/dotfiles-theme.css',
    flows: ['overview', 'theme-cascade'],
    arcLift: 0.45,
  },
  {
    id: 'c-theme-agents',
    from: 'theme-engine',
    to: 'agents',
    kind: 'theme',
    label: 'Syncs Antigravity Desktop and IDE palette configs',
    flows: ['overview', 'theme-cascade'],
    arcLift: 0.4,
  },
  {
    id: 'c-theme-workspace',
    from: 'theme-engine',
    to: 'workspace-apps',
    kind: 'theme',
    label: 'Updates VS Code, Mailspring LESS theme, and wallpapers',
    flows: ['overview', 'theme-cascade'],
    arcLift: 0.45,
  },
];

export const FLOWS = [
  {
    id: 'overview',
    label: 'Overview',
    headline: 'Complete system topology',
    description:
      'Four stacked layers keep machine configuration in dotfiles, knowledge and AI rules in second-brain, and cloud backups safely decoupled from live local I/O.',
    steps: [],
  },
  {
    id: 'bootstrap',
    label: 'Bootstrap',
    headline: 'Fresh Mac to ready workstation',
    description:
      'One curl command installs Xcode CLT and Homebrew, runs the 10-step Zen TUI installer with RAM-only sudo, restores SSH and Second Brain, and wires every config.',
    steps: [
      {
        nodeId: 'github',
        title: 'Clone public dotfiles first',
        detail:
          'install.sh pulls gmarques-x/dotfiles without auth, then authenticates gh during Git setup to pull private gmarques-x/second-brain.',
      },
      {
        nodeId: 'installer',
        title: 'Run Zen TUI with RAM-only askpass',
        detail:
          'bin/install-tui.py opens an AF_UNIX socket in RAM so sudo prompts appear inside the TUI modal without touching disk.',
      },
      {
        nodeId: 'onedrive',
        title: 'Hydrate SSH keys and offline vault',
        detail:
          'OneDrive links ~/.ssh to dot-ssh/ and merges any newer second-brain.bundle or Markdown notes before local backup starts.',
      },
      {
        nodeId: 'xdg-hub',
        title: 'Route configs to XDG and link agents',
        detail:
          'Creates ~/.config/* links, seeds Thor/Rectangle/Hyperkey safely, and symlinks second-brain/agents/ into ~/.gemini and ~/.claude.',
      },
      {
        nodeId: 'macos-os',
        title: 'Harden macOS settings and debloat',
        detail:
          'Applies Dock, Finder sidebar, Hyperkey shortcuts, Everforest pointer, and disables ~15 Apple suggestion/Siri user agents.',
      },
      {
        nodeId: 'theme-engine',
        title: 'Pick theme and wallpaper once',
        detail:
          'Launches theme --select-once so all terminal, editor, and GUI surfaces align immediately before reboot.',
      },
    ],
  },
  {
    id: 'brain-loop',
    label: 'AI Memory',
    headline: 'Continuous Second Brain and AI loop',
    description:
      'Every project under ~/Developer and every AI session flows automatically into local Markdown notes, feeding future sessions with grounded recall.',
    steps: [
      {
        nodeId: 'workspace-apps',
        title: 'Work in any ~/Developer project',
        detail:
          'Adding or modifying repositories triggers WatchPaths and periodic scans across ~/Developer/*.',
      },
      {
        nodeId: 'sync-daemon',
        title: 'Detect stacks and capture hooks',
        detail:
          'second-brain-sync.py scans stack markers (Swift, Python, Node, Brewfile) and listens to SessionStart and Stop hooks with secret redaction.',
      },
      {
        nodeId: 'vault',
        title: 'Persist in Developer PARA Markdown',
        detail:
          'Projects land in 01-Projects/<repo>/overview.md, architectural choices in ADRs, and sessions in 04-Sessions/YYYY-MM/.',
      },
      {
        nodeId: 'agents',
        title: 'Inject memory into next AI session',
        detail:
          'SessionStart hooks and the scoped second-brain MCP server feed overview, decisions, and past sessions back to Antigravity and agy CLI.',
      },
      {
        nodeId: 'obsidian',
        title: 'Browse graph, canvas, and bases locally',
        detail:
          'Obsidian reads the exact same local Markdown directory at full SSD speed with zero cloud placeholder lag.',
      },
    ],
  },
  {
    id: 'sync-backup',
    label: 'Sync and Backup',
    headline: 'Multi-Mac sync and OneDrive safety',
    description:
      'GitHub synchronizes committed history across Macs while a LaunchAgent mirrors readable notes and atomic Git bundles to OneDrive with anti-downgrade protection.',
    steps: [
      {
        nodeId: 'dots-sync',
        title: 'Commit and rebase both repositories',
        detail:
          'dots-sync creates a machine-stamped commit, rebases remote updates for both dotfiles and second-brain, and reapplies only changed subsystems.',
      },
      {
        nodeId: 'github',
        title: 'Exchange signed commits via SSH',
        detail:
          'GitHub acts as the multi-Mac rendezvous point with SSH commit signing backed by OneDrive dot-ssh keys.',
      },
      {
        nodeId: 'sync-daemon',
        title: 'Merge OneDrive before overwriting',
        detail:
          'second-brain-backup checks bundle ancestry first and fast-forwards or preserves diverged work in an onedrive-recovery branch.',
      },
      {
        nodeId: 'onedrive',
        title: 'Write mirror and atomic git bundle',
        detail:
          'rsync updates vault/ while git bundle --all refreshes second-brain.bundle only when HEAD changes.',
      },
      {
        nodeId: 'homelab',
        title: 'Mount LAN network-share when reachable',
        detail:
          'install.sh prompts for the share IP (stored only locally in ~/.local/state/dotfiles/network-share-host) and mounts smb://guest:@<IP>/network-share to ~/network-share.',
      },
    ],
  },
  {
    id: 'theme-cascade',
    label: 'Theme Cascade',
    headline: 'One command, 24 palettes, every surface',
    description:
      'Selecting any theme from Atlas to Everforest regenerates terminal, editor, AI desktop, Obsidian, Mailspring, and macOS appearance configs at once.',
    steps: [
      {
        nodeId: 'theme-engine',
        title: 'Read single source of truth in themes/*.sh',
        detail:
          'bin/theme loads the palette tokens (including optional split canvas_* and chrome_* tokens like Atlas) and persists the choice locally.',
      },
      {
        nodeId: 'terminal-stack',
        title: 'Recolor shells and terminal tools live',
        detail:
          'Ghostty, Zsh 05-theme.zsh, Starship, Neovim, Vim, bat, delta, lazygit, atuin, and yazi update immediately on the next prompt.',
      },
      {
        nodeId: 'obsidian',
        title: 'Run ~/.config/dotfiles/theme.d/* hooks',
        detail:
          'bin/theme runs executable hooks in ~/.config/dotfiles/theme.d/* (such as second-brain obsidian-theme) with the active theme palette.',
      },
      {
        nodeId: 'agents',
        title: 'Align Antigravity Desktop and IDE',
        detail:
          'bin/antigravity-theme.py updates Antigravity storage and config while keeping agy CLI inheriting the terminal palette.',
      },
      {
        nodeId: 'workspace-apps',
        title: 'Theme VS Code, Mailspring, and Spaces',
        detail:
          'Compiles Mailspring LESS theme, updates VS Code settings, sets Finder folder RGB tint, and applies wallpapers to all Mission Control Spaces.',
      },
    ],
  },
];

export const HOME_TREE = [
  {
    path: '~/.zshenv',
    status: 'Symlink (1 of 4 root files)',
    targetNode: 'xdg-hub',
    detail:
      'Points ZDOTDIR to ~/.config/zsh and defines XDG_CONFIG_HOME, XDG_CACHE_HOME, XDG_DATA_HOME, and XDG_STATE_HOME so ~ stays uncluttered.',
  },
  {
    path: '~/.ssh/',
    status: 'Symlink to OneDrive dot-ssh',
    targetNode: 'onedrive',
    detail:
      'Links directly to OneDrive Personal dot-ssh/ (merging any pre-existing local keys first) so every Mac shares SSH authentication and signing keys.',
  },
  {
    path: '~/.config/{zsh,ghostty,nvim,yazi,git}/',
    status: 'Symlinks into dotfiles repo',
    targetNode: 'terminal-stack',
    detail:
      'Live links straight into ~/Developer/dotfiles. Editing ~/.config/ghostty or ~/.config/zsh edits the repository directly for dots-sync.',
  },
  {
    path: '~/.config/{thor,bettercmdtab}/',
    status: 'Machine-local seeded configs',
    targetNode: 'macos-os',
    detail:
      'Seeded safely only when absent so per-Mac window and launcher habits stay local without polluting Git.',
  },
  {
    path: '~/.gemini/ and ~/.claude/',
    status: 'Dynamic links into second-brain/agents/',
    targetNode: 'agents',
    detail:
      'Links GEMINI.md, CLAUDE.md, rules/*.md, skills/*, and agents/* while non-destructively merging hooks.json and mcp_config.json.',
  },
  {
    path: '~/.local/bin/',
    status: 'Executable links',
    targetNode: 'dots-sync',
    detail:
      'Exposes theme, dots-sync, dots-doctor, second-brain-backup, second-brain-sync, and agy-statusline on PATH.',
  },
  {
    path: '~/.local/state/dotfiles/',
    status: 'Local state and timestamped backups',
    targetNode: 'installer',
    detail:
      'Stores selected Brewfile packages, current theme, last install log, backup lock/logs, and archived legacy dotfiles.',
  },
];

export const VAULT_TREE = [
  {
    path: '00-Inbox/',
    status: 'Rapid capture',
    targetNode: 'vault',
    detail: 'Raw notes, unfiled links, and quick captures waiting to be triaged into Projects, Areas, or Resources.',
  },
  {
    path: '01-Projects/<repo-name>/',
    status: 'Auto-indexed from ~/Developer/*',
    targetNode: 'sync-daemon',
    detail:
      'Contains overview.md (stack, remote, commands), decisions.md, adr-NNNN-*.md records, and artifacts/ archived by /wrap.',
  },
  {
    path: '02-Areas/',
    status: 'Ongoing responsibilities',
    targetNode: 'obsidian',
    detail: 'Durable domains without end dates such as macos-dotfiles, homelab, career, and learning.',
  },
  {
    path: '03-Resources/',
    status: 'Reusable templates and runbooks',
    targetNode: 'vault',
    detail: 'Reference patterns, snippets, and templates for projects, ADRs, and session logs.',
  },
  {
    path: '04-Sessions/YYYY-MM/',
    status: 'Hook-captured and /wrap logs',
    targetNode: 'agents',
    detail:
      'Dated session logs automatically captured by Stop hooks (with secret redaction) and curated via /wrap.',
  },
  {
    path: 'agents/',
    status: 'Source of truth for AI runtimes',
    targetNode: 'agents',
    detail:
      'Holds GEMINI.md, CLAUDE.md, global rules/, custom subagents/, skills/, and hooks.json shared across Antigravity, agy, and Claude.',
  },
];

export const ADRS = [
  {
    id: 'ADR-0001',
    date: '2026-11-29',
    title: 'Keep Second Brain local with OneDrive mirror and Git bundle',
    summary:
      'Avoids storing live .git objects inside OneDrive File Provider. Keeps ~/Developer/second-brain local for Obsidian and ripgrep speed, while a LaunchAgent maintains vault/ via rsync and an atomic second-brain.bundle.',
  },
  {
    id: 'ADR-0002',
    date: '2026-12-02',
    title: 'RAM-only Unix-socket SUDO_ASKPASS and merge-first backup',
    summary:
      'Solves Homebrew 7.0+ sudo timestamp resets inside the alternate-screen TUI using a temporary 0600 AF_UNIX socket in RAM, and prevents fresh Macs from clobbering newer OneDrive notes or bundles before merging.',
  },
];

export const COMMANDS = [
  {
    command: './install.sh --demo',
    purpose: 'Preview the Zen TUI installer safely without modifying the Mac.',
    layer: 'Dotfiles Installer',
  },
  {
    command: 'dots-sync',
    purpose: 'Commit, rebase, push, and apply changes across dotfiles and second-brain.',
    layer: 'Sync Control Plane',
  },
  {
    command: 'dots-doctor',
    purpose: 'Read-only health check across symlinks, bundles, Login Items, and macOS TCC.',
    layer: 'Health Audit',
  },
  {
    command: 'theme',
    purpose: 'Launch the interactive 24-theme and wallpaper picker.',
    layer: 'Theme Engine',
  },
  {
    command: 'second-brain-backup --status',
    purpose: 'Inspect OneDrive mirror paths, LaunchAgent state, and last backup timestamp.',
    layer: 'Second Brain Backup',
  },
  {
    command: 'second-brain-backup --merge-onedrive',
    purpose: 'Fast-forward or merge newer OneDrive bundle and Markdown notes into the local vault.',
    layer: 'Second Brain Backup',
  },
  {
    command: 'bash tests/run-all.sh',
    purpose: 'Run bash -n, zsh -n, py_compile, 7 Python suites, and 5 shell fixture suites.',
    layer: 'Verification CI',
  },
];

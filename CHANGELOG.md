# Changelog

## 2.3.2 — 2026-12-16

- Add an AI Usage widget for the quota windows reported by CodexBar. The desktop widget works independently of mobile publishing.
- Bundle FleetBridge 0.3.18 and collector 2.1.19.

## 2.3.1 — 2026-12-06

- Bundle FleetBridge 0.3.8 and add per-machine publishing for Commandore’s Now Playing and System widgets, including track progress and individually labeled disks. Paired playback controls require separate approval on both the FleetBridge hub and the Music source.

## 2.3.0 — 2026-12-06

- Share Now Playing from Apple Music or a Linux MPRIS player and enable playback control independently on each source. The source runs at login with FleetBridge Sources on macOS or the Linux user service.
- Share selected calendars from the FleetBridge Sources login helper. FleetBridge also fetches weather for the dashboard's locations, so source collection keeps running with Wokintosh closed.
- See collector startup, last contact, and source health in Machines. This build bundles FleetBridge 0.3.6 and collector 2.1.9.

## 2.2.8 — 2026-12-03

- Bundle FleetBridge 0.3.4 and collector 2.1.7. Show one active row for a Claude Code session after a background handoff and clear mirrored Done notices from its old terminal.

## 2.2.7 — 2026-12-03

- Bundle FleetBridge 0.3.3 and collector 2.1.6. Recover oversized cached goal records and keep background task inventories out of newly saved records so cleared goals stop appearing as Blocked.

## 2.2.6 — 2026-12-03

- Prefer Rex for verified live agent panes on this Mac, with provider-app fallback.
- Bundle FleetBridge 0.3.2 and collector 2.1.5. Encrypted alerts can open the agent in Commandore. A late Rex Working event from a turn that Claude just completed no longer masks Monitoring.

## 2.2.5 — 2026-12-02

- Bundle FleetBridge 0.3.1. Commandore can show an encrypted agent name and short verified status in a notification preview.

## 2.2.4 — 2026-12-02

- Bundle FleetBridge 0.3.0 for opt-in Needs You and Done notifications in Commandore. Existing pairing, selected lists, agent review state and collector 2.1.4 remain compatible.

## 2.2.3 — 2026-12-01

- Bundle FleetBridge 0.2.2 and collector 2.1.4. Collectors automatically discover a running local Rex on macOS and Linux. The collector diagnostic command reports which source supplied status while the dashboard and mobile feed continue to use protocol 1.

## 2.2.2 — 2026-12-01

- Bundle FleetBridge 0.2.1 and collector 2.1.3 with an opt-in Rex OSC 7501 adapter for Linux. Merge verified terminal status and background work while preserving provider hooks, agent identity and existing Commandore pairing.

## 2.2.1 — 2026-12-01

- Strip release debug metadata containing developer source paths and reject distribution binaries with embedded developer-home paths. Preserve development debugging and FleetBridge 0.2.0 behavior.

## 2.2.0 — 2026-12-01

- Add the independent FleetBridge user service for SSH/local collection, machine configuration and durable shared Agent state. Keep publishing and collection active after Wokintosh closes.
- Publish service-owned Fleet/Agent lists independently of dashboard widgets, preserving pairing, selected IDs and existing review/Blocked/background-role state during one-time migration.
- Use authenticated loopback administration, revision-checked configuration, ordered snapshots and recoverable mobile publishing; retain desktop collection/admin when publishing is temporarily unavailable.
- Bundle and sign the pinned backend executable and canonical unchanged 2.1.2 collector; preserve native source-side Music/Calendar readers and permissions. Commandore 1.0.1 remains Alpha.

## 2.1.3

- Extract the portable Swift models and canonical unchanged 2.1.2 collector into Commandore Core 0.1.0; consume immutable GitHub dependencies in dashboard builds and release packaging.
- Move the iPhone/iPad client, widget, tests and install tooling into Commandore, with a fresh app identity and original keyboard-computer/rainbow mark.
- Preserve the current SSH, publisher, shared-state and schemaVersion 1 contracts. Document component ownership and standalone builds; no collector reinstall is required.

## 2.1.2 — 2026-11-27

- Recover missing Claude Remote Control links from the local live-session registry when observational hooks have not captured a bridge ID. Keep hook-provided IDs preferred and retain the Claude deep link with HTTPS backup on Mac, iPhone and iPad.
- Validate the exact session association, process owner, process-start token and host/PID namespace. Reject stale, malformed, conflicting and unsafe records; recheck fallback metadata on each poll without persisting it in collector caches or changing agent state.
- Keep protocol version 1 and the existing iPhone/iPad companion unchanged. The registry fallback is best effort because Claude's internal metadata format is undocumented.

## 2.1.1 — 2026-11-25

- Stop historical Claude helper errors and unfinished observations from overriding a newer complete task inventory. Preserve confirmed helper completions and newer requests for input.
- Exclude explicitly identified internal Codex Guardian reviews from project background work, preventing metadata-only reviews from leaving completed sessions Unknown.
- Support Claude's session-specific task-output directories when verifying that quiet background work is still running. Continue supporting the older directory layout and require positive writer evidence.
- The iPhone/iPad companion is unchanged from 2.1.0; corrected states arrive through the publishing Mac after its collectors update.

## 2.1.0 — 2026-11-24

- Add Antigravity App/CLI and OpenCode App/CLI as explicitly Untested integrations, with fixture-tested metadata collection, observational installation and conservative state handling. Antigravity IDE is excluded.
- Add official Antigravity/OpenCode logos across Mac, iPhone, iPad and widgets, including the dark OpenCode mark for dark widgets.
- Extend provider filters, per-provider app choices, names, accessibility and shared Done/Blocked controls. New-provider mobile links are optional and require explicit verified HTTPS configuration.
- Include the additional-provider setup and limitations guide in release packages. Neither integration has live-provider end-to-end verification.


## 2.0.5 — 2026-11-24

- Add Update All in Machines for pending collector and existing local status-observer updates, processed one machine at a time.
- Show live update stages beside each machine and above the list, with waiting states and persistent success, warning and failure results. Batch updates continue after a machine fails.
- Collector code and the iPhone/iPad companion are unchanged from 2.0.4.

## 2.0.4 — 2026-11-24

- Use compatible Linux process-probe arguments so positive writer evidence can keep quiet background jobs Working.
- Track Claude and Codex background-task lifecycles separately from foreground responses, keeping finite background work from becoming false Done notices. Missing or stale evidence is reported as unverified.
- Add per-runner Automatic, Work and Monitor controls through the Mac right-click and mobile app long-press menus. Choices are shared by the publishing Mac and excluded from setup exports.
- Show Monitoring below Working on the Mac, iPhone/iPad app and widgets, including when inactive sessions are hidden. Monitor lifecycle updates do not create repeated Done notices.

## 2.0.2 — 2026-11-24

- Add a native collector-update popup with Review Updates and Later. Reminders cover remote collectors and local managed observers, and acknowledged updates stay quiet across refreshes and app relaunches.
- Make System readings visually distinct with larger icons, bold colored labels and values, matching tinted backgrounds, and prominent USED/FREE qualifiers. RAM stays in GB.
- Collector code is unchanged from 2.0.1; existing current collectors and iPhone/iPad builds do not need reinstalling.

## 2.0.1 — 2026-11-24

- Classify Codex’s explicitly nonpersistent hook sessions as helpers, so temporary suggestion and safety jobs respect the existing Show Helpers setting. Missing transcript metadata remains compatible with older hooks.
- Show collector and observer update notices in Machines, with a dashboard shortcut. Compare code fingerprints while preserving protocol-v1 compatibility and avoid recommending downgrades of newer collectors.
- Refresh an existing private Wokintosh-managed observer copy during an explicit remote collector update, with backup and atomic replacement. Provider hook configuration, trust and session state stay intact.

## 2.0.0 — 2026-11-22

- Add a universal iPhone and iPad companion app with Agent widgets, including full-width iPad layouts and the tall family where the system offers it.
- Publish selected Agent widgets privately through Tailscale HTTPS, with pairing, matching desktop filters and ordering, and original source timestamps and stale/offline states.
- Open Claude Code and Codex sessions using collector-supplied links, with clear handling when a session has no direct link.
- Sync reviewed Done notices and manual Blocked annotations with the publishing Mac. Agent controls are optional; provider sessions remain observational.
- Bring the desktop’s classic Mac styling and provider artwork to the companion app and widgets, while preserving automatic dark appearance in widgets.
- Keep pairing codes stable across refreshes, coordinate app/widget cache and action changes, and size provider images for reliable WidgetKit rendering. Publishing settings and credentials stay out of setup exports and templates.

## 1.3.1

Released: consistent, readable System widget layouts across machines. See the [1.3.1 release notes](https://github.com/anandman/wokintosh/releases/tag/v1.3.1).

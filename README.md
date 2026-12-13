# Wokintosh

A Color Classic-style dashboard for coding agents, music, calendar, weather and system readings. Codex and Claude Code are supported, with **Untested Antigravity App/CLI and OpenCode App/CLI integrations** in 2.1. Designed for and tested on the [Wokyis M5 (10Gbps) retro docking station](https://wokyis.com/products/wokyis-m5-10gbps), with its **5-inch 1280 × 720 display**.

![Wokintosh preview showing Codex and Claude Code sessions across machines, attention and Done states, music, calendar and system readings](docs/images/dashboard.png)

**[Download Wokintosh](https://github.com/anandman/wokintosh/releases/latest)** — Apple silicon, macOS 14 or later. The app and DMG are signed and notarized. The companion agent supports macOS and Linux.

## Getting started

Drag Wokintosh to Applications and open it. **Click the Mac icon at the top right of the dashboard to open Settings**; **Command-comma** works too. Add and arrange widgets in Dashboard, connect Music or Calendar in Connections, and choose your presentation screen in Display.

Widgets can be resized and duplicated independently, with their own content and optional app/link actions. Completed agents stay highlighted Done until reviewed. Optionally choose **Collapse Done after** in an Agent widget’s Content settings to move older notices into **Earlier Done** while keeping them unread. Blocked goals remain visible so unfinished work is not forgotten.

Background tasks are tracked separately from foreground responses. Finite jobs keep a session **Working**; designated monitors show **Monitoring** between active turns. Monitoring stays visible below Working even with inactive sessions hidden, and does not count as Working. Right-click a session → **Background Tasks…** to choose **Automatic**, **Work** or **Monitor** for an individual runner. Automatic recognizes explicit provider monitors; ambiguous shell jobs count as work. Choices apply to the current task run and stay out of setup exports.

Claude task snapshots, launch/completion notifications and Codex command lifecycle records supply the evidence. Quiet or long-running processes are not classified by guesswork. When task activity cannot be verified, Wokintosh shows **Unknown** instead of assuming Done. Updates to the collector and the Mac/mobile apps are needed for the new task controls; older collectors continue working without task details.

Move your dashboard to another Mac with **Settings → Dashboard → (…) → Export Setup…**, then **Import Setup…** on the other Mac. Import previews machine mappings and creates a backup. **Export Shareable Template…** saves a starting layout with personal machine, location, calendar, and action settings removed.

Wokintosh checks for updates automatically and can download them in the background, installing when you quit. Use **Settings → Updates** or **Check for Updates** in the rainbow menu to install and relaunch sooner. Versions before 1.1 need one final manual installation.

## Remote machines

Wokintosh shows individual coding-agent sessions across machines over SSH. **Antigravity App/CLI and OpenCode App/CLI are Untested integrations**: adapters have fixture coverage, but have not been verified end to end with live provider sessions. Antigravity IDE is excluded. See [additional-provider setup and limitations](docs/PROVIDERS.md).

1. Make sure your SSH alias or `user@host` already connects from Terminal using keys and trusted host configuration.
2. In **Settings → Machines**, enter the machine name and SSH destination.
3. Choose **Install / Update over SSH**. Wokintosh finds a compatible Python, copies the collector and verifies the connection. Existing hooks and collector state are preserved.

Settings → Machines reports collector update availability, including a separately installed status observer. Older collectors show an unknown version until updated. A popup offers **Review Updates** or **Later**, and the dashboard reminder remains available. Choose **Update** for one machine or **Update All** for all connected machines needing an update, including an outdated local status observer. Updates run one machine at a time, with the active stage, waiting machines and individual results shown in Machines. A failed update leaves its error visible and the remaining updates continue. An existing private Wokintosh-managed observer copy is backed up and refreshed as part of a remote update.

The remote machine needs **Python 3.10 or later**. Versioned installations are detected even when the default `python3` is older. Agent and system collection uses SSH and needs no remote GUI, account, API key or listening server. Optional iPhone and iPad publishing on the display Mac is a separate feature described below.

Existing sessions are discovered automatically. Optional observer hooks improve permission/input status; they are enabled separately on each machine. See [agent setup and troubleshooting](docs/ADVANCED.md) for hooks, upgrades and blocked-goal integration.

## iPhone and iPad widgets

**[Commandore](https://github.com/anandman/commandore)** is the separate iPhone and iPad companion. Its Home Screen widgets show Agents, Now Playing, and System readings from your paired fleet. Agent widgets include provider icons, session links and shared Done controls. Medium and large Agent widgets are available, with extra-large iPad widgets and the tall family where the system offers it.

Build the mobile app from the [Commandore repository](https://github.com/anandman/commandore); the Mac download above installs only Wokintosh. Until TestFlight distribution is arranged, mobile installation requires your own Xcode development account.

```sh
git clone https://github.com/anandman/commandore.git
cd commandore
cp ios/Config/Signing.local.xcconfig.example ios/Config/Signing.local.xcconfig
xcodegen generate --spec ios/project.yml
open ios/Commandore.xcodeproj
```

Set your development team in the ignored local configuration, choose the **Commandore** scheme and your trusted device, and resolve signing for both the app and widget. Use **Xcode 27+**, **XcodeGen 2.46+**, and **iOS/iPadOS 17+**. See the [complete build, signing, pairing and widget guide](https://github.com/anandman/commandore/blob/main/docs/INSTALL.md).

Commandore uses a different identity from the retired Wokintosh mobile companion and can install alongside it. Moving from that old app requires fresh pairing/widgets; existing Commandore installs keep their pairing and widget selections during this service update. [Interface previews](https://github.com/anandman/commandore#preview-gallery) use fictional sessions.

### Private publishing and controls

FleetBridge publishes independent Agent lists selected in **Settings → iPhone & iPad**. A default **Fleet** list covers configured machines; no dashboard Agents widget is required. Publishing is off by default. The publisher binds to `127.0.0.1:8787`; Tailscale Serve supplies private HTTPS on port `9443`. Access also requires a private pairing key. This uses neither Tailscale Funnel nor a public relay. Keep the Mac awake and signed in. FleetBridge continues collecting and publishing when Wokintosh closes.

Optional **Allow Agent controls** lets paired devices review Done, change Wokintosh’s manual Blocked annotations and classify background runners as Work or Monitor. FleetBridge saves the shared state; controls stay off by default. While enabled, the pairing key grants these controls as well as viewing access. Provider sessions remain observational.

In **Settings → iPhone & iPad**, choose which machines publish **Now Playing** and **System**. Music must also be shared at its source. For play, pause, previous and next, enable playback controls on both the source and the hub. The paired devices can then operate that player. On iPhone or iPad, add either widget from the Commandore gallery and long-press **Edit Widget** to choose a machine. System shows CPU, memory and available disk space with the reading time.

In Commandore, tap a session to open it, tap its Done checkmark to review it, or long-press a row for manual Blocked controls and **Background Tasks…**. Runner choices sync through FleetBridge. Connection and widget selection live in Commandore Settings. Agent widgets use a compact layout, support dark appearance and offer a Done checkmark.

The paired device uses the selected Agent list’s filters and attention-first ordering. It shows an **As of** time and stale/offline states; iOS schedules widget refreshes and may take longer than the requested 15 minutes. Viewing or opening a session does not review Done notices, send a prompt or approve an action.

Antigravity and OpenCode use their official logos on Mac and mobile, including the dark OpenCode mark in dark widgets. Their sessions retain the same Done review and manual Blocked controls; mobile links remain unavailable until configured with a verified provider web URL. See [provider setup](docs/PROVIDERS.md).

Session links come from each collector. Claude opens with `claude://code/{bridge-id}`, with HTTPS as a backup. Observational hooks capture its Remote Control bridge ID from `CLAUDE_CODE_BRIDGE_SESSION_ID` (Claude Code v2.1.199+) when available. If hooks have not captured an ID, the collector can use Claude's local live-session registry as a best-effort fallback, matching the exact session, process owner, process start and host/PID namespace. That registry is undocumented and may change; stale, conflicting or unsupported records leave the link unavailable. Remote Control must be connected. Wokintosh does not enable it or change `remoteControlAtStartup` automatically. Codex uses `codex://threads/{thread-id}` with the original thread UUID; this iOS route was verified on the initial user’s setup and remains an undocumented mobile contract. Missing links stay unavailable rather than guessing another session.

Publishing choices and pairing credentials stay on their device and are excluded from setup exports and templates. Importing or resetting a dashboard layout does not delete service-owned Agent lists or change their publication consent. Stop publishing to prevent new access; unpair in the companion app to clear its retained snapshot.

## Codebase boundaries

This repository owns the macOS dashboard and Sparkle updates. [FleetBridge](https://github.com/anandman/fleetbridge) owns collectors, machine polling, independent Agent lists, shared agent bookkeeping, and the Music, Calendar, and weather sources rendered by the dashboard. [Commandore Alpha](https://github.com/anandman/commandore) owns the mobile app and widgets. Both clients pin the same immutable backend revision and build without adjacent checkouts. See [integration details](docs/INTEGRATION.md).

Wokintosh automatically installs one per-user FleetBridge LaunchAgent, without root. It starts at login and restarts after a crash. Files live under `~/Library/Application Support/FleetBridge`; the LaunchAgent is `~/Library/LaunchAgents/dev.fleetbridge.service.plist`. A compatible newer installation is reused rather than downgraded. Closing or deleting a client does not delete this shared service or its data.

Migration privately backs up legacy inputs, preserves pairing, machine settings, review/Blocked/background-role state and existing published list IDs, and adds Fleet. If publishing was off it stays off. An established service is never overwritten from a stale dashboard layout. When the service is unavailable the dashboard shows cached readings offline, without starting another collector.

## Sources on This Mac

For **This Mac**, open **Settings → Connections → Set Up FleetBridge Sources** and connect Apple Music or Calendar in that app. macOS grants access to FleetBridge Sources. Local widgets can use the connected sources, while sharing with another machine is a separate choice.

## Remote Now Playing and Calendar

Use a Mac or Linux desktop as a remote Now Playing source. A Mac can also share selected calendars.

1. On the display Mac, connect the source in **Settings → Machines** and choose **Install / Update** to install the latest collector.
2. For Apple Music on a Mac, open **Settings → Connections → Set Up FleetBridge Sources** on that Mac. Open Apple Music, click **Connect Apple Music**, and grant Automation access. Check **Open at login** and approve FleetBridge Sources in macOS Login Items if prompted. The source app can share after you close Wokintosh.
3. On a Linux desktop with an MPRIS player, run `wokintosh-agent now-playing-source enable` as the user running the player. The FleetBridge user service starts at login.
4. Select the source in the widget’s **Content → Machine** setting. **Machines** shows collection mode, the last successful snapshot, and the latest reported native source health.

Playback controls are a separate opt-in. Turn on **Allow remote playback control** in FleetBridge Sources on the source Mac, or use `wokintosh-agent now-playing-source enable --allow-controls` on Linux. Playback requests go through the receiving Mac’s private FleetBridge service and the existing trusted SSH connection. Keep the player open.

To share Calendar, connect Calendar on the source Mac, enable **Share selected calendars** in FleetBridge Sources, and select which calendars to share. Only upcoming event titles and times are shared. Anyone able to use your SSH account on a source machine can read its enabled shared sources. Sharing choices stay on the source machine and are excluded from setup exports and templates.

## More

[Quick start](QUICKSTART.md) · [Release notes](RELEASE_NOTES.md) · [Contributing](CONTRIBUTING.md)

Original code is [MIT licensed](LICENSE). Third-party names, icons, artwork and services retain their owners’ rights; see [credits](THIRD_PARTY_NOTICES.md). Wokintosh is an independent project.

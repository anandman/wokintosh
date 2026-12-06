# Component integration

| Repository | Owns | Dependencies |
| --- | --- | --- |
| [wokintosh](https://github.com/anandman/wokintosh) | Mac dashboard, native source readers/consent, weather, updater | Immutable FleetBridge revision; Sparkle 2.10.1 |
| [commandore](https://github.com/anandman/commandore) | iPhone/iPad app and WidgetKit extension, currently Alpha | Same immutable FleetBridge revision, Core product only |
| [fleetbridge](https://github.com/anandman/fleetbridge) | Collectors, shared models, Mac transport, service/state and user installation | No client dependency |

Wokintosh 2.2.5 bundles FleetBridge 0.3.1 and collector 2.1.4. FleetBridge can send optional Needs You and Done alerts with encrypted previews to a [push-enabled Commandore build](https://github.com/anandman/commandore/blob/main/docs/INSTALL.md). The collector automatically discovers a running local [Rex status adapter](https://github.com/anandman/fleetbridge/blob/0.2.2/docs/PROVIDERS.md#rex-osc-7501-on-mac-and-linux) on Mac and Linux. Existing collectors and Commandore clients keep using protocol 1. Each client pins its FleetBridge revision independently in its project files. The original SDK 0.1.0 tag and old repository URL still resolve.

## Build and bundle

Fresh clones need no adjacent repository. SwiftPM resolves the pinned backend. The dashboard's build helper reads that checkout, verifies its Git revision, and builds the `fleetbridge` and `fleetbridge-sources` executables.

- `Contents/Helpers/fleetbridge`: signed executable, no Python/resource files in the code directory.
- `Contents/Helpers/FleetBridge Sources.app`: source setup app with its own bundle identity and Apple Events entitlement.
- `Contents/Resources/FleetBridge`: canonical collector and manifest with backend revision, protocol/runtime version and runtime/collector SHA-256 hashes.
- `Contents/Resources/wokintosh_agent.py`: matching collector resource for explicit remote installation and observer updates.

Sign the service executable with identifier `dev.fleetbridge.service` and refresh its manifest hash. `script/sign_app.sh` signs the source setup app and Sparkle before signing the parent app. `script/stage_fleetbridge.py` checks the pinned checkout and collector before replacing the staged files. Development builds use ad-hoc signing. Distribution uses the existing Developer ID, notarization and Sparkle workflow.

## Authority and lifecycle

FleetBridge installs one private versioned runtime under `~/Library/Application Support/FleetBridge`, with a per-user LaunchAgent named `dev.fleetbridge.service`. It starts at login and restarts after a crash. Compatible equal/newer versions are reused; clients cannot silently downgrade the shared installation. Failed upgrades restore previous executable/launch metadata and retain service data.

Only FleetBridge writes live machine configuration and shared agent bookkeeping. Local configuration uses revision-checked transactions; actions use the same stale/idempotent receipts as mobile. The dashboard shows cached readings offline when the service is unavailable, without starting another poller. Explicit collector installation/update remains an operation chosen in Machines, using FleetBridge's shared transport.

First migration privately backs up legacy client inputs, stops the old publisher, imports machines/trackers/background roles and preserves the publisher ID/key. Selected mobile list IDs and filters survive; a persistent Fleet view exists independently of dashboard widgets. With 128 old selected lists, all IDs remain published and Fleet is initially unpublished to respect the 128-list wire limit. Existing Commandore and legacy protocol 1 pairings remain valid. Commandore still uses a different identity from the retired Wokintosh mobile app.

A one-shot private bootstrap transfers the existing key to the service's Keychain item. Missing/denied credentials leave setup incomplete rather than silently replacing the key. Durable migration receipts make retries safe and prevent a stale client layout replacing later service changes. Private migration/cache/state material is excluded from setup exports and Git.

## Interfaces and native sources

Mobile publishing stays opt-in, with the existing private Tailscale Serve HTTPS 9443 route to loopback 8787. Mobile keys authorize only published feeds and explicitly enabled agent bookkeeping; administration uses a separate ephemeral loopback port and private credential. Never forward that administration port.

FleetBridge Sources handles Apple Music Automation and Calendar access in the signed-in macOS session. Wokintosh installs the signed app in `~/Applications` on explicit setup when a verified standalone copy is absent. The source app manages its own login item and remote-sharing choices. Local FleetBridge reads the connected sources for This Mac separately. Linux publishes Now Playing through its MPRIS user service. The dashboard sends the selected Weather widget locations and units to the local FleetBridge service, which performs place search and weather refreshes.

Source snapshots carry optional startup information and Now Playing control IDs under protocol 1. Desktop playback uses the authenticated FleetBridge administration API. The service verifies the selected host and current source session before dispatching a fixed action through its collector, over SSH for a remote machine. Older source publications continue to provide Now Playing and Calendar.

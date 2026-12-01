# iPhone and iPad companion: Commandore Alpha

The mobile app and its interactive Agent widgets live in [anandman/commandore](https://github.com/anandman/commandore). Use its [build, signing, installation, pairing and widget guide](https://github.com/anandman/commandore/blob/main/docs/INSTALL.md). Source installation currently requires your own Xcode development account.

Wokintosh 2.2 automatically installs FleetBridge, which owns collection, shared agent state and independent Agent lists. Configure publishing, filters, pairing and optional Agent controls in **Settings → iPhone & iPad**. Publishing and remote controls are off by default. The default **Fleet** list requires no dashboard Agents widget; Wokintosh may close while FleetBridge keeps running. Keep the publishing Mac awake and signed in, with Tailscale connected.

Existing Commandore pairing and published list IDs survive the service migration. If the old list was already deleted, choose Fleet in the app and widget settings. Moving from the retired Wokintosh mobile app to Commandore still requires fresh pairing/widgets because those are separate app identities. Keep that old app until its replacement is verified.

This repository contains only the Mac dashboard. The iOS app is Alpha; its native/compact redesign, notifications and additional mobile features are later work.

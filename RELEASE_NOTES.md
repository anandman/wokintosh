# Wokintosh 2.2.3

FleetBridge now discovers a running local Rex server on macOS and Linux. When the collector can match a pane to an exact agent session, it can use the agent's OSC 7501 status. Hooks and transcripts remain available when Rex evidence is absent, ambiguous or stale.

Collector 2.1.4 adds optional local provenance with `wokintosh-agent snapshot --diagnostics`, including a Rex match and the source used for the displayed status. The dashboard, mobile widgets and Commandore pairing stay compatible. See the [Rex setup and diagnostics guide](https://github.com/anandman/fleetbridge/blob/0.2.2/docs/PROVIDERS.md#rex-osc-7501-on-mac-and-linux).

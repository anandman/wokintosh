# Wokintosh 2.2.0

**FleetBridge now runs collection and shared Agent state independently of Wokintosh.** Commandore can keep updating when the dashboard closes or its last Agents widget is removed.

- **Automatic background service.** One per-user FleetBridge installation starts at login and restarts after a crash. Machine polling, review/Blocked/background-role state and published Agent lists share one authority.
- **Independent Agent lists.** Settings → iPhone & iPad now configures service-owned lists and their filters. The default Fleet list covers your configured machines. Dashboard reset/import/removal leaves these lists intact.
- **Preserved pairing and state.** Migration privately backs up legacy inputs and retains existing publisher keys, list IDs, machine connections and agent bookkeeping. Publishing stays off if it was off. If your old published list was already deleted, choose Fleet in Commandore and its widget settings.
- **Reliable recovery.** Desktop collection and administration keep working if mobile publishing is temporarily unavailable. Configuration uses revision checks, pending machine edits survive refreshes, and old responses cannot restore newer reviewed notices.
- **Commandore remains Alpha.** The compatible 1.0.1 update retains its existing app identity, provider links and current appearance. Build/install instructions remain in the [Commandore repository](https://github.com/anandman/commandore).

The collector remains **2.1.2**, byte-for-byte unchanged; no collector reinstall is needed. Existing system, remote Music and Calendar payloads keep working. Native Music/Calendar readers and permissions remain in Wokintosh on source Macs, which must keep running for those sources to refresh.

Install this signed, notarized Mac update through **Check for Updates**. Commandore is a separate source-built development install; TestFlight distribution is still future work.

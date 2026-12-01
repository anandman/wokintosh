# Wokintosh 2.1.3

Wokintosh remains the Mac dashboard. Its mobile companion is now **Commandore**, with shared models and observational collectors maintained in **Commandore Core**.

- **Independent codebases.** Both clients consume the immutable Commandore Core 0.1.0 release. Mac builds and release archives embed its canonical collector rather than a second source copy.
- **Commandore for iPhone and iPad.** The separate app retains existing Agent widgets, provider icons, session links and shared review/status controls, with a new rainbow keyboard-computer mark. Build/install instructions are at [anandman/commandore](https://github.com/anandman/commandore).
- **Fresh mobile identity.** Commandore installs alongside the previous Wokintosh companion. Pair it again and add new Commandore widgets; keep the previous app until the replacement is verified. Existing Wokintosh mobile pairings keep working.

The collector remains **2.1.2**, byte-for-byte unchanged; no collector update is needed. Existing layouts, source settings, publication choices, credentials and shared agent state remain compatible. Publishing still follows selected dashboard Agent widgets; independent publication and a standalone service are later work.

Install this signed, notarized Mac update through **Check for Updates**. Commandore is a separate source-built development install, not a Sparkle or TestFlight update.

# Three-repository integration

| Repository | Owns | Dependency |
| --- | --- | --- |
| [wokintosh](https://github.com/anandman/wokintosh) | Mac dashboard, native sources, SSH transport, current publisher and shared state | Commandore Core exact 0.1.0; Sparkle exact 2.10.1 |
| [commandore](https://github.com/anandman/commandore) | Universal iPhone/iPad app and Agent widget extension | Commandore Core exact 0.1.0 |
| [commandore-core](https://github.com/anandman/commandore-core) | Portable models and observational collectors | No client dependency |

Core 0.1.0 is commit `e7e32475798ce8d4fe0ac8e1ec8ea897d68c39a2`. Its collector remains version **2.1.2**, with whole-file SHA-256 `85bb8785fcd1824771834732dd99355c1e4bc3a38c17c7247a93544a42805a3b`. Existing installations do not need a collector update for this extraction. Collector versioning is independent of dashboard and SDK versions.

The initial Commandore source is commit `e9a3f4cbc49f9cea05b320a5c5b2d40d7c07bf53`.

The source baseline is Wokintosh `8466f16b0fc8f8f3a2ae798313383f100ee82ac5`. Portable Core and collector code moved to Commandore Core; three Mac transport tests remain with this app. Mobile source, tests, artwork and signing/install tooling moved to Commandore. The new Commandore mark and product identity are the intentional mobile UI changes. Existing schemaVersion 1, HTTP paths, wire identifiers, collector command names, installation paths and observational hook markers remain compatible.

## Reproduce

Clone each repository independently. No symlinks, sibling paths, SwiftPM mirrors or source overrides are needed.

```sh
git clone https://github.com/anandman/wokintosh.git
cd wokintosh
swift test --scratch-path /private/tmp/wokintosh-integration-build
python3 -m unittest discover -s script/tests -v
WOKINTOSH_CONFIGURATION=release ./script/build_and_run.sh --build-only
```

The dashboard and transport suites contain **105 tests**. The script suite contains **8 tests**. The build stages the collector from the resolved package's `CollectorResources` bundle into the existing app-resource location. Packaging and release scripts use that staged resource, never a second collector source tree.

Run Core's **200 Swift**, **269 collector** and archive tests using its README. Run Commandore's **28 Simulator** and **7 script** tests using its README; generate its Xcode project first. Its source identity is version **1.0.0/build 1**, with app `dev.commandore.mobile`, extension `dev.commandore.mobile.agents`, App Group `group.dev.commandore.mobile.shared` and the `commandore` URL scheme. Device builds validate matching signed App Group/Keychain capabilities before installation. Development teams and credentials stay in ignored local configuration.

## Runtime boundary

Wokintosh remains the authority for polling, publishing, completion review and manual/background annotations. Commandore uses the unchanged private pairing/control protocol. Fresh identity means fresh pairing and widgets; it does not inherit Wokintosh mobile storage or credentials. The previous mobile app can remain installed during verification.

Publishing still requires selected dashboard Agent widgets. A standalone service in Commandore Core will remove that dependency in a later milestone. No service executable, native Mac agent app, OSC 7501, notifications or conversational control is introduced here.

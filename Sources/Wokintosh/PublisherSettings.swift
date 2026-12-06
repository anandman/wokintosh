import AppKit
import SwiftUI
import CoreImage.CIFilterBuiltins
import FleetBridgeCore

struct PublisherSettingsView:View {
    @ObservedObject var store:DashboardStore
    @ObservedObject var publisher:WidgetPublisher
    @State private var address=""
    @State private var error:String?
    @State private var pairingData:Data?
    @State private var working=false
    private var configuration:FleetBridgeConfiguration? {store.serviceSnapshot?.state.configuration}
    var body:some View {
        Form {
            Section("Commandore on your iPhone or iPad") {
                if let configuration {
                    Toggle("Publish to Commandore",isOn:Binding(get:{configuration.publishing.enabled},set:{value in change{$0.publishing.enabled=value}}))
                    Text(store.serviceProblem ?? store.serviceWarning ?? (configuration.publishing.enabled ? "FleetBridge is publishing" : "Publishing is off")).foregroundStyle(.secondary)
                } else {Text(store.serviceProblem ?? "Connecting to FleetBridge…")}
                Text("FleetBridge keeps collecting and publishing independently of Wokintosh. Keep this Mac awake and signed in.").font(.callout).foregroundStyle(.secondary)
                Button("Refresh service connection") {perform {await store.refreshService()}}
                if store.document.previewMode {Text("Service settings are unavailable in Preview.").font(.caption)}
            }
            if let configuration,configuration.publishing.enabled {
                Section("Agent controls") {
                    Toggle("Allow Agent controls",isOn:Binding(get:{configuration.publishing.allowAgentControls},set:{value in change{$0.publishing.allowAgentControls=value}}))
                    Text("Paired devices can review Done notices, change manual Blocked status and classify background tasks. These changes are shared across clients; provider execution remains under its own app.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Agent lists") {
                    ForEach(configuration.views) {view in
                        DisclosureGroup {
                            Picker("Machine",selection:Binding(get:{view.hostID ?? ""},set:{value in edit(view.id){$0.hostID=value.isEmpty ? nil : value}})) {
                                Text("All machines").tag("")
                                ForEach(store.hosts,id:\.id) {host in Text(host.name).tag(host.id)}
                            }
                            Picker("Provider",selection:Binding(get:{view.provider ?? ""},set:{value in edit(view.id){$0.provider=value.isEmpty ? nil : value}})) {
                                Text("All providers").tag("")
                                ForEach(AgentProvider.allCases) {provider in Text(provider.name).tag(provider.rawValue)}
                            }
                            Toggle("Show inactive sessions",isOn:Binding(get:{view.showFinished},set:{value in edit(view.id){$0.showFinished=value}}))
                            Toggle("Show helper sessions",isOn:Binding(get:{view.showHelpers},set:{value in edit(view.id){$0.showHelpers=value}}))
                            Picker("Earlier Done",selection:Binding(get:{view.doneCollapseInterval},set:{value in edit(view.id){$0.doneCollapseInterval=value}})) {
                                ForEach(DoneCollapseInterval.allCases) {interval in Text(interval.title).tag(interval)}
                            }
                            if view.id != configuration.fleetViewID {Button("Remove list",role:.destructive) {change{$0.views.removeAll{$0.id==view.id}}}}
                        } label: {
                            Toggle(view.name,isOn:Binding(get:{view.published},set:{value in edit(view.id){$0.published=value}}))
                        }
                    }
                    Button("Add Agent list") {change {configuration in
                        var view=AgentView(name:"Agents \(configuration.views.count+1)")
                        view.published=configuration.views.filter(\.published).count<128
                        configuration.views.append(view)
                    }}.disabled(configuration.views.count>=129)
                    Text("Fleet is the default list. Each list has its own filters and stays available when its original dashboard widget is deleted. Publishing consent, keys and agent bookkeeping are excluded from setup exports.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let state = store.serviceSnapshot?.state,
               state.configuration.publishing.enabled || state.configuration.publishing.deviceWidgets != nil {
                Section("System widget") {
                    widgetSources(.system, in: state, selection: \.systemHostIDs)
                    Text("Share CPU, memory, and disk readings from selected machines.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Now Playing widget") {
                    widgetSources(.music, in: state, selection: \.musicHostIDs)
                    Text("Share Now Playing from selected machines. Enable sharing in FleetBridge Sources on a Mac or in the Linux collector.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Allow playback controls", isOn: Binding(
                        get: { state.configuration.publishing.deviceWidgets?.allowMusicControls ?? false },
                        set: { value in editDeviceWidgets { $0.allowMusicControls = value } }
                    ))
                    Text("Each source must also allow remote playback controls.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let configuration,configuration.publishing.enabled {
                Section("Private connection") {
                    Text("Your existing Tailscale Serve connection continues to work. For a new installation, run:")
                    HStack {
                        Text(WidgetPublisher.setupCommand).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                        Button("Copy") {NSPasteboard.general.clearContents();NSPasteboard.general.setString(WidgetPublisher.setupCommand,forType:.string)}
                    }
                    TextField("HTTPS address shown by Tailscale",text:$address).textFieldStyle(.roundedBorder)
                    Button("Save address") {
                        guard let endpoint=WidgetPublisher.endpoint(from:address) else {error="Use the HTTPS address ending in .ts.net shown by Tailscale.";return}
                        change{$0.publishing.endpoint=endpoint};address=endpoint
                    }
                    Text("Private HTTPS port 9443; no Tailscale Funnel. The administration interface is separate and is never exposed through this route.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Pair your iPhone or iPad") {
                    Button(pairingData==nil ? "Show pairing code" : "Hide pairing code") {
                        if pairingData != nil {pairingData=nil}
                        else {perform {guard let access=store.serviceAccess,let pairing=try await access.pairing() else {throw FleetBridgeError.unavailable};pairingData=try pairing.encoded()}}
                    }.disabled(configuration.publishing.endpoint.isEmpty)
                    if let pairingData,let image=qr(pairingData) {
                        Image(nsImage:image).interpolation(.none).resizable().frame(width:230,height:230).padding(12).background(.white).accessibilityLabel("Private FleetBridge pairing code")
                        Text("Scan this in Commandore. Keep the code private. It grants access to published data and enabled controls.").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Change access key") {perform {guard let access=store.serviceAccess else {throw FleetBridgeError.unavailable};try await access.rotateKey();pairingData=nil}}
                    Text("Changing the key requires pairing devices again. Turning publishing off prevents new access; devices may keep their last snapshot until they refresh or unpair.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let error {Text(error).foregroundStyle(.red)}
        }.formStyle(.grouped).disabled(working || store.document.previewMode)
            .onAppear {address=configuration?.publishing.endpoint ?? ""}
            .onChange(of:configuration?.publishing.enabled) {_,_ in pairingData=nil}
    }
    @ViewBuilder
    private func widgetSources(
        _ kind: DeviceWidgetPublishingSource.Kind,
        in state: FleetBridgeState,
        selection: WritableKeyPath<DeviceWidgetPublishing, [String]>
    ) -> some View {
        let selectedIDs = state.configuration.publishing.deviceWidgets?[keyPath: selection] ?? []
        let sources = DeviceWidgetPublishingSource.choices(for: kind, in: state, selectedIDs: selectedIDs)
        let atLimit = selectedIDs.count >= DeviceWidgetPublishing.maximumHosts

        if sources.isEmpty {
            Text(kind == .system ? "No machines are connected." : "No machines are sharing Now Playing.")
                .foregroundStyle(.secondary)
        }
        ForEach(sources) { source in
            let selected = selectedIDs.contains(source.id)
            Toggle(source.available ? source.name : "\(source.name) (Unavailable)", isOn: Binding(
                get: { selected },
                set: { enabled in
                    editDeviceWidgets { options in
                        options[keyPath: selection].removeAll { $0 == source.id }
                        if enabled { options[keyPath: selection].append(source.id) }
                    }
                }
            )).disabled(atLimit && !selected)
        }
        if atLimit {
            Text("Select up to \(DeviceWidgetPublishing.maximumHosts) machines per widget.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private func editDeviceWidgets(_ edit: @escaping (inout DeviceWidgetPublishing) -> Void) {
        perform { try await store.changeDeviceWidgetPublishing(edit) }
    }
    private func edit(_ id:UUID,_ edit:@escaping(inout AgentView)->Void) {
        change {configuration in guard let index=configuration.views.firstIndex(where:{$0.id==id}) else {return};edit(&configuration.views[index])}
    }
    private func change(_ edit:@escaping(inout FleetBridgeConfiguration)->Void) {perform {try await store.changeServiceConfiguration(edit)}}
    private func perform(_ body:@escaping()async throws->Void) {
        guard !working else {return};working=true
        Task {defer {working=false};do {try await body();error=nil} catch {self.error=error.localizedDescription;await store.refreshService()}}
    }
    private func qr(_ data:Data)->NSImage? {
        let filter=CIFilter.qrCodeGenerator();filter.message=data;filter.correctionLevel="M"
        guard let output=filter.outputImage?.transformed(by:CGAffineTransform(scaleX:5,y:5)),let image=CIContext().createCGImage(output,from:output.extent) else {return nil}
        return NSImage(cgImage:image,size:NSSize(width:230,height:230))
    }
}

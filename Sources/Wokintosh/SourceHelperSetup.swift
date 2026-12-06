import AppKit
import Security
import SwiftUI

enum SourceHelperSetup {
    private static let appName="FleetBridge Sources.app"
    private static let identifier="com.fleetbridge.sources"

    enum SetupError:LocalizedError {
        case missingBundle,invalidBundle,existingApplication(URL),helperRunning(URL)

        var errorDescription:String? {
            switch self {
            case .missingBundle: return "The FleetBridge Sources app is missing. Reinstall Wokintosh and try again."
            case .invalidBundle: return "The FleetBridge Sources signature could not be verified. Reinstall Wokintosh and try again."
            case .existingApplication(let url): return "There is already an app at \(url.path). Move it to another folder before trying again."
            case .helperRunning: return "Quit FleetBridge Sources, then choose Set Up FleetBridge Sources again to finish the update."
            }
        }
    }

    @MainActor static func open() async throws {
        let files=FileManager.default
        let host=Bundle.main.bundleURL
        let userApplications=files.homeDirectoryForCurrentUser.appendingPathComponent("Applications",isDirectory:true)
        let systemApplications=URL(fileURLWithPath:"/Applications",isDirectory:true)
        let url:URL
        do {url=try installOrLocate(host:host,userApplications:userApplications,systemApplications:systemApplications)}
        catch SetupError.helperRunning(let installed) {
            try await quitForUpdate(installed)
            url=try installOrLocate(host:host,userApplications:userApplications,systemApplications:systemApplications)
        }
        let configuration=NSWorkspace.OpenConfiguration()
        configuration.arguments=["--configure"]
        _=try await NSWorkspace.shared.openApplication(at:url,configuration:configuration)
    }

    static func installOrLocate(host:URL,userApplications:URL,systemApplications:URL) throws -> URL {
        let files=FileManager.default
        let installed=userApplications.appendingPathComponent(appName,isDirectory:true)
        let systemInstalled=systemApplications.appendingPathComponent(appName,isDirectory:true)
        let bundled=host.appendingPathComponent("Contents/Helpers/\(appName)",isDirectory:true)
        let team=signingInformation(for:host)?[kSecCodeInfoTeamIdentifier as String] as? String
        let updating=isValid(installed,team:team)
        if updating {
            guard let existingVersion=version(at:installed),let bundledVersion=version(at:bundled),
                  existingVersion.compare(bundledVersion,options:.numeric) == .orderedAscending,
                  isValid(bundled,team:team) else {return installed}
        } else {
            if isValid(systemInstalled,team:team) {return systemInstalled}
            guard !files.fileExists(atPath:installed.path) else {throw SetupError.existingApplication(installed)}
            guard files.fileExists(atPath:bundled.path) else {throw SetupError.missingBundle}
            guard isValid(bundled,team:team) else {throw SetupError.invalidBundle}
        }

        let staging=userApplications.appendingPathComponent(".fleetbridge-sources-\(UUID().uuidString)",isDirectory:true)
        try files.createDirectory(at:staging,withIntermediateDirectories:true)
        defer {try? files.removeItem(at:staging)}
        let candidate=staging.appendingPathComponent(appName,isDirectory:true)
        try files.copyItem(at:bundled,to:candidate)
        guard isValid(candidate,team:team) else {throw SetupError.invalidBundle}
        if updating {
            guard runningCopies(at:installed).isEmpty else {throw SetupError.helperRunning(installed)}
            _=try files.replaceItemAt(installed,withItemAt:candidate,options:.usingNewMetadataOnly)
        } else {
            try files.moveItem(at:candidate,to:installed)
        }
        return installed
    }

    private static func version(at url:URL) -> String? {
        guard let data=try? Data(contentsOf:url.appendingPathComponent("Contents/Info.plist")),
              let info=try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],
              let version=info["CFBundleShortVersionString"] as? String,
              version.range(of:#"^[0-9]+(\.[0-9]+)*$"#,options:.regularExpression) != nil else {return nil}
        return version
    }

    private static func runningCopies(at url:URL) -> [NSRunningApplication] {
        let resolved=url.resolvingSymlinksInPath().standardizedFileURL
        return NSRunningApplication.runningApplications(withBundleIdentifier:identifier).filter {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == resolved
        }
    }

    private static func quitForUpdate(_ url:URL) async throws {
        let copies=runningCopies(at:url)
        guard copies.allSatisfy({$0.isTerminated || $0.terminate()}) else {throw SetupError.helperRunning(url)}
        for _ in 0..<30 {
            if copies.allSatisfy(\.isTerminated) {return}
            try await Task.sleep(for:.milliseconds(100))
        }
        guard copies.allSatisfy(\.isTerminated) else {throw SetupError.helperRunning(url)}
    }

    private static func isValid(_ url:URL,team:String?) -> Bool {
        guard Bundle(url:url)?.bundleIdentifier == identifier,
              let info=signingInformation(for:url),info[kSecCodeInfoIdentifier as String] as? String == identifier else {return false}
        return team == nil || info[kSecCodeInfoTeamIdentifier as String] as? String == team
    }

    private static func signingInformation(for url:URL) -> [String:Any]? {
        var code:SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL,SecCSFlags(),&code) == errSecSuccess,let code,
              SecStaticCodeCheckValidity(code,SecCSFlags(rawValue:kSecCSCheckAllArchitectures),nil) == errSecSuccess else {return nil}
        var info:CFDictionary?
        guard SecCodeCopySigningInformation(code,SecCSFlags(rawValue:kSecCSSigningInformation),&info) == errSecSuccess else {return nil}
        return info as? [String:Any]
    }
}

struct SourceHelperSetupButton:View {
    @State private var opening=false
    @State private var error:String?

    var body:some View {
        Button(opening ? "Opening FleetBridge Sources…" : "Set Up FleetBridge Sources…") {
            opening=true
            error=nil
            Task {
                defer {opening=false}
                do {try await SourceHelperSetup.open()}
                catch {self.error=error.localizedDescription}
            }
        }.disabled(opening)
        if let error {Text(error).font(.caption).foregroundStyle(.orange).textSelection(.enabled)}
    }
}

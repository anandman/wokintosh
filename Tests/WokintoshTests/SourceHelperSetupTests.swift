import Foundation
import FleetBridgeMacTransport
import XCTest
@testable import Wokintosh

final class SourceHelperSetupTests:XCTestCase {
    func testInstallsVerifiedHelperThenReusesCopyWithoutParentBundle() throws {
        let paths=try fixture()
        try makeApp(at:paths.bundled,identifier:"com.fleetbridge.sources")
        XCTAssertEqual(try SourceHelperSetup.installOrLocate(host:paths.host,userApplications:paths.user,systemApplications:paths.system),paths.installed)
        try FileManager.default.removeItem(at:paths.host)
        XCTAssertEqual(try SourceHelperSetup.installOrLocate(host:paths.host,userApplications:paths.user,systemApplications:paths.system),paths.installed)
    }

    func testLeavesConflictingStandaloneApplicationInPlace() throws {
        let paths=try fixture()
        try makeApp(at:paths.bundled,identifier:"com.fleetbridge.sources")
        try makeApp(at:paths.installed,identifier:"com.example.unrelated")
        XCTAssertThrowsError(try SourceHelperSetup.installOrLocate(host:paths.host,userApplications:paths.user,systemApplications:paths.system)) {
            guard case SourceHelperSetup.SetupError.existingApplication(let url)=$0 else {
                return XCTFail("Expected to preserve the existing application")
            }
            XCTAssertEqual(url,paths.installed)
        }
        XCTAssertEqual(Bundle(url:paths.installed)?.bundleIdentifier,"com.example.unrelated")
    }

    func testSetupUpgradesOlderUserCopyButPreservesNewerAndSystemCopies() throws {
        let paths=try fixture()
        try makeApp(at:paths.bundled,identifier:"com.fleetbridge.sources",version:"1.10.0")
        try makeApp(at:paths.installed,identifier:"com.fleetbridge.sources",version:"1.9.0")
        XCTAssertEqual(try SourceHelperSetup.installOrLocate(host:paths.host,userApplications:paths.user,systemApplications:paths.system),paths.installed)
        XCTAssertEqual(try installedVersion(at:paths.installed),"1.10.0")
        try FileManager.default.removeItem(at:paths.bundled)
        try makeApp(at:paths.bundled,identifier:"com.fleetbridge.sources",version:"1.9.0")
        XCTAssertEqual(try SourceHelperSetup.installOrLocate(host:paths.host,userApplications:paths.user,systemApplications:paths.system),paths.installed)
        XCTAssertEqual(try installedVersion(at:paths.installed),"1.10.0")

        try FileManager.default.removeItem(at:paths.installed)
        let systemCopy=paths.system.appendingPathComponent("FleetBridge Sources.app",isDirectory:true)
        try makeApp(at:systemCopy,identifier:"com.fleetbridge.sources",version:"1.8.0")
        XCTAssertEqual(try SourceHelperSetup.installOrLocate(host:paths.host,userApplications:paths.user,systemApplications:paths.system),systemCopy)
        XCTAssertEqual(try installedVersion(at:systemCopy),"1.8.0")
        XCTAssertFalse(FileManager.default.fileExists(atPath:paths.installed.path))
    }

    private func fixture() throws -> (host:URL,bundled:URL,user:URL,system:URL,installed:URL) {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        addTeardownBlock {try FileManager.default.removeItem(at:root)}
        let host=root.appendingPathComponent("Wokintosh.app",isDirectory:true)
        let user=root.appendingPathComponent("User Applications",isDirectory:true)
        return (host,host.appendingPathComponent("Contents/Helpers/FleetBridge Sources.app",isDirectory:true),user,
                root.appendingPathComponent("System Applications",isDirectory:true),user.appendingPathComponent("FleetBridge Sources.app",isDirectory:true))
    }

    private func makeApp(at url:URL,identifier:String,version:String="1.0.0") throws {
        let contents=url.appendingPathComponent("Contents",isDirectory:true)
        let macOS=contents.appendingPathComponent("MacOS",isDirectory:true)
        try FileManager.default.createDirectory(at:macOS,withIntermediateDirectories:true)
        try FileManager.default.copyItem(at:URL(fileURLWithPath:"/usr/bin/true"),to:macOS.appendingPathComponent("fixture"))
        let info=["CFBundleIdentifier":identifier,"CFBundleExecutable":"fixture","CFBundlePackageType":"APPL",
                  "CFBundleShortVersionString":version,"CFBundleVersion":version]
        try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:contents.appendingPathComponent("Info.plist"))
        _=try CommandRunner.run("/usr/bin/codesign",arguments:["--force","--sign","-",url.path],timeout:5)
    }

    private func installedVersion(at url:URL) throws -> String? {
        let data=try Data(contentsOf:url.appendingPathComponent("Contents/Info.plist"))
        let info=try PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any]
        return info?["CFBundleShortVersionString"] as? String
    }
}

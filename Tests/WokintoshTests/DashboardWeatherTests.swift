import XCTest
import FleetBridgeCore
@testable import Wokintosh

@MainActor final class DashboardWeatherTests:XCTestCase {
    func testStartupRegistersConfiguredWidgetsAndShowsOnlyMatchingWeatherReadings() async throws {
        let directory=directory()
        let service=FleetBridgeStoreTests.Service()
        let paris=widget(place:"Paris",latitude:48.85,longitude:2.35)
        let london=widget(place:"London",latitude:51.51,longitude:-0.13)
        let blank=widget(place:"",latitude:nil,longitude:nil)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try JSONEncoder().encode(DashboardDocument(widgets:[paris,london,blank])).write(to:directory.appendingPathComponent("layout.json"))
        service.weatherReadings=[
            FleetWeatherReading(id:paris.id,options:paris.weatherOptions,info:WeatherInfo(temperature:16,place:"Paris")),
            FleetWeatherReading(id:london.id,options:paris.weatherOptions,info:WeatherInfo(temperature:16,place:"Paris")),
            FleetWeatherReading(id:UUID(),options:london.weatherOptions,info:WeatherInfo(temperature:13,place:"London"))
        ]
        let store=store(directory:directory,service:service)
        await store.refresh()

        XCTAssertTrue(store.serviceReady,store.serviceProblem ?? "")
        let locations=try XCTUnwrap(service.weatherConfigurations.first)
        XCTAssertEqual(Set(locations.map(\.id)),[paris.id,london.id])
        XCTAssertEqual(locations.first{$0.id == paris.id}?.options,paris.weatherOptions)
        XCTAssertEqual(store.weather(for:paris).temperature,16)
        XCTAssertNil(store.weather(for:london).temperature)
        XCTAssertNil(store.weather(for:blank).temperature)
    }

    func testUnconfirmedConfigurationIsRetriedAndTheOldUnitsAreHidden() async throws {
        let service=FleetBridgeStoreTests.Service()
        service.failWeatherConfiguration=true
        let paris=widget(place:"Paris",latitude:48.85,longitude:2.35)
        let store=store(directory:directory(),service:service)
        store.document.widgets=[paris]
        await store.refresh()

        service.failWeatherConfiguration=false
        service.weatherReadings=[FleetWeatherReading(id:paris.id,options:paris.weatherOptions,info:WeatherInfo(temperature:16,place:"Paris"))]
        await store.refresh()
        XCTAssertEqual(service.weatherConfigurations.count,2)
        XCTAssertEqual(store.weather(for:paris).temperature,16)

        let updated=expectation(description:"FleetBridge receives the new weather units")
        service.onWeatherConfiguration={
            XCTAssertEqual($0.first?.id,paris.id)
            XCTAssertEqual($0.first?.options.fahrenheit,true)
            updated.fulfill()
        }
        store.change(paris.id) {$0.weatherOptions.fahrenheit=true}
        let changed=try XCTUnwrap(store.document.widgets.first)
        XCTAssertNil(store.weather(for:changed).temperature)
        await fulfillment(of:[updated],timeout:2)
    }

    func testQuittingWaitsForAnInFlightWeatherEditAndPersistsTheLaterDeletion() async throws {
        let service=FleetBridgeStoreTests.Service()
        let paris=widget(place:"Paris",latitude:48.85,longitude:2.35)
        let store=store(directory:directory(),service:service)
        store.document.widgets=[paris]
        await store.refresh()

        var releaseEdit:CheckedContinuation<Void,Never>?
        let editStarted=expectation(description:"FleetBridge received the units change")
        service.beforeWeatherConfiguration={
            await withCheckedContinuation { continuation in
                releaseEdit=continuation
                editStarted.fulfill()
            }
        }
        var committed=try XCTUnwrap(service.weatherConfigurations.first)
        service.onWeatherConfiguration={committed=$0}
        store.change(paris.id) {$0.weatherOptions.fahrenheit=true}
        await fulfillment(of:[editStarted],timeout:2)

        let release=try XCTUnwrap(releaseEdit)
        service.beforeWeatherConfiguration=nil
        store.remove(paris.id)
        XCTAssertTrue(store.weatherConfigurationPending)
        let flushed=Task {
            await store.flushWeatherConfigurationBeforeQuit()
            return committed
        }
        await Task.yield()
        release.resume()
        let finalLocations=await flushed.value

        XCTAssertTrue(finalLocations.isEmpty)
        XCTAssertEqual(service.weatherConfigurations.map(\.count),[1,1,0])
        XCTAssertFalse(store.weatherConfigurationPending)
    }

    func testPreviewDoesNotSendLocationsToTheService() async {
        let service=FleetBridgeStoreTests.Service()
        let store=store(directory:directory(),service:service)
        store.document.previewMode=true
        store.document.widgets=[widget(place:"Paris",latitude:48.85,longitude:2.35)]
        await store.refresh()

        XCTAssertTrue(service.weatherConfigurations.isEmpty)
    }

    private func store(directory:URL,service:FleetBridgeStoreTests.Service)->DashboardStore {
        let publisher=WidgetPublisher(directory:directory,credentials:FleetBridgeStoreTests.EmptyCredentials(),servesNetwork:false)
        return DashboardStore(dataDirectory:directory,publisher:publisher,service:service)
    }

    private func widget(place:String,latitude:Double?,longitude:Double?) -> DashboardWidget {
        let frame=WidgetFrame(x:0,y:0,width:0.5,height:0.5)
        var widget=DashboardWidget(kind:.weather,frame:frame)
        widget.weatherOptions=WeatherWidgetOptions(place:place,latitude:latitude,longitude:longitude)
        return widget
    }

    private func directory()->URL {
        let path=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock {try? FileManager.default.removeItem(at:path)}
        return path
    }
}

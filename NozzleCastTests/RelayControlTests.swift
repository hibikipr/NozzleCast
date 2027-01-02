import Foundation
import Testing
@testable import NozzleCast

nonisolated private final class MockRelayURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override init(request: URLRequest, cachedResponse: CachedURLResponse?, client: (any URLProtocolClient)?) {
        super.init(request: request, cachedResponse: cachedResponse, client: client)
    }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockRelayURLProtocol.self]
    return URLSession(configuration: config)
}

@Suite(.serialized)
struct RelayControlTests {
    nonisolated private static let relayConfig = RelayConfigStore.Config(
        url: URL(string: "https://relay.example.com")!,
        authSecret: "relay-secret"
    )

    @Test func statusMatchesPrinterByNormalizedNameOrSerialAndRequiresReachable() {
        let enabled = RelayControlClient.Status(
            enabled: true,
            reachable: true,
            actions: [.pause, .resume, .stop],
            printers: [
                .init(id: "vich2c", name: "Vic H2C", serial: "0948CA541200999"),
                .init(id: "otherid", name: "Different Name", serial: "01P00A391200123"),
            ]
        )
        #expect(enabled.actions(forPrinterName: "Vic-H2C", serial: nil) == [.pause, .resume, .stop])
        #expect(enabled.actions(forPrinterName: "Office P1S", serial: "01p00a391200123") == [.pause, .resume, .stop])
        #expect(enabled.actions(forPrinterName: "Garage A1", serial: "03919A000000111").isEmpty)

        let unreachable = RelayControlClient.Status(
            enabled: true,
            reachable: false,
            actions: [.pause, .resume, .stop],
            printers: enabled.printers
        )
        #expect(unreachable.actions(forPrinterName: "Vic H2C", serial: "0948CA541200999").isEmpty)
        #expect(RelayControlClient.Status.disabled.actions(forPrinterName: "Vic H2C", serial: "0948CA541200999").isEmpty)
    }

    @Test func statusDecodesValidPayloadIgnoresUnknownActionsAndHandlesErrors() async {
        let session = makeMockSession()

        let noConfigStatus = await RelayControlClient.status(configProvider: { nil }, session: session)
        #expect(noConfigStatus == .disabled)

        MockRelayURLProtocol.handler = { request in
            #expect(request.url?.absoluteString == "https://relay.example.com/control/status")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer relay-secret")
            let json = """
            {"enabled":true,"reachable":true,"actions":["pause","resume","stop","unknown"],"printers":[{"id":"vich2c","name":"Vic H2C","serial":"0948CA541200999"}]}
            """
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
        }
        let ok = await RelayControlClient.status(configProvider: { Self.relayConfig }, session: session)
        #expect(ok?.enabled == true)
        #expect(ok?.reachable == true)
        #expect(ok?.actions == [.pause, .resume, .stop])
        #expect(ok?.printers.count == 1)

        MockRelayURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }
        let oldRelay = await RelayControlClient.status(configProvider: { Self.relayConfig }, session: session)
        #expect(oldRelay == .disabled)

        MockRelayURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!, Data())
        }
        let serverError = await RelayControlClient.status(configProvider: { Self.relayConfig }, session: session)
        #expect(serverError == nil)

        MockRelayURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("<html>portal</html>".utf8))
        }
        let unreadable = await RelayControlClient.status(configProvider: { Self.relayConfig }, session: session)
        #expect(unreadable == nil)
    }

    @Test func sendPostsNormalizedPrinterActionAndSurfacesRelayErrors() async throws {
        let session = makeMockSession()

        MockRelayURLProtocol.handler = { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.absoluteString == "https://relay.example.com/control/vich2c/pause")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer relay-secret")
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{\"ok\":true}".utf8))
        }
        try await RelayControlClient.send(.pause, printerName: "Vic H2C", configProvider: { Self.relayConfig }, session: session)

        MockRelayURLProtocol.handler = { request in
            let body = "{\"error\":\"Printer is not currently printing\"}"
            return (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        do {
            try await RelayControlClient.send(.pause, printerName: "Vic H2C", configProvider: { Self.relayConfig }, session: session)
            Issue.record("Expected RelayControlClient.ControlError to be thrown")
        } catch let error as RelayControlClient.ControlError {
            #expect(error.message == "Printer is not currently printing")
        }

        MockRelayURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 502, httpVersion: nil, headerFields: nil)!, Data())
        }
        do {
            try await RelayControlClient.send(.stop, printerName: "Vic H2C", configProvider: { Self.relayConfig }, session: session)
            Issue.record("Expected RelayControlClient.ControlError to be thrown")
        } catch let error as RelayControlClient.ControlError {
            #expect(error.message.contains("502"))
        }
    }

    @Test func printerCapabilitiesKeepDeveloperModeSeparateFromRelayJobControl() {
        let printer = Printer(
            id: "bb-1",
            name: "Vic H2C",
            model: "H2C",
            serialNumber: "0948CA541200999",
            state: .printing,
            nozzle: TemperatureReading(current: 220, target: 220),
            bed: TemperatureReading(current: 60, target: 60),
            lightOn: true,
            amsUnits: [],
            lacksDeveloperMode: true,
            relayControlActions: [.pause, .resume, .stop]
        )
        #expect(printer.lacksDeveloperMode == true)
        #expect(printer.routesPauseResumeViaRelay == true)
        #expect(printer.routesStopViaRelay == true)
        #expect(printer.canPauseOrResume == true)
        #expect(printer.canStop == true)

        let store = AppStore(config: BambuddyConfig(), autoConnect: false)
        store.printers = [printer]
        #expect(store.canControlDrying("bb-1") == false)
        #expect(printer.canPrintViaRelay == false)
    }

    @Test func perPrinterActionsAndAsyncPrintJobClientWork() async throws {
        let status = RelayControlClient.Status(
            enabled: true,
            reachable: true,
            actions: [.pause, .resume, .stop, .print],
            printers: [
                .init(id: "officep1s", name: "Office P1S", serial: "01P00A391200123", actions: ["pause", "resume", "stop", "print"]),
                .init(id: "studioh2c", name: "Studio H2C", serial: "0948CA541200999", actions: ["pause", "resume", "stop"]),
                .init(id: "noactions", name: "Disabled", serial: "000000000000002", actions: []),
                .init(id: "legacy", name: "Legacy", serial: "000000000000001"),
            ]
        )
        #expect(status.actions(forPrinterName: "Office P1S", serial: nil) == [.pause, .resume, .stop, .print])
        #expect(status.actions(forPrinterName: "Studio H2C", serial: nil) == [.pause, .resume, .stop])
        #expect(status.actions(forPrinterName: "Disabled", serial: nil).isEmpty)
        #expect(status.actions(forPrinterName: "Legacy", serial: nil) == [.pause, .resume, .stop, .print])

        let defaultRequest = RelayControlClient.PrintRequest(source: .archive, id: 585, plate: 1, amsMapping: [0])
        #expect(defaultRequest.allowColorMismatch == false)
        let encodedRequest = try JSONSerialization.jsonObject(with: JSONEncoder().encode(defaultRequest)) as? [String: Any]
        #expect(encodedRequest?["allowColorMismatch"] as? Bool == false)
        #expect(encodedRequest?["useAms"] as? Bool == true)
        #expect(encodedRequest?["timelapse"] as? Bool == true)

        let session = makeMockSession()
        MockRelayURLProtocol.handler = { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.absoluteString == "https://relay.example.com/control/officep1s/print")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let body = """
            {"ok":true,"jobId":"job-12345678","state":"running","stage":"downloading"}
            """
            return (HTTPURLResponse(url: request.url!, statusCode: 202, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        let started = try await RelayControlClient.startPrint(
            defaultRequest,
            printerName: "Office P1S",
            configProvider: { Self.relayConfig },
            session: session
        )
        #expect(started.jobId == "job-12345678")
        #expect(started.isRunning == true)

        MockRelayURLProtocol.handler = { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.absoluteString == "https://relay.example.com/control/jobs/job-12345678")
            let body = """
            {"jobId":"job-12345678","state":"succeeded","stage":"completed","error":null}
            """
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        let done = try await RelayControlClient.printJobStatus(
            jobId: "job-12345678",
            configProvider: { Self.relayConfig },
            session: session
        )
        #expect(done.isSucceeded == true)
        #expect(done.stage == "completed")

        MockRelayURLProtocol.handler = { request in
            let body = "{\"error\":\"Print start is not enabled for this printer\"}"
            return (HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        do {
            _ = try await RelayControlClient.startPrint(
                RelayControlClient.PrintRequest(source: .archive, id: 585, plate: 1, amsMapping: [0]),
                printerName: "Studio H2C",
                configProvider: { Self.relayConfig },
                session: session
            )
            Issue.record("Expected RelayControlClient.ControlError to be thrown")
        } catch let error as RelayControlClient.ControlError {
            #expect(error.message == "Print start is not enabled for this printer")
        }
    }
}

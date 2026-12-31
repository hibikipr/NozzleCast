import Foundation
import Testing
@testable import NozzleCast

@Suite("Tier 1–3 Features")
struct Tier123FeaturesTests {
    private static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    private static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }

    @Test("Speed level mapping and status DTO decoding")
    func speedLevelAndStatusDTO() throws {
        let json = """
        {
          "id": 7,
          "name": "Workshop X1C",
          "connected": true,
          "state": "RUNNING",
          "speed_level": 3,
          "allow_skip_parts": true,
          "printable_objects_count": 4
        }
        """.data(using: .utf8)!
        let dto = try Self.makeDecoder().decode(BambuddyStatusDTO.self, from: json)
        #expect(dto.speedLevel == 3)
        #expect(PrintSpeedLevel(rawValue: dto.speedLevel ?? 0) == .sport)
        #expect(PrintSpeedLevel.sport.percentLabel == "124%")
        #expect(dto.allowSkipParts == true)
        #expect(dto.printableObjectsCount == 4)
    }

    @Test("PrintableObjectsSnapshot decodes and normalizes positions with Y-inversion and clamping")
    func printableObjectsNormalization() throws {
        let json = """
        {
          "objects": [
            { "id": 1, "name": "Left", "x": 0, "y": 256, "skipped": false },
            { "id": 2, "name": "Center", "x": 128, "y": 128, "skipped": true },
            { "id": 3, "name": "NoCoords", "x": null, "y": null, "skipped": false }
          ],
          "total": 3,
          "skipped_count": 1,
          "is_printing": true,
          "bbox_all": [0, 0, 256, 256]
        }
        """.data(using: .utf8)!
        let dto = try Self.makeDecoder().decode(BambuddyPrintableObjectsResponseDTO.self, from: json)
        let snapshot = PrintableObjectsSnapshot(
            objects: dto.objects.map { PrintableObject(id: $0.id, name: $0.name, x: $0.x, y: $0.y, skipped: $0.skipped) },
            total: dto.total,
            skippedCount: dto.skippedCount,
            isPrinting: dto.isPrinting ?? false,
            bboxAll: dto.bboxAll
        )
        let topLeft = snapshot.normalizedPosition(for: snapshot.objects[0])
        #expect(topLeft != nil)
        #expect(topLeft!.x == 0.08) // clamped
        #expect(topLeft!.y == 0.08) // inverted Y=256 -> top edge clamped

        let center = snapshot.normalizedPosition(for: snapshot.objects[1])
        #expect(center != nil)
        #expect(abs(center!.x - 0.5) < 0.001)
        #expect(abs(center!.y - 0.5) < 0.001)

        #expect(snapshot.normalizedPosition(for: snapshot.objects[2]) == nil)
    }

    @Test("Library folder flattening, printable check, queue body, and MakerWorld DTOs")
    func libraryAndMakerWorld() throws {
        let tree = [
            LibraryFolder(id: 1, name: "RootA", parentID: nil, children: [
                LibraryFolder(id: 2, name: "ChildA", parentID: 1, children: [])
            ]),
            LibraryFolder(id: 3, name: "RootB", parentID: nil, children: []),
        ]
        let flat = LibraryFolder.flatten(tree)
        #expect(flat.map { "\($0.folder.name):\($0.depth)" } == ["RootA:0", "ChildA:1", "RootB:0"])
        #expect(LibraryFolder.find(id: 2, in: tree)?.name == "ChildA")

        let sliced = LibraryFile(id: 10, folderID: nil, filename: "benchy.gcode.3mf", fileType: "3mf", fileSize: 1024)
        let rawSTL = LibraryFile(id: 11, folderID: nil, filename: "bracket.stl", fileType: "stl", fileSize: 2048)
        #expect(sliced.isPrintable == true)
        #expect(rawSTL.isPrintable == false)

        let body = BambuddyQueueCreateBody(
            libraryFileId: 10,
            printerId: 2,
            amsMapping: [0, -1],
            plateId: nil,
            manualStart: false,
            insertAtTop: true,
            useAms: true
        )
        let encoded = try Self.makeEncoder().encode(body)
        let dict = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        #expect(dict?["library_file_id"] as? Int == 10)
        #expect(dict?["archive_id"] == nil)

        let mwJSON = """
        {
          "model_id": 12345,
          "profile_id": 67890,
          "design": { "title": "Gridfinity Bin" },
          "instances": [{ "profile_id": 67890, "title": "0.2mm Standard" }],
          "already_imported_library_ids": [42]
        }
        """.data(using: .utf8)!
        let mw = try Self.makeDecoder().decode(BambuddyMakerWorldResolveDTO.self, from: mwJSON)
        #expect(mw.modelId == 12345)
        #expect(mw.designTitle == "Gridfinity Bin")
        #expect(mw.instances.first?.displayTitle == "0.2mm Standard")
    }

    @Test("DailyPrintActivity bucketing and ArchiveStats energy fields")
    func statsActivityAndEnergy() throws {
        let statsJSON = """
        {
          "total_prints": 5,
          "successful_prints": 3,
          "failed_prints": 1,
          "cancelled_prints": 1,
          "total_print_time_hours": 12.5,
          "total_filament_grams": 450.0,
          "total_cost": 14.2,
          "total_energy_kwh": 2.4,
          "total_energy_cost": 0.48,
          "total_wear_cost": 1.1,
          "energy_data_warming_up": true
        }
        """.data(using: .utf8)!
        let stats = try Self.makeDecoder().decode(BambuddyArchiveStatsDTO.self, from: statsJSON)
        #expect(stats.totalEnergyKwh == 2.4)
        #expect(stats.totalEnergyCost == 0.48)
        #expect(stats.totalWearCost == 1.1)
        #expect(stats.energyDataWarmingUp == true)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!
        let records = [
            BambuddyArchiveSlimDTO(status: "completed", completedAt: "2026-12-30T08:00:00Z"),
            BambuddyArchiveSlimDTO(status: "failed", completedAt: "2026-12-30T09:00:00Z"),
            BambuddyArchiveSlimDTO(status: "stopped", completedAt: "2026-12-29T10:00:00"),
        ]
        let buckets = DailyPrintActivity.build(from: records, range: .week, now: now, calendar: cal)
        #expect(buckets.count == 7)
        let todayBucket = buckets.last!
        #expect(todayBucket.finished == 1)
        #expect(todayBucket.failed == 1)
        let yesterdayBucket = buckets[buckets.count - 2]
        #expect(yesterdayBucket.cancelled == 1)
    }

    @Test("DailyPrintActivity.calendarWeeks aligns buckets to 7-day columns for Sunday and Monday week starts")
    func calendarWeeksAlignment() {
        #expect(DailyPrintActivity.calendarWeeks(from: []).isEmpty)

        var sundayCal = Calendar(identifier: .gregorian)
        sundayCal.timeZone = TimeZone(secondsFromGMT: 0)!
        sundayCal.firstWeekday = 1

        var mondayCal = sundayCal
        mondayCal.firstWeekday = 2

        // 2026-12-01 is a Tuesday (weekday = 3 in Gregorian).
        let startDay = sundayCal.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let buckets: [DailyPrintActivity.Bucket] = (0..<30).map { offset in
            let day = sundayCal.date(byAdding: .day, value: offset, to: startDay)!
            return DailyPrintActivity.Bucket(day: day, finished: offset, failed: 0, cancelled: 0)
        }

        let sundayWeeks = DailyPrintActivity.calendarWeeks(from: buckets, calendar: sundayCal)
        #expect(sundayWeeks.allSatisfy { $0.count == 7 })
        #expect(sundayWeeks.first?[0] == nil)
        #expect(sundayWeeks.first?[1] == nil)
        #expect(sundayWeeks.first?[2] == buckets.first)
        #expect(sundayWeeks.flatMap { $0.compactMap { $0 } } == buckets)

        let mondayWeeks = DailyPrintActivity.calendarWeeks(from: buckets, calendar: mondayCal)
        #expect(mondayWeeks.allSatisfy { $0.count == 7 })
        #expect(mondayWeeks.first?[0] == nil)
        #expect(mondayWeeks.first?[1] == buckets.first)
        #expect(mondayWeeks.flatMap { $0.compactMap { $0 } } == buckets)
    }

    @Test("DailyPrintActivity all-time range spans full history and monthlyBuckets preserves contiguous totals")
    func allTimeAndMonthlyBuckets() {
        #expect(DailyPrintActivity.monthlyBuckets(from: []).isEmpty)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!
        // Earliest valid record is 150 days before 2026-12-30 (2026-08-02); epoch-0 should be ignored.
        let records = [
            BambuddyArchiveSlimDTO(status: "completed", completedAt: "1970-01-01T00:00:00Z"),
            BambuddyArchiveSlimDTO(status: "completed", completedAt: "2026-08-02T10:00:00Z"),
            BambuddyArchiveSlimDTO(status: "failed", completedAt: "2026-08-15T10:00:00Z"),
            BambuddyArchiveSlimDTO(status: "cancelled", completedAt: "2026-10-05T10:00:00Z"),
            BambuddyArchiveSlimDTO(status: "completed", completedAt: "2026-12-30T08:00:00Z"),
        ]
        let buckets = DailyPrintActivity.build(from: records, range: .all, now: now, calendar: cal)
        #expect(buckets.count == 151)
        #expect(buckets.first?.day == cal.date(from: DateComponents(year: 2026, month: 8, day: 2)))
        #expect(buckets.last?.day == cal.date(from: DateComponents(year: 2026, month: 12, day: 30)))

        let monthly = DailyPrintActivity.monthlyBuckets(from: buckets, calendar: cal)
        // Aug, Sep (empty), Oct, Nov (empty), Dec
        #expect(monthly.count == 5)
        #expect(monthly[0].finished == 1 && monthly[0].failed == 1 && monthly[0].cancelled == 0)
        #expect(monthly[1].total == 0)
        #expect(monthly[2].finished == 0 && monthly[2].failed == 0 && monthly[2].cancelled == 1)
        #expect(monthly[3].total == 0)
        #expect(monthly[4].finished == 1 && monthly[4].failed == 0 && monthly[4].cancelled == 0)
    }

    @Test("Server-side Brother QL label flags, request encoding, and job decoding")
    func serverLabelPrintingDTOs() throws {
        let flagsJSON = """
        { "label_printer_configured": true, "label_printer_tape": "29x90" }
        """.data(using: .utf8)!
        let flags = try Self.makeDecoder().decode(BambuddyUIFlagsDTO.self, from: flagsJSON)
        #expect(flags.labelPrinterConfigured == true)
        #expect(flags.labelPrinterTape == "29x90")

        let req = BambuddyLabelPrintRequest(
            spoolIds: [42],
            template: "roll",
            roll: BambuddyLabelRollSpec(tape: "50", lengthMm: 50),
            monochrome: true
        )
        let encoded = try Self.makeEncoder().encode(req)
        let dict = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        #expect(dict?["spool_ids"] as? [Int] == [42])
        #expect(dict?["template"] as? String == "roll")
        let roll = dict?["roll"] as? [String: Any]
        #expect(roll?["tape"] as? String == "50")
        #expect(roll?["length_mm"] as? Double == 50.0)

        let jobJSON = """
        { "job_id": "abc123", "state": "done", "printed": 1, "total": 1, "error": null }
        """.data(using: .utf8)!
        let job = try Self.makeDecoder().decode(BambuddyLabelPrintJobDTO.self, from: jobJSON)
        #expect(job.jobId == "abc123")
        #expect(job.state == "done")
        #expect(job.printed == 1)
    }

    @Test("setPrintSpeed and skipObjects send expected URL query and JSON body")
    func controlAPIRequests() async throws {
        nonisolated final class CaptureProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var lastRequest: URLRequest?
            nonisolated(unsafe) static var lastBody: Data?

            override class func canInit(with request: URLRequest) -> Bool {
                request.url?.host == "tier123.example.test"
            }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                Self.lastRequest = request
                if let body = request.httpBody {
                    Self.lastBody = body
                } else if let stream = request.httpBodyStream {
                    stream.open()
                    var data = Data()
                    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024)
                    defer { buffer.deallocate(); stream.close() }
                    while stream.hasBytesAvailable {
                        let read = stream.read(buffer, maxLength: 1024)
                        if read <= 0 { break }
                        data.append(buffer, count: read)
                    }
                    Self.lastBody = data
                }
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: #"{"success":true,"message":"ok","skipped_objects":[2,5]}"#.data(using: .utf8)!)
                client?.urlProtocolDidFinishLoading(self)
            }

            override func stopLoading() {}
        }

        let prev = URLProtocol.registerClass(CaptureProtocol.self)
        defer { if prev { URLProtocol.unregisterClass(CaptureProtocol.self) } }

        let client = BambuddyAPIClient(baseURL: URL(string: "https://tier123.example.test")!, apiKey: "test-key")
        try await client.setPrintSpeed(printerID: 9, mode: 1)
        #expect(CaptureProtocol.lastRequest?.url?.path == "/api/v1/printers/9/print-speed")
        #expect(CaptureProtocol.lastRequest?.url?.query?.contains("mode=1") == true)

        let skip = try await client.skipObjects(printerID: 9, objectIDs: [2, 5])
        #expect(CaptureProtocol.lastRequest?.url?.path == "/api/v1/printers/9/print/skip-objects")
        #expect(skip.skippedObjects == [2, 5])
        if let body = CaptureProtocol.lastBody {
            let decoded = try JSONDecoder().decode([Int].self, from: body)
            #expect(decoded == [2, 5])
        }
    }
}

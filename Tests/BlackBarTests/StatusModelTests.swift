import Foundation
import Testing
@testable import BlackBar

@Suite("Blacksmith status model")
struct StatusModelTests {
    @Test("public summary without event arrays")
    func currentSummary() throws {
        let data = Data(#"{"status":{"indicator":"none"},"components":[{"status":"operational"}]}"#.utf8)
        #expect(try BlacksmithStatusClient.decode(data).isOperational)
        #expect(throws: DecodingError.self) { try BlacksmithStatusClient.decode(Data("{}".utf8)) }
    }

    @Test(arguments: ["minor", "major", "critical", "maintenance", "unknown"])
    func nonOperationalIndicator(_ indicator: String) throws {
        let data = Data(#"{"status":{"indicator":"\#(indicator)"},"components":[]}"#.utf8)
        #expect(try !BlacksmithStatusClient.decode(data).isOperational)
    }

    @Test("a degraded component overrides an operational summary")
    func componentStatus() throws {
        let data = Data(#"{"status":{"indicator":"none"},"components":[{"status":"partial_outage"}]}"#.utf8)
        #expect(try BlacksmithStatusClient.decode(data).pageStatus == "DEGRADED")
    }

    @Test("active incidents and maintenance survive summary decoding")
    func activeEvents() throws {
        let data = Data("""
        {"status":{"indicator":"none"},"components":[],
         "incidents":[{"id":"i","name":"Delay","status":"monitoring"},{"id":"old","name":"Past","status":"resolved"}],
         "scheduled_maintenances":[{"id":"m","name":"Work","status":"in_progress"}]}
        """.utf8)
        let status = try BlacksmithStatusClient.decode(data)
        #expect(status.incidents.map(\.id) == ["i"])
        #expect(status.hasActiveMaintenance)
        #expect(!status.isOperational)
    }

    @Test("operational status stays compact")
    func operationalStatusStaysCompact() {
        let status = BlacksmithStatus(pageStatus: "UP", incidents: [], maintenances: [])

        #expect(status.hasActiveNotice == false)
        #expect(status.badgeLabel == "UP")
    }

    @Test("in-progress maintenance is not operational")
    func inProgressMaintenanceIsNotOperational() {
        let status = BlacksmithStatus(
            pageStatus: "UP",
            incidents: [],
            maintenances: [StatusEvent(id: "m1", name: "Disk replacement", status: "INPROGRESS")]
        )

        #expect(status.isOperational == false)
        #expect(status.label == "Disk replacement")
        #expect(status.badgeLabel == "MAINT")
    }

    @Test("planned maintenance stays operational but still shows a notice")
    func plannedMaintenanceStaysOperational() {
        let status = BlacksmithStatus(
            pageStatus: "UP",
            incidents: [],
            maintenances: [StatusEvent(id: "m1", name: "Disk replacement", status: "scheduled")]
        )

        #expect(status.isOperational == true)
        #expect(status.label == "All systems operational")
        #expect(status.hasActiveNotice)
        #expect(status.badgeLabel == "MAINT")
    }

    @Test("maintenance status matching ignores case and separators")
    func maintenanceStatusMatchingNormalizes() {
        let status = BlacksmithStatus(
            pageStatus: "UP",
            incidents: [],
            maintenances: [StatusEvent(id: "m1", name: "Disk replacement", status: "in_progress")]
        )

        #expect(status.isOperational == false)
    }

    @Test("incidents take badge priority")
    func incidentsTakeBadgePriority() {
        let status = BlacksmithStatus(
            pageStatus: "UP",
            incidents: [StatusEvent(id: "i1", name: "Queue delay", status: "investigating")],
            maintenances: [StatusEvent(id: "m1", name: "Maintenance", status: "scheduled")]
        )

        #expect(status.hasActiveNotice)
        #expect(status.badgeLabel == "INCIDENT")
        #expect(status.noticeKind == "Incident")
        #expect(status.noticeTitle == "Queue delay")
    }
}

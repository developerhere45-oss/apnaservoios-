import Foundation

@main
struct BookingContractChecks {
    static func main() throws {
        let calendar = BookingDraft.serviceCalendar
        var draft = BookingDraft()
        draft.visitDate = calendar.date(from: DateComponents(year: 2099, month: 1, day: 1))!
        draft.visitSlot = draft.availableSlots[0]
        draft.requestedPartnerID = "  P-123  "
        draft.formVersion = 3
        draft.formAnswers = ["rooms": "2"]
        var payload: [String: Any] = [:]
        draft.applyVisitOptions(to: &payload)
        precondition(payload["bookingType"] as? String == "instant")
        precondition(payload["scheduledDate"] as? String == "")
        precondition(payload["scheduledSlot"] as? String == "")
        draft.isScheduled = true
        draft.applyVisitOptions(to: &payload)
        precondition(payload["scheduledDate"] as? String == "01 Jan 2099")
        precondition(payload["scheduledSlot"] as? String == "09:00 AM - 11:00 AM")
        precondition(payload["requestedPartnerId"] as? String == "P-123")
        precondition(payload["formConfigVersion"] as? Int == 3)
        precondition(payload["formAnswers"] as? [String: String] == ["rooms": "2"])
        draft.visitDate = .distantPast
        precondition(draft.availableSlots.isEmpty)
        precondition(CleaningPackage.all.count == 7 && Set(CleaningPackage.all.map(\.id)).count == 7)
        precondition(CleaningPackage.all.allSatisfy { $0.price > 0 && !$0.includes.isEmpty && !$0.excludes.isEmpty })
        let data = Data(#"{"name":"Test City","enabled":true,"centerLat":25,"centerLng":92,"radiusKm":12}"#.utf8)
        let area = try JSONDecoder().decode(ServiceArea.self, from: data)
        precondition(area.enabled && area.radiusKm == 12)
        print("Customer booking contract checks passed")
    }
}

import Foundation

enum UserScreen: String, CaseIterable {
    case splash
    case login
    case otp
    case startupLocation
    case home
    case services
    case detail
    case preparing
    case servicePreparing
    case serviceHighDemand
    case serviceLaunching
    case booking
    case confirm
    case bookingConfirmed
    case track
    case bookings
    case notifications
    case profile
    case support
    case bookingChat
    case commercial
    case commercialFormOne
    case commercialFormTwo
    case commercialSubmitted
    case commercialInspection
    case commercialQuote
    case commercialApproved
    case commercialTeam
    case commercialPlan
    case commercialProgress
    case commercialCompleted
}

enum RemoteAppMode: String, Decodable {
    case live = "LIVE"
    case partiallyAvailable = "PARTIALLY_AVAILABLE"
    case highDemand = "HIGH_DEMAND"
    case maintenance = "MAINTENANCE"
}

enum RemoteServiceStatus: String, Decodable {
    case available = "AVAILABLE"
    case preparing = "PREPARING"
    case highDemand = "HIGH_DEMAND"
    case temporarilyUnavailable = "TEMPORARILY_UNAVAILABLE"
    case disabled = "DISABLED"
}

struct RemoteServiceRule: Decodable, Equatable {
    let status: RemoteServiceStatus
    let message: String
    let startsAt: String
    let endsAt: String

    init(
        status: RemoteServiceStatus = .available,
        message: String = "",
        startsAt: String = "",
        endsAt: String = ""
    ) {
        self.status = status
        self.message = message
        self.startsAt = startsAt
        self.endsAt = endsAt
    }

    var isActiveNow: Bool {
        let now = Date()
        if let start = Self.date(startsAt), now < start { return false }
        if let end = Self.date(endsAt), now > end { return false }
        return true
    }

    private static func date(_ value: String) -> Date? {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: clean) ?? ISO8601DateFormatter().date(from: clean)
    }

    private enum CodingKeys: String, CodingKey { case status, message, startsAt, endsAt }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let rawStatus = try values.decodeIfPresent(String.self, forKey: .status) ?? ""
        status = RemoteServiceStatus(rawValue: rawStatus.uppercased()) ?? .available
        message = try values.decodeIfPresent(String.self, forKey: .message) ?? ""
        startsAt = try values.decodeIfPresent(String.self, forKey: .startsAt) ?? ""
        endsAt = try values.decodeIfPresent(String.self, forKey: .endsAt) ?? ""
    }
}

struct CustomerAppControlEnvelope: Decodable {
    let config: CustomerAppControlConfig
}

struct CustomerAppControlConfig: Decodable {
    let appStatus: CustomerAppStatus
    let services: [String: RemoteServiceRule]
    let support: RemoteSupportConfiguration

    private enum CodingKeys: String, CodingKey { case appStatus, services, support }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        appStatus = try values.decodeIfPresent(CustomerAppStatus.self, forKey: .appStatus) ?? CustomerAppStatus(mode: .live)
        services = try values.decodeIfPresent([String: RemoteServiceRule].self, forKey: .services) ?? [:]
        support = try values.decodeIfPresent(RemoteSupportConfiguration.self, forKey: .support) ?? RemoteSupportConfiguration()
    }
}

struct RemoteSupportConfiguration: Decodable {
    let enabled: Bool
    let welcomeMessage: String
    let typingDelayMs: Int

    init(enabled: Bool = true, welcomeMessage: String = "Namaste! How can I help you today?", typingDelayMs: Int = 1400) {
        self.enabled = enabled
        self.welcomeMessage = welcomeMessage
        self.typingDelayMs = typingDelayMs
    }
}

struct CustomerAppStatus: Decodable {
    let mode: RemoteAppMode

    private enum CodingKeys: String, CodingKey { case mode }

    init(mode: RemoteAppMode) {
        self.mode = mode
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let rawMode = try values.decodeIfPresent(String.self, forKey: .mode) ?? ""
        mode = RemoteAppMode(rawValue: rawMode.uppercased()) ?? .live
    }
}

enum StartupLocationPhase: Equatable {
    case idle
    case detecting
    case detected
    case permissionDenied
    case restricted
    case unavailable
    case failure

    var title: String {
        switch self {
        case .idle:
            return "Set your service location"
        case .detecting:
            return "Detecting your location"
        case .detected:
            return "Location detected"
        case .permissionDenied:
            return "Allow location access"
        case .restricted:
            return "Location access restricted"
        case .unavailable:
            return "Turn on device location"
        case .failure:
            return "Location not found yet"
        }
    }

    var message: String {
        switch self {
        case .idle:
            return "Allow location access to find verified service partners near you."
        case .detecting:
            return "Finding the best service area near you..."
        case .detected:
            return "Nearby ApnaServo services are ready."
        case .permissionDenied:
            return "Location permission was denied. Allow it in Settings, or enter your service location manually."
        case .restricted:
            return "Location access is restricted on this device. Enter your service location manually to continue."
        case .unavailable:
            return "Device location is unavailable. Turn it on, or enter your service location manually."
        case .failure:
            return "Location could not be detected. Retry, or enter your service location manually."
        }
    }
}

struct LocationCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

enum LocationDetectionResult: Equatable, Sendable {
    case detected(LocationCoordinate)
    case permissionDenied
    case restricted
    case unavailable
    case failure(String)

    var userMessage: String {
        switch self {
        case .detected:
            return "Location detected."
        case .permissionDenied:
            return StartupLocationPhase.permissionDenied.message
        case .restricted:
            return StartupLocationPhase.restricted.message
        case .unavailable:
            return StartupLocationPhase.unavailable.message
        case .failure(let message):
            let clean = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? StartupLocationPhase.failure.message : clean
        }
    }
}

enum BookingAddressMode: String, CaseIterable, Identifiable {
    case current = "current"
    case manual = "manual"

    var id: String { rawValue }
}

enum ServiceTier: String, CaseIterable, Identifiable {
    case normal = "Normal"
    case premier = "Premier"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .normal: return "Standard partner assignment"
        case .premier: return "Priority slot with top-rated partner"
        }
    }
}

struct ServiceItem: Identifiable, Hashable, Codable {
    let id: String
    let shortCode: String
    let name: String
    let category: String
    let description: String
    let price: Int
    let arrival: String
    let rating: String

    var priceLabel: String {
        "Price after inspection"
    }
}

enum ServiceCatalog {
    static let categories = ["Home Repair", "Roadside Help", "Cleaning & Care", "Appliances", "Others"]

    static let services: [ServiceItem] = [
        ServiceItem(id: "ac", shortCode: "AC", name: "AC Repair & Service", category: "Home Repair", description: "AC inspection, cleaning, gas refilling, performance check, and repair replacement.", price: 499, arrival: "Same day", rating: "4.7"),
        ServiceItem(id: "electrician", shortCode: "EL", name: "Electrician", category: "Home Repair", description: "Switchboard, wiring, fan, MCB, socket, inverter, and urgent electrical repair.", price: 299, arrival: "45 min", rating: "4.8"),
        ServiceItem(id: "plumbing", shortCode: "PL", name: "Plumber", category: "Home Repair", description: "Tap, sink, flush tank, blocked drain, water motor, leakage, and pipe repair.", price: 299, arrival: "45 min", rating: "4.7"),
        ServiceItem(id: "carpenter", shortCode: "CR", name: "Carpenter", category: "Home Repair", description: "Door, lock, curtain rod, furniture assembly, wall shelf, and cabinet fixes.", price: 299, arrival: "Same day", rating: "4.8"),
        ServiceItem(id: "painting", shortCode: "PT", name: "Painting", category: "Home Repair", description: "Wall painting, touch-ups, damp patch repair, rental move-out paint, and finish work.", price: 399, arrival: "Scheduled", rating: "4.6"),
        ServiceItem(id: "interior", shortCode: "IN", name: "Interior Design", category: "Others", description: "Consultation for room planning, furniture placement, lighting, and home styling.", price: 0, arrival: "Consultation", rating: "4.9"),
        ServiceItem(id: "roadside", shortCode: "RS", name: "Roadside Assistance", category: "Roadside Help", description: "Emergency roadside help, jump-start support, towing coordination, and tyre help.", price: 0, arrival: "24/7", rating: "4.6"),
        ServiceItem(id: "cleaning", shortCode: "CL", name: "Cleaning Services", category: "Cleaning & Care", description: "Home and office cleaning, bathroom cleaning, sofa cleaning, and deep cleaning.", price: 599, arrival: "Scheduled", rating: "4.7"),
        ServiceItem(id: "laundry", shortCode: "LD", name: "Laundry", category: "Cleaning & Care", description: "Clothes washing, ironing, dry cleaning pickup, stain care, and doorstep laundry service.", price: 199, arrival: "Scheduled", rating: "4.6"),
        ServiceItem(id: "pest", shortCode: "PC", name: "Pest Control", category: "Cleaning & Care", description: "Safe pest treatment for home, kitchen, bathroom, and office spaces.", price: 499, arrival: "Safe", rating: "4.6"),
        ServiceItem(id: "appliances", shortCode: "AP", name: "Appliances", category: "Appliances", description: "Washing machine, refrigerator, microwave, RO, chimney, and geyser inspection.", price: 399, arrival: "Same day", rating: "4.7"),
        ServiceItem(id: "ro", shortCode: "RO", name: "RO Service", category: "Appliances", description: "RO water purifier inspection, filter change, leakage repair, servicing, and installation.", price: 299, arrival: "Same day", rating: "4.7")
    ]

    static func service(id: String) -> ServiceItem {
        services.first { $0.id == id } ?? services[0]
    }
}

// MARK: - Admin Control Center (public, published configuration)

struct RemoteAppControlEnvelope: Codable {
    let config: RemoteAppConfiguration
    let version: FlexibleString
    let announcements: [RemoteAppContent]
    let banners: [RemoteAppContent]
    let schemaVersion: Int?
    let minimumAppVersion: String?
    let maximumAppVersion: String?
}

struct RemoteAppConfiguration: Codable {
    let appStatus: RemoteAppStatus
    let ui: RemoteAppUI
    let theme: RemoteAppTheme
    let home: RemoteHome
    let booking: RemoteBooking
    let features: [String: RemoteFeature]
    let services: [String: RemoteServiceAvailability]
    let serviceAreas: [ServiceArea]?
    let forms: [String: ServiceForm]?
}

struct ServiceForm: Codable {
    let version: Int
    let fields: [Field]

    struct Field: Codable, Identifiable {
        let id: String
        let label: String
        let type: String
        let required: Bool
        let visible: Bool
        let placeholder: String
        let defaultValue: String
        let options: [String]
        let helpText: String
        let validation: Validation

        struct Validation: Codable {
            let minLength: Int
            let maxLength: Int
        }
    }
}

struct ServiceArea: Codable {
    let name: String
    let enabled: Bool
    let centerLat: Double
    let centerLng: Double
    let radiusKm: Double
}

struct RemoteAppStatus: Codable { let mode: String }
struct RemoteAppUI: Codable { let homeTitle: String; let homeSubtitle: String; let primaryColor: String; let hiddenSections: [String]; var headerNotices: [RemoteHeaderNotice]? = nil; var sectionOrder: [String]? = nil; var sectionSpacing: Double? = nil }
struct RemoteHeaderNotice: Codable, Identifiable {
    let id: String
    let enabled: Bool
    let title: String
    let message: String
    let backgroundColor: String
    let textColor: String
    let fontSize: Double
    let padding: Double
}
struct RemoteAppTheme: Codable { let primaryColor: String; let backgroundColor: String; let textColor: String; let cardRadius: Double }
struct RemoteHome: Codable { let sections: [RemoteHomeSection] }
struct RemoteHomeSection: Codable { let id: String; let enabled: Bool; let title: String; let subtitle: String; let imageUrl: String; let ctaText: String; let ctaAction: String }
struct RemoteBooking: Codable {
    let enabled: Bool
    let maxActiveBookings: Int
    let cancellationEnabled: Bool
    let operatingHours: RemoteOperatingHours?
}
struct RemoteOperatingHours: Codable {
    let enabled: Bool
    let timezone: String
    let opensAtHour: Int
    let closesAtHour: Int
    let closedMessage: String
}
struct RemoteFeature: Codable { let enabled: Bool; let audience: String }
struct RemoteServiceAvailability: Codable { let status: String; let message: String }
struct RemoteAppContent: Codable, Identifiable {
    let id: String
    let title: String
    let message: String
    let imageUrl: String
    let ctaText: String
    let ctaAction: String
    let serviceCategory: String
    let placement: String
    let bannerStyle: RemoteBannerStyle?
}

struct RemoteBannerStyle: Codable {
    let backgroundColor: String?
    let overlayColor: String?
    let overlayOpacity: Double?
    let titleColor: String?
    let messageColor: String?
    let ctaBackgroundColor: String?
    let ctaTextColor: String?
    let titleFont: String?
    let titleWeight: String?
    let titleSize: Double?
    let messageSize: Double?
    let textAlignment: String?
}

/// The API has returned the config version as both a number and a string over time.
struct FlexibleString: Codable {
    let value: String
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) { value = text }
        else if let number = try? container.decode(Int.self) { value = String(number) }
        else { value = "" }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

struct UserProfile: Codable, Hashable {
    var name: String = ""
    var phone: String = ""
    var email: String = ""
    var address: String = ""
    var lat: Double = AppConfig.defaultLatitude
    var lng: Double = AppConfig.defaultLongitude

    var isValid: Bool {
        let hasName = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasPhone = phone.filter(\.isNumber).count == 10
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasEmail = cleanEmail.contains("@") && cleanEmail.contains(".")
        return hasName && (hasPhone || hasEmail)
    }
}

struct CleaningPackage: Identifiable {
    let id: String
    let name: String
    let duration: String
    let price: Int
    let originalPrice: Int
    let includes: [String]
    let excludes: [String]

    static let all = [
        CleaningPackage(id: "festive_home_help", name: "Festive Home Help", duration: "1.5 hrs", price: 199, originalPrice: 0,
                        includes: ["General tidying & dusting", "Surface wipe-down", "Waste collection", "Floor sweeping & mopping"],
                        excludes: ["Deep scrubbing", "Appliance cleaning", "Laundry", "Outside-premises work"]),
        CleaningPackage(id: "hourly_cleaning", name: "Hourly Cleaning Service", duration: "", price: 79, originalPrice: 99,
                        includes: ["General room cleaning", "Dusting surfaces", "Floor sweeping & mopping", "Waste disposal"],
                        excludes: ["Deep scrubbing", "Bathroom cleaning", "Kitchen appliances", "Laundry"]),
        CleaningPackage(id: "packing_unpacking", name: "Packing & Unpacking", duration: "", price: 59, originalPrice: 79,
                        includes: ["Box packing with care", "Labelling boxes", "Unpacking & arranging", "Waste disposal after unpacking"],
                        excludes: ["Furniture assembly", "Heavy lifting beyond standard items", "Electrical connections", "Painting or repairs"]),
        CleaningPackage(id: "kitchen_cleaning", name: "Kitchen Cleaning", duration: "", price: 79, originalPrice: 99,
                        includes: ["Counter & slab wipe-down", "Sink scrubbing", "Stovetop cleaning", "Cabinet exterior wipe", "Floor mopping"],
                        excludes: ["Inside cabinet cleaning", "Chimney or exhaust deep clean", "Appliance interior cleaning", "Pest treatment"]),
        CleaningPackage(id: "fridge_cleaning", name: "Fridge Cleaning", duration: "", price: 59, originalPrice: 0,
                        includes: ["Interior shelf & drawer wipe", "Door seal cleaning", "Exterior surface wipe", "Odour removal"],
                        excludes: ["Repair or servicing", "Gas refilling", "Electrical work", "Freezer deep defrost"]),
        CleaningPackage(id: "kitchen_prep", name: "Kitchen Prep", duration: "", price: 119, originalPrice: 159,
                        includes: ["Vegetable & ingredient prep", "Basic chopping & sorting", "Counter setup", "Utensil arrangement"],
                        excludes: ["Cooking", "Grocery shopping", "Appliance operation", "Serving or plating"]),
        CleaningPackage(id: "bathroom_cleaning", name: "Bathroom Cleaning", duration: "", price: 79, originalPrice: 99,
                        includes: ["Toilet scrubbing & disinfection", "Sink & tap cleaning", "Floor scrubbing", "Mirror & surface wipe", "Waste bin emptying"],
                        excludes: ["Plumbing repairs", "Tile re-grouting", "Pest treatment", "Exhaust fan servicing"])
    ]
}

struct BookingDraft: Hashable {
    var problem = ""
    var address = ""
    var tier: ServiceTier = .normal
    var lat = AppConfig.defaultLatitude
    var lng = AppConfig.defaultLongitude
    var hasLocation = false
    var isScheduled = false
    var visitDate = Date()
    var visitSlot = ""
    var requestedPartnerID = ""
    var cleaningPrice: Int?
    var formAnswers: [String: String] = [:]
    var formVersion: Int?

    func applyVisitOptions(to body: inout [String: Any]) {
        body["bookingType"] = isScheduled ? "scheduled" : "instant"
        body["scheduledDate"] = isScheduled ? scheduledDateLabel : ""
        body["scheduledSlot"] = isScheduled ? visitSlot : ""
        body["requestedPartnerId"] = requestedPartnerID.trimmingCharacters(in: .whitespacesAndNewlines)
        body["formAnswers"] = formAnswers
        if let formVersion { body["formConfigVersion"] = formVersion }
    }

    static var serviceCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    var scheduledDateLabel: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = Self.serviceCalendar.timeZone
        formatter.dateFormat = "dd MMM yyyy"
        return formatter.string(from: visitDate)
    }

    var availableSlots: [String] {
        let calendar = Self.serviceCalendar
        let slots = [(9, "09:00 AM - 11:00 AM"), (10, "10:00 AM - 12:00 PM"),
                     (12, "12:00 PM - 02:00 PM"), (14, "02:00 PM - 04:00 PM")]
        return slots.compactMap { hour, label in
            guard let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: visitDate),
                  start > Date() else { return nil }
            return label
        }
    }

}

struct Booking: Identifiable, Codable, Hashable {
    var id: String
    var bookingCode: String
    var serviceCategory: String
    var serviceName: String
    var issue: String
    var address: String
    var city: String
    var slot: String
    var status: String
    var partnerId: String
    var partnerName: String
    var partnerPhone: String
    var customerName: String
    var userPhone: String
    var defaultAmount: Int
    var finalAmount: Int
    var grossAmount: Int
    var discountAmount: Int
    var discountName: String
    var quoteStatus: String
    var quoteCounterAmount: Int
    var quoteCounterMessage: String
    var quoteExpiresAtMillis: Int64
    var lat: Double
    var lng: Double
    var createdAtMillis: Int64

    var displayId: String { bookingCode.isEmpty ? id : bookingCode }
    var amount: Int { finalAmount > 0 ? finalAmount : defaultAmount }
    var hasDiscount: Bool { discountAmount > 0 && grossAmount > amount }

    var isAssigned: Bool {
        ["accepted", "on_the_way", "arrived", "started", "amount_pending", "completed"].contains(status)
    }

    var isAmountApprovalPending: Bool {
        status == "amount_pending" || quoteStatus == "pending_customer"
    }

    var statusTitle: String {
        switch status {
        case "pending": return "Finding Partner"
        case "accepted": return "Partner Assigned"
        case "on_the_way": return "Partner On The Way"
        case "arrived": return "Partner Arrived"
        case "started": return "Work in Progress"
        case "amount_pending": return quoteStatus == "payment_submitted" ? "Payment Verification" : "Service Completed"
        case "completed": return "Service Completed"
        case "cancelled": return "Cancelled"
        case "rejected": return "Rejected"
        default: return status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    var timeline: [String] {
        ["pending", "accepted", "on_the_way", "arrived", "started", "completed"]
    }

    var canCustomerCancel: Bool {
        ["pending", "sent_to_partner", "accepted", "on_the_way", "arrived"].contains(status)
    }

    var isWaitingForPaymentVerification: Bool {
        status == "amount_pending" && quoteStatus == "payment_submitted"
    }

    init(
        id: String,
        bookingCode: String = "",
        serviceCategory: String,
        serviceName: String,
        issue: String,
        address: String,
        city: String = AppConfig.defaultCity,
        slot: String,
        status: String = "pending",
        partnerId: String = "",
        partnerName: String = "ApnaServo Partner",
        partnerPhone: String = "",
        customerName: String,
        userPhone: String,
        defaultAmount: Int = 0,
        finalAmount: Int = 0,
        grossAmount: Int = 0,
        discountAmount: Int = 0,
        discountName: String = "",
        quoteStatus: String = "none",
        quoteCounterAmount: Int = 0,
        quoteCounterMessage: String = "",
        quoteExpiresAtMillis: Int64 = 0,
        lat: Double = AppConfig.defaultLatitude,
        lng: Double = AppConfig.defaultLongitude,
        createdAtMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.bookingCode = bookingCode
        self.serviceCategory = serviceCategory
        self.serviceName = serviceName
        self.issue = issue
        self.address = address
        self.city = city
        self.slot = slot
        self.status = Self.normalizedStatus(status)
        self.partnerId = partnerId
        self.partnerName = partnerName
        self.partnerPhone = partnerPhone
        self.customerName = customerName
        self.userPhone = userPhone
        self.defaultAmount = defaultAmount
        self.finalAmount = finalAmount
        self.grossAmount = grossAmount
        self.discountAmount = discountAmount
        self.discountName = discountName
        self.quoteStatus = quoteStatus
        self.quoteCounterAmount = quoteCounterAmount
        self.quoteCounterMessage = quoteCounterMessage
        self.quoteExpiresAtMillis = quoteExpiresAtMillis
        self.lat = lat
        self.lng = lng
        self.createdAtMillis = createdAtMillis
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicCodingKey.self)
        id = c.string("_id", "bookingId", "id", fallback: UUID().uuidString)
        bookingCode = c.string("bookingCode", "code")
        serviceCategory = c.string("serviceCategory", "serviceType", "category", fallback: "service")
        serviceName = c.string("serviceName", "service", fallback: ServiceCatalog.service(id: serviceCategory).name)
        issue = c.string("issue", "problem", "description", fallback: "Service request")
        address = c.string("address", "location", fallback: "Address pending")
        city = c.string("city", fallback: AppConfig.defaultCity)
        slot = c.string("slot", "time", fallback: "Slot pending")
        status = Self.normalizedStatus(c.string("status", fallback: "pending"))
        partnerId = c.string("partnerId", "assignedPartnerId")
        partnerName = c.string("partnerName", "assignedPartnerName", fallback: "ApnaServo Partner")
        partnerPhone = c.string("partnerPhone")
        customerName = c.string("customerName", "userName", "name", fallback: "Customer")
        userPhone = c.string("userPhone", "phone")
        defaultAmount = c.int("defaultAmount", "price")
        finalAmount = c.int("finalAmount")
        grossAmount = c.int("grossAmount")
        discountAmount = c.int("discountAmount")
        discountName = c.string("discountName")
        quoteStatus = c.string("quoteStatus", fallback: "none")
        quoteCounterAmount = c.int("quoteCounterAmount")
        quoteCounterMessage = c.string("quoteCounterMessage")
        quoteExpiresAtMillis = c.int64("quoteExpiresAtMillis")
        lat = c.double("lat", fallback: AppConfig.defaultLatitude)
        lng = c.double("lng", fallback: AppConfig.defaultLongitude)
        createdAtMillis = c.int64("createdAtMillis", "createdAt", fallback: Int64(Date().timeIntervalSince1970 * 1000))
    }

    private static func normalizedStatus(_ value: String) -> String {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "searching", "sent_to_partner", "requested": return "pending"
        case "assigned", "partner_assigned": return "accepted"
        case "travelling", "partner_on_way": return "on_the_way"
        case "reached", "partner_arrived": return "arrived"
        case "in_progress", "work_started", "service_started": return "started"
        case "work_completed", "payment_pending", "quoted", "negotiating": return "amount_pending"
        case "paid", "payment_verified", "service_completed": return "completed"
        default:
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return clean.isEmpty ? "pending" : clean
        }
    }
}

struct ChatMessage: Identifiable, Codable, Hashable {
    var id: String
    var bookingId: String
    var bookingCode: String
    var senderRole: String
    var senderName: String
    var message: String
    var clientMessageId: String
    var deliveryStatus: String
    var createdAtMillis: Int64

    static func local(text: String, booking: Booking, senderRole: String = "user") -> ChatMessage {
        ChatMessage(
            id: "local-\(UUID().uuidString)",
            bookingId: booking.id,
            bookingCode: booking.bookingCode,
            senderRole: senderRole,
            senderName: senderRole == "user" ? "You" : booking.partnerName,
            message: text,
            clientMessageId: "IOSUSER\(Int(Date().timeIntervalSince1970 * 1000))",
            deliveryStatus: "sending",
            createdAtMillis: Int64(Date().timeIntervalSince1970 * 1000)
        )
    }
}

struct AppNotificationItem: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var body: String
    var type: String
    var bookingId: String
    var bookingCode: String
    var actionType: String
    var isRead: Bool
    var createdAtMillis: Int64

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicCodingKey.self)
        id = c.string("_id", "id", fallback: UUID().uuidString)
        title = c.string("title", fallback: "ApnaServo")
        body = c.string("body", "message", fallback: "Booking update received")
        type = c.string("type")
        bookingId = c.string("bookingId")
        bookingCode = c.string("bookingCode")
        actionType = c.string("actionType")
        isRead = c.bool("read", "isRead")
        createdAtMillis = c.int64("createdAtMillis", "createdAt")
    }

    init(id: String, title: String, body: String, type: String, bookingId: String, bookingCode: String = "", actionType: String = "", isRead: Bool, createdAtMillis: Int64) {
        self.id = id
        self.title = title
        self.body = body
        self.type = type
        self.bookingId = bookingId
        self.bookingCode = bookingCode
        self.actionType = actionType
        self.isRead = isRead
        self.createdAtMillis = createdAtMillis
    }
}

struct BookingEnvelope: Decodable {
    let booking: Booking?
    let bookings: [Booking]?
}

struct NotificationsEnvelope: Decodable {
    let notifications: [AppNotificationItem]?
}

struct ChatEnvelope: Decodable {
    let messages: [ChatMessage]
}

struct SendChatEnvelope: Decodable {
    let message: ChatMessage?
}

struct EmptyResponse: Decodable {}

struct SupportTicketSyncResponse: Decodable {
    let ticketId: String
    let status: String
    let botReply: String?
    let botIntent: String?
    let typingDelayMs: Int?
}

struct SupportTicketEnvelope: Decodable {
    let ticketId: String
    let status: String
    let assignedTo: String?
    let bookingCode: String?
    let messages: [ChatMessage]
}

struct LatestSupportTicketEnvelope: Decodable {
    let ticket: SupportTicketEnvelope?
}

struct OTPSendResponse: Decodable {
    let requestId: String
    let expiresInSeconds: Int
    let provider: String
}

struct OTPVerifyResponse: Decodable {
    let phone: String
    let role: String
    let uid: String
    let customToken: String
}

struct UserAccountEnvelope: Decodable {
    let user: UserAccountRecord?
}

struct UserAccountRecord: Decodable {
    let name: String?
    let phone: String?
    let email: String?
    let address: String?
    let accountStatus: String?
}

struct DynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        self.stringValue = "\(intValue)"
        self.intValue = intValue
    }
}

extension KeyedDecodingContainer where Key == DynamicCodingKey {
    func string(_ keys: String..., fallback: String = "") -> String {
        for key in keys {
            guard let codingKey = DynamicCodingKey(stringValue: key) else { continue }
            if let value = try? decodeIfPresent(String.self, forKey: codingKey), !value.isEmpty {
                return value
            }
            if let value = try? decodeIfPresent(Int.self, forKey: codingKey) {
                return String(value)
            }
        }
        return fallback
    }

    func int(_ keys: String..., fallback: Int = 0) -> Int {
        for key in keys {
            guard let codingKey = DynamicCodingKey(stringValue: key) else { continue }
            if let value = try? decodeIfPresent(Int.self, forKey: codingKey) {
                return value
            }
            if let value = try? decodeIfPresent(Double.self, forKey: codingKey) {
                return Int(value)
            }
            if let value = try? decodeIfPresent(String.self, forKey: codingKey), let parsed = Int(value) {
                return parsed
            }
        }
        return fallback
    }

    func int64(_ keys: String..., fallback: Int64 = 0) -> Int64 {
        for key in keys {
            guard let codingKey = DynamicCodingKey(stringValue: key) else { continue }
            if let value = try? decodeIfPresent(Int64.self, forKey: codingKey) {
                return value
            }
            if let value = try? decodeIfPresent(Int.self, forKey: codingKey) {
                return Int64(value)
            }
            if let value = try? decodeIfPresent(String.self, forKey: codingKey), let parsed = Int64(value) {
                return parsed
            }
        }
        return fallback
    }

    func double(_ keys: String..., fallback: Double = 0) -> Double {
        for key in keys {
            guard let codingKey = DynamicCodingKey(stringValue: key) else { continue }
            if let value = try? decodeIfPresent(Double.self, forKey: codingKey) {
                return value
            }
            if let value = try? decodeIfPresent(String.self, forKey: codingKey), let parsed = Double(value) {
                return parsed
            }
        }
        return fallback
    }

    func bool(_ keys: String..., fallback: Bool = false) -> Bool {
        for key in keys {
            guard let codingKey = DynamicCodingKey(stringValue: key) else { continue }
            if let value = try? decodeIfPresent(Bool.self, forKey: codingKey) {
                return value
            }
        }
        return fallback
    }
}

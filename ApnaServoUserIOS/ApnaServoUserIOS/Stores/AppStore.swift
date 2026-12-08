import Foundation
import CoreLocation
import SwiftUI
import UIKit
import AuthenticationServices
import CryptoKit
import Security

#if canImport(FirebaseAuth)
import FirebaseAuth
#endif

@MainActor
final class UserAppStore: ObservableObject {
    @Published var screen: UserScreen = .splash
    @Published var previousScreens: [UserScreen] = []
    @Published var profile = UserProfile(
        name: "",
        phone: "",
        email: "",
        address: "",
        lat: AppConfig.defaultLatitude,
        lng: AppConfig.defaultLongitude
    )
    @Published var startupLocationPhase: StartupLocationPhase = .idle
    @Published var startupManualAddress = ""
    @Published var isStartupManualEntry = false
    @Published var activeCategory = "Home Repair"
    @Published var selectedService = ServiceCatalog.service(id: "ro")
    @Published var draft = BookingDraft(
        problem: "",
        address: "Detecting your current service location...",
        tier: .normal,
        lat: AppConfig.defaultLatitude,
        lng: AppConfig.defaultLongitude,
        hasLocation: false
    )
    @Published var addressMode: BookingAddressMode = .current
    @Published var houseFlat = ""
    @Published var building = ""
    @Published var floor = ""
    @Published var room = ""
    @Published var landmark = ""
    @Published var city = AppConfig.defaultCity
    @Published var state = "Assam"
    @Published var pinCode = ""
    @Published var latestBooking: Booking?
    @Published var bookings: [Booking] = []
    @Published var bookingChatMessages: [ChatMessage] = []
    @Published var supportMessages: [ChatMessage] = [
        ChatMessage(id: "support-welcome", bookingId: "support", bookingCode: "", senderRole: "support", senderName: "ApnaServo Support", message: "Namaste! How can I help you today?", clientMessageId: "", deliveryStatus: "sent", createdAtMillis: Int64(Date().timeIntervalSince1970 * 1000))
    ]
    @Published private(set) var supportTicketId = ""
    @Published private(set) var supportTicketStatus = ""
    @Published private(set) var supportAssignedAgent = ""
    @Published private(set) var supportBookingCode = ""
    @Published private(set) var isSupportMessageSending = false
    @Published private(set) var isSupportBotTyping = false
    @Published var notifications: [AppNotificationItem] = []
    @Published var toastMessage = ""
    @Published var showLoginSheet = false
    @Published var loginMode = "Phone"
    @Published var loginName = ""
    @Published var loginPhone = ""
    @Published var loginOTPRequestID = ""
    @Published var loginOTPExpiresInSeconds = 300
    @Published private(set) var loginOTPExpiresAt: Date?
    @Published var showDateSheet = false
    @Published var showTimeSheet = false
    @Published private(set) var bookingAlertsEnabled = false
    @Published var showSettingsSheet = false
    @Published var showEditProfileSheet = false
    @Published var showLegalSheet = false
    @Published var isAuthenticating = false
    @Published var isDeletingAccount = false
    @Published private(set) var appleDeletionAuthorizationRevoked = false
    @Published var showCancelSheet = false
    @Published var showCounterOfferSheet = false
    @Published var showReviewSheet = false
    @Published var cancelReason = ""
    @Published var counterOfferAmount = ""
    @Published var counterOfferMessage = ""
    @Published var reviewRating = 5
    @Published var reviewComment = ""
    @Published var reviewedBookingIDs: Set<String> = []
    @Published var authToken = ""
    @Published var paymentInfoExpanded = false
    @Published var aboutInfoExpanded = false
    @Published var showSavedAddressCard = false
    @Published var isBookingSubmitting = false
    @Published var bookingActionInFlight = false
    @Published var submittedRatings: [String: Int] = [:]
    @Published var selectedCommercialServiceTitle = "Commercial AC Service"
    @Published var selectedCommercialServiceId = "ac"
    @Published private(set) var isCommercialBooking = false
    private var bookingRequestID = ""
    @Published var selectedCleaningType = "Home Cleaning"
    @Published var selectedLaundryServiceType = "Wash & Fold"
    @Published var selectedLaundryItems: [String: Int] = [:]
    @Published private(set) var appControlMode: RemoteAppMode = .live
    @Published private(set) var serviceRules: [String: RemoteServiceRule] = [:]
    @Published private(set) var selectedServiceStatusMessage = ""
    @Published private(set) var remoteAppControl: RemoteAppControlEnvelope?

    var services: [ServiceItem] {
        ServiceCatalog.services.filter { remoteServiceStatus(for: $0) != "DISABLED" }
    }
    var categories: [String] {
        let available = Set(services.map(\.category))
        return ServiceCatalog.categories.filter { available.contains($0) }
    }
    private var ruleFetch: Task<CustomerAppControlEnvelope?, Never>?
    private var rulesUpdatedAt: Date?
    private var fetchingPublishedConfig = false
    private var publishedAt: Date?
    private var activeScene = false
    private var exploredServices = Set<String>()
    private var explorationSeconds: TimeInterval = 0
    private var explorationStart: TimeInterval?
    private var assistanceTimer: Task<Void, Never>?

    var assistanceEnabled: Bool {
        profile.phone.count == 10 && defaults.bool(forKey: "assistance.optIn." + profile.phone)
    }

    func setAssistanceEnabled(_ enabled: Bool) {
        guard profile.phone.count == 10 else { return }
        defaults.set(enabled, forKey: "assistance.optIn." + profile.phone)
        objectWillChange.send()
        resetExploration()
    }

    func sceneActivityChanged(_ active: Bool) {
        activeScene = active
        if active {
            scheduleAssistance()
        } else {
            if let started = explorationStart {
                explorationSeconds += ProcessInfo.processInfo.systemUptime - started
            }
            explorationStart = nil
            assistanceTimer?.cancel()
            assistanceTimer = nil
        }
    }

    private func resetExploration() {
        assistanceTimer?.cancel()
        assistanceTimer = nil
        explorationStart = nil
        explorationSeconds = 0
        exploredServices.removeAll()
    }

    private func scheduleAssistance() {
        guard activeScene, assistanceEnabled, !exploredServices.isEmpty, assistanceTimer == nil else { return }
        let phone = profile.phone
        let cooldownKey = "assistance.accepted." + phone
        guard Date().timeIntervalSince1970 - defaults.double(forKey: cooldownKey) >= 7 * 86400 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        explorationStart = explorationStart ?? now
        let remaining = max(0, 300 - explorationSeconds - (now - (explorationStart ?? now)))
        assistanceTimer = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) } catch { return }
            guard let self, self.activeScene, self.assistanceEnabled, self.profile.phone == phone,
                  !self.isBookingSubmitting, let start = self.explorationStart else { return }
            let elapsed = self.explorationSeconds + ProcessInfo.processInfo.systemUptime - start
            let ids = self.exploredServices.sorted()
            do {
                try await self.api.requestAssistance(serviceIDs: ids, elapsed: min(28_800_000, max(300_000, Int(elapsed * 1000))), token: self.apiToken)
                self.defaults.set(Date().timeIntervalSince1970, forKey: cooldownKey)
            } catch { /* A new visit can retry. Never replay a call request automatically. */ }
        }
    }
    let laundryServiceTypes = ["Wash & Fold", "Dry Cleaning", "Ironing", "Wash & Iron"]
    let laundryItems = [
        "T-Shirts", "Shirts", "Lowers / Track Pants", "Jeans", "Bed Sheet",
        "Blanket", "Pillow Cover", "Curtain", "Towel", "Saree",
        "Suit / Kurta", "Jacket", "Shoes", "Others"
    ]
    private let api = APIClient()
    private lazy var locationService = LocationService()
    private let secureStore = SecureStore.shared
    private let defaults = UserDefaults.standard
    private let notificationService = AppNotificationService.shared
    private var bookingPollingTask: Task<Void, Never>?
    private var bookingLocationTask: Task<Void, Never>?
    private var startupLocationTask: Task<Void, Never>?
    private var fcmTokenObserver: NSObjectProtocol?
    private var notificationOpenObserver: NSObjectProtocol?
    private var pendingNotificationDeepLink: AppNotificationDeepLink?
    private let tokenKey = "user_api_token"
    private let appleUserIDKey = "apple_user_identifier"
    private let submittedRatingsKey = "apnaservo_user_submitted_ratings"
    private let supportTicketKey = "apnaservo_user_support_ticket_id"
    private let appControlCacheKey = "apnaservo_user_app_control_last_known_good_v1"
    private var currentAppleNonce: String?
    private var isRefreshingBookings = false
    private var isRefreshingLatestBooking = false
    private var isLoadingBookingChat = false
    private var isRefreshingNotifications = false

    var requiresAppleDeletionAuthorization: Bool {
        #if canImport(FirebaseAuth)
        return Auth.auth().currentUser?.providerData.contains(where: { $0.providerID == "apple.com" }) == true
            && !appleDeletionAuthorizationRevoked
        #else
        return false
        #endif
    }

    init() {
        if let data = defaults.data(forKey: appControlCacheKey),
           let cached = try? JSONDecoder().decode(RemoteAppControlEnvelope.self, from: data),
           isCompatibleAppControl(cached) {
            remoteAppControl = cached
        }
        if let data = defaults.data(forKey: submittedRatingsKey),
           let saved = try? JSONDecoder().decode([String: Int].self, from: data) {
            submittedRatings = saved
        }
        fcmTokenObserver = NotificationCenter.default.addObserver(forName: .apnaServoUserFCMTokenUpdated, object: nil, queue: .main) { [weak self] notification in
            guard let token = notification.object as? String, !token.isEmpty else { return }
            Task { @MainActor in
                guard let self, self.isLoggedIn else { return }
                try? await self.api.saveFCMToken(token, token: self.apiToken)
            }
        }
        notificationOpenObserver = NotificationCenter.default.addObserver(forName: .apnaServoUserNotificationOpened, object: nil, queue: .main) { [weak self] notification in
            guard let deepLink = notification.object as? AppNotificationDeepLink else { return }
            Task { @MainActor in
                _ = self?.notificationService.consumePendingDeepLink()
                await self?.openNotificationDeepLink(deepLink)
            }
        }
        if let deepLink = notificationService.consumePendingDeepLink() {
            Task { @MainActor in
                await self.openNotificationDeepLink(deepLink)
            }
        }
    }

    deinit {
        if let fcmTokenObserver {
            NotificationCenter.default.removeObserver(fcmTokenObserver)
        }
        if let notificationOpenObserver {
            NotificationCenter.default.removeObserver(notificationOpenObserver)
        }
    }

    var isLoggedIn: Bool {
        !profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var filteredServices: [ServiceItem] {
        services.filter { $0.category == activeCategory }
    }

    var remotePrimaryColor: Color {
        Color(hexString: remoteAppControl?.config.theme.primaryColor ?? remoteAppControl?.config.ui.primaryColor ?? "#f32368")
    }

    var remoteHomeTitle: String { remoteAppControl?.config.ui.homeTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    var remoteHomeSubtitle: String { remoteAppControl?.config.ui.homeSubtitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    var remoteAnnouncements: [RemoteAppContent] { remoteAppControl?.announcements ?? [] }
    var remoteBanners: [RemoteAppContent] { remoteAppControl?.banners ?? [] }
    var inspectionPricingContent: RemoteAppContent? {
        remoteAnnouncements.first { $0.id == "system-inspection-pricing" }
    }
    var nonPricingAnnouncements: [RemoteAppContent] {
        remoteAnnouncements.filter { $0.id != "system-inspection-pricing" }
    }

    var isOutsideBookingHours: Bool {
        let hours = remoteAppControl?.config.booking.operatingHours
        guard hours?.enabled != false else { return false }
        let timezone = TimeZone(identifier: hours?.timezone ?? "Asia/Kolkata") ?? TimeZone(secondsFromGMT: 19_800)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        let hour = calendar.component(.hour, from: Date())
        return hour < (hours?.opensAtHour ?? 7) || hour >= (hours?.closesAtHour ?? 20)
    }

    var bookingHoursMessage: String {
        let message = remoteAppControl?.config.booking.operatingHours?.closedMessage
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return message.isEmpty ? "We are available from 7:00 AM to 8:00 PM." : message
    }

    func isHomeSectionVisible(_ id: String) -> Bool {
        guard let config = remoteAppControl?.config else { return true }
        if config.ui.hiddenSections.contains(id) { return false }
        if let section = config.home.sections.first(where: { $0.id == id }) { return section.enabled }
        return true
    }

    func homeSectionTitle(_ id: String, fallback: String) -> String {
        let title = remoteAppControl?.config.home.sections.first(where: { $0.id == id })?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? fallback : title
    }

    func remoteServiceStatus(for service: ServiceItem) -> String {
        remoteAppControl?.config.services[service.id]?.status.uppercased() ?? "AVAILABLE"
    }

    func serviceIsBookable(_ service: ServiceItem) -> Bool {
        let status = remoteServiceStatus(for: service)
        let appMode = remoteAppControl?.config.appStatus.mode.uppercased() ?? "LIVE"
        return (remoteAppControl?.config.booking.enabled ?? true)
            && !isOutsideBookingHours
            && !["MAINTENANCE", "HIGH_DEMAND"].contains(appMode)
            && !["DISABLED", "TEMPORARILY_UNAVAILABLE", "HIGH_DEMAND"].contains(status)
    }

    func serviceUnavailableMessage(for service: ServiceItem) -> String {
        if isOutsideBookingHours { return bookingHoursMessage }
        switch remoteAppControl?.config.appStatus.mode.uppercased() {
        case "MAINTENANCE": return "ApnaServo is under maintenance. Please try again after some time."
        case "HIGH_DEMAND": return "We are receiving a high number of service requests. Please try again shortly."
        default: break
        }
        let configured = remoteAppControl?.config.services[service.id]?.message.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !configured.isEmpty { return configured }
        switch remoteServiceStatus(for: service) {
        case "HIGH_DEMAND": return "This service is receiving high demand. Please try again shortly."
        case "TEMPORARILY_UNAVAILABLE", "DISABLED": return "This service is temporarily unavailable."
        default: return "New bookings are temporarily paused."
        }
    }

    func refreshRemoteAppControl() async {
        guard !fetchingPublishedConfig, publishedAt.map({ Date().timeIntervalSince($0) < 30 }) != true else { return }
        fetchingPublishedConfig = true
        defer { fetchingPublishedConfig = false }
        do {
            let candidate = try await api.fetchPublishedAppConfiguration()
            guard isCompatibleAppControl(candidate) else { return }
            remoteAppControl = candidate
            publishedAt = Date()
            if let data = try? JSONEncoder().encode(candidate) {
                defaults.set(data, forKey: appControlCacheKey)
            }
            if !categories.contains(activeCategory) { activeCategory = categories.first ?? ServiceCatalog.categories[0] }
        } catch {
            // Keep the last-known-good config, or the signed app's bundled defaults.
        }
    }

    private func isCompatibleAppControl(_ envelope: RemoteAppControlEnvelope) -> Bool {
        guard (envelope.schemaVersion ?? 1) <= AppConfig.maximumRemoteSchemaVersion else { return false }
        let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        if let minimum = envelope.minimumAppVersion, !minimum.isEmpty,
           installed.compare(minimum, options: .numeric) == .orderedAscending { return false }
        if let maximum = envelope.maximumAppVersion, !maximum.isEmpty,
           installed.compare(maximum, options: .numeric) == .orderedDescending { return false }
        return true
    }

    var activeBookings: [Booking] {
        bookings.filter { !["completed", "cancelled", "rejected"].contains($0.status) }
    }

    private func matchingArea(lat: Double, lng: Double) -> ServiceArea? {
        let point = CLLocation(latitude: lat, longitude: lng)
        return remoteAppControl?.config.serviceAreas?.first { area in
            area.enabled && point.distance(from: CLLocation(latitude: area.centerLat, longitude: area.centerLng)) <= area.radiusKm * 1000
        }
    }

    var profileAreaName: String {
        guard startupLocationPhase == .detected else { return "" }
        return matchingArea(lat: profile.lat, lng: profile.lng)?.name ?? ""
    }

    var bookingFields: [ServiceForm.Field] {
        remoteAppControl?.config.forms?[selectedService.id]?.fields.filter(\.visible) ?? []
    }

    private func validateBookingFields() -> Bool {
        for field in bookingFields {
            let value = (draft.formAnswers[field.id] ?? field.defaultValue).trimmingCharacters(in: .whitespacesAndNewlines)
            if field.required && value.isEmpty {
                toastMessage = "Please complete \(field.label)."
                return false
            }
            if !value.isEmpty && (value.count < field.validation.minLength || value.count > min(500, field.validation.maxLength)) {
                toastMessage = "Check the answer for \(field.label)."
                return false
            }
        }
        return true
    }

    var isOutsideServiceArea: Bool {
        startupLocationPhase == .detected && remoteAppControl?.config.serviceAreas != nil
            && matchingArea(lat: profile.lat, lng: profile.lng) == nil
    }

    func finishSplash() {
        screen = .login
    }

    func restoreAuthenticatedSession() async -> Bool {
        #if canImport(FirebaseAuth)
        guard let firebaseUser = Auth.auth().currentUser else {
            secureStore.set("", for: tokenKey)
            return false
        }
        do {
            let token = try await firebaseUser.getIDToken(forcingRefresh: false)
            let account = try await api.fetchCurrentUser(token: token)
            guard account.accountStatus != "deleted", account.accountStatus != "blocked" else {
                logout()
                return false
            }
            secureStore.set(token, for: tokenKey)
            authToken = token
            profile.name = account.name ?? ""
            profile.phone = String((account.phone ?? "").filter(\.isNumber).suffix(10))
            profile.email = account.email ?? ""
            profile.address = account.address ?? ""
            guard profile.isValid else {
                logout()
                return false
            }
            startupLocationPhase = .idle
            startupManualAddress = ""
            isStartupManualEntry = false
            previousScreens.removeAll()
            screen = .startupLocation
            Task { await refreshBookings(); await refreshNotifications() }
            return true
        } catch {
            // A temporary backend outage must not destroy an existing Firebase
            // login. Restore the identity Firebase already has and retry data
            // refreshes in the background once the UI is available.
            let fallbackPhone = String((firebaseUser.phoneNumber ?? "").filter(\.isNumber).suffix(10))
            guard !fallbackPhone.isEmpty else { return false }
            profile.name = firebaseUser.displayName ?? "ApnaServo Customer"
            profile.phone = fallbackPhone
            profile.email = firebaseUser.email ?? ""
            previousScreens.removeAll()
            screen = .home
            Task { await refreshBookings(); await refreshNotifications() }
            return true
        }
        #else
        return false
        #endif
    }

    func navigate(_ target: UserScreen, remember: Bool = true) {
        guard screen != target else { return }
        if remember, screen != .splash {
            previousScreens.append(screen)
        }
        screen = target
        trackScreenView(target)
    }

    func selectTab(_ target: UserScreen) {
        guard target != screen, [.home, .bookings, .profile].contains(target) else { return }
        previousScreens.removeAll()
        screen = target
        trackScreenView(target)
    }

    func back() {
        while let previous = previousScreens.popLast() {
            if previous != screen {
                screen = previous
                return
            }
        }
        screen = isLoggedIn ? .home : .login
    }

    func beginLogin(_ mode: String) {
        loginMode = mode
        showLoginSheet = true
    }

    func completeLogin(name: String, value: String) {
        toastMessage = "Please sign in securely with your mobile number and OTP."
    }

    func showOTPLogin() {
        let cleanName = loginName.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = loginPhone.filter(\.isNumber)
        guard cleanName.count >= 2 else {
            toastMessage = "Enter your full name to continue."
            return
        }
        guard digits.count == 10 else {
            toastMessage = "Enter a valid 10-digit mobile number."
            return
        }
        guard !isAuthenticating else { return }
        loginName = cleanName
        loginPhone = String(digits.suffix(10))
        isAuthenticating = true
        Task {
            defer { isAuthenticating = false }
            do {
                let response = try await api.sendLoginOTP(phone: loginPhone)
                loginOTPRequestID = response.requestId
                loginOTPExpiresInSeconds = max(1, response.expiresInSeconds)
                loginOTPExpiresAt = Date().addingTimeInterval(TimeInterval(loginOTPExpiresInSeconds))
                navigate(.otp)
            } catch {
                toastMessage = error.localizedDescription
            }
        }
    }

    func prepareAppleSignIn(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = randomNonceString()
        currentAppleNonce = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func completeAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        guard !isAuthenticating else { return }
        switch result {
        case .failure(let error):
            currentAppleNonce = nil
            if (error as? ASAuthorizationError)?.code != .canceled {
                toastMessage = "Sign in with Apple could not be completed. Please try again."
            }
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let nonce = currentAppleNonce,
                  let tokenData = credential.identityToken,
                  let identityToken = String(data: tokenData, encoding: .utf8) else {
                currentAppleNonce = nil
                toastMessage = "Apple sign-in credential was incomplete. Please try again."
                return
            }
            currentAppleNonce = nil
            isAuthenticating = true
            Task {
                defer { isAuthenticating = false }
                do {
                    #if canImport(FirebaseAuth)
                    let firebaseCredential = OAuthProvider.appleCredential(
                        withIDToken: identityToken,
                        rawNonce: nonce,
                        fullName: credential.fullName
                    )
                    let result = try await Auth.auth().signIn(with: firebaseCredential)
                    let token = try await result.user.getIDToken(forcingRefresh: true)
                    // Apple sends this stable identifier on every authorization,
                    // whereas name/email are commonly supplied only the first time.
                    secureStore.set(credential.user, for: appleUserIDKey)
                    let appleName = PersonNameComponentsFormatter().string(from: credential.fullName ?? PersonNameComponents())
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    profile.name = appleName.isEmpty ? (result.user.displayName ?? "ApnaServo Customer") : appleName
                    profile.email = result.user.email ?? credential.email ?? ""
                    profile.phone = String((result.user.phoneNumber ?? "").filter(\.isNumber).suffix(10))
                    guard profile.isValid else {
                        throw APIError.badResponse("Apple did not provide an email for this account. Please sign in again and choose Share My Email.")
                    }
                    secureStore.set(token, for: tokenKey)
                    authToken = token
                    try await api.upsertUserProfile(profile, city: profileAreaName, fcmToken: notificationService.fcmToken, token: token)
                    startupLocationPhase = .idle
                    startupManualAddress = ""
                    isStartupManualEntry = false
                    navigate(.startupLocation, remember: false)
                    await refreshBookings()
                    #else
                    throw APIError.badResponse("Sign in with Apple is unavailable in this build.")
                    #endif
                } catch {
                    secureStore.set("", for: tokenKey)
                    authToken = ""
                    #if canImport(FirebaseAuth)
                    try? Auth.auth().signOut()
                    #endif
                    toastMessage = appleSignInErrorMessage(for: error)
                }
            }
        }
    }

    private func appleSignInErrorMessage(for error: Error) -> String {
        if let apiError = error as? APIError {
            return apiError.errorDescription ?? "Could not complete Apple sign-in. Please try again."
        }
        #if canImport(FirebaseAuth)
        let authError = AuthErrorCode(rawValue: (error as NSError).code)
        switch authError {
        case .operationNotAllowed:
            return "Apple sign-in is not enabled yet. Please contact support."
        case .invalidCredential:
            return "Apple sign-in configuration is invalid. Please update the app and try again."
        case .networkError:
            return "Could not reach the sign-in service. Check your connection and try again."
        case .accountExistsWithDifferentCredential:
            return "An account already exists with this email. Sign in using its original method."
        case .userDisabled:
            return "This account has been disabled. Please contact support."
        default:
            #if DEBUG
            NSLog("Sign in with Apple Firebase error: %@", error.localizedDescription)
            #endif
            return "Sign in with Apple failed. Please try again."
        }
        #else
        return "Sign in with Apple is unavailable in this build."
        #endif
    }

    private func randomNonceString(length: Int = 32) -> String {
        precondition(length > 0)
        let characters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var remainingLength = length
        while remainingLength > 0 {
            var random: UInt8 = 0
            let status = SecRandomCopyBytes(kSecRandomDefault, 1, &random)
            guard status == errSecSuccess else { continue }
            if Int(random) < characters.count {
                result.append(characters[Int(random)])
                remainingLength -= 1
            }
        }
        return result
    }

    func prepareAppleAccountDeletion(_ request: ASAuthorizationAppleIDRequest) {
        request.requestedScopes = []
    }

    func completeAppleAccountDeletionAuthorization(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled {
                toastMessage = "Apple account confirmation failed. Please try again."
            }
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let codeData = credential.authorizationCode,
                  let authorizationCode = String(data: codeData, encoding: .utf8),
                  !authorizationCode.isEmpty else {
                toastMessage = "Apple account confirmation was incomplete. Please try again."
                return
            }
            Task {
                do {
                    #if canImport(FirebaseAuth)
                    try await Auth.auth().revokeToken(withAuthorizationCode: authorizationCode)
                    appleDeletionAuthorizationRevoked = true
                    toastMessage = "Apple account confirmed. You can now permanently delete your account."
                    #else
                    throw APIError.badResponse("Apple account confirmation is unavailable in this build.")
                    #endif
                } catch {
                    toastMessage = "Apple account confirmation failed. Please check your connection and try again."
                }
            }
        }
    }

    func requestAccountDeletion(reason: String) async -> Bool {
        guard !isDeletingAccount else { return false }
        guard !requiresAppleDeletionAuthorization else {
            toastMessage = "Confirm your Apple account before deleting it."
            return false
        }
        isDeletingAccount = true
        defer { isDeletingAccount = false }
        do {
            try await api.requestAccountDeletion(
                reason: reason.trimmingCharacters(in: .whitespacesAndNewlines),
                token: apiToken
            )
            secureStore.set("", for: appleUserIDKey)
            logout()
            toastMessage = "Account deletion request submitted successfully."
            return true
        } catch {
            toastMessage = error.localizedDescription
            return false
        }
    }

    func saveProfileChanges() async {
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.phone = String(profile.phone.filter(\.isNumber).suffix(10))
        profile.email = profile.email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard profile.isValid else {
            toastMessage = "Enter a valid name and either a mobile number or email address."
            return
        }
        if !profile.email.isEmpty, (!profile.email.contains("@") || !profile.email.contains(".")) {
            toastMessage = "Enter a valid email address."
            return
        }
        do {
            try await api.upsertUserProfile(profile, city: profileAreaName, fcmToken: notificationService.fcmToken, token: apiToken)
            showEditProfileSheet = false
            toastMessage = "Profile updated successfully."
        } catch {
            toastMessage = error.localizedDescription
        }
    }

    func resendLoginOTP() async -> Bool {
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            let response = try await api.sendLoginOTP(phone: loginPhone)
            loginOTPRequestID = response.requestId
            loginOTPExpiresInSeconds = max(1, response.expiresInSeconds)
            loginOTPExpiresAt = Date().addingTimeInterval(TimeInterval(loginOTPExpiresInSeconds))
            return true
        } catch {
            toastMessage = error.localizedDescription
            return false
        }
    }

    func verifyLoginOTP(_ otp: String) async -> Bool {
        guard !isAuthenticating else { return false }
        guard !loginOTPRequestID.isEmpty else {
            toastMessage = "OTP session expired. Please request a new OTP."
            return false
        }
        if let expiresAt = loginOTPExpiresAt, expiresAt <= Date() {
            loginOTPRequestID = ""
            loginOTPExpiresAt = nil
            toastMessage = "This OTP has expired. Please request a new one."
            return false
        }
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            let verification = try await api.verifyLoginOTP(
                phone: loginPhone,
                requestId: loginOTPRequestID,
                otp: otp
            )
            let token = try await firebaseSessionToken(customToken: verification.customToken)
            secureStore.set(token, for: tokenKey)
            authToken = token
            profile.name = loginName
            profile.phone = verification.phone.filter(\.isNumber).suffix(10).description
            loginOTPRequestID = ""
            loginOTPExpiresAt = nil
            startupLocationPhase = .idle
            startupManualAddress = ""
            isStartupManualEntry = false
            navigate(.startupLocation, remember: false)
            await syncUserProfile()
            Task { await refreshBookings(); await refreshNotifications() }
            await openPendingNotificationDeepLinkIfNeeded()
            return true
        } catch {
            toastMessage = error.localizedDescription
            return false
        }
    }

    private func firebaseSessionToken(customToken: String) async throws -> String {
        #if canImport(FirebaseAuth)
        let result = try await Auth.auth().signIn(withCustomToken: customToken)
        return try await result.user.getIDToken()
        #else
        throw APIError.badResponse("Authentication is unavailable in this build.")
        #endif
    }

    func detectStartupLocation() {
        guard startupLocationTask == nil, startupLocationPhase != .detecting else { return }
        isStartupManualEntry = false
        startupLocationPhase = .detecting
        let service = locationService
        startupLocationTask = Task { [weak self] in
            let result = await service.currentLocation()
            guard let self, !Task.isCancelled else { return }
            await self.handleStartupLocationResult(result)
            self.startupLocationTask = nil
        }
    }

    func showStartupManualEntry() {
        startupLocationTask?.cancel()
        startupLocationTask = nil
        locationService.cancelCurrentRequest()
        isStartupManualEntry = true
        startupLocationPhase = .idle
    }

    func openLocationSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString),
              UIApplication.shared.canOpenURL(url) else {
            toastMessage = "Location settings are unavailable on this device."
            return
        }
        UIApplication.shared.open(url)
    }

    func submitStartupManualLocation() {
        let address = startupManualAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.count >= 5 else {
            toastMessage = "Enter a complete service location."
            return
        }
        guard startupLocationTask == nil else { return }
        isStartupManualEntry = false
        startupLocationPhase = .detecting
        let service = locationService
        startupLocationTask = Task { [weak self] in
            let point = await service.coordinate(for: address)
            guard let self, !Task.isCancelled else { return }
            defer { self.startupLocationTask = nil }
            guard let point else {
                self.startupLocationPhase = .idle
                self.isStartupManualEntry = true
                self.toastMessage = "We could not find that location. Enter a more complete address."
                return
            }
            self.profile.address = address
            self.profile.lat = point.latitude
            self.profile.lng = point.longitude
            self.startupLocationPhase = .detected
            guard await self.syncUserProfile(showError: true) else {
                self.startupLocationPhase = .failure
                return
            }
            guard !Task.isCancelled,
                  self.screen == .startupLocation,
                  self.startupLocationPhase == .detected else { return }
            self.completeStartupLocationGate()
        }
    }

    func continueWithoutStartupLocation() {
        startupLocationTask?.cancel()
        startupLocationTask = nil
        locationService.cancelCurrentRequest()
        startupManualAddress = ""
        isStartupManualEntry = false
        startupLocationPhase = .idle
        profile.address = AppConfig.defaultCity
        profile.lat = AppConfig.defaultLatitude
        profile.lng = AppConfig.defaultLongitude
        completeStartupLocationGate()
    }

    // Compatibility for the existing location view until it adopts the typed startup API.
    func finishLocationGate() {
        detectStartupLocation()
    }

    private func handleStartupLocationResult(_ result: LocationDetectionResult) async {
        switch result {
        case .detected(let point):
            let coordinate = CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
            // A reverse-geocoding request needs network access and may take much
            // longer than the GPS fix. Do not keep the user on the location gate
            // while that request is pending.
            profile.address = "Current location"
            profile.lat = point.latitude
            profile.lng = point.longitude
            startupLocationPhase = .detected
            guard await syncUserProfile(showError: true) else {
                startupLocationPhase = .failure
                return
            }
            Task { [weak self] in
                guard let self else { return }
                let address = await self.locationService.address(for: coordinate)
                guard self.profile.lat == point.latitude,
                      self.profile.lng == point.longitude else { return }
                self.profile.address = address
                await self.syncUserProfile()
            }
            guard !Task.isCancelled,
                  screen == .startupLocation,
                  startupLocationPhase == .detected else { return }
            completeStartupLocationGate()
        case .permissionDenied:
            startupLocationPhase = .permissionDenied
        case .restricted:
            startupLocationPhase = .restricted
        case .unavailable:
            startupLocationPhase = .unavailable
        case .failure:
            startupLocationPhase = .failure
            // The location screen already presents the retry/manual choices.
            // Avoid a second alert that hides those actions.
        }
    }

    private func completeStartupLocationGate() {
        navigate(.home, remember: false)
        Task {
            await openPendingNotificationDeepLinkIfNeeded()
        }
    }

    func openService(_ service: ServiceItem) {
        selectedService = service
        if assistanceEnabled {
            exploredServices.insert(service.id)
            scheduleAssistance()
        }
        Task {
            await api.trackUserActivity(
                event: "service_clicked",
                screen: screen.rawValue,
                serviceId: service.id,
                serviceName: service.name,
                category: service.category,
                token: apiToken
            )
        }
        openServiceUsingCurrentControl(service)
        Task { await refreshAppControl() }
    }

    func refreshAppControl() async {
        guard rulesUpdatedAt.map({ Date().timeIntervalSince($0) < 30 }) != true else { return }
        if let ruleFetch { _ = await ruleFetch.value; return }
        let task = Task { @MainActor () -> CustomerAppControlEnvelope? in
            guard let response = try? await api.fetchCustomerAppControl() else { return nil }
            rulesUpdatedAt = Date()
            appControlMode = response.config.appStatus.mode
            serviceRules = Dictionary(response.config.services.map { (Self.normalizedServiceKey($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
            let welcome = response.config.support.welcomeMessage.trimmingCharacters(in: .whitespacesAndNewlines)
            if supportTicketId.isEmpty,
               supportMessages.count == 1,
               supportMessages.first?.id == "support-welcome",
               !welcome.isEmpty {
                supportMessages[0].message = welcome
            }
            return response
        }
        ruleFetch = task
        _ = await task.value
        ruleFetch = nil
    }

    private func openServiceUsingCurrentControl(_ service: ServiceItem, commercial: Bool = false) {
        selectedService = service
        selectedServiceStatusMessage = ""
        if appControlMode == .highDemand {
            selectedServiceStatusMessage = "We are currently receiving a high number of service requests. Please try again after some time."
            navigate(.serviceHighDemand)
            return
        }
        if appControlMode == .maintenance {
            selectedServiceStatusMessage = "ApnaServo is currently under maintenance. Please try again after some time."
            navigate(.servicePreparing)
            return
        }

        let rule = serviceRules[Self.normalizedServiceKey(service.id)] ?? RemoteServiceRule()
        if rule.isActiveNow {
            selectedServiceStatusMessage = rule.message.trimmingCharacters(in: .whitespacesAndNewlines)
            switch rule.status {
            case .highDemand:
                navigate(.serviceHighDemand)
                return
            case .preparing, .temporarilyUnavailable, .disabled:
                navigate(.servicePreparing)
                return
            case .available:
                break
            }
        }
        startBooking(service, commercial: commercial)
    }

    func showAllServices(category: String? = nil) {
        if let category {
            activeCategory = category
        }
        navigate(.services)
    }

    func startBooking(_ service: ServiceItem, commercial: Bool = false) {
        guard serviceIsBookable(service) else {
            toastMessage = serviceUnavailableMessage(for: service)
            return
        }
        guard activeBookings.count < (remoteAppControl?.config.booking.maxActiveBookings ?? 10) else {
            toastMessage = "You already have the maximum number of active bookings allowed."
            return
        }
        selectedService = service
        isCommercialBooking = commercial
        bookingLocationTask?.cancel()
        bookingLocationTask = nil
        locationService.cancelCurrentRequest()
        draft = BookingDraft(
            problem: "",
            address: addressMode == .current ? "Detecting your current service location..." : "",
            tier: .normal,
            lat: profile.lat,
            lng: profile.lng,
            hasLocation: false
        )
        addressMode = .current
        houseFlat = ""
        building = ""
        floor = ""
        room = ""
        landmark = ""
        city = matchingArea(lat: profile.lat, lng: profile.lng)?.name ?? ""
        state = ""
        pinCode = ""
        bookingRequestID = ""
        selectedCleaningType = CleaningPackage.all[0].name
        selectedLaundryServiceType = "Wash & Fold"
        selectedLaundryItems = [:]
        navigate(.booking)
    }


    func useCurrentLocation() {
        guard bookingLocationTask == nil else { return }
        addressMode = .current
        draft.address = "Detecting your current service location..."
        draft.hasLocation = false
        toastMessage = "Detecting current location..."
        bookingLocationTask = Task { [weak self] in
            guard let self else { return }
            let result = await locationService.currentLocation()
            guard !Task.isCancelled else { return }
            switch result {
            case .detected(let point):
                let coordinate = CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
                let address = await locationService.address(for: coordinate)
                guard !Task.isCancelled, addressMode == .current else { return }
                draft.lat = point.latitude
                draft.lng = point.longitude
                draft.address = address
                draft.hasLocation = true
                profile.address = address
                profile.lat = point.latitude
                profile.lng = point.longitude
                toastMessage = "Current location detected. Add the required house or flat number."
            case .permissionDenied, .restricted, .unavailable, .failure:
                draft.address = "Current location not detected"
                draft.hasLocation = false
                toastMessage = result.userMessage
            }
            bookingLocationTask = nil
        }
    }

    func useManualAddress() {
        bookingLocationTask?.cancel()
        bookingLocationTask = nil
        locationService.cancelCurrentRequest()
        addressMode = .manual
        draft.address = ""
        draft.hasLocation = false
    }

    func continueToConfirm() {
        guard validateBookingFields() else { return }
        if selectedService.id == "laundry" && selectedLaundryItems.isEmpty {
            toastMessage = "Please select at least one laundry item."
            return
        }
        profile.phone = String(profile.phone.filter(\.isNumber).suffix(10))
        guard profile.phone.count == 10 else {
            toastMessage = "Enter a valid 10-digit contact mobile number for this booking."
            return
        }
        if houseFlat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            toastMessage = "Enter house or flat number. This is required so the service partner can find your exact entrance."
            return
        }
        if addressMode == .current {
            if !draft.hasLocation {
                useCurrentLocation()
                toastMessage = "Wait for current location detection, then confirm again."
                return
            }
        } else {
            if draft.address.trimmingCharacters(in: .whitespacesAndNewlines).count < 10 {
                toastMessage = "Enter the complete service address."
                return
            }
            if city.isEmpty || state.isEmpty || pinCode.count != 6 {
                toastMessage = "Enter city, state, and a valid 6-digit PIN code."
                return
            }
        }
        navigate(.confirm)
    }

    func updateLaundryItem(_ item: String, delta: Int) {
        let next = max(0, (selectedLaundryItems[item] ?? 0) + delta)
        if next == 0 {
            selectedLaundryItems.removeValue(forKey: item)
        } else {
            selectedLaundryItems[item] = next
        }
    }

    func selectAllLaundryItems() {
        selectedLaundryItems = Dictionary(uniqueKeysWithValues: laundryItems.map { ($0, 1) })
    }

    func bookingRequestDetails() -> String {
        let instructions = draft.problem.trimmingCharacters(in: .whitespacesAndNewlines)
        let tier = "Tier: \(draft.tier.rawValue)"
        if selectedService.id == "cleaning" {
            let detail = instructions.isEmpty
                ? selectedCleaningType
                : "\(selectedCleaningType) | Instructions: \(instructions)"
            return limitedBookingDetail("Type: \(detail) | \(tier)")
        }
        if selectedService.id == "laundry" {
            let items = laundryItems.compactMap { item -> String? in
                guard let quantity = selectedLaundryItems[item], quantity > 0 else { return nil }
                return "\(item) x\(quantity)"
            }.joined(separator: ", ")
            let base = "\(selectedLaundryServiceType) | Items: \(items)"
            let detail = instructions.isEmpty ? base : "\(base) | Instructions: \(instructions)"
            return limitedBookingDetail("Type: \(detail) | \(tier)")
        }
        let detail = instructions.isEmpty ? "Customer requested \(selectedService.name)" : instructions
        return limitedBookingDetail("Issue: \(detail) | \(tier)")
    }

    func confirmBooking() {
        guard !isBookingSubmitting else { return }
        guard !draft.isScheduled || draft.availableSlots.contains(draft.visitSlot) else {
            toastMessage = "Choose an available visit date and time."
            return
        }
        guard draft.requestedPartnerID.trimmingCharacters(in: .whitespacesAndNewlines).count <= 80 else {
            toastMessage = "Check the partner ID before continuing."
            return
        }
        guard isLoggedIn, !apiToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            previousScreens.removeAll()
            screen = .login
            toastMessage = "Sign in with your mobile number to confirm this booking."
            return
        }
        let address = bookingAddressPreview()
        guard address.count >= 10 else {
            toastMessage = "Add a complete service address before confirming."
            return
        }
        isBookingSubmitting = true
        let issue = bookingRequestDetails()
        var networkDraft = draft
        guard serviceIsBookable(selectedService) else {
            toastMessage = serviceUnavailableMessage(for: selectedService)
            isBookingSubmitting = false
            return
        }
        if let rule = serviceRules[Self.normalizedServiceKey(selectedService.id)], rule.isActiveNow, rule.status != .available {
            toastMessage = rule.message.isEmpty ? "This service is currently unavailable." : rule.message
            isBookingSubmitting = false
            return
        }
        guard validateBookingFields() else { isBookingSubmitting = false; return }
        networkDraft.formVersion = remoteAppControl?.config.forms?[selectedService.id]?.version
        networkDraft.formAnswers = bookingFields.reduce(into: [:]) { result, field in
            result[field.id] = draft.formAnswers[field.id] ?? field.defaultValue
        }
        networkDraft.problem = issue
        networkDraft.address = address
        let service = selectedService
        if service.id == "cleaning" {
            networkDraft.cleaningPrice = CleaningPackage.all.first { $0.name == selectedCleaningType }?.price
        }
        let manual = addressMode == .manual
        let customer = profile
        let requestID: String
        if bookingRequestID.isEmpty {
            let parts = BookingDraft.serviceCalendar.dateComponents([.year, .month, .day], from: Date())
            let day = String(format: "%04d%02d%02d", parts.year!, parts.month!, parts.day!)
            let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
            let suffix = String((0..<8).map { _ in alphabet.randomElement()! })
            requestID = "ASB-\(day)-\(suffix)"
        } else {
            requestID = bookingRequestID
        }
        bookingRequestID = requestID
        Task {
            defer { isBookingSubmitting = false }
            do {
                if manual {
                    guard let point = await locationService.coordinate(for: address) else {
                        toastMessage = "Could not locate this address. Check the PIN and city or use current location."
                        return
                    }
                    networkDraft.lat = point.latitude
                    networkDraft.lng = point.longitude
                }
                guard screen == .confirm, profile == customer, bookingRequestID == requestID else { return }
                let area = matchingArea(lat: networkDraft.lat, lng: networkDraft.lng)
                if remoteAppControl?.config.serviceAreas != nil && area == nil {
                    toastMessage = "Service is currently unavailable at this address."
                    return
                }
                let liveBooking = try await api.createBooking(
                    service: service,
                    draft: networkDraft,
                    profile: customer,
                    city: manual ? city : (area?.name ?? city),
                    fcmToken: notificationService.fcmToken,
                    requestID: requestID,
                    commercial: isCommercialBooking,
                    token: apiToken
                )
                guard profile.phone == customer.phone, bookingRequestID == requestID else { return }
                resetExploration()
                latestBooking = liveBooking
                upsertBooking(liveBooking)
                bookingChatMessages = [
                    ChatMessage(id: "system-chat", bookingId: liveBooking.id, bookingCode: liveBooking.bookingCode, senderRole: "system", senderName: "ApnaServo", message: "Chat will be available after a partner is assigned.", clientMessageId: "", deliveryStatus: "sent", createdAtMillis: Int64(Date().timeIntervalSince1970 * 1000))
                ]
                addNotification(title: "Booking confirmed", body: "\(liveBooking.displayId) is now live for nearby partners.", type: "booking", bookingId: liveBooking.id)
                bookingRequestID = ""
                navigate(.bookingConfirmed)
                startBookingPolling()
                Task { await refreshBookings() }
            } catch {
                toastMessage = error.localizedDescription
            }
        }
    }

    private func limitedBookingDetail(_ value: String) -> String {
        String(value.prefix(500))
    }

    func openTrack(_ booking: Booking? = nil) {
        if let booking {
            latestBooking = booking
        }
        startBookingPolling()
        navigate(.track)
    }

    func approveAmount() {
        guard let booking = latestBooking, !bookingActionInFlight else { return }
        guard booking.status == "amount_pending", booking.amount > 0 else {
            toastMessage = "Partner final amount is not ready yet."
            return
        }
        if booking.quoteExpiresAtMillis > 0,
           booking.quoteExpiresAtMillis <= Int64(Date().timeIntervalSince1970 * 1000) {
            toastMessage = "This quote expired. Ask the partner for a fresh amount."
            return
        }
        guard ["pending", "pending_customer"].contains(booking.quoteStatus) else {
            if booking.quoteStatus == "payment_submitted" {
                toastMessage = "Payment is already waiting for partner verification."
            } else {
                toastMessage = "This payment request is not active."
            }
            return
        }
        bookingActionInFlight = true
        Task {
            do {
                let live = try await api.submitDirectPayment(bookingId: booking.id, token: apiToken)
                latestBooking = live
                upsertBooking(live)
                toastMessage = "Payment submitted. Waiting for partner verification."
            } catch {
                toastMessage = "Payment update could not be sent. Please try again."
            }
            bookingActionInFlight = false
        }
    }

    func sendCounterOffer(amount: Int, message: String) {
        guard let booking = latestBooking, !bookingActionInFlight else { return }
        guard booking.status == "amount_pending", amount > 0 else {
            toastMessage = "Enter a valid counter amount."
            return
        }
        bookingActionInFlight = true
        Task {
            do {
                let live = try await api.counterOfferQuote(booking.id, amount: amount, message: message, token: apiToken)
                latestBooking = live
                upsertBooking(live)
                toastMessage = "Counter offer sent to \(booking.partnerName)."
            } catch {
                toastMessage = "Counter offer could not be sent. Please retry."
            }
            bookingActionInFlight = false
        }
    }

    func cancelLatestBooking() {
        guard let booking = latestBooking, booking.canCustomerCancel, !bookingActionInFlight else {
            toastMessage = "This booking can no longer be cancelled from the app."
            return
        }
        bookingActionInFlight = true
        Task {
            do {
                let live = try await api.cancelBooking(booking.id, token: apiToken)
                latestBooking = live
                upsertBooking(live)
                stopBookingPolling()
                navigate(.bookings, remember: false)
                toastMessage = "Booking cancelled successfully."
            } catch {
                toastMessage = error.localizedDescription
            }
            bookingActionInFlight = false
        }
    }

    func callPartner(_ booking: Booking) {
        let digits = booking.partnerPhone.filter(\.isNumber)
        guard !digits.isEmpty, let url = URL(string: "tel://\(digits)") else {
            toastMessage = "Partner phone number is not available yet."
            return
        }
        Task {
            await api.createCallLog(bookingId: booking.id, action: "start", token: apiToken)
        }
        UIApplication.shared.open(url)
    }

    func submitServiceRating(_ rating: Int, comment: String = "") {
        guard let booking = latestBooking, booking.status == "completed", (1...5).contains(rating), !bookingActionInFlight else { return }
        bookingActionInFlight = true
        Task {
            do {
                try await api.submitReview(bookingId: booking.id, rating: rating, comment: comment, token: apiToken)
                submittedRatings[booking.id] = rating
                persistSubmittedRatings()
                toastMessage = "Thank you. Your rating was submitted."
            } catch {
                toastMessage = "Rating could not be submitted. Please retry."
            }
            bookingActionInFlight = false
        }
    }

    func requestCancellation(_ booking: Booking) {
        guard ["pending", "sent_to_partner", "accepted", "on_the_way", "arrived"].contains(booking.status) else {
            toastMessage = "Booking cannot be cancelled after work starts."
            return
        }
        latestBooking = booking
        cancelReason = ""
        showCancelSheet = true
    }

    func requestCounterOffer(_ booking: Booking) {
        guard booking.status == "amount_pending", booking.quoteStatus == "pending" else {
            toastMessage = "A counter offer is not available for this booking."
            return
        }
        latestBooking = booking
        counterOfferAmount = booking.amount > 0 ? String(max(1, booking.amount - 100)) : ""
        counterOfferMessage = ""
        showCounterOfferSheet = true
    }

    func submitCounterOffer() {
        guard let booking = latestBooking,
              let amount = Int(counterOfferAmount),
              amount > 0 else {
            toastMessage = "Enter a valid offer amount."
            return
        }
        showCounterOfferSheet = false
        Task {
            do {
                let updated = try await api.counterOfferQuote(
                    booking.id,
                    amount: amount,
                    message: counterOfferMessage.trimmingCharacters(in: .whitespacesAndNewlines),
                    token: apiToken
                )
                latestBooking = updated
                upsertBooking(updated)
                toastMessage = "Counter offer sent to the partner."
                await refreshBookings()
            } catch {
                toastMessage = error.localizedDescription
            }
        }
    }

    func requestReview(_ booking: Booking) {
        guard booking.status == "completed" else {
            toastMessage = "Only completed bookings can be reviewed."
            return
        }
        guard !reviewedBookingIDs.contains(booking.id) else {
            toastMessage = "This booking is already reviewed."
            return
        }
        latestBooking = booking
        reviewRating = 5
        reviewComment = ""
        showReviewSheet = true
    }

    func submitReview() {
        guard let booking = latestBooking else { return }
        let rating = min(max(reviewRating, 1), 5)
        showReviewSheet = false
        Task {
            do {
                try await api.submitReview(
                    bookingId: booking.id,
                    rating: rating,
                    comment: reviewComment.trimmingCharacters(in: .whitespacesAndNewlines),
                    token: apiToken
                )
                reviewedBookingIDs.insert(booking.id)
                toastMessage = "Thank you for your review."
            } catch {
                toastMessage = error.localizedDescription
            }
        }
    }

    func openBookingChat(_ booking: Booking? = nil) {
        if let booking {
            latestBooking = booking
        }
        guard latestBooking != nil else { return }
        navigate(.bookingChat)
        Task { await loadBookingChat() }
    }

    func sendBookingChat(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let booking = latestBooking, !clean.isEmpty else { return }
        let local = ChatMessage.local(text: clean, booking: booking)
        bookingChatMessages.append(local)
        Task {
            await dispatchBookingChat(local, booking: booking)
        }
    }

    private func trackScreenView(_ target: UserScreen) {
        guard isLoggedIn, ![.splash, .login, .otp].contains(target) else { return }
        Task {
            await api.trackUserActivity(
                event: "screen_view",
                screen: target.rawValue,
                token: apiToken
            )
        }
    }

    func retryBookingChat(_ message: ChatMessage) {
        guard message.deliveryStatus.lowercased() == "failed", let booking = latestBooking else { return }
        if let index = bookingChatMessages.firstIndex(where: { $0.id == message.id }) {
            bookingChatMessages[index].deliveryStatus = "sending"
        }
        Task { await dispatchBookingChat(message, booking: booking) }
    }

    private func dispatchBookingChat(_ local: ChatMessage, booking: Booking) async {
        do {
            let sent = try await api.sendBookingChatMessage(
                bookingId: booking.id,
                message: local.message,
                clientMessageId: local.clientMessageId,
                token: apiToken
            )
            if let index = bookingChatMessages.firstIndex(where: {
                $0.id == local.id || (!local.clientMessageId.isEmpty && $0.clientMessageId == local.clientMessageId)
            }) {
                bookingChatMessages[index] = sent
            }
            await api.monitorBookingChat(bookingId: booking.id, message: local.message, clientMessageId: sent.clientMessageId, token: apiToken)
        } catch {
            if let index = bookingChatMessages.firstIndex(where: {
                $0.id == local.id || (!local.clientMessageId.isEmpty && $0.clientMessageId == local.clientMessageId)
            }) {
                bookingChatMessages[index].deliveryStatus = "failed"
            }
            toastMessage = "Couldn't send message. Tap the failed message to retry."
        }
    }

    func loadBookingChat() async {
        guard let booking = latestBooking, !isLoadingBookingChat else { return }
        isLoadingBookingChat = true
        defer { isLoadingBookingChat = false }
        do {
            bookingChatMessages = try await api.fetchBookingChatMessages(bookingId: booking.id, token: apiToken)
            await api.markBookingChatSeen(bookingId: booking.id, token: apiToken)
        } catch {
            toastMessage = "Chat could not be refreshed."
        }
    }

    func sendSupportMessage(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, isLoggedIn else {
            toastMessage = "Please sign in to contact support."
            return
        }
        let existingTicketId = defaults.string(forKey: supportTicketKey) ?? ""
        guard !isSupportMessageSending else {
            toastMessage = "ApnaServo Support is replying. Please wait a moment."
            return
        }
        let clientMessageId = UUID().uuidString
        let ticketId: String
        if !existingTicketId.isEmpty {
            ticketId = existingTicketId
        } else {
            ticketId = ""
        }
        isSupportMessageSending = true
        isSupportBotTyping = true
        let typingStartedAt = Date()
        supportMessages.append(ChatMessage(id: clientMessageId, bookingId: "support", bookingCode: "", senderRole: "user", senderName: "You", message: clean, clientMessageId: clientMessageId, deliveryStatus: "sending", createdAtMillis: Int64(Date().timeIntervalSince1970 * 1000)))
        Task {
            do {
                let ticket = try await api.sendSupportTicketMessage(
                    ticketId: ticketId,
                    clientMessageId: clientMessageId,
                    message: clean,
                    booking: latestBooking,
                    token: apiToken
                )
                defaults.set(ticket.ticketId, forKey: supportTicketKey)
                supportTicketId = ticket.ticketId
                supportTicketStatus = ticket.status
                if let index = supportMessages.firstIndex(where: { $0.id == clientMessageId }) {
                    supportMessages[index].deliveryStatus = "sent"
                }
                if !(ticket.botReply ?? "").isEmpty {
                    let targetDelay = max(3_000, min(ticket.typingDelayMs ?? 3_500, 4_000))
                    let elapsed = Int(Date().timeIntervalSince(typingStartedAt) * 1_000)
                    let remainingDelay = max(0, targetDelay - elapsed)
                    if remainingDelay > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(remainingDelay) * 1_000_000)
                    }
                }
                isSupportBotTyping = false
                await loadSupportChat(showError: false)
            } catch {
                if let index = supportMessages.firstIndex(where: { $0.id == clientMessageId }) {
                    supportMessages[index].deliveryStatus = "failed"
                }
                toastMessage = error.localizedDescription
            }
            isSupportBotTyping = false
            isSupportMessageSending = false
        }
    }

    func markNotificationRead(_ item: AppNotificationItem) {
        notifications = notifications.map { notification in
            var copy = notification
            if copy.id == item.id {
                copy.isRead = true
            }
            return copy
        }
        Task { await api.markNotificationRead(item.id, token: apiToken) }
    }

    func refreshNotifications() async {
        guard isLoggedIn, !isRefreshingNotifications else { return }
        isRefreshingNotifications = true
        defer { isRefreshingNotifications = false }
        do {
            let owner = profile
            let items = try await api.fetchNotifications(token: apiToken)
            guard isLoggedIn, profile.phone == owner.phone, profile.email == owner.email else { return }
            if notifications != items { notifications = items }
        } catch {
            // Keep visible notification state on a temporary network failure.
        }
    }

    func openNotification(_ item: AppNotificationItem) {
        markNotificationRead(item)
        let inferredAction: String
        if !item.actionType.isEmpty {
            inferredAction = item.actionType
        } else if item.type.lowercased().contains("chat") {
            inferredAction = "OPEN_BOOKING_CHAT"
        } else {
            inferredAction = "OPEN_BOOKING"
        }
        let deepLink = AppNotificationDeepLink(
            actionType: inferredAction,
            type: item.type,
            bookingId: item.bookingId,
            bookingCode: item.bookingCode,
            targetApp: "USER"
        )
        Task { await openNotificationDeepLink(deepLink) }
    }

    func openNotificationDeepLink(_ deepLink: AppNotificationDeepLink) async {
        guard deepLink.targetApp.isEmpty || deepLink.targetApp == "USER" else { return }
        guard isLoggedIn else {
            pendingNotificationDeepLink = deepLink
            return
        }

        if deepLink.actionType.uppercased() == "OPEN_SUPPORT"
            || deepLink.type.lowercased().contains("support")
            || deepLink.type.lowercased().contains("ticket") {
            navigate(.support, remember: false)
            await loadSupportChat(showError: false)
            return
        }
        if deepLink.actionType == "OPEN_HOME" {
            navigate(.home, remember: false)
            return
        }

        var booking = bookingMatching(deepLink)
        if booking == nil, !deepLink.bookingId.isEmpty {
            booking = try? await api.getBooking(deepLink.bookingId, token: apiToken)
            if let booking { upsertBooking(booking) }
        }
        if booking == nil {
            await refreshBookings()
            booking = bookingMatching(deepLink)
        }

        guard let booking else {
            navigate(.bookings, remember: false)
            toastMessage = "Booking update received. Open the matching booking from My Bookings."
            return
        }

        latestBooking = booking
        if deepLink.isChat {
            navigate(.bookingChat, remember: false)
            await loadBookingChat()
        } else {
            openTrack(booking)
        }
    }

    private func openPendingNotificationDeepLinkIfNeeded() async {
        guard let deepLink = pendingNotificationDeepLink else { return }
        pendingNotificationDeepLink = nil
        await openNotificationDeepLink(deepLink)
    }

    private func bookingMatching(_ deepLink: AppNotificationDeepLink) -> Booking? {
        bookings.first { booking in
            (!deepLink.bookingId.isEmpty && booking.id == deepLink.bookingId)
                || (!deepLink.bookingCode.isEmpty && booking.bookingCode == deepLink.bookingCode)
        }
    }

    func markAllNotificationsRead() {
        notifications = notifications.map { notification in
            var copy = notification
            copy.isRead = true
            return copy
        }
        Task {
            await api.markAllNotificationsRead(token: apiToken)
        }
    }

    func openCommercialService(_ title: String, serviceId: String) {
        selectedCommercialServiceTitle = title
        selectedCommercialServiceId = serviceId
        guard commercialControlAllowsBooking() else { return }
        openServiceUsingCurrentControl(ServiceCatalog.service(id: serviceId), commercial: true)
        Task { await refreshAppControl() }
    }

    func openCommercialServices() {
        guard commercialControlAllowsBooking() else { return }
        navigate(.commercial)
        Task { await refreshAppControl() }
    }

    private func commercialControlAllowsBooking() -> Bool {
        if appControlMode == .maintenance {
            selectedServiceStatusMessage = "ApnaServo is currently under maintenance. Please try again after some time."
            navigate(.servicePreparing)
            return false
        }
        if appControlMode == .highDemand {
            selectedServiceStatusMessage = "We are currently receiving a high number of commercial requests. Please try again after some time."
            navigate(.serviceHighDemand)
            return false
        }
        // `commercial` is the canonical key. Keep the legacy feature-style key
        // readable so already-published configurations continue to work.
        let rule = serviceRules["commercial"]
            ?? serviceRules["commercial_services"]
            ?? RemoteServiceRule()
        guard rule.isActiveNow else { return true }
        selectedServiceStatusMessage = rule.message.trimmingCharacters(in: .whitespacesAndNewlines)
        switch rule.status {
        case .available:
            return true
        case .highDemand:
            navigate(.serviceHighDemand)
        case .preparing, .temporarilyUnavailable, .disabled:
            navigate(.servicePreparing)
        }
        return false
    }

    private static func normalizedServiceKey(_ value: String) -> String {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        switch key {
        case "plumber": return "plumbing"
        case "pest_control": return "pest"
        case "roadside_assistance": return "roadside"
        case "interior_design": return "interior"
        default: return key
        }
    }

    func loadSupportChat(showError: Bool = true) async {
        guard isLoggedIn, !isSupportBotTyping else { return }
        do {
            let savedTicketId = defaults.string(forKey: supportTicketKey) ?? ""
            let ticket: SupportTicketEnvelope?
            if savedTicketId.isEmpty {
                ticket = try await api.fetchLatestSupportTicket(token: apiToken)
            } else {
                ticket = try await api.fetchSupportTicket(ticketId: savedTicketId, token: apiToken)
            }
            guard let ticket else { return }
            defaults.set(ticket.ticketId, forKey: supportTicketKey)
            supportTicketId = ticket.ticketId
            supportTicketStatus = ticket.status
            supportAssignedAgent = ticket.assignedTo ?? ""
            supportBookingCode = ticket.bookingCode ?? ""
            let pending = supportMessages.filter { $0.senderRole == "user" && ["sending", "failed"].contains($0.deliveryStatus) }
            var merged = ticket.messages
            for local in pending where !merged.contains(where: {
                (!$0.clientMessageId.isEmpty && $0.clientMessageId == local.clientMessageId) || $0.id == local.id
            }) {
                merged.append(local)
            }
            let generatedMessageId = "support-ticket-generated-\(ticket.ticketId)"
            if !merged.contains(where: { $0.id == generatedMessageId }) {
                let firstCustomerMessageTime = merged
                    .filter { $0.senderRole == "user" }
                    .map(\.createdAtMillis)
                    .min() ?? Int64(Date().timeIntervalSince1970 * 1000)
                merged.append(
                    ChatMessage(
                        id: generatedMessageId,
                        bookingId: "support",
                        bookingCode: ticket.bookingCode ?? "",
                        senderRole: "support",
                        senderName: "ApnaServo Support",
                        message: "Your support ticket \(ticket.ticketId) has been generated. Our team will review your complaint and assist you shortly.",
                        clientMessageId: generatedMessageId,
                        deliveryStatus: "sent",
                        createdAtMillis: firstCustomerMessageTime + 1
                    )
                )
            }
            merged.sort { $0.createdAtMillis < $1.createdAtMillis }
            supportMessages = merged.isEmpty ? supportMessages : merged
        } catch {
            if showError { toastMessage = "Support chat could not be refreshed." }
        }
    }

    func retrySupportMessage(_ message: ChatMessage) {
        guard message.senderRole == "user", message.deliveryStatus == "failed" else { return }
        let ticketId = defaults.string(forKey: supportTicketKey) ?? ""
        guard !ticketId.isEmpty, !isSupportMessageSending else { return }
        isSupportMessageSending = true
        isSupportBotTyping = true
        let typingStartedAt = Date()
        if let index = supportMessages.firstIndex(where: { $0.id == message.id }) {
            supportMessages[index].deliveryStatus = "sending"
        }
        Task {
            do {
                let ticket = try await api.sendSupportTicketMessage(
                    ticketId: ticketId,
                    clientMessageId: message.clientMessageId,
                    message: message.message,
                    booking: latestBooking,
                    token: apiToken
                )
                defaults.set(ticket.ticketId, forKey: supportTicketKey)
                supportTicketId = ticket.ticketId
                supportTicketStatus = ticket.status
                if !(ticket.botReply ?? "").isEmpty {
                    let targetDelay = max(3_000, min(ticket.typingDelayMs ?? 3_500, 4_000))
                    let elapsed = Int(Date().timeIntervalSince(typingStartedAt) * 1_000)
                    let remainingDelay = max(0, targetDelay - elapsed)
                    if remainingDelay > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(remainingDelay) * 1_000_000)
                    }
                }
                isSupportBotTyping = false
                await loadSupportChat(showError: false)
            } catch {
                if let index = supportMessages.firstIndex(where: { $0.id == message.id }) {
                    supportMessages[index].deliveryStatus = "failed"
                }
                toastMessage = "Couldn't send message. Tap to retry."
            }
            isSupportBotTyping = false
            isSupportMessageSending = false
        }
    }

    func logout() {
        resetExploration()
        bookingRequestID = ""
        stopBookingPolling()
        bookingLocationTask?.cancel()
        bookingLocationTask = nil
        startupLocationTask?.cancel()
        startupLocationTask = nil
        locationService.cancelCurrentRequest()
        profile = UserProfile()
        startupLocationPhase = .idle
        startupManualAddress = ""
        isStartupManualEntry = false
        latestBooking = nil
        bookings = []
        notifications = []
        bookingChatMessages = []
        supportMessages = [
            ChatMessage(id: "support-welcome", bookingId: "support", bookingCode: "", senderRole: "support", senderName: "ApnaServo Support", message: "Namaste! How can I help you today?", clientMessageId: "", deliveryStatus: "sent", createdAtMillis: Int64(Date().timeIntervalSince1970 * 1000))
        ]
        supportTicketId = ""
        supportTicketStatus = ""
        supportAssignedAgent = ""
        supportBookingCode = ""
        isSupportMessageSending = false
        isSupportBotTyping = false
        submittedRatings = [:]
        defaults.removeObject(forKey: submittedRatingsKey)
        defaults.removeObject(forKey: supportTicketKey)
        appleDeletionAuthorizationRevoked = false
        previousScreens = []
        authToken = ""
        secureStore.set("", for: tokenKey)
#if canImport(FirebaseAuth)
        try? Auth.auth().signOut()
#endif
        screen = .login
    }

    func configureAppServices() {
        Task {
            bookingAlertsEnabled = await notificationService.registerIfAuthorized()
            guard bookingAlertsEnabled else { return }
            let fcmToken = await notificationService.refreshFCMToken()
            if isLoggedIn, !fcmToken.isEmpty {
                try? await api.saveFCMToken(fcmToken, token: apiToken)
            }
        }
    }

    func enableBookingNotifications() async {
        let granted = await notificationService.requestPermission()
        bookingAlertsEnabled = granted
        guard granted else {
            toastMessage = "Notifications are off. You can enable them in iPhone Settings."
            return
        }
        let token = await notificationService.refreshFCMToken()
        if isLoggedIn, !token.isEmpty {
            do {
                try await api.saveFCMToken(token, token: apiToken)
                toastMessage = "Booking notifications enabled."
            } catch {
                toastMessage = error.localizedDescription
            }
        } else {
            toastMessage = "Booking notifications enabled."
        }
    }

    func refreshBookings() async {
        guard isLoggedIn, !isRefreshingBookings else { return }
        isRefreshingBookings = true
        defer { isRefreshingBookings = false }
        do {
            let token = apiToken
            let liveBookings = try await api.fetchUserBookings(token: token)
            guard token == apiToken, !Task.isCancelled else { return }
            let previousStatuses = Dictionary(bookings.map { ($0.id, $0.status) }, uniquingKeysWith: { first, _ in first })
            // Keep a just-created local booking while a read replica catches up.
            var ids = Set<String>()
            var codes = Set<String>()
            let merged = (liveBookings + bookings).filter { booking in
                guard !ids.contains(booking.id), booking.bookingCode.isEmpty || !codes.contains(booking.bookingCode) else { return false }
                ids.insert(booking.id)
                codes.insert(booking.bookingCode)
                return true
            }.sorted { $0.createdAtMillis > $1.createdAtMillis }
            if bookings != merged { bookings = merged }
            for booking in liveBookings {
                if let previous = previousStatuses[booking.id], previous != booking.status {
                    recordBookingStatusNotification(booking, previousStatus: previous)
                }
            }
            if let current = latestBooking,
               let updated = liveBookings.first(where: { $0.id == current.id || (!current.bookingCode.isEmpty && $0.bookingCode == current.bookingCode) }) {
                if current != updated { latestBooking = updated }
            } else if latestBooking == nil {
                latestBooking = liveBookings.first { !["completed", "cancelled", "rejected"].contains($0.status) }
            }
        } catch {
            // Keep local cached bookings if the network is temporarily unavailable.
        }
    }

    func refreshLatestBooking() async {
        guard let booking = latestBooking, !isRefreshingLatestBooking else { return }
        isRefreshingLatestBooking = true
        defer { isRefreshingLatestBooking = false }
        do {
            let previousStatus = booking.status
            let live = try await api.getBooking(booking.id, token: apiToken)
            guard !Task.isCancelled, latestBooking?.id == booking.id else { return }
            if live != latestBooking { latestBooking = live }
            upsertBooking(live)
            if previousStatus != live.status {
                recordBookingStatusNotification(live, previousStatus: previousStatus)
                await refreshNotifications()
            }
        } catch {
            await refreshBookings()
        }
    }

    func startBookingPolling() {
        guard activeScene, bookingPollingTask == nil, latestBooking != nil else { return }
        bookingPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshLatestBooking()
                guard let status = self?.latestBooking?.status,
                      !["completed", "cancelled", "rejected"].contains(status) else {
                    break
                }
                try? await Task.sleep(nanoseconds: AppConfig.bookingStatusRefreshSeconds)
            }
            if !Task.isCancelled { self?.bookingPollingTask = nil }
        }
    }

    func stopBookingPolling() {
        bookingPollingTask?.cancel()
        bookingPollingTask = nil
    }

    func bookingAddressPreview() -> String {
        if addressMode == .current {
            let parts = [houseFlat, building, floor, room, landmark, draft.address]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !$0.lowercased().contains("detecting") }
            return parts.isEmpty ? "Location will be detected before booking" : parts.joined(separator: ", ")
        }
        let parts = [houseFlat, building, floor, room, landmark, draft.address, city, state, pinCode]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.joined(separator: ", ")
    }

    private func upsertBooking(_ booking: Booking) {
        if let index = bookings.firstIndex(where: { $0.id == booking.id }) {
            if bookings[index] != booking { bookings[index] = booking }
        } else {
            bookings.insert(booking, at: 0)
        }
    }

    private func persistSubmittedRatings() {
        if let data = try? JSONEncoder().encode(submittedRatings) {
            defaults.set(data, forKey: submittedRatingsKey)
        }
    }

    private var apiToken: String {
        let saved = secureStore.string(for: tokenKey)
        return saved.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    private func syncUserProfile(showError: Bool = false) async -> Bool {
        do {
            try await api.upsertUserProfile(profile, city: profileAreaName, fcmToken: notificationService.fcmToken, token: apiToken)
            return true
        } catch {
            if showError {
                toastMessage = "Location could not be saved. Please check your connection and retry."
            }
            return false
        }
    }

    private func addNotification(title: String, body: String, type: String, bookingId: String) {
        notifications.insert(
            AppNotificationItem(
                id: UUID().uuidString,
                title: title,
                body: body,
                type: type,
                bookingId: bookingId,
                isRead: false,
                createdAtMillis: Int64(Date().timeIntervalSince1970 * 1000)
            ),
            at: 0
        )
    }

    private func recordBookingStatusNotification(_ booking: Booking, previousStatus: String) {
        guard previousStatus.lowercased() != booking.status.lowercased() else { return }
        let copy: (String, String)?
        switch booking.status.lowercased() {
        case "accepted": copy = ("Partner assigned", "A service partner accepted \(booking.displayId).")
        case "on_the_way": copy = ("Partner on the way", "Your partner is travelling to your service location.")
        case "arrived": copy = ("Partner arrived", "Your service partner has arrived at your location.")
        case "started": copy = ("Service started", "Work has started for \(booking.displayId).")
        case "amount_pending": copy = ("Price approval required", "Your partner submitted the final service amount.")
        case "completed": copy = ("Booking completed", "Service for \(booking.displayId) is complete.")
        case "cancelled": copy = ("Booking cancelled", "\(booking.displayId) was cancelled.")
        default: copy = nil
        }
        guard let copy else { return }
        let alreadyPresent = notifications.contains {
            $0.bookingId == booking.id && $0.title == copy.0 && $0.body == copy.1
        }
        if !alreadyPresent {
            addNotification(title: copy.0, body: copy.1, type: "booking:status_update", bookingId: booking.id)
        }
        notificationService.presentBookingStatus(
            title: copy.0,
            body: copy.1,
            bookingId: booking.id,
            status: booking.status
        )
    }

    private func supportReply(for text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("payment") || lower.contains("amount") {
            return "Payment and final quote help is available from the track screen after expert inspection."
        }
        if lower.contains("booking") || lower.contains("partner") {
            return "Open My Bookings to track partner assignment, live status, and service details."
        }
        if lower.contains("address") || lower.contains("location") {
            return "You can update address before confirming the booking. Support can help after confirmation."
        }
        return "Request recorded. Our support team will follow up from your booking details."
    }
}

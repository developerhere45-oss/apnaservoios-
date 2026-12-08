import SwiftUI
import AuthenticationServices
import UIKit
import Network

struct RootView: View {
    @EnvironmentObject private var store: UserAppStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var networkMonitor = UserNetworkMonitor()
    @State private var isShowingLaunchLoading = true

    var body: some View {
        ZStack {
            AppTheme.bg.ignoresSafeArea()
            UserAppView()
            if isShowingLaunchLoading {
                IOSLaunchLoadingOverlay()
                    .transition(.opacity)
                    .zIndex(50)
            }
            if networkMonitor.isOffline {
                OfflineReconnectScreen {
                    Task { await networkMonitor.retry() }
                }
                .transition(.opacity)
                .zIndex(100)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: networkMonitor.isOffline)
        .tint(store.remotePrimaryColor)
        .task {
            store.sceneActivityChanged(scenePhase == .active)
            store.configureAppServices()
            // Marketing/configuration is non-critical. Never hold the launch
            // screen while waiting for it; the bundled UI is a safe fallback.
            Task { await store.refreshRemoteAppControl() }
            Task { await store.refreshAppControl() }
            let restored: Bool
            if store.screen == .splash {
                restored = await store.restoreAuthenticatedSession()
            } else {
                restored = false
            }

            if !restored && store.screen == .splash {
                store.finishSplash()
            }
            withAnimation(.easeOut(duration: 0.32)) {
                isShowingLaunchLoading = false
            }
        }
        .alert("ApnaServo", isPresented: Binding(
            get: { !store.toastMessage.isEmpty },
            set: { if !$0 { store.toastMessage = "" } }
        )) {
            Button("OK", role: .cancel) { store.toastMessage = "" }
        } message: {
            Text(store.toastMessage)
        }
        .sheet(isPresented: $store.showLoginSheet) {
            LoginDetailsSheet()
                .presentationDetents([.height(330)])
        }
        .sheet(isPresented: $store.showSettingsSheet) {
            ProfileSettingsSheet()
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $store.showEditProfileSheet) {
            EditProfileSheet()
                .presentationDetents([.height(390)])
        }
        .sheet(isPresented: $store.showLegalSheet) {
            LegalInformationSheet()
                .presentationDetents([.large])
        }
        .onChange(of: scenePhase) { phase in
            store.sceneActivityChanged(phase == .active)
            guard phase == .active else {
                store.stopBookingPolling()
                return
            }
            Task {
                async let config: Void = store.refreshRemoteAppControl()
                async let bookings: Void = store.refreshBookings()
                async let notifications: Void = store.refreshNotifications()
                _ = await (config, bookings, notifications)
                if let booking = store.latestBooking,
                   !["completed", "cancelled", "rejected"].contains(booking.status) {
                    store.startBookingPolling()
                }
            }
        }
    }
}

private struct IOSLaunchLoadingOverlay: View {
    @State private var pulses = false
    @State private var floats = false

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            Circle()
                .fill(AppTheme.rose.opacity(0.05))
                .frame(width: 280, height: 280)
                .scaleEffect(pulses ? 1.08 : 0.9)
                .blur(radius: 1)

            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 142, height: 142)
                        .shadow(color: AppTheme.rose.opacity(pulses ? 0.28 : 0.16), radius: pulses ? 25 : 14, y: 10)
                    AndroidAssetImage(name: "as_loading_logo", contentMode: .fill)
                        .frame(width: 126, height: 126)
                        .clipShape(Circle())
                        .scaleEffect(pulses ? 1.02 : 0.96)
                }
                .offset(y: floats ? -7 : 7)

                AndroidAssetImage(name: "apna_servo_wordmark", contentMode: .fit)
                    .frame(width: 190, height: 54)
                    .accessibilityLabel("ApnaServo")

                VStack(spacing: 8) {
                    ProgressView()
                        .tint(AppTheme.rose)
                        .controlSize(.regular)
                    Text("Preparing your home services")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppTheme.muted)
                }
                .padding(.top, 4)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("ApnaServo is loading")
        .onAppear {
            withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                pulses = true
            }
            withAnimation(.easeInOut(duration: 1.35).repeatForever(autoreverses: true)) {
                floats = true
            }
        }
    }
}

struct LoginDetailsSheet: View {
    @EnvironmentObject private var store: UserAppStore
    @State private var name = ""
    @State private var value = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Continue with \(store.loginMode)")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(AppTheme.ink)
            Text("Enter your details to continue securely.")
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.muted)

            TextField("Full name", text: $name)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .frame(height: 50)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(AppTheme.line, lineWidth: 1))

            TextField(store.loginMode == "Email" ? "Email address" : "Mobile number", text: $value)
                .keyboardType(store.loginMode == "Email" ? .emailAddress : .phonePad)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .frame(height: 50)
                .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(AppTheme.line, lineWidth: 1))

            Button("Continue") {
                store.completeLogin(name: name, value: value)
            }
            .roseCTA()
            .disabled(store.isAuthenticating)
            .overlay {
                if store.isAuthenticating {
                    ProgressView().tint(.white)
                }
            }
        }
        .padding(20)
        .background(AppTheme.bg)
    }
}

struct ProfileSettingsSheet: View {
    @EnvironmentObject private var store: UserAppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings")
                .font(.system(size: 22, weight: .bold))
            Button {
                Task { await store.enableBookingNotifications() }
            } label: {
                Label("Enable Booking Notifications", systemImage: "bell.badge")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Text("Receive booking confirmations, partner updates and messages. You can manage these alerts in iPhone Settings.")
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.muted)
            Divider()
            if store.profile.phone.count == 10 {
                Toggle("AI help calls", isOn: Binding(get: { store.assistanceEnabled }, set: store.setAssistanceEnabled))
                Text("Allow our AI assistant to call your verified number if you explore services without booking.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            }
            Button("Close") { store.showSettingsSheet = false }
                .outlineCTA()
            Spacer()
        }
        .padding(20)
        .background(AppTheme.bg)
    }
}

struct EditProfileSheet: View {
    @EnvironmentObject private var store: UserAppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Update Email")
                .font(.system(size: 22, weight: .bold))
            Text("Your verified name and mobile number cannot be changed from the app.")
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.muted)
            lockedProfileField(title: "Name", value: store.profile.name, icon: "person.fill")
            lockedProfileField(title: "Mobile number", value: store.profile.phone, icon: "phone.fill")
            TextField("Email", text: $store.profile.email)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .textFieldStyle(.roundedBorder)
            Button("Save Email") { Task { await store.saveProfileChanges() } }
                .roseCTA()
            Spacer()
        }
        .padding(20)
        .background(AppTheme.bg)
    }

    private func lockedProfileField(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(AppTheme.muted)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.muted)
                Text(value.isEmpty ? "Not available" : value)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.ink)
            }
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.muted)
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(AppTheme.line, lineWidth: 1))
    }
}

@MainActor
private final class UserNetworkMonitor: ObservableObject {
    @Published private(set) var isOffline = false
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.apnaservo.user.network-monitor")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.isOffline = path.status != .satisfied
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }

    func retry() async {
        guard monitor.currentPath.status == .satisfied else {
            isOffline = true
            return
        }
        do {
            var request = URLRequest(url: URL(string: "https://apnaservobk-1.onrender.com/health")!)
            request.timeoutInterval = 10
            let (_, response) = try await URLSession.shared.data(for: request)
            isOffline = (response as? HTTPURLResponse)?.statusCode != 200
        } catch {
            isOffline = true
        }
    }
}

private struct OfflineReconnectScreen: View {
    let retry: () -> Void

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(AppTheme.rose)
                    .frame(width: 96, height: 96)
                    .background(AppTheme.rose.opacity(0.1), in: Circle())
                Text("No internet connection")
                    .font(.system(size: 24, weight: .black))
                    .foregroundStyle(AppTheme.ink)
                Text("Please check your mobile data or Wi-Fi and reconnect to continue using ApnaServo.")
                    .font(.system(size: 14))
                    .foregroundStyle(AppTheme.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 34)
                Button("Reconnect", action: retry)
                    .roseCTA()
                    .padding(.horizontal, 34)
                    .padding(.top, 4)
            }
        }
        .accessibilityIdentifier("offlineReconnectScreen")
    }
}

struct LegalInformationSheet: View {
    @EnvironmentObject private var store: UserAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var showDeletionConfirmation = false
    @State private var deletionReason = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Legal & Account")
                        .font(.system(size: 24, weight: .bold))
                    Spacer()
                    Button("Done") { dismiss() }
                }

                legalSection(
                    title: "Privacy Policy",
                    detail: "Explains the account, booking, location, support and notification data ApnaServo processes and how you can delete your account."
                )
                Link("Open Privacy Policy", destination: AppConfig.privacyPolicyURL)
                    .outlineCTA()

                legalSection(
                    title: "Terms & Conditions",
                    detail: "Covers bookings, service quotes, cancellations, customer conduct, support and account responsibilities."
                )
                Link("Open Terms & Conditions", destination: AppConfig.termsURL)
                    .outlineCTA()

                legalSection(
                    title: "Contact Support",
                    detail: "Use authenticated support chat for booking, account, cancellation, privacy or safety assistance."
                )
                Button("Open Help & Support") {
                    dismiss()
                    store.navigate(.support)
                }
                .outlineCTA()

                Divider()

                Label("Permanently Delete Account", systemImage: "trash.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.red)
                Text("This permanently deletes your ApnaServo account, authentication identity, profile, saved addresses, device tokens, support conversations and other personal data. Booking records retained for transaction integrity are de-identified. This action cannot be undone.")
                    .font(.system(size: 13))
                    .foregroundStyle(AppTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Reason (optional)", text: $deletionReason, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .foregroundStyle(AppTheme.ink)
                if store.requiresAppleDeletionAuthorization {
                    Text("For your security, confirm your Apple account before permanent deletion. This also revokes ApnaServo's Sign in with Apple authorization.")
                        .font(.system(size: 13))
                        .foregroundStyle(AppTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    SignInWithAppleButton(.continue) { request in
                        store.prepareAppleAccountDeletion(request)
                    } onCompletion: { result in
                        store.completeAppleAccountDeletionAuthorization(result)
                    }
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Button(role: .destructive) {
                    showDeletionConfirmation = true
                } label: {
                    HStack {
                        Spacer()
                        if store.isDeletingAccount { ProgressView() }
                        Text(store.isDeletingAccount ? "Deleting Account…" : "Delete Account Permanently")
                        Spacer()
                    }
                }
                .disabled(store.isDeletingAccount || store.requiresAppleDeletionAuthorization)
                .buttonStyle(.borderedProminent)
                .tint(.red)

                Divider()
                Text("About ApnaServo")
                    .font(.system(size: 17, weight: .bold))
                Text("ApnaServo helps customers book trusted home service experts for AC repair, electrician, plumbing, cleaning, pest control and more. You can book, track and get support from one single app.")
                    .font(.system(size: 13))
                    .foregroundStyle(AppTheme.muted)
                Text("App version \(appVersion)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.muted)
            }
            .padding(20)
        }
        .background(AppTheme.bg)
        .confirmationDialog(
            "Permanently delete your account?",
            isPresented: $showDeletionConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete Account", role: .destructive) {
                Task {
                    if await store.requestAccountDeletion(reason: deletionReason) {
                        dismiss()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your authentication identity, profile and personal data will be permanently deleted. Retained booking records will be de-identified. This cannot be undone.")
        }
    }

    private func legalSection(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(AppTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }
}

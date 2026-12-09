import AbleCredit
import SwiftUI
import UniformTypeIdentifiers

/// `MainActivity`: "Configure SDK". Restores the last session silently when one exists.
struct ConfigureSdkView: View {
    @State private var tenantId = ""
    @State private var apiKey = ""
    @State private var userId = ""
    @State private var baseUrl = ""
    @State private var configs = SdkPrefs.loadUserConfigurations()
    @State private var restoring = SdkPrefs.sdkInitialized
    @State private var loggingIn = false
    @State private var importing = false
    @State private var started = false

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                Spacer(minLength: 24)
                ScrollView(showsIndicators: false) { form }
                    .opacity(restoring ? 0 : 1)
                Spacer(minLength: 24)
                Text("ablecredit").font(.rubik(13)).kerning(1.04).foregroundColor(AC.muted)
                    .shadow(color: .white, radius: 1.2, x: 0, y: 1)
                    .padding(.bottom, 16)
            }
            if restoring {
                AC.white.ignoresSafeArea()
                Image("ic_ablecredit_wordmark").resizable().scaledToFit().frame(width: 147, height: 22)
            }
        }
        .background(AC.white.ignoresSafeArea())
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { importFile($0) }
        .onAppear {
            guard !started else { return }
            started = true
            if SdkPrefs.sdkInitialized { restore() } else { prefill() }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Configure SDK").font(.rubik(20)).foregroundColor(AC.green)
            Text("pick org preset and initialize the sdk").font(.rubik(13)).foregroundColor(AC.muted).padding(.top, 2)

            label("Environment", top: 24)
            BoxTextField(text: $tenantId, trailing: AnyView(environmentMenu), disabled: loggingIn).padding(.top, 4)
            label("SDK key", top: 16)
            BoxTextField(text: $apiKey, disabled: loggingIn).padding(.top, 4)
            label("User ID", top: 16)
            BoxTextField(text: $userId, disabled: loggingIn).padding(.top, 4)
            label("Base URL", top: 16)
            BoxTextField(text: $baseUrl, keyboard: .URL, disabled: loggingIn).padding(.top, 4)

            HStack(spacing: 12) {
                Button(action: login) {
                    ZStack {
                        Text(loggingIn ? "" : "Login").font(.rubik(15, .medium))
                        if loggingIn { Spinner(size: 20, color: AC.black) }
                    }
                }
                .buttonStyle(FlatButtonStyle(height: 40, fontSize: 15))
                .frame(height: 52)
                .disabled(loggingIn)
                Button(action: saveConfiguration) {
                    Image("ic_save").resizable().renderingMode(.template).foregroundColor(AC.black).frame(width: 20, height: 20)
                }
                .buttonStyle(FlatButtonStyle(height: 40, fullWidth: false))
                .frame(width: 52, height: 52)
                .disabled(loggingIn)
                .accessibilityLabel("Save configuration")
            }
            .padding(.top, 28)

            Text("or").font(.rubik(13)).foregroundColor(AC.muted).frame(maxWidth: .infinity).padding(.top, 18)

            Button("Import configuration file") { importing = true }
                .buttonStyle(FlatFilledButtonStyle(height: 52, fontSize: 15))
                .padding(.top, 18)
                .disabled(loggingIn)
        }
        .padding(.horizontal, 16).padding(.vertical, 24)
        .card(radius: 20, elevation: 4)
        .padding(.horizontal, 16).padding(.vertical, 24)
    }

    private func label(_ text: String, top: CGFloat) -> some View {
        Text(text).font(.rubik(13)).foregroundColor(AC.muted).padding(.top, top)
    }

    private var environmentMenu: some View {
        Menu {
            ForEach(Array(labelledConfigs.enumerated()), id: \.offset) { _, entry in
                Button(entry.label) { apply(entry.config) }
            }
        } label: {
            Image(systemName: "arrowtriangle.down.fill").font(.system(size: 9)).foregroundColor(AC.green).frame(width: 24, height: 24)
        }
    }

    /// Display names; a repeated name becomes "<name> (<tenantId>)".
    private var labelledConfigs: [(label: String, config: UserSdkConfiguration)] {
        var seen = Set<String>()
        return configs.map { config in
            let label = seen.contains(config.name) ? "\(config.name) (\(config.tenantId))" : config.name
            seen.insert(config.name)
            return (label, config)
        }
    }

    private func apply(_ config: UserSdkConfiguration) {
        tenantId = config.tenantId
        apiKey = config.apiKey
        userId = config.userId
        baseUrl = config.baseUrl
    }

    private func prefill() {
        tenantId = SdkPrefs.tenantId
        apiKey = SdkPrefs.apiKey
        userId = SdkPrefs.userId
        baseUrl = SdkPrefs.baseUrl
        #if DEBUG
        importLocalDevConfig()
        #endif
    }

    private func restore() {
        restoring = true
        let apiKey = SdkPrefs.apiKey.trimmingCharacters(in: .whitespaces)
        let tenantId = SdkPrefs.tenantId.trimmingCharacters(in: .whitespaces)
        let baseUrl = SdkPrefs.baseUrl.trimmingCharacters(in: .whitespaces)
        let userId = SdkPrefs.userId.trimmingCharacters(in: .whitespaces)
        guard !apiKey.isEmpty, !tenantId.isEmpty, !baseUrl.isEmpty, !userId.isEmpty else {
            SdkPrefs.markLoggedOut()
            restoring = false
            prefill()
            return
        }
        Task {
            do {
                if !AbleCreditCore.shared.isConfigured {
                    try await AbleCreditCore.shared.configure(sdkKey: apiKey, userId: userId, baseURL: baseUrl)
                }
                Router.shared.reset(ModeHomeView())
            } catch let error as AbleCreditError where error.code == AbleCreditErrorCode.sdkAlreadyInitialized {
                Router.shared.reset(ModeHomeView())
            } catch {
                SdkPrefs.markLoggedOut()
                Toast.show(error.readable, long: true)
                restoring = false
                prefill()
            }
        }
    }

    private func login() {
        let tenantId = tenantId.trimmingCharacters(in: .whitespaces)
        let apiKey = apiKey.trimmingCharacters(in: .whitespaces)
        let userId = userId.trimmingCharacters(in: .whitespaces)
        let baseUrl = baseUrl.trimmingCharacters(in: .whitespaces)
        guard !tenantId.isEmpty, !apiKey.isEmpty, !userId.isEmpty, !baseUrl.isEmpty else {
            Toast.show("Environment, SDK key, User ID, and Base URL are required", long: true)
            return
        }
        loggingIn = true
        Task {
            do {
                try await AbleCreditCore.shared.configure(sdkKey: apiKey, userId: userId, baseURL: baseUrl)
                SdkPrefs.saveSuccessfulConfiguration(apiKey: apiKey, tenantId: tenantId, userId: userId, baseUrl: baseUrl,
                                                     selectionId: "user:\(CaseItem.now())")
                loggingIn = false
                Toast.show("Welcome!")
                Router.shared.reset(ModeHomeView())
            } catch {
                loggingIn = false
                Toast.show(error.readable, long: true)
            }
        }
    }

    private func saveConfiguration() {
        let values = [tenantId, apiKey, userId, baseUrl].map { $0.trimmingCharacters(in: .whitespaces) }
        guard !values.contains(where: \.isEmpty) else {
            Toast.show("Fill Environment, SDK key, User ID, and Base URL before saving", long: true)
            return
        }
        SaveConfigurationDialog.show(defaultName: values[0]) { name in
            SdkPrefs.addUserConfiguration(name: name, apiKey: values[1], tenantId: values[0], baseUrl: values[3], userId: values[2])
            configs = SdkPrefs.loadUserConfigurations()
            Toast.show("Configuration saved")
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            Toast.show("Import failed: Cannot open file", long: true)
            return
        }
        switch SdkPrefs.parseImport(data) {
        case .failure(let error):
            Toast.show("Import failed: " + error.message, long: true)
        case .success(let imported):
            imported.forEach {
                SdkPrefs.addUserConfiguration(name: $0.name, apiKey: $0.apiKey, tenantId: $0.tenantId, baseUrl: $0.baseUrl, userId: $0.userId)
            }
            Toast.show("Imported \(imported.count) configuration(s)", long: true)
            configs = SdkPrefs.loadUserConfigurations()
            if let last = imported.last { apply(last) }
        }
    }

    #if DEBUG
    /// Debug builds: `sdk-config.local.json` (git-ignored, not in Release) adds its configurations once
    /// and fills the form with the first one.
    private func importLocalDevConfig() {
        guard let url = Bundle.main.url(forResource: "sdk-config.local", withExtension: "json"),
              let data = try? Data(contentsOf: url), case .success(let local) = SdkPrefs.parseImport(data) else { return }
        let known = Set(configs.map { "\($0.name)|\($0.tenantId)|\($0.userId)" })
        for config in local where !known.contains("\(config.name)|\(config.tenantId)|\(config.userId)") {
            SdkPrefs.addUserConfiguration(name: config.name, apiKey: config.apiKey, tenantId: config.tenantId, baseUrl: config.baseUrl, userId: config.userId)
        }
        configs = SdkPrefs.loadUserConfigurations()
        if apiKey.isEmpty, let first = local.first { apply(first) }
    }
    #endif
}

/// "Save configuration": a name field pre-filled with the environment.
private enum SaveConfigurationDialog {
    @MainActor
    static func show(defaultName: String, onSave: @escaping (String) -> Void) {
        var id = UUID()
        id = Overlays.shared.present(.dialog) {
            SaveView(name: defaultName, close: { Overlays.shared.dismiss(id) }) { name in
                onSave(name.isEmpty ? defaultName : name)
            }
        }
    }

    private struct SaveView: View {
        @State var name: String
        let close: () -> Void
        let onSave: (String) -> Void
        @FocusState private var focused: Bool

        var body: some View {
            MaterialDialog(title: "Save configuration") {
                VStack(spacing: 4) {
                    TextField("Configuration name", text: $name).font(.rubik(16)).focused($focused)
                    Rectangle().fill(focused ? AC.green : AC.outline).frame(height: focused ? 2 : 1)
                }
                .padding(.horizontal, 24).padding(.top, 8)
            } buttons: {
                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel", action: close).buttonStyle(TextButtonStyle())
                    Button("Save") {
                        close()
                        onSave(name.trimmingCharacters(in: .whitespaces))
                    }
                    .buttonStyle(TextButtonStyle())
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
            }
        }
    }
}

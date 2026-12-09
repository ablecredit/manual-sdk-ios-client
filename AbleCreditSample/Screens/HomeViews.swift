import AbleCredit
import SwiftUI

/// `ModeHomeActivity`: Core home, with Settings swapped in by the gear (no animation).
struct ModeHomeView: View {
    @State private var showingSettings = false

    var body: some View {
        ZStack {
            CoreHomeView { showingSettings = true }
                .opacity(showingSettings ? 0 : 1)
            if showingSettings {
                SettingsView { showingSettings = false }
            }
        }
    }
}

/// `CoreHomeFragment`: "Core only" scenario picker.
struct CoreHomeView: View {
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Core only").font(.rubik(18, .bold)).foregroundColor(AC.black)
                    Text("AbleCreditCore — no ablecredit-ui").font(.rubik(13)).foregroundColor(AC.muted)
                }
                Spacer()
                Button(action: openSettings) {
                    Image(systemName: "gearshape.fill").font(.system(size: 20)).foregroundColor(Color(hex: 0x5F5F5F))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(PressableStyle())
                .padding(.leading, 12)
                .accessibilityLabel("Settings")
            }
            .padding(.leading, 20).padding(.top, 16).padding(.trailing, 20).padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pick your flow").font(.rubik(20, .bold)).foregroundColor(AC.white)
                        Text("choose from one of the scenarios that fits your case").font(.rubik(13, .bold)).foregroundColor(AC.white)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                    .card(radius: 20, elevation: 16, fill: AC.green)

                    Text("Scenarios").font(.rubik(18, .bold)).foregroundColor(AC.black).padding(.top, 24)
                    VStack(spacing: 16) {
                        ForEach(Scenario.allCases) { scenario in
                            ScenarioCard(scenario: scenario) { open(scenario) }
                        }
                    }
                    .padding(.top, 12)
                }
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
            }
            FooterText()
        }
        .background(AC.white.ignoresSafeArea())
    }

    private func open(_ scenario: Scenario) {
        switch scenario {
        case .audioPhotos, .audioReport: Router.shared.push(ScenarioLaunchView(scenario: scenario))
        case .orchestratorFullFlow: Router.shared.push(FullCaseFlowScenarioView())
        case .orchestratorCreatePhotos: Router.shared.push(CreateCasePhotosScenarioView())
        case .orchestratorHostSteps: Router.shared.push(HostStepScenarioView())
        case .coreOnlyFullFlow: Router.shared.push(CoreOnlyCasesView())
        }
    }
}

/// `item_scenario_card`.
private struct ScenarioCard: View {
    let scenario: Scenario
    let action: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(scenario.displayName).font(.rubik(17, .bold)).foregroundColor(AC.gray800).fixedSize(horizontal: false, vertical: true)
                Text(scenario.description).font(.rubik(13)).foregroundColor(AC.cardMutedText).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
                ScenarioIdRow(uuid: scenario.uuid).padding(.top, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image("ic_arrow_forward").renderingMode(.template).foregroundColor(AC.gray400)
                .frame(width: 24, height: 24).padding(.leading, 12)
        }
        .padding(20)
        .card(radius: 18, elevation: 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}

/// `ProfileFragment`: "Settings".
struct SettingsView: View {
    let back: () -> Void
    @State private var wrapperToasts = WrapperSettings.wrapperToastsEnabled

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: back) {
                    Image("ic_arrow_back").renderingMode(.template).foregroundColor(AC.black).frame(width: 32, height: 32)
                }
                .buttonStyle(PressableStyle())
                Text("Settings").font(.rubik(18, .bold)).foregroundColor(AC.black).padding(.leading, 8)
                Spacer()
            }
            .padding(.leading, 12).padding(.top, 16).padding(.trailing, 20).padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Session").font(.rubik(18, .bold)).foregroundColor(AC.black)
                    VStack(alignment: .leading, spacing: 0) {
                        value("User ID", SdkPrefs.userId, top: 0)
                        value("Base URL", SdkPrefs.baseUrl)
                        value("SDK version", AbleCreditSDKInfo.version)
                        value("Tenant ID", SdkPrefs.tenantId)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24).card(radius: 20, elevation: 16).padding(.top, 12)

                    Text("Wrapper settings").font(.rubik(18, .bold)).foregroundColor(AC.black).padding(.top, 24)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Wrapper result toasts").font(.rubik(14)).foregroundColor(AC.black)
                            Text("Show this app's own result toasts. Keep one of SDK/Wrapper on to avoid duplicates.")
                                .font(.rubik(13)).foregroundColor(AC.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Toggle("", isOn: $wrapperToasts).labelsHidden().tint(AC.green)
                            .onChange(of: wrapperToasts) { WrapperSettings.wrapperToastsEnabled = $0 }
                    }
                    .padding(24).card(radius: 20, elevation: 16).padding(.top, 12)

                    Text("Account").font(.rubik(18, .bold)).foregroundColor(AC.black).padding(.top, 24)
                    VStack(alignment: .leading, spacing: 8) {
                        Button("Logout", action: logout).buttonStyle(FlatButtonStyle(height: 36, fontSize: 14)).frame(height: 48)
                        Text("AbleCredit.clearSdkData(...)").font(.system(size: 11, design: .monospaced)).foregroundColor(AC.muted)
                    }
                    .padding(24).card(radius: 20, elevation: 16).padding(.top, 12)
                }
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
            }
        }
        .background(AC.white.ignoresSafeArea())
    }

    private func value(_ label: String, _ value: String, top: CGFloat = 16) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.rubik(13)).foregroundColor(AC.muted)
            Text(value.isEmpty ? "—" : value).font(.system(size: 14, design: .monospaced)).foregroundColor(AC.black)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, top)
    }

    private func logout() {
        AbleCreditCore.shared.clearSdkData()
        SdkPrefs.markLoggedOut()
        CaseRepository.clear()
        Toast.show("Logged out")
        Router.shared.reset(ConfigureSdkView())
    }
}

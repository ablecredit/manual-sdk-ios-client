# AbleCredit iOS SDK — sample app

A working SwiftUI app that integrates the [AbleCredit iOS SDK](https://github.com/ablecredit/ablecredit-ios-sdk).
Use it to try the SDK on a device and as reference code for your own integration.

It mirrors the Android Java sample app screen for screen, and shows both ways of using the SDK:

- **Bundled screens**: the SDK's own audio, photo and summary screens, opened one at a time or run as one guided flow.
- **Headless API**: your own screens on top of `AbleCreditCore` (recordings, photos, questions, report).

## Requirements

- Xcode 16 or later
- iOS 15 or later device (camera and microphone features need a real device)
- An AbleCredit SDK key, user id and base URL. Ask your AbleCredit contact.

## Run it

1. Clone and open the project:

   ```bash
   git clone https://github.com/ablecredit/app-sdk-ios-client.git
   cd app-sdk-ios-client
   open AbleCreditSample.xcodeproj
   ```

   Xcode fetches the SDK package on first open.

2. Set your signing team. Either choose it in **Signing & Capabilities**, or:

   ```bash
   cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
   # edit DEVELOPMENT_TEAM (and SAMPLE_BUNDLE_ID if the default is taken)
   ```

3. Select your iPhone and press **Run**. On a new device, enable
   **Settings → Privacy & Security → Developer Mode** first.

4. On **Configure SDK**, enter the environment, SDK key, user id and base URL, or import a configuration
   file (see [`sdk-config.example.json`](sdk-config.example.json)) from Files. The environment
   (`tenantId`) is a label for saved configurations; it is not sent to the SDK.

   During development you can skip typing: save the same JSON as
   `AbleCreditSample/sdk-config.local.json`. Debug builds pre-fill the configure screen from it.
   The file is git-ignored and is never included in Release builds.

## What to try

After login, the home screen lists six scenarios. Each keeps its own list of cases; you can create a
case or load one created elsewhere by applicant id and reference id.

| Scenario | Shows | SDK API |
|---|---|---|
| Audio UI + Photos | Bundled audio screen; bundled photo screen per section; report from the case list | `createNewCase`, `AbleCreditScreens.recordAudio`, `.capturePhotos`, `requestReportGeneration` |
| Audio + Report | Bundled audio screen with a docked "Generate Report" button | `AbleCreditDockedButton` |
| Orchestrator Flow (All Sections) | One call: create case → audio → every photo section → report | `AbleCreditScreens.startCaseFlow` |
| Orchestrator Flow (Create Case + Photos) | One call: create case → every photo section | `AbleCreditFlowConfig` |
| Orchestrator Flow (Validated + Client Screens) | Minimum audio and photo counts, two host-app screens mid-flow | `AbleCreditFlowStep.host`, `onHostStep`, `AbleCreditFlowController` |
| Core Only — Record, Photos & Report | Your own recorder, photo capture, questions, PD score and report | `startRecording`, `uploadRecording`, `playRecording`, `processPhoto`, `getAllQuestions`, `getMissedQuestions` |

Every case list also changes the case persona (`updatePersona`). **Settings** (gear icon) shows the
session, turns the app's own upload toasts on or off, and logs out (`clearSdkData`).

Things worth testing on a device: lock the screen while recording; send the app to the
background or switch on airplane mode during an upload; try to generate a report while files are
still uploading.

## Integration checklist

What this sample does that your app needs too:

- **Info.plist**: `NSCameraUsageDescription`, `NSMicrophoneUsageDescription`,
  `NSLocationWhenInUseUsageDescription` (set in [`Config/Sample.xcconfig`](Config/Sample.xcconfig)),
  and `UIBackgroundModes` → `audio` to keep recording in the background
  ([`Config/Info.plist`](Config/Info.plist)).
- **Background uploads**: forward the system wake-up to the SDK
  ([`AbleCreditSampleApp.swift`](AbleCreditSample/App/AbleCreditSampleApp.swift)):

  ```swift
  func application(_ application: UIApplication,
                   handleEventsForBackgroundURLSession identifier: String,
                   completionHandler: @escaping () -> Void) {
      if !AbleCreditCore.shared.handleBackgroundURLSessionEvents(identifier: identifier,
                                                                 completionHandler: completionHandler) {
          completionHandler()
      }
  }
  ```

- **Permissions**: the SDK checks permissions and refuses to record or capture without them;
  asking is up to your app ([`Permissions.swift`](AbleCreditSample/Support/Permissions.swift)).
- **Identifiers**: `referenceId`, `applicantId` and `applicationId` are three different values.
  Store all three ([`Cases.swift`](AbleCreditSample/Data/Cases.swift)).
- **Flow listener**: `AbleCreditFlowConfig` holds its listener weakly, so keep a strong reference
  ([`ScenarioShared.swift`](AbleCreditSample/Screens/ScenarioShared.swift)).
- **Credentials**: this sample keeps SDK keys in the Keychain. Don't hard-code them in your app.

## Project layout

```
AbleCreditSample/
  App/           app entry, AppDelegate hook, upload toasts
  Data/          configurations (Keychain), saved cases, create-case payload
  DesignSystem/  colours, Rubik font, buttons, fields, dialogs, toasts, navigation
  Screens/       one file per screen or screen group
  Support/       permissions, camera, errors
  Fonts/         Rubik (SIL Open Font License)
Config/          build settings, Info.plist, signing template
scripts/         use-sdk.sh
```

## SDK version

The project depends on `https://github.com/ablecredit/ablecredit-ios-sdk`, up to the next major
version. To change it: **File → Packages → Update to Latest Package Versions**, or edit the
package in the project settings.

SDK developers can point the sample at a local SDK checkout with `scripts/use-sdk.sh local <path>`,
and back with `scripts/use-sdk.sh remote [version]`; `scripts/use-sdk.sh status` shows the current one. Commit only the remote setting.

## License

Copyright 2026 Lightbees Technologies Private Limited. The sample app's own code is licensed under the
[Apache License 2.0](LICENSE).

The AbleCredit iOS SDK is licensed separately; see the
[ablecredit-ios-sdk](https://github.com/ablecredit/ablecredit-ios-sdk) repository for its terms.
The Rubik fonts keep their own license (SIL Open Font License, `AbleCreditSample/Fonts/Rubik-OFL.txt`).

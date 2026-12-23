import CoreLocation
import SwiftUI

struct RecordingSection: View {
    @Bindable var recorder: LocationRecorder
    @State private var suffix = ""
    @FocusState private var editingDevice: Bool

    var body: some View {
        Section {
            Picker("Record location", selection: Binding(get: { recorder.mode }, set: { recorder.setMode($0) })) {
                Text("Off").tag(TrackingMode.off)
                Text("Significant changes").tag(TrackingMode.significant)
                Text("Every move").tag(TrackingMode.move)
            }

            HStack(spacing: 0) {
                Text("Device")
                Spacer()
                Text(LocationRecorder.devicePrefix).foregroundStyle(.secondary)
                TextField(LocationRecorder.defaultDeviceSuffix, text: $suffix)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .fixedSize()
                    .focused($editingDevice)
                    .onSubmit { commitSuffix() }
            }
            .onChange(of: editingDevice) { _, editing in
                if !editing { commitSuffix() }
            }

            if recorder.mode != .off && recorder.authorization != .authorizedAlways {
                VStack(alignment: .leading, spacing: 6) {
                    Label(accessWarning, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
            }

            LabeledContent("Waiting to upload", value: "\(recorder.queued)")
            if let last = recorder.lastUploadAt {
                LabeledContent("Last upload") { Text(last, format: .relative(presentation: .named)) }
            }
            if let error = recorder.lastError {
                LabeledContent("Last error", value: error).foregroundStyle(.red)
            }
            Button("Send location now") { recorder.sendNow() }
            if recorder.queued > 0 {
                Button("Retry upload") { Task { await recorder.drain() } }
            }
        } header: {
            Text("Recording")
        } footer: {
            Text(footer)
        }
        .onAppear { suffix = recorder.deviceSuffix }
        .task { await recorder.refreshQueued() }
    }

    private func commitSuffix() {
        recorder.setDeviceSuffix(suffix)
        suffix = recorder.deviceSuffix
    }

    private var accessWarning: String {
        switch recorder.authorization {
        case .denied, .restricted: "Location access is off for this app."
        default: "Recording in the background needs location access set to Always."
        }
    }

    private var footer: String {
        let mode = switch recorder.mode {
        case .off: "Uses OwnTracks' upload format, so you can keep OwnTracks as a backup."
        case .significant: "Records when you move about 500 m or arrive somewhere. Light on battery."
        case .move: "Records every 200 m and at least every 3 minutes while moving. Uses more battery."
        }
        return mode + " The map combines all your devices, using whichever recorded the most each hour."
    }
}

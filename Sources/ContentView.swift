import SwiftUI
import AVFoundation

// Plain working screen for testing. The final look comes after the concept board is picked.

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var gimbal = GimbalManager()
    @State private var showSettings = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(layer: camera.previewLayer).ignoresSafeArea()
            VStack {
                topBar
                Spacer()
                bottomBar
            }
            .padding()
        }
        .onAppear {
            camera.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(camera: camera, gimbal: gimbal)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                if gimbal.state == .ready {
                    gimbal.disconnect()
                } else {
                    gimbal.connect()
                }
            } label: {
                Label(gimbalLabel, systemImage: gimbal.state == .ready ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
            }
            .chip()

            if gimbal.state == .ready {
                if let battery = gimbal.battery {
                    Text("Gimbal \(battery)%\(gimbal.onExternalPower ? " ⚡︎" : "")").chip()
                }
                Text(String(format: "Pan %.0f°  Tilt %.0f°", gimbal.yaw, gimbal.pitch)).chip()
            }

            Spacer()

            Text(camera.formatSummary).chip()
            Button {
                showSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .chip()
            .disabled(camera.isRecording)
        }
        .font(.footnote.weight(.semibold))
    }

    private var gimbalLabel: String {
        gimbal.state == .ready ? gimbal.deviceName : gimbal.state.rawValue
    }

    private var bottomBar: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(camera.status).chip()
                HStack(spacing: 8) {
                    Toggle("Lock exposure", isOn: $camera.exposureLocked)
                        .toggleStyle(.button)
                        .onChange(of: camera.exposureLocked) { _, _ in camera.applyLocks() }
                    Toggle("Lock white balance", isOn: $camera.whiteBalanceLocked)
                        .toggleStyle(.button)
                        .onChange(of: camera.whiteBalanceLocked) { _, _ in camera.applyLocks() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.gray)
            }
            .font(.footnote.weight(.semibold))

            Spacer()

            VStack(spacing: 6) {
                if let started = camera.recordingStarted {
                    Text(started, style: .timer)
                        .monospacedDigit()
                        .chip()
                }
                Button {
                    camera.toggleRecording()
                } label: {
                    ZStack {
                        Circle().stroke(Color.white, lineWidth: 4).frame(width: 72, height: 72)
                        RoundedRectangle(cornerRadius: camera.isRecording ? 6 : 30)
                            .fill(Color.red)
                            .frame(width: camera.isRecording ? 30 : 60, height: camera.isRecording ? 30 : 60)
                    }
                }
            }

            Spacer()

            if gimbal.state == .ready {
                VStack(spacing: 8) {
                    Button(gimbal.isTracking ? "Stop tracking" : "Start tracking") {
                        if gimbal.isTracking {
                            gimbal.stopTracking()
                        } else {
                            gimbal.startTracking()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(gimbal.isTracking ? .red : .green)
                    .font(.footnote.weight(.semibold))

                    if !gimbal.isTracking {
                        DirectionPad(gimbal: gimbal)
                    }
                }
            }
        }
    }
}

/// Hold a direction to move the gimbal; release to stop.
struct DirectionPad: View {
    @ObservedObject var gimbal: GimbalManager

    var body: some View {
        let speed = Int(gimbal.manualSpeed)
        VStack(spacing: 4) {
            HoldButton(systemImage: "chevron.up") { gimbal.manualMove(yaw: 0, pitch: speed) } onRelease: { gimbal.stopManualMove() }
            HStack(spacing: 44) {
                HoldButton(systemImage: "chevron.left") { gimbal.manualMove(yaw: -speed, pitch: 0) } onRelease: { gimbal.stopManualMove() }
                HoldButton(systemImage: "chevron.right") { gimbal.manualMove(yaw: speed, pitch: 0) } onRelease: { gimbal.stopManualMove() }
            }
            HoldButton(systemImage: "chevron.down") { gimbal.manualMove(yaw: 0, pitch: -speed) } onRelease: { gimbal.stopManualMove() }
        }
    }
}

struct HoldButton: View {
    let systemImage: String
    let onPress: () -> Void
    let onRelease: () -> Void
    @State private var pressed = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.title3.weight(.bold))
            .foregroundStyle(Color.white)
            .frame(width: 46, height: 46)
            .background(Color.black.opacity(pressed ? 0.8 : 0.45), in: Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !pressed {
                            pressed = true
                            onPress()
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        onRelease()
                    }
            )
    }
}

struct SettingsView: View {
    @ObservedObject var camera: CameraManager
    @ObservedObject var gimbal: GimbalManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Video") {
                    Picker("Resolution", selection: $camera.resolution) {
                        ForEach(CameraManager.Resolution.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    Picker("Frame rate", selection: $camera.fps) {
                        ForEach(CameraManager.frameRates, id: \.self) { rate in
                            Text("\(rate) fps").tag(rate)
                        }
                    }
                    Toggle("HLG 10-bit colour", isOn: $camera.hlg)
                    Picker("Bitrate", selection: $camera.bitrateMbps) {
                        ForEach(CameraManager.bitrates, id: \.self) { value in
                            Text(value == 0 ? "Automatic" : "\(value) Mbps").tag(value)
                        }
                    }
                    Text("25 or 50 fps avoids flicker under Australian lights.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Tracking (done by the gimbal)") {
                    Picker("Sport", selection: $gimbal.sport) {
                        ForEach(Chameleon.sports) { sport in
                            Text(sport.name).tag(sport)
                        }
                    }
                    Toggle("Players under 14", isOn: $gimbal.under14)
                    VStack(alignment: .leading) {
                        Text("Pan range: \(Int(gimbal.yawLimit))°")
                        Slider(value: $gimbal.yawLimit, in: 60...150, step: 5)
                    }
                    VStack(alignment: .leading) {
                        Text("Tracking acceleration: \(Int(gimbal.acceleration))")
                        Slider(value: $gimbal.acceleration, in: 200...1000, step: 50)
                    }
                    Text("Lower acceleration gives smoother, slower pans. Changes apply the next time tracking starts.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Manual control") {
                    VStack(alignment: .leading) {
                        Text("Arrow speed: \(Int(gimbal.manualSpeed))%")
                        Slider(value: $gimbal.manualSpeed, in: 5...100, step: 5)
                    }
                }

                Section("Gimbal log") {
                    if gimbal.log.isEmpty {
                        Text("Nothing yet").foregroundStyle(.secondary)
                    }
                    ForEach(Array(gimbal.log.suffix(40).reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        camera.applyFormat()
                        dismiss()
                    }
                }
            }
            .onDisappear {
                camera.applyFormat()
            }
        }
    }
}

/// Shows the live camera picture.
struct CameraPreview: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeUIView(context: Context) -> PreviewContainer {
        let view = PreviewContainer()
        view.backgroundColor = .black
        view.previewLayer = layer
        view.layer.addSublayer(layer)
        return view
    }

    func updateUIView(_ uiView: PreviewContainer, context: Context) {}

    final class PreviewContainer: UIView {
        var previewLayer: AVCaptureVideoPreviewLayer?

        override func layoutSubviews() {
            super.layoutSubviews()
            previewLayer?.frame = bounds
        }
    }
}

private struct Chip: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.5), in: Capsule())
    }
}

private extension View {
    func chip() -> some View {
        modifier(Chip())
    }
}

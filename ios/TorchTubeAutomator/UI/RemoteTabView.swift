import SwiftUI

public struct RemoteTabView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.themePalette) private var palette

    @State private var remoteStartHour: Int = 7
    @State private var remoteStartMinute: Int = 0
    @State private var remoteStopHour: Int = 7
    @State private var remoteStopMinute: Int = 30
    @State private var remoteStartEnabled: Bool = false
    @State private var remoteStopEnabled: Bool = false
    @State private var selectedRemoteMode: RoutineActionMode = .both

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                remoteHostCard
                remoteControllerCard
            }
            .padding(16)
        }
        .background(palette.background)
    }

    // MARK: - Remote Host Card

    private var remoteHostCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { appState.isRemoteHostRunning },
                set: { appState.setRemoteHostEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("This Device as Remote Host (Receiver)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(palette.textPrimary)
                    Text("Allow another TorchTube phone on the same Wi-Fi or paired via BLE to control this device.")
                        .font(.system(size: 12))
                        .foregroundColor(palette.textSecondary)
                }
            }
            .tint(palette.primary)

            Text(
                appState.isRemoteHostRunning
                    ? "Host IP: \(appState.hostWifiIp):\(RemoteProtocol.wifiHttpPort)"
                    : "Host IP: Not active"
            )
            .font(.system(size: 13, weight: .bold))
            .foregroundColor(palette.accentCyan)

            VStack(alignment: .leading, spacing: 4) {
                Text("4–8 digit pairing PIN")
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)

                TextField(
                    "1234",
                    text: Binding(
                        get: { appState.prefs.remotePin },
                        set: { appState.prefs.remotePin = $0 }
                    )
                )
                .keyboardType(.numberPad)
                .padding(10)
                .background(palette.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            RemoteProtocol.isValidPin(appState.prefs.remotePin) ? palette.outline : palette.secondary,
                            lineWidth: 1
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundColor(palette.textPrimary)

                if !RemoteProtocol.isValidPin(appState.prefs.remotePin) {
                    Text("PIN should be 4–8 digits.")
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondary)
                }
            }

            Text(
                appState.isRemoteHostRunning
                    ? "Listening on Wi-Fi :\(RemoteProtocol.wifiHttpPort)\(appState.hostBleAdvertising ? " & BLE GATT" : "")"
                    : "Remote host offline"
            )
            .font(.system(size: 12))
            .foregroundColor(palette.textSecondary)

            Text("iOS host notice: Keep TorchTube in the foreground (or keep an active audio/listener session) for incoming Wi-Fi or BLE commands.")
                .font(.system(size: 11))
                .foregroundColor(palette.textSecondary)

            if let qrPayload = appState.hostQrPayload,
               let qrImage = QrCodeImageBuilder.makeImage(from: qrPayload) {
                VStack(spacing: 6) {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 170, height: 170)
                        .padding(10)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    Text("Scan this QR code from another TorchTube phone to pair instantly")
                        .font(.system(size: 11))
                        .foregroundColor(palette.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
            }
        }
        .themedCard(palette)
    }

    // MARK: - Remote Controller Card

    private var remoteControllerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Control Another Phone (Remote Mode)")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(palette.textPrimary)

            HStack(spacing: 8) {
                transportButton(title: "Same Wi-Fi", useBluetooth: false)
                transportButton(title: "Bluetooth BLE", useBluetooth: true)
            }

            Text("Bluetooth uses BLE GATT (iOS–iOS). For Android–iOS remote pairing, select Same Wi-Fi or Scan QR.")
                .font(.system(size: 11))
                .foregroundColor(palette.textSecondary)

            if !appState.prefs.remoteUseBluetooth {
                wifiTargetSection
            } else {
                bleTargetSection
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Target PIN")
                        .font(.system(size: 11))
                        .foregroundColor(palette.textSecondary)
                    TextField(
                        "1234",
                        text: Binding(
                            get: { appState.prefs.remoteTargetPin },
                            set: { appState.prefs.remoteTargetPin = $0 }
                        )
                    )
                    .keyboardType(.numberPad)
                    .padding(10)
                    .background(palette.surfaceElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(palette.outline, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .foregroundColor(palette.textPrimary)
                }

                Button {
                    appState.sendRemoteCommand(RemoteProtocol.cmdPing)
                } label: {
                    Text("Test Connection")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(palette.primary)
                .padding(.top, 16)
            }

            // Live Host Status Banner
            HStack {
                Text(appState.remoteLiveStatusText)
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button("Refresh") {
                    appState.sendRemoteCommand(RemoteProtocol.cmdStatus)
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(palette.primary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(palette.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            // Smart Remote Pad
            Text("Smart Remote Pad")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.textSecondary)

            HStack(spacing: 10) {
                Tactile3DButton(variant: .primary, palette: palette, height: 54) {
                    appState.sendRemoteCommand(RemoteProtocol.cmdStart)
                } label: {
                    Text("Run START")
                }

                Tactile3DButton(variant: .danger, palette: palette, height: 54) {
                    appState.sendRemoteCommand(RemoteProtocol.cmdStop)
                } label: {
                    Text("Run STOP")
                }
            }

            HStack(spacing: 8) {
                Tactile3DButton(variant: .surface, palette: palette, cornerRadius: 12, height: 46) {
                    appState.sendRemoteCommand(RemoteProtocol.cmdPrevTrack)
                } label: {
                    Text("Prev")
                }

                Tactile3DButton(variant: .surface, palette: palette, cornerRadius: 12, height: 46) {
                    appState.sendRemoteCommand(RemoteProtocol.cmdNextTrack)
                } label: {
                    Text("Next")
                }

                Tactile3DButton(variant: .surface, palette: palette, cornerRadius: 12, height: 46) {
                    appState.sendRemoteCommand(RemoteProtocol.cmdTorchOn)
                } label: {
                    Text("Torch ON")
                }

                Tactile3DButton(variant: .surface, palette: palette, cornerRadius: 12, height: 46) {
                    appState.sendRemoteCommand(RemoteProtocol.cmdTorchOff)
                } label: {
                    Text("Torch OFF")
                }
            }

            // Remote Volume Slider
            HStack {
                Text("Remote Volume")
                    .font(.system(size: 13))
                    .foregroundColor(palette.textPrimary)
                Spacer()
                Text("\(appState.remoteVolumePercent)%")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(palette.primary)
            }

            HStack(spacing: 8) {
                Tactile3DButton(variant: .surface, palette: palette, cornerRadius: 12, height: 44) {
                    appState.sendRemoteCommand(RemoteProtocol.cmdVolDown)
                } label: {
                    Text("−")
                        .font(.system(size: 20, weight: .bold))
                }
                .frame(width: 52)

                Slider(
                    value: Binding(
                        get: { Double(appState.remoteVolumePercent) },
                        set: { appState.remoteVolumePercent = Int($0.rounded()) }
                    ),
                    in: 0...100,
                    step: 5,
                    onEditingChanged: { editing in
                        if !editing {
                            appState.sendRemoteCommand(
                                RemoteProtocol.cmdSetVol,
                                params: ["percent": "\(appState.remoteVolumePercent)"]
                            )
                        }
                    }
                )
                .tint(palette.primary)

                Tactile3DButton(variant: .surface, palette: palette, cornerRadius: 12, height: 44) {
                    appState.sendRemoteCommand(RemoteProtocol.cmdVolUp)
                } label: {
                    Text("+")
                        .font(.system(size: 20, weight: .bold))
                }
                .frame(width: 52)
            }

            // Remote Mode Selector
            HStack(spacing: 6) {
                remoteModeButton(title: "Both", mode: .both)
                remoteModeButton(title: "Media Only", mode: .mediaOnly)
                remoteModeButton(title: "Flashlight", mode: .flashlightOnly)
            }

            Divider().background(palette.outline)

            // Remote Schedule Sync
            Text("Remote Start & Stop Schedule Sync")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.textSecondary)

            HStack {
                Text("Start Time")
                    .font(.system(size: 13))
                    .foregroundColor(palette.textSecondary)
                Spacer()
                DatePicker(
                    "Remote Start",
                    selection: Binding(
                        get: { dateFrom(hour: remoteStartHour, minute: remoteStartMinute) },
                        set: { d in
                            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                            remoteStartHour = c.hour ?? 7
                            remoteStartMinute = c.minute ?? 0
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
                .labelsHidden()
                Toggle("", isOn: $remoteStartEnabled)
                    .labelsHidden()
                    .tint(palette.primary)
            }

            HStack {
                Text("Stop Time")
                    .font(.system(size: 13))
                    .foregroundColor(palette.textSecondary)
                Spacer()
                DatePicker(
                    "Remote Stop",
                    selection: Binding(
                        get: { dateFrom(hour: remoteStopHour, minute: remoteStopMinute) },
                        set: { d in
                            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                            remoteStopHour = c.hour ?? 7
                            remoteStopMinute = c.minute ?? 30
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
                .labelsHidden()
                Toggle("", isOn: $remoteStopEnabled)
                    .labelsHidden()
                    .tint(palette.secondary)
            }

            Button {
                appState.sendRemoteCommand(
                    RemoteProtocol.cmdSetSchedule,
                    params: [
                        "startEnabled": "\(remoteStartEnabled)",
                        "startHour": "\(remoteStartHour)",
                        "startMinute": "\(remoteStartMinute)",
                        "stopEnabled": "\(remoteStopEnabled)",
                        "stopHour": "\(remoteStopHour)",
                        "stopMinute": "\(remoteStopMinute)"
                    ]
                )
            } label: {
                Text("Push Schedule to Host")
                    .font(.system(size: 13, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.primary)
            .foregroundColor(palette.onPrimary)

            Text(appState.remoteStatusText)
                .font(.system(size: 12))
                .foregroundColor(palette.accentCyan)
        }
        .themedCard(palette)
    }

    private var wifiTargetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    appState.discoverWifiHosts()
                } label: {
                    Text(appState.isDiscoveringWifi ? "Scanning..." : "Find Host")
                        .font(.system(size: 13, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.primary)
                .foregroundColor(palette.onPrimary)
                .disabled(appState.isDiscoveringWifi)

                Button {
                    appState.showQrScanner = true
                } label: {
                    Label("Scan QR", systemImage: "qrcode.viewfinder")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.bordered)
                .tint(palette.primary)
            }

            if !appState.discoveredWifiHosts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(appState.discoveredWifiHosts) { host in
                            let selected = appState.prefs.remoteTargetIp == host.ip
                            Button {
                                appState.prefs.remoteTargetIp = host.ip
                                appState.remoteTargetPort = host.port
                            } label: {
                                Text("\(host.name) (\(host.ip))")
                                    .font(.system(size: 11, weight: .semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .foregroundColor(selected ? palette.onPrimary : palette.textPrimary)
                                    .background(selected ? palette.primary : palette.surfaceElevated)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            TextField(
                "Host IP Address (e.g. 192.168.1.42)",
                text: Binding(
                    get: { appState.prefs.remoteTargetIp },
                    set: { appState.prefs.remoteTargetIp = $0 }
                )
            )
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(10)
            .background(palette.surfaceElevated)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(palette.outline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundColor(palette.textPrimary)
        }
    }

    private var bleTargetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    appState.scanBleHosts()
                } label: {
                    Text(appState.isScanningBle ? "Scanning BLE..." : "Scan BLE")
                        .font(.system(size: 13, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.primary)
                .foregroundColor(palette.onPrimary)

                if appState.isScanningBle {
                    Button {
                        appState.stopBleScan()
                    } label: {
                        Text("Stop")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.bordered)
                    .tint(palette.secondary)
                }
            }

            if appState.discoveredBleDevices.isEmpty {
                Text("No TorchTube BLE hosts discovered yet. Enable Host on the target iPhone and tap Scan BLE.")
                    .font(.system(size: 11))
                    .foregroundColor(palette.textSecondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(appState.discoveredBleDevices) { dev in
                        let isSelected = appState.selectedRemoteBleId == dev.id
                        Button {
                            appState.selectedRemoteBleId = dev.id
                            appState.prefs.remoteBtAddress = dev.id.uuidString
                            appState.remoteStatusText = "Selected BLE host: \(dev.name)"
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(dev.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(palette.textPrimary)
                                    Text("RSSI: \(dev.rssi) dBm")
                                        .font(.system(size: 11))
                                        .foregroundColor(palette.textSecondary)
                                }
                                Spacer()
                                Text(isSelected ? "Selected" : "Select")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(isSelected ? palette.primary : palette.accentCyan)
                            }
                            .padding(10)
                            .background(palette.surfaceElevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isSelected ? palette.primary : palette.outline, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func transportButton(title: String, useBluetooth: Bool) -> some View {
        let selected = appState.prefs.remoteUseBluetooth == useBluetooth
        return Button {
            appState.prefs.remoteUseBluetooth = useBluetooth
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundColor(selected ? palette.onPrimary : palette.textPrimary)
                .background(selected ? palette.primary : palette.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(selected ? palette.primary : palette.outline, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func remoteModeButton(title: String, mode: RoutineActionMode) -> some View {
        let selected = selectedRemoteMode == mode
        return Button {
            selectedRemoteMode = mode
            appState.sendRemoteCommand(
                RemoteProtocol.cmdSetMode,
                params: ["mode": mode.rawValue]
            )
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .foregroundColor(selected ? palette.onPrimary : palette.textPrimary)
                .background(selected ? palette.primary : palette.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(selected ? palette.primary : palette.outline, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func dateFrom(hour: Int, minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = min(max(hour, 0), 23)
        comps.minute = min(max(minute, 0), 59)
        return Calendar.current.date(from: comps) ?? Date()
    }
}

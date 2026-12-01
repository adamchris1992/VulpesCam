import SwiftUI
import UniformTypeIdentifiers

/// Stage 3 Pro Monitoring, Color Science & Accessory Profile Sheet.
struct MonitoringLabSheet: View {
    @ObservedObject var engine: CameraEngine
    @Environment(\.dismiss) private var dismiss

    @State private var showLUTImporter = false
    @State private var showExternalFolderPicker = false

    var body: some View {
        NavigationStack {
            List {
                // 1. GPU Assist Overlays
                Section("GPU Assist Overlays") {
                    Toggle("Focus Peaking", isOn: Binding(
                        get: { engine.monitoring.focusPeakingEnabled },
                        set: { var m = engine.monitoring; m.focusPeakingEnabled = $0; engine.updateMonitoring(m) }
                    ))
                    .tint(.vulpesAmber)

                    if engine.monitoring.focusPeakingEnabled {
                        Picker("Peaking Color", selection: Binding(
                            get: { engine.monitoring.focusPeakingColor },
                            set: { var m = engine.monitoring; m.focusPeakingColor = $0; engine.updateMonitoring(m) }
                        )) {
                            ForEach(FocusPeakingColor.allCases) { color in
                                Text(color.rawValue).tag(color)
                            }
                        }
                        .pickerStyle(.segmented)

                        VStack(alignment: .leading) {
                            Text(String(format: "Sensitivity: %.0f%%", engine.monitoring.focusPeakingSensitivity * 100))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Slider(
                                value: Binding(
                                    get: { Double(engine.monitoring.focusPeakingSensitivity) },
                                    set: { var m = engine.monitoring; m.focusPeakingSensitivity = Float($0); engine.updateMonitoring(m) }
                                ),
                                in: 0.1...1.0
                            )
                            .tint(.vulpesAmber)
                        }
                    }

                    Toggle("False Color (IRE Map)", isOn: Binding(
                        get: { engine.monitoring.falseColorEnabled },
                        set: { var m = engine.monitoring; m.falseColorEnabled = $0; engine.updateMonitoring(m) }
                    ))
                    .tint(.vulpesAmber)

                    Toggle("Dual Zebras (70% / 95%)", isOn: Binding(
                        get: { engine.monitoring.zebrasEnabled },
                        set: { var m = engine.monitoring; m.zebrasEnabled = $0; engine.updateMonitoring(m) }
                    ))
                    .tint(.vulpesAmber)
                }

                // 2. Composition & Horizon Level
                Section("Composition & Level") {
                    Picker("Grid Guide", selection: Binding(
                        get: { engine.monitoring.compositionGuide },
                        set: { var m = engine.monitoring; m.compositionGuide = $0; engine.updateMonitoring(m) }
                    )) {
                        ForEach(CompositionGuide.allCases) { g in
                            Text(g.rawValue).tag(g)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("Dual-Axis Horizon Level", isOn: Binding(
                        get: { engine.monitoring.horizonLevelEnabled },
                        set: { var m = engine.monitoring; m.horizonLevelEnabled = $0; engine.updateMonitoring(m) }
                    ))
                    .tint(.vulpesAmber)

                    Picker("Aspect Matte", selection: Binding(
                        get: { engine.monitoring.aspectMatte },
                        set: { var m = engine.monitoring; m.aspectMatte = $0; engine.updateMonitoring(m) }
                    )) {
                        ForEach(AspectRatioMatte.allCases) { matte in
                            Text(matte.rawValue).tag(matte)
                        }
                    }
                }

                // 3. Apple Log & Real-Time 3D LUT Engine
                Section("Color Science & 3D LUTs") {
                    Picker("Color Profile", selection: Binding(
                        get: { engine.monitoring.colorProfile },
                        set: { engine.setColorProfile($0) }
                    )) {
                        ForEach(ColorProfile.allCases) { profile in
                            Text(profile.rawValue).tag(profile)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(engine.isFrontCamera)

                    HStack {
                        Text("Active LUT")
                        Spacer()
                        Text(engine.monitoring.activeLUTName ?? "None")
                            .foregroundColor(.vulpesAmber)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(engine.bundledLUTs, id: \.name) { lut in
                                let isSelected = engine.monitoring.activeLUTName == lut.name
                                Button(lut.name) {
                                    engine.selectBundledLUT(lut)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isSelected ? .vulpesAmber : Color(white: 0.22))
                                .foregroundColor(isSelected ? .black : .white)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    HStack(spacing: 10) {
                        Button("Import .cube") {
                            showLUTImporter = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.vulpesAmber)
                        .foregroundColor(.black)

                        if engine.monitoring.activeLUTName != nil {
                            Button("Clear") {
                                engine.clearLUT()
                            }
                            .foregroundColor(.red)
                        }
                    }

                    Picker("LUT Pipeline", selection: Binding(
                        get: { engine.monitoring.lutApplicationMode },
                        set: { var m = engine.monitoring; m.lutApplicationMode = $0; engine.updateMonitoring(m) }
                    )) {
                        ForEach(LUTApplicationMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("Subtle Halation", isOn: Binding(
                        get: { engine.monitoring.halationEnabled },
                        set: { var m = engine.monitoring; m.halationEnabled = $0; engine.updateMonitoring(m) }
                    ))
                    .tint(.vulpesAmber)

                    Toggle("Sensor Film Grain", isOn: Binding(
                        get: { engine.monitoring.filmGrainEnabled },
                        set: { var m = engine.monitoring; m.filmGrainEnabled = $0; engine.updateMonitoring(m) }
                    ))
                    .tint(.vulpesAmber)
                }

                // 4. External USB-C SSD & Accessory Lens Profiles
                Section("External Storage & Lens Profiles") {
                    Picker("Anamorphic Desqueeze", selection: Binding(
                        get: { engine.monitoring.anamorphicDesqueeze },
                        set: { var m = engine.monitoring; m.anamorphicDesqueeze = $0; engine.updateMonitoring(m) }
                    )) {
                        ForEach(AnamorphicDesqueeze.allCases) { desq in
                            Text(desq.rawValue).tag(desq)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("Accessory Lens Label (EXIF/QT)", text: Binding(
                        get: { engine.monitoring.customLensLabel },
                        set: { var m = engine.monitoring; m.customLensLabel = $0; engine.updateMonitoring(m) }
                    ))

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("USB-C Direct Recording")
                            Text(engine.externalStorage.destinationName)
                                .font(.caption)
                                .foregroundColor(.vulpesAmber)
                        }
                        Spacer()
                        Button("Select Folder") {
                            showExternalFolderPicker = true
                        }
                        .buttonStyle(.bordered)
                    }

                    if engine.externalStorage.externalFolderURL != nil {
                        Toggle("Write Directly to USB-C SSD", isOn: Binding(
                            get: { engine.externalStorage.isExternalRecordingEnabled },
                            set: { engine.externalStorage.isExternalRecordingEnabled = $0 }
                        ))
                        .tint(.vulpesAmber)
                    }
                }
            }
            .navigationTitle("Monitoring & Color")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundColor(.vulpesAmber)
                }
            }
            .fileImporter(
                isPresented: $showLUTImporter,
                allowedContentTypes: [UTType(filenameExtension: "cube") ?? .plainText, .text]
            ) { result in
                if case .success(let url) = result {
                    engine.importCubeLUT(from: url)
                }
            }
            .fileImporter(
                isPresented: $showExternalFolderPicker,
                allowedContentTypes: [.folder]
            ) { result in
                if case .success(let url) = result {
                    engine.externalStorage.setExternalFolder(url)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            engine.loadBundledLUTsIfNeeded()
        }
    }
}

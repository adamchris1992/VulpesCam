import SwiftUI

struct CaptureFormatBar: View {
    let selectedFormat: CaptureFormat
    let supportsProRAW: Bool
    let supports48MP: Bool
    let supportsProRes: Bool
    let onSelectFormat: (CaptureFormat) -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                ForEach(CaptureMode.allCases) { mode in
                    Button {
                        if mode == .photo && !selectedFormat.isPhoto {
                            onSelectFormat(.heif)
                        } else if mode == .video && !selectedFormat.isVideo {
                            onSelectFormat(.video4KHEVC)
                        }
                    } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(selectedFormat.mode == mode ? .orange : .white.opacity(0.7))
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let formats = selectedFormat.isVideo ? CaptureFormat.videoFormats : CaptureFormat.photoFormats
                    ForEach(formats) { format in
                        let isEnabled = formatAvailability(format)
                        Button {
                            onSelectFormat(format)
                        } label: {
                            Text(format.rawValue)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(selectedFormat == format ? Color.white : Color.black.opacity(0.55))
                                .foregroundColor(selectedFormat == format ? .black : (isEnabled ? .white : .gray))
                                .clipShape(Capsule())
                        }
                        .disabled(!isEnabled)
                    }
                }
                .padding(.horizontal, 12)
            }
        }
    }

    private func formatAvailability(_ format: CaptureFormat) -> Bool {
        switch format {
        case .heif, .jpeg, .video4KHEVC:
            return true
        case .proRAW12:
            return supportsProRAW
        case .proRAW48:
            return supportsProRAW && supports48MP
        case .video4KProRes:
            return supportsProRes
        }
    }
}

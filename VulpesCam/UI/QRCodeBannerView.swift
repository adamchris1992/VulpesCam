import SwiftUI
import UIKit

/// Floating interactive HUD pill shown in Photo Mode when a QR code is detected in the viewfinder.
struct QRCodeBannerView: View {
    let payload: QRCodePayload
    var rotationAngle: Angle = .zero
    var onCopyFeedback: (String) -> Void
    var onDismiss: () -> Void

    @State private var showDetailSheet = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                performPrimaryAction()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: payload.systemImageName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.vulpesAmber)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(payload.displayTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(payload.subtitle)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(.vulpesAmber)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)

            Button {
                HapticsManager.shared.detent()
                showDetailSheet = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.vulpesMuted)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Inspect QR Code")

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.vulpesMuted)
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss QR Code")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: 310)
        .background(Color.vulpesHUD)
        .overlay(
            Capsule()
                .stroke(Color.vulpesActiveBorder, lineWidth: 1)
        )
        .clipShape(Capsule())
        .uprightInPlace(rotationAngle, landscapeVerticalPad: 12)
        .sheet(isPresented: $showDetailSheet) {
            QRCodeDetailSheet(
                payload: payload,
                onCopy: { text, label in
                    UIPasteboard.general.string = text
                    onCopyFeedback(label)
                },
                onOpenURL: { url in
                    UIApplication.shared.open(url)
                }
            )
            .presentationDetents([.medium])
        }
    }

    private func performPrimaryAction() {
        HapticsManager.shared.detent()
        if let url = payload.actionURL {
            UIApplication.shared.open(url)
            return
        }
        UIPasteboard.general.string = payload.copyableText
        switch payload.kind {
        case .wifi(let ssid, _, let password, _):
            if let password, !password.isEmpty {
                onCopyFeedback("Copied Wi-Fi password for \(ssid)")
            } else {
                onCopyFeedback("Copied Wi-Fi SSID \(ssid)")
            }
        case .text, .url:
            onCopyFeedback("Copied QR content")
        }
    }
}

private struct QRCodeDetailSheet: View {
    let payload: QRCodePayload
    let onCopy: (String, String) -> Void
    let onOpenURL: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Detected Content") {
                    Text(payload.rawString)
                        .font(.system(size: 13, design: .monospaced))
                        .textSelection(.enabled)
                }

                if case .wifi(let ssid, let security, let password, let isHidden) = payload.kind {
                    Section("Wi-Fi Details") {
                        LabeledContent("Network", value: ssid)
                        if let security, !security.isEmpty {
                            LabeledContent("Security", value: security)
                        }
                        if let password, !password.isEmpty {
                            LabeledContent("Password", value: password)
                        }
                        if isHidden {
                            LabeledContent("Hidden", value: "Yes")
                        }
                    }
                }

                Section {
                    if let url = payload.actionURL {
                        Button {
                            onOpenURL(url)
                            dismiss()
                        } label: {
                            Label("Open Link", systemImage: payload.systemImageName)
                        }
                    }

                    Button {
                        onCopy(payload.copyableText, "Copied to clipboard")
                        dismiss()
                    } label: {
                        Label(
                            payload.kind.isWiFiPasswordAvailable ? "Copy Password" : "Copy Text",
                            systemImage: "doc.on.doc"
                        )
                    }
                }
            }
            .navigationTitle("QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private extension QRCodePayload.Kind {
    var isWiFiPasswordAvailable: Bool {
        if case .wifi(_, _, let password, _) = self {
            return password?.isEmpty == false
        }
        return false
    }
}

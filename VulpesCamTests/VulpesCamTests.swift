import AVFoundation
import ImageIO
import UIKit
import XCTest
@testable import VulpesCam

final class VulpesCamTests: XCTestCase {
    func testLensFocalLengthsAndPhysicalDevices() {
        XCTAssertEqual(LensOption.ultraWide.focalLengthMM, 13)
        XCTAssertEqual(LensOption.ultraWide.physicalDeviceType, .builtInUltraWideCamera)

        XCTAssertEqual(LensOption.wide24.focalLengthMM, 24)
        XCTAssertEqual(LensOption.wide24.physicalDeviceType, .builtInWideAngleCamera)
        XCTAssertEqual(LensOption.wide24.deviceZoomFactor, 1.0, accuracy: 0.001)

        XCTAssertEqual(LensOption.wide28.focalLengthMM, 28)
        XCTAssertEqual(LensOption.wide28.deviceZoomFactor, 28.0 / 24.0, accuracy: 0.001)

        XCTAssertEqual(LensOption.wide35.focalLengthMM, 35)
        XCTAssertEqual(LensOption.wide35.deviceZoomFactor, 35.0 / 24.0, accuracy: 0.001)

        XCTAssertEqual(LensOption.wide48.focalLengthMM, 48)
        XCTAssertEqual(LensOption.wide48.deviceZoomFactor, 2.0, accuracy: 0.001)

        XCTAssertEqual(LensOption.tele120.focalLengthMM, 120)
        XCTAssertEqual(LensOption.tele120.physicalDeviceType, .builtInTelephotoCamera)
    }

    func testShutterSpeedClampingAndFormatting() {
        let tooFast = ShutterSpeed.clamped(1.0 / 32000.0)
        XCTAssertEqual(tooFast.durationSeconds ?? 0, ShutterSpeed.minSeconds, accuracy: 0.000001)
        XCTAssertEqual(tooFast.displayString, "1/8000s")

        let tooSlow = ShutterSpeed.clamped(120.0)
        XCTAssertEqual(tooSlow.durationSeconds ?? 0, ShutterSpeed.maxSeconds, accuracy: 0.001)
        XCTAssertEqual(tooSlow.displayString, "30s")

        let bulb = ShutterSpeed.bulb
        XCTAssertTrue(bulb.isBulb)
        XCTAssertNil(bulb.durationSeconds)
        XCTAssertEqual(bulb.displayString, "BULB")
    }

    func testExposureSettingsClamping() {
        var settings = ExposureSettings()
        settings.iso = 99999
        settings.whiteBalanceKelvin = 100
        settings.whiteBalanceTint = 500
        settings.focusPosition = -2.0
        settings.clampAll()

        XCTAssertEqual(settings.iso, ExposureSettings.maxISO)
        XCTAssertEqual(settings.whiteBalanceKelvin, ExposureSettings.minKelvin)
        XCTAssertEqual(settings.whiteBalanceTint, ExposureSettings.maxTint)
        XCTAssertEqual(settings.focusPosition, ExposureSettings.minFocus)

        settings.iso = 1
        settings.whiteBalanceKelvin = 20000
        settings.whiteBalanceTint = -300
        settings.focusPosition = 3.5
        settings.clampAll()

        XCTAssertEqual(settings.iso, ExposureSettings.minISO)
        XCTAssertEqual(settings.whiteBalanceKelvin, ExposureSettings.maxKelvin)
        XCTAssertEqual(settings.whiteBalanceTint, ExposureSettings.minTint)
        XCTAssertEqual(settings.focusPosition, ExposureSettings.maxFocus)
    }

    func testCaptureFormatsAndCodecs() {
        XCTAssertTrue(CaptureFormat.heif.isPhoto)
        XCTAssertTrue(CaptureFormat.proRAW12.isProRAW)
        XCTAssertEqual(CaptureFormat.proRAW12.targetPhotoMegapixels, 12)
        XCTAssertEqual(CaptureFormat.proRAW48.targetPhotoMegapixels, 48)
        XCTAssertTrue(CaptureFormat.video4KHEVC.isVideo)
        XCTAssertEqual(CaptureFormat.video4KHEVC.videoCodec, .hevc)
        XCTAssertEqual(CaptureFormat.video4KProRes.videoCodec, .proRes422)
    }

    func testMacroModeAndPhysicalSensorRequirement() {
        XCTAssertEqual(MacroMode.allCases, [.auto, .on, .off])

        var exposure = ExposureSettings()
        XCTAssertFalse(exposure.requiresPhysicalSensor)

        exposure.isManualExposure = true
        XCTAssertTrue(exposure.requiresPhysicalSensor)

        exposure.isManualExposure = false
        exposure.isManualWhiteBalance = true
        XCTAssertTrue(exposure.requiresPhysicalSensor)

        exposure.isManualWhiteBalance = false
        exposure.isManualFocus = true
        XCTAssertTrue(exposure.requiresPhysicalSensor)
    }

    func testFlashModeCycleAndAVMapping() {
        XCTAssertEqual(FlashMode.auto.next(), .on)
        XCTAssertEqual(FlashMode.on.next(), .off)
        XCTAssertEqual(FlashMode.off.next(), .auto)
        XCTAssertEqual(FlashMode.auto.avFlashMode, .auto)
        XCTAssertEqual(FlashMode.on.avFlashMode, .on)
        XCTAssertEqual(FlashMode.off.avFlashMode, .off)
    }

    func testStage2PhotoFormatsAndResolutions() {
        XCTAssertTrue(PhotoFormatKind.p0RAW.includesRAW)
        XCTAssertTrue(PhotoFormatKind.proRAW.isProRAW)
        XCTAssertTrue(PhotoFormatKind.rawPlusHEIF.includesProcessedHEIF)
        XCTAssertFalse(PhotoFormatKind.heif.includesRAW)
        XCTAssertEqual(PhotoResolution.allCases.map(\.label), ["12MP", "24MP", "48MP"])
    }

    func testShutterAngleAndNativeBaseISO() {
        let shutter180At24 = ShutterSpeed.fromShutterAngle(180.0, fps: 24.0)
        XCTAssertEqual(shutter180At24.durationSeconds ?? 0, 1.0 / 48.0, accuracy: 0.0001)
        XCTAssertEqual(shutter180At24.compactFractionString, "1/48")

        XCTAssertTrue(ExposureSettings.isNativeBaseISO(100))
        XCTAssertTrue(ExposureSettings.isNativeBaseISO(400))
        XCTAssertTrue(ExposureSettings.isNativeBaseISO(800))
        XCTAssertFalse(ExposureSettings.isNativeBaseISO(320))

        var exp = ExposureSettings()
        exp.evBias = 9.0
        exp.clampAll()
        XCTAssertEqual(exp.evBias, 3.0)
        exp.evBias = -9.0
        exp.clampAll()
        XCTAssertEqual(exp.evBias, -3.0)
    }

    func testCinemaTelemetryFormatting() {
        XCTAssertEqual(CinemaTelemetryFormatter.formatTimecode(seconds: 3661.5, fps: 24.0), "01:01:01:12")
        let countdown = CinemaTelemetryFormatter.formatStorageCountdown(
            availableBytes: 3600 * 12_500_000,
            bytesPerSecond: 12_500_000
        )
        XCTAssertEqual(countdown, "01:00:00")
        XCTAssertEqual(VideoFrameRate.fps23_98.label, "23.98")
        XCTAssertEqual(VideoFrameRate.fps240.label, "240")
    }

    func testPortraitToSensorPointMapping() {
        // Portrait top-left (0, 0) -> sensor (0, 1)
        let topLeft = CameraEngine.sensorPoint(fromPortraitNormalized: CGPoint(x: 0.0, y: 0.0))
        XCTAssertEqual(topLeft.x, 0.0, accuracy: 0.001)
        XCTAssertEqual(topLeft.y, 1.0, accuracy: 0.001)

        // Portrait top-right (1, 0) -> sensor (0, 0)
        let topRight = CameraEngine.sensorPoint(fromPortraitNormalized: CGPoint(x: 1.0, y: 0.0))
        XCTAssertEqual(topRight.x, 0.0, accuracy: 0.001)
        XCTAssertEqual(topRight.y, 0.0, accuracy: 0.001)

        // Portrait center (0.5, 0.5) -> sensor (0.5, 0.5)
        let center = CameraEngine.sensorPoint(fromPortraitNormalized: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(center.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(center.y, 0.5, accuracy: 0.001)
    }

    @MainActor
    func testDeviceOrientationAngles() {
        XCTAssertEqual(DeviceOrientationObserver.rotationAngle(for: .portrait).degrees, 0, accuracy: 0.01)
        XCTAssertEqual(DeviceOrientationObserver.rotationAngle(for: .landscapeLeft).degrees, 90, accuracy: 0.01)
        XCTAssertEqual(DeviceOrientationObserver.rotationAngle(for: .landscapeRight).degrees, -90, accuracy: 0.01)
        XCTAssertEqual(DeviceOrientationObserver.rotationAngle(for: .portraitUpsideDown).degrees, 180, accuracy: 0.01)

        XCTAssertEqual(DeviceOrientationObserver.videoRotationAngle(for: .portrait), 90, accuracy: 0.01)
        XCTAssertEqual(DeviceOrientationObserver.videoRotationAngle(for: .landscapeLeft), 0, accuracy: 0.01)
        XCTAssertEqual(DeviceOrientationObserver.videoRotationAngle(for: .landscapeRight), 180, accuracy: 0.01)
        XCTAssertFalse(DeviceOrientationObserver.isValidInterfaceOrientation(.faceUp))
    }

    func testCubeLUTParserAndBuiltInLUT() throws {
        let sampleCube = """
        TITLE "Test 2x2x2"
        LUT_3D_SIZE 2
        0.0 0.0 0.0
        1.0 0.0 0.0
        0.0 1.0 0.0
        1.0 1.0 0.0
        0.0 0.0 1.0
        1.0 0.0 1.0
        0.0 1.0 1.0
        1.0 1.0 1.0
        """
        let parsed = try CubeLUTParser.parse(contents: sampleCube, name: "Fallback")
        XCTAssertEqual(parsed.name, "Test 2x2x2")
        XCTAssertEqual(parsed.dimension, 2)
        XCTAssertEqual(parsed.data.count, 2 * 2 * 2 * 4 * MemoryLayout<Float>.size)

        let builtIn = CubeLUTParser.builtInRec709LUT()
        XCTAssertEqual(builtIn.dimension, 16)
        XCTAssertEqual(builtIn.data.count, 16 * 16 * 16 * 4 * MemoryLayout<Float>.size)

        let bundled = CubeLUTParser.loadBundledLUTs()
        XCTAssertEqual(bundled.count, 4)
        let names = Set(bundled.map(\.name))
        XCTAssertTrue(names.contains("Kodak Portra 400"))
        XCTAssertTrue(names.contains("Kodak Ektar 100"))
        XCTAssertTrue(names.contains("Ilford HP5 Plus 400"))
    }

    func testMonitoringSettingsAndAccessoryProfiles() {
        let monitoring = MonitoringSettings()
        XCTAssertFalse(monitoring.focusPeakingEnabled)
        XCTAssertFalse(monitoring.falseColorEnabled)
        XCTAssertFalse(monitoring.zebrasEnabled)
        XCTAssertEqual(monitoring.zebraSkinThreshold, 0.70, accuracy: 0.001)
        XCTAssertEqual(monitoring.zebraHighlightThreshold, 0.95, accuracy: 0.001)
        XCTAssertEqual(AnamorphicDesqueeze.x133.factor, 1.33, accuracy: 0.001)
        XCTAssertEqual(AnamorphicDesqueeze.x155.factor, 1.55, accuracy: 0.001)
        XCTAssertEqual(AspectRatioMatte.scope239.ratio ?? 0, 2.39, accuracy: 0.001)
    }

    func testStage4PresetBankDefaults() {
        let c1 = ShootingPreset.factoryDefault(for: .c1)
        XCTAssertEqual(c1.captureMode, .photo)
        XCTAssertEqual(c1.photoFormatKind, .p0RAW)
        XCTAssertEqual(c1.isoCeiling, 1600)
        XCTAssertEqual(c1.exposure.shutterSpeed, .seconds(1.0 / 500.0))
        XCTAssertTrue(c1.exposure.isManualFocus)

        let c2 = ShootingPreset.factoryDefault(for: .c2)
        XCTAssertEqual(c2.photoFormatKind, .proRAW)
        XCTAssertEqual(c2.photoResolution, .mp48)
        XCTAssertTrue(c2.antiShakeShutter)
        XCTAssertEqual(c2.shutterFloorSeconds ?? 0, 1.0 / 15.0, accuracy: 0.0001)

        let c3 = ShootingPreset.factoryDefault(for: .c3)
        XCTAssertEqual(c3.captureMode, .video)
        XCTAssertEqual(c3.videoFrameRate, .fps24)
        XCTAssertTrue(c3.exposure.isShutterAngleLocked)
        XCTAssertEqual(c3.exposure.shutterAngleDegrees, 180.0, accuracy: 0.001)
        XCTAssertEqual(c3.monitoring.colorProfile, .appleLog)
        XCTAssertEqual(c3.monitoring.activeLUTName, "Vulpes Film 709")
        XCTAssertEqual(c3.monitoring.lutApplicationMode, .monitorOnly)
    }

    func testSessionPersistenceAndInactivityReset() {
        let suiteName = "com.vulpescam.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let persistence = SessionPersistence(defaults: defaults)
        var prefs = RetainedCameraPreferences()
        prefs.photoFormatKind = .proRAW
        prefs.photoResolution = .mp48
        prefs.monitoring.activeLUTName = "Kodak Portra 400"
        persistence.saveRetainedPreferences(prefs)

        let loaded = persistence.loadRetainedPreferences()
        XCTAssertEqual(loaded.photoFormatKind, .proRAW)
        XCTAssertEqual(loaded.photoResolution, .mp48)
        XCTAssertEqual(loaded.monitoring.activeLUTName, "Kodak Portra 400")

        let t0 = Date(timeIntervalSince1970: 1_000_000)
        persistence.recordBackgroundTimestamp(t0)
        XCTAssertFalse(persistence.shouldResetEphemeralState(now: t0.addingTimeInterval(60), threshold: 300))
        XCTAssertTrue(persistence.shouldResetEphemeralState(now: t0.addingTimeInterval(301), threshold: 300))
    }

    func testAstroSettingsDefaults() {
        let astro = AstroSettings()
        XCTAssertFalse(astro.isBlackoutEnabled)
        XCTAssertEqual(astro.intervalSeconds, 5.0, accuracy: 0.001)
        XCTAssertEqual(astro.totalShots, 20)
    }

    func testGravityOrientationMapping() {
        XCTAssertEqual(
            DeviceOrientationObserver.orientation(fromGravityX: 0.0, y: -1.0, z: 0.0),
            .portrait
        )
        XCTAssertEqual(
            DeviceOrientationObserver.orientation(fromGravityX: 0.0, y: 1.0, z: 0.0),
            .portraitUpsideDown
        )
        XCTAssertEqual(
            DeviceOrientationObserver.orientation(fromGravityX: -1.0, y: 0.0, z: 0.0),
            .landscapeLeft
        )
        XCTAssertEqual(
            DeviceOrientationObserver.orientation(fromGravityX: 1.0, y: 0.0, z: 0.0),
            .landscapeRight
        )
        // Flat face-up or inside hysteresis deadband preserves previous orientation (returns nil)
        XCTAssertNil(DeviceOrientationObserver.orientation(fromGravityX: 0.0, y: 0.0, z: -1.0))
        XCTAssertNil(DeviceOrientationObserver.orientation(fromGravityX: 0.3, y: -0.3, z: 0.0))
    }

    func testLeafShutterSpec() {
        XCTAssertEqual(LeafShutterSpec.totalDuration, 0.100, accuracy: 0.0001)
        XCTAssertEqual(LeafShutterSpec.keyTimes.map(\.doubleValue), [0.0, 0.25, 0.60, 1.0])
    }

    func testQRCodePayloadParsing() {
        let web = QRCodePayload(rawString: "https://example.com/menu?table=4")
        XCTAssertEqual(web.actionURL?.absoluteString, "https://example.com/menu?table=4")
        XCTAssertEqual(web.displayTitle, "example.com/menu")
        XCTAssertEqual(web.subtitle, "Open in Browser")

        let tel = QRCodePayload(rawString: "tel:+15551234567")
        XCTAssertEqual(tel.actionURL?.scheme, "tel")
        XCTAssertEqual(tel.subtitle, "Open Link")

        let wifi = QRCodePayload(rawString: #"WIFI:T:WPA;S:Studio\;Guest;P:pass\:word;H:true;;"#)
        if case .wifi(let ssid, let security, let password, let isHidden) = wifi.kind {
            XCTAssertEqual(ssid, "Studio;Guest")
            XCTAssertEqual(security, "WPA")
            XCTAssertEqual(password, "pass:word")
            XCTAssertTrue(isHidden)
        } else {
            XCTFail("Expected Wi-Fi payload")
        }
        XCTAssertEqual(wifi.copyableText, "pass:word")

        let text = QRCodePayload(rawString: "Serial: VC-2026-0042")
        XCTAssertNil(text.actionURL)
        XCTAssertEqual(text.kind, .text("Serial: VC-2026-0042"))
        XCTAssertEqual(text.copyableText, "Serial: VC-2026-0042")
    }

    func testVideoRotationAngleBackAndFrontCamera() {
        XCTAssertEqual(DeviceOrientationObserver.videoRotationAngle(for: .portrait, isFrontCamera: false), 90)
        XCTAssertEqual(DeviceOrientationObserver.videoRotationAngle(for: .portraitUpsideDown, isFrontCamera: false), 270)
        XCTAssertEqual(DeviceOrientationObserver.videoRotationAngle(for: .landscapeLeft, isFrontCamera: false), 0)
        XCTAssertEqual(DeviceOrientationObserver.videoRotationAngle(for: .landscapeRight, isFrontCamera: false), 180)

        XCTAssertEqual(DeviceOrientationObserver.videoRotationAngle(for: .portrait, isFrontCamera: true), 90)
        XCTAssertEqual(DeviceOrientationObserver.videoRotationAngle(for: .landscapeLeft, isFrontCamera: true), 180)
        XCTAssertEqual(DeviceOrientationObserver.videoRotationAngle(for: .landscapeRight, isFrontCamera: true), 0)
    }

    func testBakeLookPreservesPortraitOrientation() throws {
        guard let renderer = MetalViewfinderRenderer() else {
            throw XCTSkip("Metal device unavailable in this test environment")
        }

        // Create a landscape 120x60 bitmap tagged with EXIF Orientation 6 (90° CW -> 60x120 portrait)
        let width = 120
        let height = 60
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cgImage = ctx.makeImage() else {
            XCTFail("Failed to create test CGImage")
            return
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, "public.jpeg" as CFString, 1, nil) else {
            XCTFail("Failed to create CGImageDestination")
            return
        }
        let props: [CFString: Any] = [kCGImagePropertyOrientation: 6]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let bakedData = renderer.bakeLookIfNeeded(
            imageData: mutableData as Data,
            lut: CubeLUTParser.builtInRec709LUT(),
            halation: false,
            grain: false
        )

        guard let bakedImage = UIImage(data: bakedData) else {
            XCTFail("Failed to decode baked image")
            return
        }
        XCTAssertGreaterThan(bakedImage.size.height, bakedImage.size.width)
    }
}

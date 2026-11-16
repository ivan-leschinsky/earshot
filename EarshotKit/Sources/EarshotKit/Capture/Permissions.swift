@preconcurrency import AVFoundation
import Foundation

/// Whether the owner let Earshot hear a source.
public enum PermissionState: Sendable, Equatable {
    case granted
    case denied
    case notAsked
    /// System audio only: this macOS has no TCC call to ask (ADR-0012). The tap just records silence if denied.
    case unknown
}

/// Microphone and "System Audio Recording" access: read the state, show the system prompt.
public enum Permissions {
    public static func state(_ source: Source) -> PermissionState {
        switch source {
        case .microphone:
            return switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: .granted
            case .notDetermined: .notAsked
            default: .denied
            }
        case .system:
            guard let preflight = TCC.preflight() else { return .unknown }
            return switch preflight(TCC.audioCapture, nil) {
            case 0: .granted
            case 1: .denied
            default: .notAsked
            }
        }
    }

    /// Shows the system prompt when the owner was never asked. Returns whether access is granted now.
    public static func request(_ source: Source) async -> Bool {
        switch source {
        case .microphone:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .system:
            // Unknown: let the tap try; the system shows its own prompt when recording starts.
            guard let request = TCC.request() else { return true }
            return await withCheckedContinuation { continuation in
                request(TCC.audioCapture, nil) { continuation.resume(returning: $0) }
            }
        }
    }
}

/// Private TCC calls: the only way to read or request "System Audio Recording" (ADR-0012).
private enum TCC {
    typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    static var audioCapture: CFString { "kTCCServiceAudioCapture" as CFString }

    static func preflight() -> Preflight? { symbol("TCCAccessPreflight") }
    static func request() -> Request? { symbol("TCCAccessRequest") }

    private static func symbol<T>(_ name: String) -> T? {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW),
            let pointer = dlsym(handle, name)
        else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }
}

import Foundation
import CoreLocation

// MARK: - 현재 위치 한 번 받기 (추적하지 않음)

/// 버튼을 눌렀을 때만 위치를 한 번 받아요. 계속 추적하거나 백그라운드에서 받지 않아요.
final class OneTimeLocation: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    enum Failure: Error {
        case denied          // 위치 권한 거절·제한
        case notConfigured   // 앱에 위치 권한 설명 문구가 없음 (Playgrounds 기능에 추가 필요)
        case unavailable     // 위치를 받지 못함
    }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?

    @MainActor
    func request() async throws -> CLLocation {
        // 설명 문구가 없으면 iOS가 권한 창을 띄우지 않아 기다리기만 하게 돼요
        guard Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil else {
            throw Failure.notConfigured
        }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            throw Failure.denied
        default:
            break
        }
        continuation?.resume(throwing: Failure.unavailable)   // 이전 요청이 남아 있으면 정리
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer   // 도시를 고르는 데는 대략적인 위치면 충분해요
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()   // 대답은 locationManagerDidChangeAuthorization으로 와요
            } else {
                manager.requestLocation()
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard continuation != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            finish(.failure(Failure.denied))
        default:
            break   // 아직 대답하지 않음
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        finish(.success(location))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(.failure(Failure.unavailable))
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}

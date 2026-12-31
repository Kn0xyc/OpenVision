import Foundation
import CoreLocation

@MainActor
final class EdithPace: NSObject, CLLocationManagerDelegate {
    static let shared = EdithPace()
    private let manager = CLLocationManager()
    private var last: CLLocation?
    private var distance: CLLocationDistance = 0
    private var nextKilometer = 1000.0
    private var announce: ((String) -> Void)?
    private(set) var active = false
    private var chronoStart: Date?
    private var laps: [TimeInterval] = []

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.activityType = .fitness
        manager.distanceFilter = 8
    }

    func start(announce: @escaping (String) -> Void) -> String {
        let status = manager.authorizationStatus
        if status == .notDetermined { manager.requestWhenInUseAuthorization() }
        guard status == .authorizedWhenInUse || status == .authorizedAlways || status == .notDetermined else {
            return "La localisation est refusée. Le suivi d’allure ne démarre pas."
        }
        self.announce = announce
        last = nil
        distance = 0
        nextKilometer = 1000
        active = true
        manager.startUpdatingLocation()
        return "Suivi d’allure démarré. Les pauses sont exclues. Dis « Arrête l’allure » pour stopper. Aucun suivi permanent."
    }

    func startRide(announce: @escaping (String) -> Void) -> String {
        let started = start(announce: announce)
        if started.contains("refusé") || started.contains("refuse") { return started }
        return "Suivi vélo démarré sur demande. Les pauses sont exclues. Aucun capteur Oakley ou Garmin n’est lu."
    }

    func startChrono() -> String {
        chronoStart = Date()
        laps = []
        return "Chronomètre démarré. Dis « Temps intermédiaire » ou « Arrête le chrono »."
    }

    func lap() -> String {
        guard let chronoStart else { return "Aucun chronomètre en cours." }
        let elapsed = Date().timeIntervalSince(chronoStart)
        laps.append(elapsed)
        return "Intermédiaire \(laps.count) : \(Int(elapsed)) secondes."
    }

    func stopChrono() -> String {
        guard let chronoStart else { return "Aucun chronomètre en cours." }
        let elapsed = Int(Date().timeIntervalSince(chronoStart))
        self.chronoStart = nil
        return "Chronomètre arrêté à \(elapsed) secondes. \(laps.count) intermédiaire(s)."
    }

    func stop() -> String {
        active = false
        manager.stopUpdatingLocation()
        let meters = Int(distance)
        announce = nil
        return "Suivi arrêté. Distance retenue hors pauses : \(meters) mètres."
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard self.active, let point = locations.last, point.horizontalAccuracy >= 0, point.horizontalAccuracy < 40 else { return }
            if point.speed >= 0 && point.speed < 0.4 { self.last = point; return }
            if let last = self.last {
                let delta = point.distance(from: last)
                if delta > 0 && delta < 80 { self.distance += delta }
            }
            self.last = point
            if self.distance >= self.nextKilometer {
                let km = Int(self.nextKilometer / 1000)
                self.nextKilometer += 1000
                self.announce?("Kilomètre \(km). Distance \(Int(self.distance)) mètres.")
            }
        }
    }
}

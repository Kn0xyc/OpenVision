import Foundation
import UIKit

enum EdithHardware {
    @MainActor
    static func spokenMatrix() -> String {
        let glasses = GlassesManager.shared
        let registered = glasses.isRegistered
        let camera: String
        if glasses.isStreaming {
            camera = "disponible, flux actif"
        } else if registered {
            camera = "inconnu, lunettes enregistrées mais flux inactif"
        } else {
            camera = "inconnu, lunettes non enregistrées"
        }
        let photo = UserDefaults.standard.object(forKey: "edith.detail") as? Bool ?? true
        let photoState = registered ? (photo ? "restreint, photo HD demandée seulement hors vidéo" : "restreint, photo HD coupée dans les réglages") : "inconnu"
        let audio = registered ? "inconnu hors session réelle" : "inconnu"
        let captions = registered ? "restreint, transcription Meta seulement si le module répond" : "inconnu"
        let invocation = "Hey Meta n’est pas un réveil tiers libre. Invocation locale seulement si le SDK l’expose."
        let buttons = UserDefaults.standard.bool(forKey: "edith.gestures") ? "restreint, gestes activés, aucune action sensible" : "restreint, gestes coupés par défaut"
        let touch = registered ? "inconnu sans événement tactile reçu" : "inconnu"
        let motion = registered ? "inconnu sans mesure DAT reçue" : "inconnu"
        let wear = glasses.hardware.contains("port inconnu") || glasses.hardware.contains("déconnect") ? "inconnu" : glasses.hardware
        let battery = glasses.hardware.contains("Batterie inconnue") || glasses.hardware.contains("déconnect") ? "inconnu" : glasses.hardware
        return [
            "Caméra : \(camera).",
            "Photo HD : \(photoState).",
            "Audio : \(audio).",
            "Transcription : \(captions).",
            "Invocations : \(invocation)",
            "Boutons : \(buttons).",
            "Tactile : \(touch).",
            "Mouvement : \(motion).",
            "Port : \(wear).",
            "Batterie : \(battery).",
            "Aucune valeur par défaut n’est substituée à un capteur absent."
        ].joined(separator: " ")
    }

    @MainActor
    static func spokenLifecycle() -> String {
        let glasses = GlassesManager.shared
        var parts = [
            glasses.isRegistered ? "Lunettes enregistrées." : "Premier démarrage ou lunettes non enregistrées.",
            glasses.connectedDevice == nil ? "Aucune liaison Bluetooth active." : "Liaison appareil présente.",
            glasses.isStreaming ? "Flux caméra actif." : "Flux caméra inactif.",
            glasses.pausedByWear ? "Lunettes retirées, vidéo en pause." : "Pas de pause au retrait en cours.",
            glasses.hardware,
            EdithPrivacy.offline ? "Mode sans réseau actif." : "Réseau de l’app autorisé selon les consentements.",
            UIApplication.shared.applicationState == .active ? "App au premier plan." : "App hors premier plan ou verrouillée."
        ]
        if !glasses.powerAlert.isEmpty { parts.append(glasses.powerAlert) }
        parts.append("Une seule session micro. Un appel, Siri ou un autre lecteur interrompt l’écoute. Pas de capture téléphone cachée. Hey Meta n’est pas un réveil tiers. Étui, extinction et arrêt forcé se confirment seulement sur l’appareil.")
        return parts.joined(separator: " ")
    }
}

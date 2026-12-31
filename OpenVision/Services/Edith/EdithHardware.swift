import Foundation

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
}

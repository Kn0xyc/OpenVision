import Foundation
import SwiftUI
#if canImport(Translation)
import Translation
#endif

@MainActor
final class EdithTranslate: ObservableObject {
    static let shared = EdithTranslate()
    #if canImport(Translation)
    @Published var configuration: TranslationSession.Configuration?
    #endif
    private var pending: CheckedContinuation<String, Error>?
    private var sourceText = ""

    func translate(_ text: String, from: String, to: String) async -> String {
        let slice = String(text.prefix(400))
        #if canImport(Translation)
        if #available(iOS 26.0, *) {
            do {
                let session = TranslationSession(
                    installedSource: Locale.Language(identifier: from),
                    target: Locale.Language(identifier: to)
                )
                let response = try await session.translate(slice)
                return response.targetText
            } catch {
                return unavailable(from: from, to: to, original: text)
            }
        }
        if #available(iOS 18.0, *) {
            do {
                return try await withCheckedThrowingContinuation { continuation in
                    pending?.resume(throwing: CancellationError())
                    pending = continuation
                    sourceText = slice
                    configuration = TranslationSession.Configuration(
                        source: Locale.Language(identifier: from),
                        target: Locale.Language(identifier: to)
                    )
                }
            } catch {
                configuration = nil
                return unavailable(from: from, to: to, original: text)
            }
        }
        #endif
        return "Traduction locale indisponible. Texte original : \(String(text.prefix(180)))"
    }

    #if canImport(Translation)
    @available(iOS 18.0, *)
    func handle(_ session: TranslationSession) async {
        guard let continuation = pending else { return }
        pending = nil
        do {
            let response = try await session.translate(sourceText)
            continuation.resume(returning: response.targetText)
        } catch {
            continuation.resume(throwing: error)
        }
        configuration = nil
    }
    #endif

    private func unavailable(from: String, to: String, original: String) -> String {
        "Traduction hors ligne indisponible pour \(from) vers \(to). Installe les langues sur l’iPhone. Texte original conservé : \(String(original.prefix(180)))"
    }
}

struct EdithTranslationHost: View {
    @ObservedObject private var bridge = EdithTranslate.shared

    var body: some View {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .translationTask(bridge.configuration) { session in
                    await bridge.handle(session)
                }
        } else {
            EmptyView()
        }
        #else
        EmptyView()
        #endif
    }
}

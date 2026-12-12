import Foundation

/// The few native strings the SDK shows itself (the load error overlay). Everything else is the web page.
struct ChatStrings {
    let loadFailed: String
    let retry: String
    let close: String
    let ok: String
    let cancel: String

    static func forLanguage(_ language: Soft10Language?) -> ChatStrings {
        switch language ?? .en {
        case .az:
            return ChatStrings(loadFailed: "Çat yüklənmədi. İnternet bağlantısını yoxlayın.", retry: "Yenidən cəhd et", close: "Bağla", ok: "OK", cancel: "Ləğv et")
        case .tr:
            return ChatStrings(loadFailed: "Sohbet yüklenemedi. İnternet bağlantınızı kontrol edin.", retry: "Tekrar dene", close: "Kapat", ok: "Tamam", cancel: "İptal")
        case .ru:
            return ChatStrings(loadFailed: "Не удалось загрузить чат. Проверьте подключение к интернету.", retry: "Повторить", close: "Закрыть", ok: "OK", cancel: "Отмена")
        case .en:
            return ChatStrings(loadFailed: "The chat could not be loaded. Check your internet connection.", retry: "Try again", close: "Close", ok: "OK", cancel: "Cancel")
        }
    }
}

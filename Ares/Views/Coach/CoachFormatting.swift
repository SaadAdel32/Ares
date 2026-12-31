import Foundation

// Dates and weekday names for the AI Coach in the app's chosen language
// (Profile → Language), which can differ from the phone's language.
extension CoachText {
    /// The app's language as a locale. Arabic uses Western digits, like the
    /// rest of the app.
    static var locale: Locale {
        switch UserDefaults.standard.string(forKey: "appLanguage") {
        case "ar": return Locale(identifier: "ar@numbers=latn")
        case "en": return Locale(identifier: "en")
        default: return Locale.autoupdatingCurrent
        }
    }

    static var isRightToLeft: Bool { locale.language.characterDirection == .rightToLeft }

    static var calendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = locale
        return calendar
    }

    static func date(_ date: Date, time: Date.FormatStyle.TimeStyle = .omitted) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: time).locale(locale))
    }

    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }

    static func dayMonth(_ date: Date) -> String {
        date.formatted(Date.FormatStyle().day().month(.abbreviated).locale(locale))
    }

    static func weekdayTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle().weekday(.wide).hour().minute().locale(locale))
    }
}

import Foundation

// Inside another app, the strings are copied as ShelfTabs.strings so they don't collide with that app's own.
package nonisolated func loc(_ key: String) -> String {
    let value = Bundle.main.localizedString(forKey: key, value: key, table: "ShelfTabs")
    return value != key ? value : Bundle.main.localizedString(forKey: key, value: key, table: nil)
}

package nonisolated func loc(_ key: String, _ args: CVarArg...) -> String {
    String(format: loc(key), locale: Locale.current, arguments: args)
}

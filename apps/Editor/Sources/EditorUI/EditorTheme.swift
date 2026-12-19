@_exported import DotfilesUI

public typealias EditorThemePalette = DotfilesThemePalette
public typealias EditorThemeMonitor = DotfilesThemeMonitor

public extension DotfilesThemePalette {
    var asEditorPalette: DotfilesThemePalette { self }
}

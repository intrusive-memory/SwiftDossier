import CoreText
import Dossier
import DossierCore
import SwiftUI

#if canImport(AppKit)
  import AppKit
#elseif canImport(UIKit)
  import UIKit
#endif

/// The page's look for SwiftUI: colors from `tokens.json`, the file the page's CSS is generated
/// from, and the page's serif. View and Edit then can't drift apart.
enum DossierTheme {
  static let background = color("background")
  static let surface = color("surface")
  static let text = color("text")
  static let textBody = color("textBody")
  static let textMuted = color("textMuted")
  static let border = color("border")
  static let borderControl = color("borderControl")
  static let borderDashed = color("borderDashed")
  static let accent = color("accent")
  static let done = color("done")
  static let danger = color("danger")
  static let bannerBackground = color("bannerBackground")

  static let controlRadius: CGFloat = 6
  static let cardRadius: CGFloat = 8

  /// The page's serif, for section titles. The system's serif when the font can't be registered.
  static func serif(size: CGFloat) -> Font {
    isSerifRegistered ? .custom("InstrumentSerif-Regular", size: size, relativeTo: .title2) : .system(size: size, design: .serif)
  }

  static let isSerifRegistered: Bool = {
    guard
      let url = DossierResources.bundle.resourceURL?
        .appendingPathComponent("template/fonts/instrument-serif/InstrumentSerif-Regular-Latin.woff2")
    else { return false }
    CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    let font = CTFontCreateWithName("InstrumentSerif-Regular" as CFString, 12, nil)
    return CTFontCopyPostScriptName(font) as String == "InstrumentSerif-Regular"
  }()

  // MARK: Tokens

  /// `color.<scheme>` of `tokens.json`; empty when it can't be read.
  static let tokens: [String: [String: String]] = {
    guard let url = DossierResources.bundle.resourceURL?.appendingPathComponent("data/tokens.json"),
      let data = try? Data(contentsOf: url),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let colors = root["color"] as? [String: Any]
    else { return [:] }
    return colors.compactMapValues { ($0 as? [String: Any])?.compactMapValues { $0 as? String } }
  }()

  /// `#rrggbb` as components from 0 to 1.
  static func components(_ hex: String) -> (red: Double, green: Double, blue: Double)? {
    guard hex.hasPrefix("#"), hex.count == 7, let value = Int(hex.dropFirst(), radix: 16) else { return nil }
    return (Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
  }

  private static func color(_ name: String) -> Color {
    guard let light = tokens["light"]?[name].flatMap(components), let dark = tokens["dark"]?[name].flatMap(components)
    else { return .primary }
    #if canImport(AppKit)
      return Color(
        nsColor: NSColor(name: nil) { appearance in
          let part = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
          return NSColor(srgbRed: part.red, green: part.green, blue: part.blue, alpha: 1)
        })
    #else
      return Color(
        uiColor: UIColor { traits in
          let part = traits.userInterfaceStyle == .dark ? dark : light
          return UIColor(red: part.red, green: part.green, blue: part.blue, alpha: 1)
        })
    #endif
  }
}

import Foundation
import SwiftReparto

/// A bundle measured against one tier (§8.3).
public struct CompletenessReport: Sendable, Equatable {
  /// What a tier asks of a row.
  public enum Level: String, Sendable, Equatable {
    /// The row must be satisfied for the bundle to be complete.
    case required
    /// The row is worth having.
    case recommended
    /// The row doesn't apply.
    case none
  }

  /// One row of `tiers.json`, with its state.
  public struct Row: Sendable, Equatable {
    /// The row's ID.
    public let id: String
    /// The row's display text.
    public let label: String
    /// What the tier asks of it.
    public let level: Level
    /// Whether the bundle satisfies it.
    public let isSatisfied: Bool
  }

  /// The tier measured against.
  public let tier: CastRole
  /// Every row of `tiers.json`, in its order.
  public let rows: [Row]

  /// The IDs of the unsatisfied required rows, in byte order.
  public var missingRequired: [String] {
    rows.filter { $0.level == .required && !$0.isSatisfied }.map(\.id)
      .sorted { $0.precedesInByteOrder($1) }
  }

  /// Whether every required row is satisfied.
  public var isComplete: Bool { missingRequired.isEmpty }
}

/// `tiers.json`, the table §8.3 tells implementations to read rather than restate: the tiers,
/// which of them are principal, and what each tier needs.
///
/// A **principal** (`lead`, `supporting`, `guest`, `narrator`, `costar` in format 3.0.0) is a
/// speaking role beyond the under-five limit, and only a principal gets a dossier (§8.3, DF-101).
/// An under-five or background member's completeness is checked against `CAST.md` and the
/// minor-cast folder (``MinorCastFolder``), never a bundle.
public struct TierTable: Decodable, Sendable {
  struct Row: Decodable, Sendable {
    let id: String
    let type: String
    let label: String
    let kind: String?
    let variants: [String]?
    let levels: [String: String]
  }

  /// Every tier, in the table's order.
  public let tiers: [CastRole]
  /// The tiers that get a dossier, in the table's order: `tiers.json`'s `principal` (§8.3).
  /// Before format 3.0.0 this list was `major` and left out `costar`.
  public let principal: [CastRole]
  let rows: [Row]

  /// The row IDs §8.3 checks for an under-five or background member, against `CAST.md` and the
  /// minor-cast folder. Every other row is `none` for those tiers.
  public static let voiceRowIDs: [String] = [
    "voicePrompt", "vox.1.7b", "vox.0.6b", "sample.neutral.1.7b", "sample.neutral.0.6b",
  ]

  /// Whether a tier is principal, and so gets a dossier (§8.3). `true` for `costar`.
  public func isPrincipal(_ tier: CastRole) -> Bool { principal.contains(tier) }

  /// The table bundled with this package, the pinned dossier-format's `data/tiers.json`.
  ///
  /// - Throws: ``DossierError/resourceUnreadable(_:)`` when the table can't be read.
  public static func bundled() throws -> TierTable { try loaded.get() }

  /// Whether a tier is principal in the bundled table (§8.3): `lead`, `supporting`, `guest`,
  /// `narrator` and `costar` are; `underfive` and `background` aren't.
  ///
  /// - Throws: ``DossierError/resourceUnreadable(_:)`` when the table can't be read.
  public static func isPrincipal(_ tier: CastRole) throws -> Bool { try bundled().isPrincipal(tier) }

  /// The level a row asks of a tier.
  func level(_ row: Row, _ tier: CastRole) throws -> CompletenessReport.Level {
    guard let text = row.levels[tier.rawValue], let level = CompletenessReport.Level(rawValue: text)
    else { throw DossierError.resourceUnreadable("tiers.json row \(row.id), tier \(tier.rawValue)") }
    return level
  }

  static let loaded: Result<TierTable, DossierError> = {
    guard let url = DossierCoreResources.bundle.url(forResource: "tiers", withExtension: "json"),
      let data = try? Data(contentsOf: url),
      let table = try? JSONDecoder().decode(TierTable.self, from: data)
    else { return .failure(.resourceUnreadable("tiers.json")) }
    return .success(table)
  }()
}

extension AssetKind {
  /// The variants `tiers.json` lists for this kind, the standard set `W-VARIANT` measures
  /// against (§8.1). `nil` when it lists none.
  ///
  /// - Throws: ``DossierError/resourceUnreadable(_:)`` when the table can't be read.
  package func standardVariants() throws -> [String]? {
    try TierTable.bundled().rows.first { row in
      row.variants != nil && row.kind.map(AssetKind.init(rawValue:)) == self
    }?.variants
  }
}

extension CastRole {
  /// What `tiers.json` asks of `CHARACTER.md` for this tier, by §8.3's check row IDs.
  ///
  /// - Throws: ``DossierError/resourceUnreadable(_:)`` when the table can't be read or lacks a row.
  package func descriptionLevels() throws -> (
    full: CompletenessReport.Level, short: CompletenessReport.Level, pronunciation: CompletenessReport.Level
  ) {
    let table = try TierTable.bundled()
    func level(_ id: String) throws -> CompletenessReport.Level {
      guard let row = table.rows.first(where: { $0.id == id })
      else { throw DossierError.resourceUnreadable("tiers.json row \(id), tier \(rawValue)") }
      return try table.level(row, self)
    }
    return (try level("description.full"), try level("description.short"), try level("pronunciation"))
  }
}

extension DossierBundle {
  /// Completeness against the member's tier. `nil` when there's no member or it has no
  /// `role`, where completeness isn't defined (§8.3), on version 1 (Appendix A), and on a
  /// location bundle (§16.4).
  ///
  /// For an under-five or background member this is the member's completeness, checked against
  /// `CAST.md` and the minor-cast folder, not this bundle (§8.3, DF-101): see
  /// ``completeness(tier:)``.
  public func completeness() throws -> CompletenessReport? {
    guard let role = member?.fields.role else { return nil }
    return try completeness(tier: role)
  }

  /// Completeness against a tier, from `tiers.json` (§8.3). `nil` on a version 1 manifest,
  /// to which completeness doesn't apply (Appendix A), and on a location bundle, which has no
  /// tier (§16.4).
  ///
  /// For a principal tier every row is checked against this bundle and its ``member``. For an
  /// under-five or background tier no row is checked against the bundle: the voice rows are
  /// checked against the member and its project's minor-cast folder, as
  /// ``MinorCastFolder/completeness(of:tier:)`` does, and every other row is `none` and
  /// unsatisfied.
  ///
  /// With no ``member``, the `voicePrompt` row is unsatisfied: no member has one, and no voice
  /// is hosted (DF-78), since no `voice` input can be current. For an under-five or background
  /// tier the minor-cast folder can't be found either, so every voice row is unsatisfied.
  ///
  /// - Throws: ``DossierError/unknownCheckRow(_:)`` for a check row with no implementation,
  ///   and ``DossierError/resourceUnreadable(_:)`` when the table can't be read.
  public func completeness(tier: CastRole) throws -> CompletenessReport? {
    guard manifest.manifestVersion == 2, !isLocation else { return nil }
    let table = try TierTable.bundled()
    guard table.isPrincipal(tier) else {
      return try MinorCastFolder.completeness(
        member: member, tier: tier, folder: member.map { MinorCastFolder(castDirectory: $0.castDirectory) })
    }
    let rows = try table.rows.map { row -> CompletenessReport.Row in
      let level = try table.level(row, tier)
      let satisfied: Bool
      switch row.type {
      case "asset": satisfied = isSatisfied(assetRow: row)
      case "check": satisfied = try isSatisfied(checkID: row.id)
      default: throw DossierError.resourceUnreadable("tiers.json row type \(row.type)")
      }
      return .init(id: row.id, label: row.label, level: level, isSatisfied: satisfied)
    }
    return CompletenessReport(tier: tier, rows: rows)
  }

  private func isSatisfied(assetRow row: TierTable.Row) -> Bool {
    let selected = manifest.assets.filter {
      $0.status == .selected && $0.kind == AssetKind(rawValue: row.kind ?? "")
    }
    guard let variants = row.variants else { return !selected.isEmpty }
    return variants.allSatisfy { variant in
      selected.contains { $0.variant?.hasSameBytes(as: variant) ?? false }
    }
  }

  /// §8.3's check rows, by ID.
  private func isSatisfied(checkID id: String) throws -> Bool {
    switch id {
    case "description.full": return hasSelectedDescription(sections: CharacterDocument.fullSections)
    case "description.short": return hasSelectedDescription(sections: CharacterDocument.shortSections)
    case "voicePrompt": return !(member?.fields.voicePrompt ?? "").isEmpty
    case "vox.1.7b": return isHosted || selectedVoxHolds("1.7b")
    case "vox.0.6b": return isHosted || selectedVoxHolds("0.6b")
    case "sample.neutral.1.7b": return hasNeutralSample(model: "1.7b") || hasHostedNeutralSample
    case "sample.neutral.0.6b": return hasNeutralSample(model: "0.6b") || hasHostedNeutralSample
    case "sample.range":
      return selectedSamples.filter { !($0.variant?.hasSameBytes(as: "neutral") ?? false) }.count >= 3
    case "pronunciation": return description?.hasNonEmptySection("Pronunciation") ?? false
    case "training.withLora":
      let hasLora = manifest.assets.contains { $0.kind == .lora && $0.status == .selected }
      return !hasLora || manifest.assets.contains { $0.kind == .training }
    default:
      throw DossierError.unknownCheckRow(id)
    }
  }

  private func hasSelectedDescription(sections: [String]) -> Bool {
    guard selectedAsset(kind: .description) != nil, let description else { return false }
    return sections.allSatisfy(description.hasSection)
  }

  private func selectedVoxHolds(_ size: String) -> Bool {
    guard let vox = selectedAsset(kind: .vox) else { return false }
    return vox.provenance.holds(size: size)
  }

  private var selectedSamples: [Asset] {
    manifest.assets.filter { $0.kind == .voiceSample && $0.status == .selected }
  }

  /// §8.3, DF-78: the voice is hosted when a selected sample has a current `voice` input. Then
  /// the `vox` rows are satisfied. Never with no member, which has no `voices` to hold the ID.
  private var isHosted: Bool { selectedSamples.contains(where: hasCurrentVoiceInput) }

  /// §8.3, DF-78: one selected `neutral` sample with a current `voice` input, whatever its
  /// `model`, satisfies both neutral rows. A sample made from a `vox` counts only for its size.
  private var hasHostedNeutralSample: Bool {
    selectedSamples.contains { ($0.variant?.hasSameBytes(as: "neutral") ?? false) && hasCurrentVoiceInput($0) }
  }

  private func hasNeutralSample(model: String) -> Bool {
    selectedSamples.contains {
      ($0.variant?.hasSameBytes(as: "neutral") ?? false) && ($0.model?.hasSameBytes(as: model) ?? false)
    }
  }
}

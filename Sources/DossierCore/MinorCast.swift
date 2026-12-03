import Foundation
import SwiftReparto

/// The minor-cast folder (§8.3, DF-102): `characters/minor-cast/` beside `CAST.md`, which holds the
/// voices of the under-five and background members. It isn't a bundle and has no manifest; its
/// files are found by name:
///
/// | Path, relative to the directory holding `CAST.md` | What |
/// |------|------|
/// | `characters/minor-cast/voice/<NAME>.vox` | The member's `.vox`. |
/// | `characters/minor-cast/voice/sample-<NAME>-neutral.m4a` | A neutral sample, model not named. |
/// | `characters/minor-cast/voice/sample-<NAME>-neutral-<model>.m4a` | A neutral sample made with `<model>`. |
///
/// Names compare as NFC strings, case-sensitively (§5.2). Any other file in the folder means
/// nothing to the format. Nothing here writes; a writer puts its files at ``voxURL(character:)``
/// and ``neutralSampleURL(character:model:)``.
public struct MinorCastFolder: Sendable, Equatable {
  /// The folder, relative to the directory holding `CAST.md`.
  public static let relativePath = "characters/minor-cast"
  /// The voice folder, relative to the directory holding `CAST.md`.
  public static let voiceRelativePath = "characters/minor-cast/voice"

  /// The directory holding `CAST.md`.
  public let castDirectory: URL

  /// The minor-cast folder of the project whose `CAST.md` is in `castDirectory`.
  public init(castDirectory: URL) {
    self.castDirectory = castDirectory
  }

  /// `characters/minor-cast/`.
  public var url: URL {
    castDirectory.appendingPathComponent("characters", isDirectory: true)
      .appendingPathComponent("minor-cast", isDirectory: true)
  }

  /// `characters/minor-cast/voice/`.
  public var voiceDirectory: URL { url.appendingPathComponent("voice", isDirectory: true) }

  // MARK: Names

  /// `<NAME>.vox`, with the name in NFC.
  public static func voxFileName(character: String) -> String {
    character.precomposedStringWithCanonicalMapping + ".vox"
  }

  /// `sample-<NAME>-neutral.m4a` with no model, or `sample-<NAME>-neutral-<model>.m4a`, in NFC.
  ///
  /// - Parameter model: The model, conventionally the size (`1.7b`) or the model's full name.
  ///   `nil` or empty names none. A model can't hold `/`.
  /// - Returns: `nil` when `model` holds `/`, which no file name can.
  public static func neutralSampleFileName(character: String, model: String? = nil) -> String? {
    let prefix = samplePrefix(character)
    guard let model, !model.isEmpty else { return prefix + ".m4a" }
    guard !model.contains("/") else { return nil }
    return prefix + "-" + model.precomposedStringWithCanonicalMapping + ".m4a"
  }

  /// Where a member's `.vox` goes: `characters/minor-cast/voice/<NAME>.vox`.
  public func voxURL(character: String) -> URL {
    voiceDirectory.appendingPathComponent(Self.voxFileName(character: character), isDirectory: false)
  }

  /// Where a member's neutral sample goes: `characters/minor-cast/voice/sample-<NAME>-neutral[-<model>].m4a`.
  ///
  /// - Returns: `nil` when `model` holds `/`.
  public func neutralSampleURL(character: String, model: String? = nil) -> URL? {
    Self.neutralSampleFileName(character: character, model: model).map {
      voiceDirectory.appendingPathComponent($0, isDirectory: false)
    }
  }

  /// What a file name in the voice folder says about a member's neutral sample.
  public enum NeutralSampleName: Sendable, Equatable {
    /// `sample-<NAME>-neutral.m4a`: no model named.
    case unnamedModel
    /// `sample-<NAME>-neutral-<model>.m4a`.
    case model(String)

    /// The model, or `nil` when none is named.
    public var model: String? {
      if case .model(let model) = self { return model }
      return nil
    }
  }

  /// Reads a file name as a member's neutral sample (§8.3): take off the prefix
  /// `sample-<NAME>-neutral` and the suffix `.m4a`; nothing left is ``NeutralSampleName/unnamedModel``,
  /// and `-` followed by a non-empty rest is ``NeutralSampleName/model(_:)``. Anything else is `nil`.
  /// Since `<NAME>` is known, a name with a hyphen in it is read correctly. Both compare as NFC
  /// strings, case-sensitively.
  public static func neutralSample(fileName: String, character: String) -> NeutralSampleName? {
    let name = Array(fileName.precomposedStringWithCanonicalMapping.utf8)
    let prefix = Array(samplePrefix(character).utf8)
    let suffix = Array(".m4a".utf8)
    guard name.count >= prefix.count + suffix.count, name.starts(with: prefix), name.suffix(suffix.count).elementsEqual(suffix)
    else { return nil }
    let rest = name[prefix.count..<(name.count - suffix.count)]
    if rest.isEmpty { return .unnamedModel }
    guard rest.first == UInt8(ascii: "-"), rest.count > 1 else { return nil }
    let model = String(decoding: rest.dropFirst(), as: UTF8.self)
    guard !model.contains("/") else { return nil }
    return .model(model)
  }

  private static func samplePrefix(_ character: String) -> String {
    "sample-" + character.precomposedStringWithCanonicalMapping + "-neutral"
  }

  // MARK: Reading

  /// A neutral sample found in the voice folder.
  public struct NeutralSample: Sendable, Equatable {
    /// The file.
    public let url: URL
    /// The model its name gives, or `nil` when it names none.
    public let model: String?
  }

  /// The names in the voice folder, as NFC strings. Empty when there's no folder.
  private func voiceFileNames() -> [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: voiceDirectory.path)) ?? []
    return names.map(\.precomposedStringWithCanonicalMapping)
  }

  /// The member's `.vox`, when the folder has a file named exactly `<NAME>.vox` (by NFC bytes,
  /// so case-sensitively whatever the volume does).
  public func existingVox(character: String) -> URL? {
    let wanted = Self.voxFileName(character: character)
    guard let name = voiceFileNames().first(where: { $0.hasSameBytes(as: wanted) }) else { return nil }
    return voiceDirectory.appendingPathComponent(name, isDirectory: false)
  }

  /// The models of the member's `.vox`: the `model` of each entry of its `embeddings`
  /// (vox-format's `manifest.json`). `nil` when there's no `.vox`, or it can't be read as a ZIP
  /// archive holding a JSON `manifest.json`.
  public func voxModels(character: String) -> [String]? {
    guard let vox = existingVox(character: character), let data = VoxArchive.manifest(at: vox),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    let embeddings = object["embeddings"] as? [String: Any] ?? [:]
    return embeddings.values.compactMap { ($0 as? [String: Any])?["model"] as? String }.sorted {
      $0.precomposedStringWithCanonicalMapping.precedesInByteOrder($1.precomposedStringWithCanonicalMapping)
    }
  }

  /// The member's neutral samples, in byte order of their names.
  public func neutralSamples(character: String) -> [NeutralSample] {
    voiceFileNames().sorted { $0.precedesInByteOrder($1) }.compactMap { name in
      guard let read = Self.neutralSample(fileName: name, character: character) else { return nil }
      return NeutralSample(url: voiceDirectory.appendingPathComponent(name, isDirectory: false), model: read.model)
    }
  }

  // MARK: Completeness

  /// A member's completeness against its under-five or background tier, checked against
  /// `CAST.md` and this folder, never a bundle (§8.3). `nil` when the member has no `role`, where
  /// completeness isn't defined, or its role is principal, whose completeness is its bundle's
  /// (``DossierBundle/completeness()``).
  ///
  /// - Throws: ``DossierError/resourceUnreadable(_:)`` when `tiers.json` can't be read.
  public func completeness(of member: Cast.Member) throws -> CompletenessReport? {
    guard let role = member.fields.role, try !TierTable.isPrincipal(role) else { return nil }
    return try Self.completeness(member: member, tier: role, folder: self)
  }

  /// A member's completeness against an under-five or background tier (§8.3).
  ///
  /// The voice rows are checked: `voicePrompt` against the member, the `vox` rows against
  /// `<NAME>.vox`'s embeddings, the neutral-sample rows against the samples' names. The voice is
  /// hosted when the member's normal form has a `voices` key other than `voxalta` whose array
  /// isn't empty; then both `vox` rows are met, and any neutral sample of the member meets both
  /// neutral rows. Every other row is `none` for these tiers and is reported unsatisfied, since
  /// nothing is checked for it.
  ///
  /// - Parameter tier: An under-five or background tier. A principal tier's voice rows are
  ///   checked the same way, but a principal's completeness is its bundle's.
  /// - Throws: ``DossierError/resourceUnreadable(_:)`` when `tiers.json` can't be read.
  public func completeness(of member: Cast.Member, tier: CastRole) throws -> CompletenessReport {
    try Self.completeness(member: member, tier: tier, folder: self)
  }

  /// With no member, or no folder, every voice row is unsatisfied.
  static func completeness(member: Cast.Member?, tier: CastRole, folder: MinorCastFolder?) throws
    -> CompletenessReport
  {
    let table = try TierTable.bundled()
    let name = member.map { (try? CanonicalName.canonicalize($0.character)) ?? $0.character }
    let hosted = member.map(isHosted) ?? false
    let samples = name.flatMap { name in folder?.neutralSamples(character: name) } ?? []
    let voxModels = name.flatMap { name in folder?.voxModels(character: name) }

    func voxHolds(_ size: String) -> Bool {
      hosted || (voxModels ?? []).contains { $0.lowercased().contains(size) }
    }
    func neutral(_ size: String) -> Bool {
      if hosted && !samples.isEmpty { return true }
      return samples.contains { $0.model?.lowercased().contains(size) ?? false }
    }

    let rows = try table.rows.map { row -> CompletenessReport.Row in
      let level = try table.level(row, tier)
      let satisfied: Bool
      switch row.id {
      case "voicePrompt": satisfied = !(member?.fields.voicePrompt ?? "").isEmpty
      case "vox.1.7b": satisfied = member != nil && voxHolds("1.7b")
      case "vox.0.6b": satisfied = member != nil && voxHolds("0.6b")
      case "sample.neutral.1.7b": satisfied = neutral("1.7b")
      case "sample.neutral.0.6b": satisfied = neutral("0.6b")
      default: satisfied = false
      }
      return .init(id: row.id, label: row.label, level: level, isSatisfied: satisfied)
    }
    return CompletenessReport(tier: tier, rows: rows)
  }

  /// §8.3: a `voices` key other than `voxalta` whose array isn't empty, in the normal form (§7).
  static func isHosted(_ member: Cast.Member) -> Bool {
    guard let voices = member.normalForm.objectValue?["voices"]?.objectValue else { return false }
    return voices.entries.contains { entry in
      !entry.key.hasSameBytes(as: "voxalta") && !(entry.value.arrayValue ?? []).isEmpty
    }
  }
}

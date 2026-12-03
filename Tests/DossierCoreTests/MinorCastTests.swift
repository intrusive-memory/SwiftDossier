import Compression
import DossierCore
import Foundation
import Testing

/// The minor-cast folder (§8.3, DF-102): its paths, how a sample's name is read, and an under-five or
/// background member's completeness against it. Invented characters only.
@Suite("Minor-cast folder (§8.3, DF-102)")
struct MinorCastTests {
  private let root = URL(fileURLWithPath: "/tmp/project", isDirectory: true)

  // MARK: Paths

  @Test("Paths sit under characters/minor-cast/voice/ beside CAST.md")
  func paths() throws {
    let folder = MinorCastFolder(castDirectory: root)
    #expect(MinorCastFolder.relativePath == "characters/minor-cast")
    #expect(MinorCastFolder.voiceRelativePath == "characters/minor-cast/voice")
    #expect(folder.url.path == "/tmp/project/characters/minor-cast")
    #expect(folder.voiceDirectory.path == "/tmp/project/characters/minor-cast/voice")
    #expect(folder.voxURL(character: "NIGHT PORTER").path == "/tmp/project/characters/minor-cast/voice/NIGHT PORTER.vox")
    #expect(
      folder.neutralSampleURL(character: "NIGHT PORTER")?.path
        == "/tmp/project/characters/minor-cast/voice/sample-NIGHT PORTER-neutral.m4a")
    #expect(
      folder.neutralSampleURL(character: "NIGHT PORTER", model: "1.7b")?.path
        == "/tmp/project/characters/minor-cast/voice/sample-NIGHT PORTER-neutral-1.7b.m4a")
    #expect(MinorCastFolder.neutralSampleFileName(character: "A", model: "") == "sample-A-neutral.m4a")
    #expect(MinorCastFolder.neutralSampleFileName(character: "A", model: "org/model") == nil)
    #expect(folder.neutralSampleURL(character: "A", model: "org/model") == nil)
  }

  @Test("Names are written in NFC")
  func namesAreNFC() {
    let decomposed = "INE\u{0301}S"
    let composed = "IN\u{00C9}S"
    #expect(Array(MinorCastFolder.voxFileName(character: decomposed).utf8) == Array("\(composed).vox".utf8))
    #expect(
      Array((MinorCastFolder.neutralSampleFileName(character: decomposed, model: "1.7b") ?? "").utf8)
        == Array("sample-\(composed)-neutral-1.7b.m4a".utf8))
  }

  // MARK: Reading a sample's name

  @Test("A sample's name: no model, a model, and a name with a hyphen in it")
  func readsSampleNames() {
    typealias Name = MinorCastFolder.NeutralSampleName
    #expect(MinorCastFolder.neutralSample(fileName: "sample-NIGHT PORTER-neutral.m4a", character: "NIGHT PORTER") == .unnamedModel)
    #expect(
      MinorCastFolder.neutralSample(fileName: "sample-NIGHT PORTER-neutral-1.7b.m4a", character: "NIGHT PORTER")
        == .model("1.7b"))
    #expect(
      MinorCastFolder.neutralSample(
        fileName: "sample-NIGHT PORTER-neutral-Qwen3-TTS-12Hz-0.6B-Base-bf16.m4a", character: "NIGHT PORTER")
        == .model("Qwen3-TTS-12Hz-0.6B-Base-bf16"))
    #expect(
      MinorCastFolder.neutralSample(fileName: "sample-MARY-JO-neutral-0.6b.m4a", character: "MARY-JO") == .model("0.6b"))
    #expect(MinorCastFolder.neutralSample(fileName: "sample-MARY-JO-neutral-0.6b.m4a", character: "MARY") == nil)
    #expect(Name.unnamedModel.model == nil)
    #expect(Name.model("1.7b").model == "1.7b")
  }

  @Test("Not a sample: another case, nothing after the hyphen, another suffix or variant")
  func refusesOtherNames() {
    for name in [
      "sample-night porter-neutral.m4a", "sample-NIGHT PORTER-neutral-.m4a", "sample-NIGHT PORTER-neutralx.m4a",
      "sample-NIGHT PORTER-neutral.wav", "sample-NIGHT PORTER-wry.m4a", "NIGHT PORTER.vox", ".m4a",
    ] {
      #expect(MinorCastFolder.neutralSample(fileName: name, character: "NIGHT PORTER") == nil, "\(name)")
    }
  }

  @Test("A name compares as NFC: an NFD file name still matches")
  func nfdFileName() {
    #expect(
      MinorCastFolder.neutralSample(fileName: "sample-INE\u{0301}S-neutral-1.7b.m4a", character: "IN\u{00C9}S")
        == .model("1.7b"))
  }

  // MARK: The worked example

  @Test("valid/minor-cast: §8.3's worked example, member by member")
  func workedExample() throws {
    let cast = try Cast.load(Fixtures.project("valid/minor-cast").appendingPathComponent("CAST.md"))
    let reports = try cast.minorCastCompleteness()
    #expect(reports.map(\.character) == ["NIGHT PORTER", "RADIO VOICE", "DOCK HAND", "PASSERBY"])
    let byName = Dictionary(uniqueKeysWithValues: reports.map { ($0.character, $0.report) })
    #expect(byName["NIGHT PORTER"]?.isComplete == true)
    #expect(byName["RADIO VOICE"]?.isComplete == true)
    #expect(byName["DOCK HAND"]?.missingRequired == ["sample.neutral.1.7b", "vox.1.7b"])
    #expect(byName["PASSERBY"]?.isComplete == true)
    #expect(byName["PASSERBY"]?.rows.allSatisfy { $0.level == .none } == true)

    let folder = cast.minorCastFolder
    #expect(folder.voxModels(character: "NIGHT PORTER") == ["Qwen3-TTS-12Hz-0.6B-Base-bf16", "Qwen3-TTS-12Hz-1.7B-Base-bf16"])
    #expect(folder.voxModels(character: "DOCK HAND") == nil)
    #expect(folder.neutralSamples(character: "NIGHT PORTER").map(\.model) == ["1.7b", "Qwen3-TTS-12Hz-0.6B-Base-bf16"])
    #expect(folder.neutralSamples(character: "RADIO VOICE").map(\.model) == [nil])
    #expect(folder.existingVox(character: "night porter") == nil)

    // A principal's completeness is its bundle's, so the folder gives none.
    let costar = try #require(cast.members.first { $0.character == "THE HARBOURMASTER" })
    #expect(try folder.completeness(of: costar) == nil)
  }

  @Test("valid/underfive-bundle: a 2.x bundle's own voice doesn't count; the bundle reports the member's")
  func underfiveBundle() throws {
    let cast = try Cast.load(Fixtures.project("valid/underfive-bundle").appendingPathComponent("CAST.md"))
    let member = try #require(cast.members.first)
    let bundle = try #require(try cast.openBundle(for: member))
    let report = try #require(try bundle.completeness())
    #expect(report.missingRequired == ["sample.neutral.1.7b", "vox.1.7b"])
    #expect(try cast.minorCastCompleteness().first?.report == report)
  }

  // MARK: Synthetic folders

  private func project(cast members: String, files: [String: Data]) throws -> Cast {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("MinorCastTests-\(UUID().uuidString)", isDirectory: true)
    let voice = url.appendingPathComponent(MinorCastFolder.voiceRelativePath, isDirectory: true)
    try FileManager.default.createDirectory(at: voice, withIntermediateDirectories: true)
    for (name, data) in files { try data.write(to: voice.appendingPathComponent(name)) }
    let text = "---\ntype: cast\nschemaVersion: 1\ncast:\n\(members)---\n# Cast\n"
    try Data(text.utf8).write(to: url.appendingPathComponent("CAST.md"))
    return try Cast.load(url.appendingPathComponent("CAST.md"))
  }

  private static let m4a = Data([0, 0, 0, 1])

  @Test("An unhosted voice's sample with no model meets neither neutral row")
  func unnamedSampleUnhosted() throws {
    let cast = try project(
      cast: "- character: TESS QUILLON\n  role: underfive\n  voicePrompt: A level mezzo.\n  voices: {}\n",
      files: ["sample-TESS QUILLON-neutral.m4a": Self.m4a])
    let report = try #require(try cast.minorCastCompleteness().first?.report)
    #expect(report.missingRequired == ["sample.neutral.1.7b", "vox.1.7b"])
  }

  @Test("A hosted voice meets the vox rows; one sample of either form then meets both neutral rows")
  func hosted() throws {
    let bare = try project(
      cast: "- character: TESS QUILLON\n  role: underfive\n  voicePrompt: A level mezzo.\n  voices: {VocalSmith: SYNTH0001}\n",
      files: [:])
    let none = try #require(try bare.minorCastCompleteness().first?.report)
    #expect(none.missingRequired == ["sample.neutral.1.7b"])
    #expect(none.rows.first { $0.id == "vox.0.6b" }?.isSatisfied == true)

    let named = try project(
      cast: "- character: TESS QUILLON\n  role: underfive\n  voicePrompt: A level mezzo.\n  voices: {VocalSmith: SYNTH0001}\n",
      files: ["sample-TESS QUILLON-neutral-hosted-tts.m4a": Self.m4a])
    let report = try #require(try named.minorCastCompleteness().first?.report)
    #expect(report.isComplete)
    #expect(report.rows.first { $0.id == "sample.neutral.0.6b" }?.isSatisfied == true)
  }

  @Test("voices.voxalta alone isn't hosted, and an empty provider list isn't either")
  func voxaltaIsNotHosted() throws {
    let cast = try project(
      cast: """
        - character: TESS QUILLON
          role: underfive
          voicePrompt: A level mezzo.
          voices:
            voxalta: [characters/minor-cast/voice/TESS QUILLON.vox]
            vocalsmith: []

        """,
      files: [:])
    let report = try #require(try cast.minorCastCompleteness().first?.report)
    #expect(report.missingRequired == ["sample.neutral.1.7b", "vox.1.7b"])
  }

  @Test("A deflated .vox is read, and a size is matched case-insensitively")
  func deflatedVox() throws {
    let manifest = #"{"vox_version":"0.4.0","embeddings":{"a":{"model":"Qwen3-TTS-12Hz-1.7B-Base-bf16"}}}"#
    let cast = try project(
      cast: "- character: TESS QUILLON\n  role: underfive\n  voicePrompt: A level mezzo.\n  voices: {}\n",
      files: [
        "TESS QUILLON.vox": try Self.zip(name: "manifest.json", contents: Data(manifest.utf8), deflate: true),
        "sample-TESS QUILLON-neutral-1.7B.m4a": Self.m4a,
      ])
    #expect(cast.minorCastFolder.voxModels(character: "TESS QUILLON") == ["Qwen3-TTS-12Hz-1.7B-Base-bf16"])
    let report = try #require(try cast.minorCastCompleteness().first?.report)
    #expect(report.isComplete)
    #expect(report.rows.first { $0.id == "vox.0.6b" }?.isSatisfied == false)
    #expect(report.rows.first { $0.id == "sample.neutral.0.6b" }?.isSatisfied == false)
  }

  @Test("A .vox that isn't a ZIP archive holds no size")
  func unreadableVox() throws {
    let cast = try project(
      cast: "- character: TESS QUILLON\n  role: underfive\n  voicePrompt: A level mezzo.\n  voices: {}\n",
      files: ["TESS QUILLON.vox": Data("not a zip".utf8)])
    #expect(cast.minorCastFolder.existingVox(character: "TESS QUILLON") != nil)
    #expect(cast.minorCastFolder.voxModels(character: "TESS QUILLON") == nil)
  }

  /// A one-entry ZIP archive, stored or deflated.
  static func zip(name: String, contents: Data, deflate: Bool) throws -> Data {
    var body = contents
    if deflate {
      var output = [UInt8](repeating: 0, count: contents.count + 1024)
      let written = contents.withUnsafeBytes { source in
        compression_encode_buffer(
          &output, output.count, source.bindMemory(to: UInt8.self).baseAddress!, contents.count, nil, COMPRESSION_ZLIB)
      }
      try #require(written > 0)
      body = Data(output.prefix(written))
    }
    let nameBytes = Array(name.utf8)
    func u16(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)] }
    func u32(_ value: Int) -> [UInt8] { u16(value & 0xFFFF) + u16(value >> 16 & 0xFFFF) }
    let method = deflate ? 8 : 0
    let crc = 0  // Not checked by the reader.
    var local: [UInt8] = u32(0x0403_4B50) + u16(20) + u16(0) + u16(method) + u16(0) + u16(0)
    local += u32(crc) + u32(body.count) + u32(contents.count) + u16(nameBytes.count) + u16(0) + nameBytes
    var central: [UInt8] = u32(0x0201_4B50) + u16(20) + u16(20) + u16(0) + u16(method) + u16(0) + u16(0)
    central += u32(crc) + u32(body.count) + u32(contents.count) + u16(nameBytes.count) + u16(0) + u16(0)
    central += u16(0) + u16(0) + u32(0) + u32(0) + nameBytes
    let directoryOffset = local.count + body.count
    let end: [UInt8] =
      u32(0x0605_4B50) + u16(0) + u16(0) + u16(1) + u16(1) + u32(central.count) + u32(directoryOffset) + u16(0)
    return Data(local) + body + Data(central) + Data(end)
  }
}

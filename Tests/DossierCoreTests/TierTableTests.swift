import DossierCore
import Foundation
import Testing

/// Format 3.0.0's principal tiers (§8.3, DF-101): `tiers.json`'s `principal`, read, not restated.
@Suite("Tier table: principal (§8.3)")
struct TierTableTests {
  private func rawTable() throws -> [String: Any] {
    let url = try #require(DossierCoreResources.bundle.url(forResource: "tiers", withExtension: "json"))
    return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
  }

  @Test("principal and tiers are tiers.json's, in its order")
  func readsTheTable() throws {
    let raw = try rawTable()
    let table = try TierTable.bundled()
    #expect(table.principal.map(\.rawValue) == raw["principal"] as? [String])
    #expect(table.tiers.map(\.rawValue) == raw["tiers"] as? [String])
    #expect(raw["major"] == nil)
  }

  @Test("Principal is lead, supporting, guest, narrator and costar; not underfive or background")
  func principalTiers() throws {
    let table = try TierTable.bundled()
    #expect(table.principal.map(\.rawValue) == ["lead", "supporting", "guest", "narrator", "costar"])
    for tier in table.tiers {
      let expected = !["underfive", "background"].contains(tier.rawValue)
      #expect(table.isPrincipal(tier) == expected, "\(tier.rawValue)")
      #expect(try TierTable.isPrincipal(tier) == expected, "\(tier.rawValue)")
    }
    #expect(try TierTable.isPrincipal(.costar))
  }

  @Test("For under-five and background, only the voice rows can be other than none")
  func minorTiersHaveOnlyVoiceRows() throws {
    let rows = try #require(try rawTable()["rows"] as? [[String: Any]])
    for row in rows {
      let id = try #require(row["id"] as? String)
      let levels = try #require(row["levels"] as? [String: String])
      if !TierTable.voiceRowIDs.contains(id) {
        #expect(levels["underfive"] == "none", "\(id)")
        #expect(levels["background"] == "none", "\(id)")
      }
    }
    let ids = rows.compactMap { $0["id"] as? String }
    #expect(TierTable.voiceRowIDs.allSatisfy(ids.contains))
  }
}

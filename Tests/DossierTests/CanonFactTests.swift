import Foundation
import Testing

@testable import Dossier

@Suite("CanonFactTests")
struct CanonFactTests {
  static let text = """
    ## Appearance

    Tall.[^e1-3]

    ## Canon & Guardrails

    - **Age is 50.** This supersedes
      the bible.[^a-age][^e1-3]
      - 1.02:262, a nested fix
    - No source here.
    - Shared.[^a-age]

    ## Open Questions

    [^e1-3]: Stated. episodes/01.fountain:3.
    [^a-age]: Author. 2026-01-01.
    [^inf-x]: Inferred. Because
        of this.

    """

  @Test("Facts with their text, sources and notes")
  func reads() throws {
    let facts = try #require(CharacterDescription(text: Self.text).canonFacts)
    #expect(facts.map(\.text) == [
      "**Age is 50.** This supersedes the bible.\n- 1.02:262, a nested fix", "No source here.", "Shared.",
    ])
    #expect(facts[0].sources == [.author, .stated])
    #expect(facts[0].notes.map(\.text) == ["2026-01-01.", "episodes/01.fountain:3."])
    #expect(facts[1].sources.isEmpty)
    #expect(facts[0].markdown == "**Age is 50.** This supersedes\nthe bible.[^a-age][^e1-3]\n- 1.02:262, a nested fix")
  }

  @Test("No section has no facts; a section with more than lists is text only", arguments: [
    "### Rules\n\n- A", "```\n- A\n```", "| a | b |", "> quoted",
  ])
  func unstructured(_ content: String) {
    #expect(CharacterDescription(text: "## Logline\n\nx\n").canonFacts == [])
    var description = CharacterDescription(text: "## Canon & Guardrails\n\n\(content)\n")
    #expect(description.canonFacts == nil)
    let before = description.text
    let ok1 = description.addCanonFact("B", source: .author, note: "x")
    #expect(!ok1)
    #expect(description.text == before)
  }

  @Test("Adding puts the fact last and its footnote after the others")
  func adds() {
    var description = CharacterDescription(text: Self.text)
    let ok2 = description.addCanonFact("Hair went\nwhite prematurely, early on", source: .author, note: "2026-12-27")
    #expect(ok2)
    #expect(description.text == Self.text
      .replacingOccurrences(of: "- Shared.[^a-age]\n", with: "- Shared.[^a-age]\n- Hair went white prematurely, early on[^a-hair-went-white-prematurely]\n")
      .replacingOccurrences(of: "    of this.\n", with: "    of this.\n[^a-hair-went-white-prematurely]: Author. 2026-12-27.\n"))
    #expect(description.footnoteCheck().undefined.isEmpty)
    #expect(description.footnoteCheck().unclassified.isEmpty)
    #expect(description.canonFacts?.last?.sources == [.author])
    description.addCanonFact("Hair went white prematurely", source: .author, note: "again")
    #expect(description.canonFacts?.last?.notes.map(\.label) == ["a-hair-went-white-prematurely-2"])
  }

  @Test("Adding makes the section, and works when Canon is the last one")
  func addsSection() {
    var none = CharacterDescription(text: "## Appearance\n\nTall.\n")
    none.addCanonFact("Left-handed", source: .inferred, note: "He signs with it.")
    #expect(none.text == "## Appearance\n\nTall.\n\n## Canon & Guardrails\n\n- Left-handed[^inf-left-handed]\n\n[^inf-left-handed]: Inferred. He signs with it.\n"
      || none.text.contains("[^inf-lefthanded]: Inferred. He signs with it.\n"))
    none.addCanonFact("Tall", source: .stated, note: "01.fountain:2")
    #expect(none.canonFacts?.map(\.text) == ["Left-handed", "Tall"])
    #expect(none.footnoteCheck().undefined.isEmpty && none.footnoteCheck().unused.isEmpty)

    var paragraph = CharacterDescription(text: "## Canon & Guardrails\n\nNever leaves.")
    paragraph.addCanonFact("Tall", source: .author, note: "x")
    #expect(paragraph.canonFacts?.map(\.text) == ["Never leaves.", "Tall"])
  }

  @Test("Editing keeps the marker and every other line")
  func edits() {
    var description = CharacterDescription(text: Self.text)
    let ok3 = description.setCanonFact(at: 1, markdown: "Changed\nover two lines.")
    #expect(ok3)
    #expect(description.text == Self.text.replacingOccurrences(
      of: "- No source here.", with: "- Changed\n  over two lines."))
    for fact in description.canonFacts ?? [] {
      let before = description.text
      description.setCanonFact(at: fact.index, markdown: fact.markdown)
      #expect(description.text == before, "a fact set to its own Markdown changes nothing")
    }
    let ok4 = description.setCanonFact(at: 9, markdown: "x")
    #expect(!ok4)
  }

  @Test("Removing a fact removes the footnotes only it used")
  func removes() {
    var description = CharacterDescription(text: Self.text)
    description.setCanonFact(at: 0, markdown: "")
    #expect(description.canonFacts?.map(\.text) == ["No source here.", "Shared."])
    #expect(description.text.contains("[^a-age]: Author."), "still used by another fact")
    description.setCanonFact(at: 1, markdown: " ")
    #expect(!description.text.contains("a-age"))
    #expect(description.text.contains("[^e1-3]: Stated."), "used in Appearance")
    #expect(description.text.contains("[^inf-x]: Inferred."), "already unused, so not this edit's to remove")
  }
}

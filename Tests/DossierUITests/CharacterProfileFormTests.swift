import Dossier
import Foundation
import Testing

@testable import DossierUI

@MainActor
@Suite("CharacterProfileFormTests")
struct CharacterProfileFormTests {
  static let text = """
    ---
    type: character
    character: A
    role: lead
    age: 30
    pronouns: he/him
    artStyle: ink
    aliases: [B]
    draft:
      generated: [pronouns, Canon & Guardrails, Open Questions]
    ---

    ## Canon & Guardrails

    - Tall.

    ## Open Questions

    ### Needed before Portrait / Views

    - Build?
    - Tattoos?

    """

  @Test("Every key has one place: the grid, the sample line, or Other front matter")
  func everyKeyIsPlaced() {
    let fields = SingleFileEditorModel.character(text: Self.text).fields
    let grid = CharacterProfileForm.gridRows(fields)
    #expect(grid.map(\.key) == CharacterProfileForm.grid)
    #expect(CharacterProfileForm.label(grid[0]) == "Name")
    let other = CharacterProfileForm.otherRows(fields)
    #expect(other.first?.key == "artStyle", "the writable key comes first")
    #expect((grid + other).count + 1 == fields.count)
  }

  @Test("Marks come from draft.generated, and an answer or a canon edit clears its section's")
  func marks() {
    let model = SingleFileEditorModel.character(text: Self.text)
    let box = BindingBox(Self.text)
    #expect(model.generated == ["pronouns", "Canon & Guardrails", "Open Questions"])
    #expect(model.setField("pronouns", to: "they/them", commit: box.set))
    #expect(model.answer("Slight", group: 0, question: 0, commit: box.set))
    #expect(model.generated == ["Canon & Guardrails"])
    #expect(OpenQuestionsForm.heading(model.questionGroups[0]) == "NEEDED BEFORE PORTRAIT / VIEWS · 1 OF 2 ANSWERED")
    #expect(model.addCanon("Left-handed", source: .author, note: "2026-12-27", commit: box.set))
    #expect(model.generated.isEmpty)
    #expect(model.canon?.map(CanonForm.sourceLabel) == ["No source", "Author"])
    #expect(model.setCanon(at: 0, to: "", commit: box.set))
    #expect(model.canon?.map(\.text) == ["Left-handed"])
    #expect(box.sets == 4 && box.text == model.text)
  }

  @Test("An answer that changes nothing commits nothing")
  func noChange() {
    let model = SingleFileEditorModel.character(text: Self.text)
    let box = BindingBox(Self.text)
    #expect(!model.answer("", group: 0, question: 0, commit: box.set))
    #expect(!model.answer("x", group: 4, question: 0, commit: box.set))
    #expect(box.sets == 0 && model.generated.contains("Open Questions"))
  }

  @Test("The theme reads the page's tokens and its serif")
  func theme() {
    #expect(DossierTheme.tokens["light"]?["accent"] == "#a3471f")
    #expect(DossierTheme.tokens["dark"]?["background"] != nil)
    #expect(DossierTheme.components("#ff0080")?.red == 1)
    #expect(DossierTheme.components("rgba(0,0,0,1)") == nil)
    #expect(DossierTheme.isSerifRegistered)
  }
}

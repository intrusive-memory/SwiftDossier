import Foundation
import Testing

@testable import Dossier

@Suite("OpenQuestionTests")
struct OpenQuestionTests {
  static let text = """
    ---
    type: character
    ---

    ## Appearance

    Tall.

    ## Open Questions

    ### Needed before Portrait / Views

    - What is his build:
      slight or heavy?
    - Any tattoos?
      Answer: Left forearm,
      a compass

    ### Optional

    1. Where from?

    ### Deferred

    - None.

    [^a]: Author. 2026-01-01.
    """ + "\n"

  @Test("An answer is read apart from its question, and None isn't a question")
  func reads() {
    let groups = CharacterDescription(text: Self.text).openQuestions
    #expect(groups[0].questions.map(\.text) == ["What is his build:\nslight or heavy?", "Any tattoos?"])
    #expect(groups[0].questions.map(\.answer) == [nil, "Left forearm, a compass"])
    #expect(groups[2].questions.isEmpty)
    #expect(groups[2].items == ["None."], "items stays as written")
  }

  @Test("Answering adds one line under the question and changes nothing else")
  func answers() {
    var description = CharacterDescription(text: Self.text)
    let ok1 = description.setAnswer("  Slight,\nwiry ", group: 0, question: 0)
    #expect(ok1)
    #expect(description.text == Self.text.replacingOccurrences(
      of: "slight or heavy?\n", with: "slight or heavy?\n  Answer: Slight, wiry\n"))
    let ok2 = description.setAnswer("Porto", group: 1, question: 0)
    #expect(ok2)
    #expect(description.text.contains("1. Where from?\n   Answer: Porto\n\n### Deferred"))
    let ok3 = description.setAnswer("", group: 0, question: 0)
    #expect(ok3)
    let ok4 = description.setAnswer("", group: 1, question: 0)
    #expect(ok4)
    #expect(description.text == Self.text, "removing the answers gives the file back")
  }

  @Test("A new answer replaces a wrapped one; a missing question changes nothing")
  func replaces() {
    var description = CharacterDescription(text: Self.text)
    let ok5 = description.setAnswer("None", group: 0, question: 1)
    #expect(ok5)
    #expect(description.text.contains("- Any tattoos?\n  Answer: None\n\n### Optional"))
    let before = description.text
    let ok6 = description.setAnswer("x", group: 0, question: 9)
    #expect(!ok6)
    let ok7 = description.setAnswer("x", group: 7, question: 0)
    #expect(!ok7)
    #expect(description.text == before)
  }

  @Test("CRLF, a paragraph question and a file with no final line break")
  func edges() {
    var crlf = CharacterDescription(text: "## Open Questions\r\n\r\n- A?\r\n- B?\r\n")
    crlf.setAnswer("yes", group: 0, question: 0)
    #expect(crlf.text == "## Open Questions\r\n\r\n- A?\r\n  Answer: yes\r\n- B?\r\n")

    var last = CharacterDescription(text: "## Open Questions\n\nHow tall?")
    last.setAnswer("Six feet", group: 0, question: 0)
    #expect(last.text == "## Open Questions\n\nHow tall?\nAnswer: Six feet")
    #expect(last.openQuestions[0].questions.map(\.answer) == ["Six feet"])
  }
}

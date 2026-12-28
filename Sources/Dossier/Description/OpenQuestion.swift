import DossierCore
import Foundation

/// One question of an Open Questions group, with its answer when it has one (§9.2).
///
/// SPEC-GAP: §9.2: the format doesn't say how an answered question is written. Here an answer is a
/// continuation line of the question's own list item, starting `Answer:`, so the question stays in
/// its group with what was decided, and any Markdown reader shows both:
///
/// ```
/// - What is his build?
///   Answer: Slight, wiry
/// ```
public struct OpenQuestion: Sendable, Equatable, Identifiable {
  /// The question's place in its group's ``OpenQuestionGroup/items``.
  public let index: Int
  /// The question as written, without its answer.
  public let text: String
  /// The answer, on one line. `nil` when the question is open.
  public let answer: String?

  public var id: Int { index }
  public var isAnswered: Bool { answer != nil }

  static let answerPrefix = "Answer:"

  init(index: Int, item: String) {
    self.index = index
    let lines = item.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard let start = lines.dropFirst().firstIndex(where: { $0.hasPrefix(Self.answerPrefix) }) else {
      (text, answer) = (item, nil)
      return
    }
    text = lines[..<start].joined(separator: "\n")
    let answer = ([String(lines[start].dropFirst(Self.answerPrefix.count))] + lines[(start + 1)...])
      .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    self.answer = answer.isEmpty ? nil : answer
  }

  /// Whether this only says there's nothing to ask ("None.").
  var isPlaceholder: Bool {
    let word = text.trimmingCharacters(in: CharacterSet(charactersIn: ". \n")).lowercased()
    return word.isEmpty || word == "none"
  }
}

extension OpenQuestionGroup {
  /// The group's questions, each with its answer. An item that says only "None." isn't one.
  public var questions: [OpenQuestion] {
    items.enumerated().map { OpenQuestion(index: $0.offset, item: $0.element) }.filter { !$0.isPlaceholder }
  }
}

/// Reads the Open Questions section by line, so a question can be read and answered in place.
enum OpenQuestionScanner {
  struct Item {
    var text: String
    /// The item's lines in the body, without the blank lines after it.
    var lines: Range<Int>
    /// How far a continuation line of the item is indented.
    let indent: Int
  }

  struct Group {
    let name: String?
    var items: [Item] = []
  }

  /// The groups, in file order, over every section named Open Questions.
  static func groups(in lines: [Substring]) -> [Group] {
    var groups: [Group] = []
    var fence = CodeFence()
    var inDefinition = false
    var inItem = false
    for span in SectionEditor.spans(of: lines) where CharacterDocument.heading(span.heading, matches: "Open Questions") {
      for number in span.content {
        let line = String(SectionEditor.withoutBreak(lines[number]))
        let isCode = fence.isCode(line)
        if !isCode, line.hasPrefix("### ") {
          groups.append(Group(name: line.dropFirst(4).trimmingCharacters(in: .whitespaces)))
          (inDefinition, inItem) = (false, false)
          continue
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if !isCode, Footnotes.isDefinition(line) {
          (inDefinition, inItem) = (true, false)
          continue
        }
        if trimmed.isEmpty { continue }
        if !isCode, inDefinition, line.hasPrefix("    ") || line.hasPrefix("\t") { continue }
        inDefinition = false
        if groups.isEmpty { groups.append(Group(name: nil)) }
        let last = groups.count - 1
        if !isCode, let item = MarkdownList.item(line) {
          groups[last].items.append(Item(text: item.text, lines: number..<(number + 1), indent: item.indent))
          inItem = true
        } else if let previous = groups[last].items.indices.last,
          (inItem && (isCode || line.first == " " || line.first == "\t"))
            || (!isCode && trimmed.hasPrefix(OpenQuestion.answerPrefix))
        {
          groups[last].items[previous].text += "\n" + trimmed
          groups[last].items[previous].lines = groups[last].items[previous].lines.lowerBound..<(number + 1)
        } else {
          groups[last].items.append(Item(text: trimmed, lines: number..<(number + 1), indent: 0))
          inItem = isCode
        }
      }
    }
    return groups
  }
}

/// A Markdown list item's first line.
enum MarkdownList {
  /// The item's text without its marker, and the column its text starts at. `nil` when the line
  /// isn't an item.
  static func item(_ line: String) -> (text: String, indent: Int)? {
    let trimmed = line.drop { $0 == " " }
    let lead = line.count - trimmed.count
    guard lead <= 3 else { return nil }
    if let first = trimmed.first, "-*+".contains(first), trimmed.dropFirst().first == " " {
      return (trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces), lead + 2)
    }
    let digits = trimmed.prefix { $0.isASCII && $0.isNumber }
    let rest = trimmed.dropFirst(digits.count)
    if !digits.isEmpty, let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " {
      return (rest.dropFirst(2).trimmingCharacters(in: .whitespaces), lead + digits.count + 2)
    }
    return nil
  }
}

extension CharacterDescription {
  /// Answers a question of the Open Questions section, or removes its answer with empty text. Only
  /// that question's answer lines change. The answer is written on one line under the question.
  ///
  /// - Parameters:
  ///   - answer: The answer. Its line breaks become spaces.
  ///   - group: The group's place in ``openQuestions``.
  ///   - question: The question's ``OpenQuestion/index``.
  /// - Returns: `false`, with nothing changed, when there's no such question.
  @discardableResult
  public mutating func setAnswer(_ answer: String, group: Int, question: Int) -> Bool {
    var lines = SectionEditor.lines(of: body)
    let groups = OpenQuestionScanner.groups(in: lines)
    guard groups.indices.contains(group), groups[group].items.indices.contains(question) else { return false }
    let item = groups[group].items[question]
    let lineBreak = body.contains("\r\n") ? "\r\n" : "\n"
    let isAnswer = { (number: Int) in
      lines[number].drop { $0 == " " || $0 == "\t" }.hasPrefix(OpenQuestion.answerPrefix)
    }
    let end = item.lines.dropFirst().first(where: isAnswer) ?? item.lines.upperBound
    // The question's last line may be the body's, with no line break.
    let hadFinalBreak = SectionEditor.withoutBreak(lines[item.lines.upperBound - 1]) != lines[item.lines.upperBound - 1]
    var kept = Array(lines[item.lines.lowerBound..<end])
    while kept.count > 1, kept.last?.allSatisfy(\.isWhitespace) == true { kept.removeLast() }
    let text = answer.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    if !text.isEmpty {
      kept[kept.count - 1] = Substring(SectionEditor.withoutBreak(kept[kept.count - 1]) + lineBreak)
      kept.append(Substring(String(repeating: " ", count: item.indent) + "\(OpenQuestion.answerPrefix) \(text)\(lineBreak)"))
    }
    if !hadFinalBreak { kept[kept.count - 1] = SectionEditor.withoutBreak(kept[kept.count - 1]) }
    lines.replaceSubrange(item.lines, with: kept)
    body = lines.joined()
    return true
  }
}

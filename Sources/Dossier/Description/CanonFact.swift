import DossierCore
import Foundation

/// §9.3's footnote classes: where a claim comes from.
public enum ClaimSource: String, Sendable, Equatable, CaseIterable, Identifiable {
  /// The script or bible says it.
  case stated = "Stated"
  /// Reasoned from the material.
  case inferred = "Inferred"
  /// The author said so.
  case author = "Author"

  public var id: Self { self }

  /// The label prefix §9.3 recommends (`s-` for a stated claim, which has no line to name).
  var labelPrefix: String {
    switch self {
    case .stated: "s-"
    case .inferred: "inf-"
    case .author: "a-"
    }
  }
}

/// One fact of the Canon & Guardrails section: a top-level list item, or a paragraph.
public struct CanonFact: Sendable, Equatable, Identifiable {
  /// A footnote the fact refers to.
  public struct Note: Sendable, Equatable {
    public let label: String
    /// `nil` when the footnote has no definition or no §9.3 class.
    public let source: ClaimSource?
    /// The definition's text after its class.
    public let text: String
  }

  /// The fact's place in the section.
  public let index: Int
  /// The fact's Markdown without its list marker or its footnote references. Lines wrapped in the
  /// file are joined; a nested list keeps its lines.
  public let text: String
  /// The fact's Markdown as written, without its list marker: what an editor edits.
  public let markdown: String
  /// The footnotes it refers to, in order, each once.
  public let notes: [Note]

  public var id: Int { index }
  /// The classes of its footnotes, each once, in order.
  public var sources: [ClaimSource] {
    notes.compactMap(\.source).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
  }
}

/// Reads the Canon & Guardrails section by line.
enum CanonScanner {
  static let sectionName = "Canon & Guardrails"

  struct Item {
    /// The fact's lines in the body, without the blank lines after it.
    var lines: Range<Int>
    /// How far its continuation lines are indented; `0` for a paragraph.
    let indent: Int
    /// The marker with its indentation (`- `); empty for a paragraph.
    let marker: String
  }

  /// The section's heading line and its facts. `nil` when there's no such section, or when it holds
  /// something that isn't a list or a paragraph (a `###` heading, a code block, a table, a quote),
  /// which only the section's text can show.
  static func read(_ lines: [Substring]) -> (headingLine: Int, items: [Item])? {
    guard let span = SectionEditor.spans(of: lines).first(where: { CharacterDocument.heading($0.heading, matches: sectionName) })
    else { return nil }
    var items: [Item] = []
    var inDefinition = false
    var afterBlank = true
    for number in span.content {
      let line = String(SectionEditor.withoutBreak(lines[number]))
      if line.allSatisfy(\.isWhitespace) {
        afterBlank = true
        continue
      }
      defer { afterBlank = false }
      if Footnotes.isDefinition(line) {
        inDefinition = true
        continue
      }
      let indented = line.first == " " || line.first == "\t"
      if inDefinition {
        // Text after the definitions can't be told apart from them safely.
        guard indented else { return nil }
        continue
      }
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { return nil }
      if !indented, let first = trimmed.first, "#|><".contains(first) { return nil }
      if !indented, let item = MarkdownList.item(line) {
        items.append(Item(lines: number..<(number + 1), indent: item.indent, marker: String(line.prefix(item.indent))))
      } else if let last = items.indices.last, indented || !afterBlank {
        items[last].lines = items[last].lines.lowerBound..<(number + 1)
      } else {
        items.append(Item(lines: number..<(number + 1), indent: 0, marker: ""))
      }
    }
    return (span.headingLine, items)
  }

  /// The item's text without its marker, its continuation lines moved left with it.
  static func markdown(of item: Item, in lines: [Substring]) -> String {
    item.lines.enumerated().map { offset, number in
      let line = String(SectionEditor.withoutBreak(lines[number]))
      if offset == 0 { return String(line.dropFirst(item.marker.count)) }
      let lead = line.prefix { $0 == " " }.count
      return String(line.dropFirst(min(lead, item.indent)))
    }.joined(separator: "\n")
  }

  /// Joins wrapped lines, and takes out the footnote references.
  static func display(_ markdown: String) -> (text: String, labels: [String]) {
    var labels: [String] = []
    var result: [String] = []
    for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
      var text = ""
      for segment in Footnotes.segments(ofLine: String(line)) {
        switch segment {
        case .text(let part): text += part
        case .reference(let label, _): if !labels.contains(label) { labels.append(label) }
        }
      }
      let isNested = line.first == " " && MarkdownList.item(line.trimmingCharacters(in: .whitespaces)) != nil
      let isItem = isNested || MarkdownList.item(String(line)) != nil
      let trimmed = text.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty { continue }
      if let last = result.indices.last, !isItem {
        result[last] += " " + trimmed
      } else {
        result.append(trimmed)
      }
    }
    return (result.joined(separator: "\n"), labels)
  }
}

extension CharacterDescription {
  /// The facts of the Canon & Guardrails section, in file order. Empty when there's no section.
  /// `nil` when the section holds more than lists and paragraphs, so its text is the only faithful
  /// view of it.
  public var canonFacts: [CanonFact]? {
    let lines = SectionEditor.lines(of: body)
    guard let read = CanonScanner.read(lines) else { return section(named: CanonScanner.sectionName) == nil ? [] : nil }
    let definitions = Dictionary(Footnotes.scan(body: body).definitions.map { ($0.label, $0.text) }) { first, _ in first }
    return read.items.enumerated().map { index, item in
      let markdown = CanonScanner.markdown(of: item, in: lines)
      let (text, labels) = CanonScanner.display(markdown)
      let notes = labels.map { label -> CanonFact.Note in
        let definition = definitions[label] ?? ""
        let source = Footnotes.leadingClass(of: definition).flatMap(ClaimSource.init(rawValue:))
        let rest = source == nil ? definition : String(definition.drop { $0 != "." }.dropFirst())
        return CanonFact.Note(label: label, source: source, text: rest.trimmingCharacters(in: .whitespaces))
      }
      return CanonFact(index: index, text: text, markdown: markdown, notes: notes)
    }
  }

  /// Adds a fact at the end of Canon & Guardrails, with a footnote saying where it comes from
  /// (§9.3), and adds the section when the file has none.
  ///
  /// - Parameters:
  ///   - text: The fact. Its line breaks become spaces.
  ///   - source: The footnote's class.
  ///   - note: What §9.3 asks of the class: `file:line`, the reasoning, or the date.
  /// - Returns: `false`, with nothing changed, when the text is empty or ``canonFacts`` is `nil`.
  @discardableResult
  public mutating func addCanonFact(_ text: String, source: ClaimSource, note: String) -> Bool {
    let words = text.split(whereSeparator: \.isWhitespace)
    guard !words.isEmpty, canonFacts != nil else { return false }
    let lineBreak = body.contains("\r\n") ? "\r\n" : "\n"
    let label = newLabel(for: words.map(String.init), source: source)
    let fact = "- \(words.joined(separator: " "))[^\(label)]"
    var lines = SectionEditor.lines(of: body)
    if let read = CanonScanner.read(lines) {
      if let last = read.items.last {
        let number = last.lines.upperBound - 1
        lines[number] = Substring(SectionEditor.withoutBreak(lines[number]) + lineBreak)
        // After a paragraph a list needs a blank line; after an item it doesn't.
        let gap = last.marker.isEmpty ? lineBreak : ""
        lines.insert(Substring(gap + fact + lineBreak), at: last.lines.upperBound)
      } else {
        let number = read.headingLine
        lines[number] = Substring(SectionEditor.withoutBreak(lines[number]) + lineBreak)
        lines.insert(Substring(lineBreak + fact + lineBreak), at: number + 1)
      }
      body = lines.joined()
    } else {
      setSection(named: CanonScanner.sectionName, content: fact)
    }
    let detail = note.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let ending = detail.isEmpty || detail.hasSuffix(".") ? "" : "."
    addDefinition("[^\(label)]: \(source.rawValue).\(detail.isEmpty ? "" : " ")\(detail)\(ending)", lineBreak: lineBreak)
    return true
  }

  /// Replaces a fact's Markdown (``CanonFact/markdown``), keeping its list marker. Empty text
  /// removes the fact.
  ///
  /// - Returns: `false`, with nothing changed, when there's no such fact or the text would end the
  ///   fact early (a line starting `## `).
  @discardableResult
  public mutating func setCanonFact(at index: Int, markdown: String) -> Bool {
    var lines = SectionEditor.lines(of: body)
    guard let read = CanonScanner.read(lines), read.items.indices.contains(index) else { return false }
    let item = read.items[index]
    let before = Set(CanonScanner.display(CanonScanner.markdown(of: item, in: lines)).labels)
    let lineBreak = body.contains("\r\n") ? "\r\n" : "\n"
    let new = markdown.trimmingCharacters(in: .whitespacesAndNewlines).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    if item.marker.isEmpty, new.contains(where: { $0.hasPrefix("## ") }) { return false }
    let last = lines[item.lines.upperBound - 1]
    let hadBreak = SectionEditor.withoutBreak(last) != last
    if new.allSatisfy({ $0.allSatisfy(\.isWhitespace) }) {
      var range = item.lines
      // One of the blank lines around it goes too, so two don't meet.
      if range.upperBound < lines.count, lines[range.upperBound].allSatisfy(\.isWhitespace),
        lines[range.lowerBound - 1].allSatisfy(\.isWhitespace)
      {
        range = range.lowerBound..<(range.upperBound + 1)
      }
      lines.removeSubrange(range)
    } else {
      let pad = String(repeating: " ", count: item.indent)
      var written = new.enumerated().map { offset, line -> Substring in
        if offset == 0 { return Substring(item.marker + line + lineBreak) }
        return Substring((line.allSatisfy(\.isWhitespace) ? "" : pad + line) + lineBreak)
      }
      if !hadBreak { written[written.count - 1] = SectionEditor.withoutBreak(written[written.count - 1]) }
      lines.replaceSubrange(item.lines, with: written)
    }
    body = lines.joined()
    removeUnusedDefinitions(before)
    return true
  }

  /// A footnote label no reference or definition has: `a-<the fact's first words>`.
  private func newLabel(for words: [String], source: ClaimSource) -> String {
    let scanned = Footnotes.scan(body: body)
    let taken = Set(scanned.definitions.map(\.label) + scanned.references)
    let slug = words.lazy.map { word in
      word.folding(options: .diacriticInsensitive, locale: nil).lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }.filter { !$0.isEmpty }.prefix(4).joined(separator: "-")
    let base = source.labelPrefix + (slug.isEmpty ? "canon" : slug)
    var label = base
    var number = 2
    while taken.contains(label) {
      label = "\(base)-\(number)"
      number += 1
    }
    return label
  }

  /// Puts a definition after the last one, or at the end of the body.
  private mutating func addDefinition(_ definition: String, lineBreak: String) {
    var lines = SectionEditor.lines(of: body)
    if let last = Self.definitionRanges(in: lines).last {
      let number = last.lines.upperBound - 1
      lines[number] = Substring(SectionEditor.withoutBreak(lines[number]) + lineBreak)
      lines.insert(Substring(definition + lineBreak), at: last.lines.upperBound)
    } else {
      if let last = lines.last {
        lines[lines.count - 1] = Substring(SectionEditor.withoutBreak(last) + lineBreak)
        if !last.allSatisfy(\.isWhitespace) { lines.append(Substring(lineBreak)) }
      }
      lines.append(Substring(definition + lineBreak))
    }
    body = lines.joined()
  }

  /// Removes the definitions of the labels nothing refers to any more: an unused one is
  /// `W-FOOTNOTE`.
  private mutating func removeUnusedDefinitions(_ labels: Set<String>) {
    let unused = labels.intersection(Footnotes.check(body: body).unused)
    guard !unused.isEmpty else { return }
    var lines = SectionEditor.lines(of: body)
    for definition in Self.definitionRanges(in: lines).reversed() where unused.contains(definition.label) {
      lines.removeSubrange(definition.lines)
    }
    body = lines.joined()
  }

  /// Each footnote definition's lines, with its indented continuation lines.
  private static func definitionRanges(in lines: [Substring]) -> [(label: String, lines: Range<Int>)] {
    var ranges: [(label: String, lines: Range<Int>)] = []
    var fence = CodeFence()
    var isOpen = false
    for (number, raw) in lines.enumerated() {
      let line = String(SectionEditor.withoutBreak(raw))
      if fence.isCode(line) {
        isOpen = false
      } else if Footnotes.isDefinition(line), let label = Footnotes.scan(body: line).definitions.first?.label {
        ranges.append((label, number..<(number + 1)))
        isOpen = true
      } else if isOpen, line.hasPrefix("    ") || line.hasPrefix("\t") {
        ranges[ranges.count - 1].lines = ranges[ranges.count - 1].lines.lowerBound..<(number + 1)
      } else {
        isOpen = false
      }
    }
    return ranges
  }
}

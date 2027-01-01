import Dossier
import SwiftUI

/// What ``CharacterEditor`` draws: the page's Profile tab with its values editable. All logic is in
/// the model.
struct CharacterProfileForm: View {
  let model: SingleFileEditorModel
  @Binding var text: String

  @Environment(\.editorFieldNotes) private var notes
  @State private var isWide = false

  /// The keys above the sections, in the board's order. `character` is the name.
  static let grid = ["character", "role", "age", "pronouns", "occupation", "languages"]
  static let sampleLine = "sampleLine"
  /// The sections that have a place of their own.
  static let placed = ["Logline", SingleFileEditorModel.canonSection, SingleFileEditorModel.questionsSection]
  /// The narrowest width with two columns.
  nonisolated static let wideWidth: CGFloat = 760

  static func gridRows(_ fields: [EditorFieldRow]) -> [EditorFieldRow] {
    grid.compactMap { key in fields.first { $0.key == key } }
  }

  /// Every key the board has no place for, the writable ones (`artStyle`) first.
  static func otherRows(_ fields: [EditorFieldRow]) -> [EditorFieldRow] {
    let rest = fields.filter { !grid.contains($0.key) && $0.key != sampleLine }
    return rest.filter(\.isWritable) + rest.filter { !$0.isWritable }
  }

  static func label(_ row: EditorFieldRow) -> String { row.key == "character" ? "Name" : row.label }

  var body: some View {
    form
      // The host edited the text elsewhere (its plain-text mode): rebuild from it.
      .onChange(of: text) { _, new in model.reload(text: new) }
      .onAppear { model.reload(text: text) }
  }

  private var form: some View {
    ScrollView {
      Group {
        if let problem = model.problem {
          Text(problem).foregroundStyle(DossierTheme.danger)
            .accessibilityIdentifier("character.editor.problem")
        } else if isWide {
          HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 16) {
              summary
              other
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 16) { sections }
              .frame(maxWidth: .infinity, alignment: .topLeading)
          }
        } else {
          VStack(alignment: .leading, spacing: 16) {
            summary
            sections
            other
          }
        }
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 18)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      // On the content, not around the scroll view: there it replaces the scroll view's own.
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("character.editor")
    }
    .accessibilityIdentifier("character.editor.scroll")
    .onGeometryChange(for: Bool.self) { $0.size.width >= Self.wideWidth } action: { isWide = $0 }
    .font(.system(size: 13))
    .foregroundStyle(DossierTheme.text)
    .textFieldStyle(.plain)
    .scrollContentBackground(.hidden)
    .background(DossierTheme.background)
  }

  // MARK: The facts

  @ViewBuilder private var summary: some View {
    LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(minimum: 60), spacing: 14, alignment: .top), count: 2),
      alignment: .leading, spacing: 10
    ) {
      ForEach(Self.gridRows(model.fields)) { field($0) }
    }
    section("Logline", title: .label)
    if let row = model.fields.first(where: { $0.key == Self.sampleLine }) { field(row) }
    OpenQuestionsForm(model: model, text: $text)
  }

  private func field(_ row: EditorFieldRow) -> some View {
    ProfileField(
      row: row, label: Self.label(row), isGenerated: model.generated.contains(row.key),
      note: notes[row.key], error: model.fieldErrors[row.key]
    ) { value in model.setField(row.key, to: value) { text = $0 } }
  }

  // MARK: The sections

  @ViewBuilder private var sections: some View {
    ForEach(model.sections.filter { !Self.placed.contains($0.name) }) { row in
      section(row.name, title: .heading)
    }
    CanonForm(model: model, text: $text)
  }

  @ViewBuilder private func section(_ name: String, title: ProfileSection.Title) -> some View {
    if let row = model.sections.first(where: { $0.name == name }) {
      ProfileSection(
        row: row, title: title, isGenerated: model.generated.contains(name), error: model.sectionErrors[name]
      ) { value in model.setSection(name, to: value) { text = $0 } }
    }
  }

  @ViewBuilder private var other: some View {
    let rows = Self.otherRows(model.fields)
    if !rows.isEmpty {
      DisclosureGroup {
        VStack(alignment: .leading, spacing: 10) {
          ForEach(rows) { field($0) }
        }
        .padding(.top, 8)
      } label: {
        Text("Other front matter").font(.system(size: 12, weight: .semibold)).foregroundStyle(DossierTheme.textMuted)
      }
      .accessibilityIdentifier("character.editor.other")
    }
  }
}

// MARK: - Pieces

/// The ✦ on a value a tool wrote and nobody has edited.
struct GeneratedMark: View {
  let id: String

  var body: some View {
    Text("✦").foregroundStyle(DossierTheme.accent)
      .help("Generated. Editing it removes this mark.")
      .accessibilityLabel("Generated")
      .accessibilityIdentifier("generated.\(id)")
  }
}

/// A label above its control.
struct ProfileLabel: View {
  let text: String
  var isGenerated = false
  let id: String

  var body: some View {
    HStack(spacing: 4) {
      Text(text).foregroundStyle(DossierTheme.textMuted)
      if isGenerated { GeneratedMark(id: id) }
    }
    .font(.system(size: 12, weight: .semibold))
  }
}

extension View {
  /// The board's text box.
  func profileBox() -> some View {
    background(DossierTheme.surface, in: RoundedRectangle(cornerRadius: DossierTheme.controlRadius))
      .overlay {
        RoundedRectangle(cornerRadius: DossierTheme.controlRadius).strokeBorder(DossierTheme.borderControl)
      }
  }

  /// The board's card.
  func profileCard(border: Color) -> some View {
    padding(.horizontal, 12)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(DossierTheme.surface, in: RoundedRectangle(cornerRadius: DossierTheme.cardRadius))
      .overlay { RoundedRectangle(cornerRadius: DossierTheme.cardRadius).strokeBorder(border) }
  }
}

/// A one-line box that commits when Return is pressed or focus leaves it.
struct CommitField: View {
  let prompt: String
  let value: String
  let id: String
  let commit: (String) -> Bool
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    TextField(prompt, text: $draft)
      .focused($focused)
      .onSubmit { _ = commit(draft) }
      .onChange(of: focused) { _, now in if !now { _ = commit(draft) } }
      .accessibilityIdentifier(id)
      .padding(.horizontal, 8)
      .frame(height: 32)
      .profileBox()
      .onAppear { draft = value }
      .onChange(of: value) { _, new in draft = new }
  }
}

private struct ProfileField: View {
  let row: EditorFieldRow
  let label: String
  let isGenerated: Bool
  let note: EditorFieldNote?
  let error: String?
  let commit: (String) -> Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ProfileLabel(text: label, isGenerated: isGenerated, id: row.key)
      if row.isWritable {
        CommitField(prompt: row.isList ? "Separate with commas" : "", value: row.value, id: "field.\(row.key)", commit: commit)
          .accessibilityLabel(label)
      } else {
        // The identifier goes on the value's own text: macOS reports an empty value for a SwiftUI
        // element built over a whole row.
        Text(row.value.isEmpty ? "—" : row.value)
          .foregroundStyle(DossierTheme.textBody)
          .textSelection(.enabled)
          .accessibilityIdentifier("field.\(row.key)")
          .frame(minHeight: 32)
          .help(row.key == "character" ? "CAST.md has the name. It isn't edited here." : row.readOnlyReason ?? "")
      }
      if let note {
        Text(note.isConfirmed ? "✓ \(note.text)" : note.text)
          .font(.system(size: 11))
          .foregroundStyle(note.isConfirmed ? DossierTheme.done : DossierTheme.textMuted)
          .accessibilityIdentifier("field.\(row.key).note")
      }
      if let error { ProfileError(text: error) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct ProfileError: View {
  let text: String
  var body: some View { Text(text).font(.system(size: 11)).foregroundStyle(DossierTheme.danger) }
}

/// One section's title and its growing box.
struct ProfileSection: View {
  enum Title { case label, heading, none }

  let row: EditorSectionRow
  let title: Title
  let isGenerated: Bool
  let error: String?
  let commit: (String) -> Bool
  @State private var draft = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      switch title {
      case .label: ProfileLabel(text: row.name, isGenerated: isGenerated, id: row.name)
      case .heading: ProfileHeading(text: row.name, isGenerated: isGenerated, id: row.name)
      case .none: EmptyView()
      }
      // Suggests the section's text when it's emptied, if the host set a provider (#36).
      editor
      if let error { ProfileError(text: error) }
    }
    .onAppear { draft = row.content }
    .onChange(of: row.content) { _, new in draft = new }
  }

  private var editor: some View {
    var editor = SuggestiveTextEditor(
      text: $draft, field: row.name, identifier: "section.\(row.name)",
      onAccept: { _ = commit($0) }, onFocusLost: { _ = commit(draft) })
    editor.growsFrom = 52
    return editor.padding(6).profileBox()
  }
}

struct ProfileHeading: View {
  let text: String
  var isGenerated = false
  let id: String

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Text(text).font(DossierTheme.serif(size: 22))
        .accessibilityAddTraits(.isHeader)
      if isGenerated { GeneratedMark(id: id).font(.system(size: 12, weight: .semibold)) }
    }
  }
}

/// The switch between a section's items and its Markdown.
struct EditAsTextButton: View {
  @Binding var isOn: Bool
  let id: String

  var body: some View {
    Button(isOn ? "Show as a list" : "Edit as text") { isOn.toggle() }
      .buttonStyle(.plain)
      .font(.system(size: 11))
      .foregroundStyle(DossierTheme.textMuted)
      .accessibilityIdentifier("\(id).asText")
  }
}

// MARK: - Open questions

/// The Open Questions groups, each question with a box for its answer.
struct OpenQuestionsForm: View {
  let model: SingleFileEditorModel
  @Binding var text: String
  @State private var asText = false

  /// "NEEDED BEFORE PORTRAIT / VIEWS · 1 OF 2 ANSWERED"; the name alone when nothing is answered.
  static func heading(_ group: OpenQuestionGroup) -> String {
    let answered = group.questions.count { $0.isAnswered }
    let name = (group.name ?? "Questions").uppercased()
    return answered == 0 ? name : "\(name) · \(answered) OF \(group.questions.count) ANSWERED"
  }

  var body: some View {
    let groups = Array(model.questionGroups.enumerated()).filter { !$0.element.questions.isEmpty }
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        ProfileHeading(
          text: "Open questions", isGenerated: model.generated.contains(SingleFileEditorModel.questionsSection),
          id: SingleFileEditorModel.questionsSection)
        Spacer(minLength: 8)
        EditAsTextButton(isOn: $asText, id: "openQuestions")
      }
      if asText {
        rawSection(SingleFileEditorModel.questionsSection, model: model, text: $text)
      } else if groups.isEmpty {
        Text("No open questions").foregroundStyle(DossierTheme.textMuted)
          .accessibilityIdentifier("openQuestions.none")
      } else {
        ForEach(groups, id: \.offset) { index, group in
          Text(Self.heading(group))
            .font(.system(size: 12, weight: .semibold)).tracking(0.6)
            .foregroundStyle(DossierTheme.textMuted)
            .accessibilityIdentifier("openQuestions.group.\(index)")
          ForEach(group.questions) { question in card(question, group: index) }
        }
        if let error = model.sectionErrors[SingleFileEditorModel.questionsSection] { ProfileError(text: error) }
      }
    }
  }

  private func card(_ question: OpenQuestion, group: Int) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(question.isAnswered ? "✓" : "○")
          .fontWeight(.semibold)
          .foregroundStyle(question.isAnswered ? DossierTheme.done : DossierTheme.accent)
          .accessibilityLabel(question.isAnswered ? "Answered" : "Open")
        Text(ProfileMarkdown.inline(ProfileMarkdown.display(question.text)))
      }
      CommitField(
        prompt: "Answer", value: question.answer ?? "", id: "openQuestions.answer.\(group).\(question.index)"
      ) { value in
        guard value.trimmingCharacters(in: .whitespacesAndNewlines) != (question.answer ?? "") else { return false }
        return model.answer(value, group: group, question: question.index) { text = $0 }
      }
    }
    .profileCard(border: question.isAnswered ? DossierTheme.border : DossierTheme.accent.opacity(0.45))
  }
}

/// A section as Markdown, for what its list can't do.
@MainActor @ViewBuilder
private func rawSection(_ name: String, model: SingleFileEditorModel, text: Binding<String>) -> some View {
  if let row = model.sections.first(where: { $0.name == name }) {
    ProfileSection(row: row, title: .none, isGenerated: false, error: model.sectionErrors[name]) { value in
      model.setSection(name, to: value) { text.wrappedValue = $0 }
    }
  }
}

enum ProfileMarkdown {
  /// Markdown's emphasis and links as styled text; the text itself when it can't be read.
  static func inline(_ markdown: String) -> AttributedString {
    (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(markdown)
  }

  /// A question on one line, without its footnote references.
  static func display(_ text: String) -> String {
    text.replacing(/\[\^[^\]\s]+\]/, with: "").split(whereSeparator: \.isNewline).joined(separator: " ")
  }
}

// MARK: - Canon

/// The canon facts with their sources, and **Add a canon fact**.
struct CanonForm: View {
  let model: SingleFileEditorModel
  @Binding var text: String
  @State private var asText = false
  @State private var isAdding = false
  /// The fact being edited, and its Markdown.
  @State private var editing: (index: Int, markdown: String)?

  private static let name = SingleFileEditorModel.canonSection

  /// "Author", "Stated · Inferred", or that there's none.
  static func sourceLabel(_ fact: CanonFact) -> String {
    fact.sources.isEmpty ? "No source" : fact.sources.map(\.rawValue).joined(separator: " · ")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline) {
        ProfileHeading(text: "Canon", isGenerated: model.generated.contains(Self.name), id: Self.name)
        Spacer(minLength: 8)
        if model.canon != nil { EditAsTextButton(isOn: $asText, id: "canon") }
      }
      if let facts = model.canon, !asText {
        ForEach(facts) { fact in
          if editing?.index == fact.index { editor(fact) } else { card(fact) }
        }
        if isAdding {
          CanonAddForm(isShown: $isAdding) { fact, source, note in
            model.addCanon(fact, source: source, note: note) { text = $0 }
          }
        } else {
          Button("Add a canon fact") { isAdding = true }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .contentShape(Rectangle())
            .overlay {
              RoundedRectangle(cornerRadius: DossierTheme.controlRadius)
                .strokeBorder(DossierTheme.borderDashed, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .accessibilityIdentifier("canon.add")
        }
        if let error = model.sectionErrors[Self.name] { ProfileError(text: error) }
      } else {
        rawSection(Self.name, model: model, text: $text)
      }
    }
    // Facts are known by their place, so an edit elsewhere ends the one that's open.
    .onChange(of: model.canon) { editing = nil }
  }

  private func card(_ fact: CanonFact) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(ProfileMarkdown.inline(fact.text))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("canon.fact.\(fact.index)")
      Text(Self.sourceLabel(fact))
        .font(.system(size: 11)).foregroundStyle(DossierTheme.textMuted)
        .help(fact.notes.map { "\($0.source?.rawValue ?? $0.label): \($0.text)" }.joined(separator: "\n"))
        .accessibilityIdentifier("canon.source.\(fact.index)")
      Menu {
        Button("Edit") { editing = (fact.index, fact.markdown) }
          .accessibilityIdentifier("canon.edit.\(fact.index)")
        Button("Remove", role: .destructive) { model.setCanon(at: fact.index, to: "") { text = $0 } }
          .accessibilityIdentifier("canon.remove.\(fact.index)")
      } label: {
        Image(systemName: "ellipsis")
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .accessibilityLabel("Change this fact")
      .accessibilityIdentifier("canon.menu.\(fact.index)")
    }
    .profileCard(border: DossierTheme.border)
  }

  private func editor(_ fact: CanonFact) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      TextField(
        "Fact", text: Binding(get: { editing?.markdown ?? "" }, set: { editing?.markdown = $0 }), axis: .vertical
      )
      .padding(8)
      .profileBox()
      .accessibilityIdentifier("canon.editor.\(fact.index)")
      HStack(spacing: 8) {
        Button("Done") {
          let markdown = editing?.markdown ?? fact.markdown
          editing = nil
          if markdown != fact.markdown { model.setCanon(at: fact.index, to: markdown) { text = $0 } }
        }
        .accessibilityIdentifier("canon.editor.done")
        Button("Cancel") { editing = nil }
          .accessibilityIdentifier("canon.editor.cancel")
      }
      .controlSize(.small)
    }
    .profileCard(border: DossierTheme.borderControl)
  }
}

/// A new fact: its text, where it comes from, and what §9.3 asks of that source.
private struct CanonAddForm: View {
  @Binding var isShown: Bool
  let add: (String, ClaimSource, String) -> Bool
  @State private var fact = ""
  @State private var source = ClaimSource.author
  @State private var note = Self.today
  @FocusState private var focused: Bool

  private static var today: String { Date.now.formatted(.iso8601.year().month().day()) }

  private static func prompt(_ source: ClaimSource) -> String {
    switch source {
    case .stated: "Where: episodes/01.fountain:12"
    case .inferred: "Why it follows"
    case .author: "When you decided it"
    }
  }

  private func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      TextField("What is true about this character", text: $fact, axis: .vertical)
        .focused($focused)
        .padding(8)
        .profileBox()
        .accessibilityIdentifier("canon.new.fact")
      Picker("Source", selection: $source) {
        ForEach(ClaimSource.allCases) { Text($0.rawValue).tag($0) }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .accessibilityIdentifier("canon.new.source")
      .onChange(of: source) { _, new in note = new == .author ? Self.today : "" }
      TextField(Self.prompt(source), text: $note)
        .padding(.horizontal, 8)
        .frame(height: 32)
        .profileBox()
        .accessibilityIdentifier("canon.new.note")
      HStack(spacing: 8) {
        Button("Add") { if add(fact, source, note) { isShown = false } }
          .disabled(isBlank(fact) || isBlank(note))
          .accessibilityIdentifier("canon.new.add")
        Button("Cancel") { isShown = false }
          .accessibilityIdentifier("canon.new.cancel")
      }
      .controlSize(.small)
    }
    .profileCard(border: DossierTheme.borderControl)
    .onAppear { focused = true }
  }
}

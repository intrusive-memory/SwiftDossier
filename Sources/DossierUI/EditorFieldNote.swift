import SwiftUI

/// A line the host shows under one field of ``CharacterEditor``: what it knows about the value that
/// the file alone can't say ("Found in EP103, scene 4").
public struct EditorFieldNote: Sendable, Equatable {
  public var text: String
  /// Whether the note confirms the value; shown with a ✓.
  public var isConfirmed: Bool

  public init(_ text: String, isConfirmed: Bool = false) {
    self.text = text
    self.isConfirmed = isConfirmed
  }
}

extension EnvironmentValues {
  /// The notes ``CharacterEditor`` shows, by front-matter key.
  @Entry public var editorFieldNotes: [String: EditorFieldNote] = [:]
}

extension View {
  /// Sets the notes under the fields of a ``CharacterEditor`` inside this view, by front-matter key.
  public func editorFieldNotes(_ notes: [String: EditorFieldNote]) -> some View {
    environment(\.editorFieldNotes, notes)
  }
}

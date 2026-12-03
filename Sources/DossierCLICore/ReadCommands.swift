import ArgumentParser
import Dossier
import DossierCore
import Foundation

struct ListCommand: DossierSubcommand {
  static let configuration = CommandConfiguration(
    commandName: "list", abstract: "List a bundle's assets.")
  @Argument(help: "The bundle.") var bundle: String
  @Option(help: "Only this kind.") var kind: String?
  @Option(help: "Only this variant.") var variant: String?
  @Option(help: "Only this status: selected, candidate or rejected.") var status: String?
  @OptionGroup var output: OutputOptions

  func execute(io: CommandIO) throws -> Int32 {
    let target = try openBundle(bundle)
    let assets = target.assets(kind: kind.map(AssetKind.init(rawValue:)), variant: variant)
      .filter { status == nil || $0.status.rawValue == status }
    if io.json {
      io.emit(["assets": assets.map(assetJSON)])
    } else {
      for asset in assets { io.line(assetLine(asset)) }
    }
    return 0
  }
}

struct CandidatesCommand: DossierSubcommand {
  static let configuration = CommandConfiguration(
    commandName: "candidates", abstract: "List the files in .generations/<CHARACTER>/, which aren't in the bundle.")
  @Argument(help: "The bundle.") var bundle: String
  @Option(help: "Only this kind.") var kind: String?
  @Option(help: "Only this variant.") var variant: String?
  @OptionGroup var output: OutputOptions

  func execute(io: CommandIO) throws -> Int32 {
    let target = try openBundle(bundle)
    let found = target.candidates(kind: kind.map(AssetKind.init(rawValue:)), variant: variant)
    if io.json {
      io.emit([
        "candidates": found.map { candidate -> [String: Any] in
          [
            "name": candidate.name, "path": candidate.url.path,
            "kind": candidate.kind.map { $0.rawValue as Any } ?? NSNull(),
            "variant": candidate.variant.map { $0 as Any } ?? NSNull(),
            "sidecar": candidate.sidecar.map { $0.path as Any } ?? NSNull(),
          ]
        }
      ])
    } else {
      for candidate in found {
        let kind = candidate.kind.map(\.rawValue) ?? "-"
        let sidecar = candidate.sidecar == nil ? "" : "  (sidecar)"
        io.line("\(kind)  \(candidate.variant ?? "-")  \(candidate.name)\(sidecar)")
      }
    }
    return 0
  }
}

struct ValidateCommand: DossierSubcommand {
  static let configuration = CommandConfiguration(
    commandName: "validate",
    abstract: "Validate a bundle, a project's CAST.md, or one bundle as its project sees it.",
    discussion: """
      dossier validate <bundle>             the bundle alone
      dossier validate --cast CAST.md       every member's bundle, the pointers and orphans
      dossier validate <bundle> --cast CAST.md   the findings for that bundle, from the project

      With --cast, the project's locations are included: PROJECT.md beside CAST.md names the \
      locations index, and a location bundle is reported on as its entry sees it.

      A page is compared with the template this tool carries: another template, older or \
      newer, is W-STALE.

      Exits 0 when clean, 1 with warnings only, 2 with any error.
      """)
  static var failureStatus: Int32 { 2 }

  @Argument(help: "The bundle.") var bundle: String?
  @Option(help: "The CAST.md.") var cast: String?
  @OptionGroup var output: OutputOptions

  func validate() throws {
    if bundle == nil && cast == nil { throw ValidationError("give a bundle, --cast CAST.md, or both") }
  }

  /// One finding, as printed.
  private struct Line {
    let code: String
    let level: String
    let message: String
    let path: String?
  }

  /// Each member of a `CAST.md`: its name, its §7 hash, and where its `manifest:` leads, which
  /// `make acceptance` reads. Empty for a file that can't be read, which is already `E-CAST`.
  private func memberLines(cast: URL) -> [[String: Any]] {
    guard let loaded = try? Cast.load(cast) else { return [] }
    return loaded.members.map { member in
      [
        "character": member.character, "hash": member.hash,
        "manifest": loaded.manifestURL(of: member).map { $0.path as Any } ?? NSNull(),
      ]
    }
  }

  func execute(io: CommandIO) throws -> Int32 {
    let template = try DossierTemplate.current
    let report: ValidationReport
    var extra: [Line] = []
    switch (bundle, cast) {
    case (let bundle?, nil):
      report = try DossierBundle.validate(at: fileURL(bundle), template: template)
    case (nil, let cast?):
      report = try DossierBundle.validate(cast: fileURL(cast), template: template)
    case (let bundle?, let cast?):
      (report, extra) = try bundleFromProject(bundle: fileURL(bundle), cast: fileURL(cast), template: template)
    case (nil, nil):
      throw CLIFailure("usage", "give a bundle, --cast CAST.md, or both", status: 64)
    }

    let lines =
      report.findings.map {
        Line(code: $0.code.rawValue, level: $0.level.rawValue, message: $0.message, path: $0.path)
      } + extra
    let status: Int32 =
      lines.contains { $0.level == "error" } ? 2 : (lines.isEmpty ? 0 : 1)

    if io.json {
      var object: [String: Any] = [
        "status": Int(status),
        "findings": lines.map { line -> [String: Any] in
          ["code": line.code, "level": line.level, "message": line.message, "path": line.path.map { $0 as Any } ?? NSNull()]
        },
        "completeness": report.completeness.map { entry -> [String: Any] in
          [
            "bundle": entry.bundlePath, "tier": entry.report.tier.rawValue,
            "isComplete": entry.report.isComplete, "missingRequired": entry.report.missingRequired,
            "rows": entry.report.rows.map { row -> [String: Any] in
              ["id": row.id, "label": row.label, "level": row.level.rawValue, "satisfied": row.isSatisfied]
            },
          ]
        },
        "minorCast": report.minorCast.map { entry -> [String: Any] in
          [
            "character": entry.character, "tier": entry.report.tier.rawValue,
            "isComplete": entry.report.isComplete, "missingRequired": entry.report.missingRequired,
          ]
        },
      ]
      if bundle == nil, let cast { object["members"] = memberLines(cast: fileURL(cast)) }
      io.emit(object)
    } else {
      for line in lines {
        io.line("\(line.level) \(line.code)\(line.path.map { " \($0)" } ?? ""): \(line.message)")
      }
      let errors = lines.filter { $0.level == "error" }.count
      io.line("\(errors) errors, \(lines.count - errors) warnings")
    }
    return status
  }

  /// §14 for one bundle with the member `CAST.md` gives it. A bundle no member points at is
  /// validated alone and reported as an orphan, as the project-wide run would.
  private func bundleFromProject(
    bundle: URL, cast castURL: URL, template: PageTemplate
  ) throws -> (ValidationReport, [Line]) {
    guard let cast = try? Cast.load(castURL) else {
      // The project run reports the unreadable CAST.md as E-CAST.
      return (try DossierBundle.validate(cast: castURL, template: template), [])
    }
    // §16.1: a location bundle is reached from the locations index PROJECT.md names, not from a
    // member, so its findings are the project run's about it, with paths relative to the bundle.
    if let opened = try? DossierBundle.open(at: bundle), opened.isLocation {
      let project = try DossierBundle.validate(cast: castURL, template: template)
      let base = cast.directory.standardizedFileURL.path
      let full = bundle.standardizedFileURL.path
      guard full.hasPrefix(base + "/") else { return (try DossierBundle.validate(at: bundle, template: template), []) }
      let relative = String(full.dropFirst(base.count + 1))
      let findings = project.findings.compactMap { finding -> Finding? in
        guard let path = finding.path else { return nil }
        if path == relative { return Finding(code: finding.code, message: finding.message, path: nil) }
        guard path.hasPrefix(relative + "/") else { return nil }
        return Finding(code: finding.code, message: finding.message, path: String(path.dropFirst(relative.count + 1)))
      }
      // §16.7: a location bundle no entry points at is still reported on, alone.
      let index = DossierProject(directory: cast.directory).discoverLocations().index
      let isListed = index?.entries.contains { entry in
        index?.manifestURL(of: entry)?.deletingLastPathComponent().standardizedFileURL.path == full
      } ?? false
      if !isListed {
        let alone = try DossierBundle.validate(at: bundle, template: template)
        return (ValidationReport(findings: alone.findings + findings, completeness: []), [])
      }
      return (ValidationReport(findings: findings, completeness: []), [])
    }
    guard let member = castMember(pointingAt: bundle, in: cast) else {
      let alone = try DossierBundle.validate(at: bundle, template: template)
      let orphan = Line(
        code: Finding.Code.orphan.rawValue, level: Finding.Code.orphan.level.rawValue,
        message: "No CAST.md member points at \(bundle.lastPathComponent)", path: nil)
      return (alone, [orphan])
    }
    guard let opened = try? DossierBundle.open(at: bundle, member: member) else {
      return (try DossierBundle.validate(at: bundle, template: template), [])
    }
    return (try opened.validate(template: template), [])
  }
}

struct CheckCommand: DossierSubcommand {
  static let configuration = CommandConfiguration(
    commandName: "check",
    abstract: "Report on CHARACTER.md: front matter, sections against the tier, footnotes, open questions.",
    discussion: """
      Read-only. The tier is the CAST.md member's role with --cast; without it, the role copied \
      into CHARACTER.md or the manifest. Open questions are reported, not judged.

      Exits 0 when clean, 1 with warnings only, 2 with any error.
      """)
  static var failureStatus: Int32 { 2 }

  @Argument(help: "The bundle.") var bundle: String
  @Option(help: "The CAST.md, which gives the tier.") var cast: String?
  @OptionGroup var output: OutputOptions

  func execute(io: CommandIO) throws -> Int32 {
    let url = fileURL(bundle)
    var found: Cast.Member?
    if let cast {
      do {
        found = castMember(pointingAt: url, in: try Cast.load(fileURL(cast)))
      } catch {
        throw CLIFailure(Finding.Code.cast.rawValue, error.localizedDescription, status: 2)
      }
    }
    var report = try DossierBundle.open(at: url, member: found).checkDescription()
    if cast != nil, found == nil {
      report.append(.init(.file, code: .orphan, "No CAST.md member points at \(url.lastPathComponent)"))
    }

    if io.json {
      io.emit(Self.json(report))
    } else {
      printReport(report, io: io)
    }
    return report.exitStatus
  }

  private static func json(_ report: DescriptionCheckReport) -> [String: Any] {
    [
      "status": Int(report.exitStatus),
      "hasFile": report.hasFile,
      "frontMatterKeys": report.frontMatterKeys,
      "tier": report.tier.map { $0.rawValue as Any } ?? NSNull(),
      "tierSource": report.tierSource.map { $0.rawValue as Any } ?? NSNull(),
      "sections": report.sections.map { row -> [String: Any] in
        ["name": row.name, "level": row.level.rawValue, "present": row.isPresent, "hasContent": row.hasContent]
      },
      "otherSections": report.otherSections,
      "footnotes": [
        "undefined": report.footnotes.undefined, "unused": report.footnotes.unused,
        "unclassified": report.footnotes.unclassified,
      ],
      "openQuestions": report.openQuestions.map { group -> [String: Any] in
        [
          "group": group.name.map { $0 as Any } ?? NSNull(), "standard": group.isStandard,
          "empty": group.isEmpty, "items": group.items,
        ]
      },
      "issues": report.issues.map { issue -> [String: Any] in
        [
          "area": issue.area.rawValue, "level": issue.level.rawValue,
          "code": issue.codeText.map { $0 as Any } ?? NSNull(), "message": issue.message,
        ]
      },
    ]
  }

  private func printReport(_ report: DescriptionCheckReport, io: CommandIO) {
    if report.hasFile, !report.sections.isEmpty {
      let source = report.tierSource.map { " (from \($0.rawValue))" } ?? ""
      io.line("tier: \(report.tier?.rawValue ?? "none")\(source)")
      let present = report.sections.filter(\.isPresent).map(\.name)
      let absent = report.sections.filter { !$0.isPresent }.map(\.name)
      io.line("sections: \(present.count) of \(report.sections.count)")
      if !absent.isEmpty { io.line("  absent: \(absent.joined(separator: ", "))") }
      if !report.otherSections.isEmpty { io.line("  other: \(report.otherSections.joined(separator: ", "))") }
      io.line("open questions:\(report.openQuestions.isEmpty ? " none" : "")")
      for group in report.openQuestions {
        io.line("  \(group.name ?? "(no group)"): \(group.items.count)")
        for item in group.items { io.line("    - \(item)") }
      }
    }
    for issue in report.issues {
      io.line("\(issue.level.rawValue)\(issue.codeText.map { " \($0)" } ?? "") [\(issue.area.rawValue)]: \(issue.message)")
    }
    let errors = report.issues.filter { $0.level == .error }.count
    io.line("\(errors) errors, \(report.issues.count - errors) warnings")
  }
}

struct RenderCommand: DossierSubcommand {
  static let configuration = CommandConfiguration(
    commandName: "render", abstract: "Write a bundle's page, or the page of every member of a CAST.md with a dossier.",
    discussion: """
      dossier render <bundle> --cast CAST.md   that bundle's page; its member comes from CAST.md
      dossier render --cast CAST.md         every member with a dossier, reported one by one

      A page needs its CAST.md member (§7), so a bundle needs --cast; CAST.md is never searched \
      for. Without it the render fails with cast-required and writes nothing. A member that \
      doesn't point at the bundle is refused.

      The same inputs give the same bytes. A render that fails leaves the previous page and \
      manifest as they were. Exits 0, or 1 when any render fails.

      A file that doesn't match its entry refuses the render, except the page being replaced. Run \
      refresh to accept a changed file (E-FILE-HASH) or drop a missing one with no asset \
      (E-FILE-MISSING); an asset's missing file must be restored, or the asset removed.
      """)

  @Argument(help: "The bundle.") var bundle: String?
  @Option(help: "The CAST.md.") var cast: String?
  @OptionGroup var output: OutputOptions

  func validate() throws {
    if bundle == nil && cast == nil { throw ValidationError("give a bundle, --cast CAST.md, or both") }
  }

  func execute(io: CommandIO) throws -> Int32 {
    guard let bundle else {
      guard let cast else { throw CLIFailure("usage", "give a bundle, --cast CAST.md, or both", status: 64) }
      return try renderAll(cast: fileURL(cast), io: io)
    }
    let directory = fileURL(bundle)
    guard let cast else {
      throw CLIFailure(
        "cast-required", "A page needs its CAST.md member (§7); pass --cast CAST.md. Nothing was written.")
    }
    let castURL = fileURL(cast)
    let loaded = try Cast.load(castURL)
    guard let member = castMember(pointingAt: directory, in: loaded) else {
      throw CLIFailure("member-not-found", "No member of \(castURL.path) points at \(directory.path)")
    }
    var target = try DossierBundle.open(at: directory, member: member)
    let page = try target.renderPage()
    if io.json {
      io.emit(Self.object(member: member, bundle: directory, page: page))
    } else {
      io.line("Rendered \(page.url.path) (\(page.sizeBytes) bytes)")
    }
    return 0
  }

  private func renderAll(cast castURL: URL, io: CommandIO) throws -> Int32 {
    let loaded = try Cast.load(castURL)
    var reports: [[String: Any]] = []
    var failed = 0
    for member in loaded.members where member.pointer != nil {
      let directory = loaded.manifestURL(of: member)?.deletingLastPathComponent()
      do {
        guard var target = try loaded.openBundle(for: member), let directory else { continue }
        let page = try target.renderPage()
        reports.append(Self.object(member: member, bundle: directory, page: page))
        if !io.json { io.line("\(member.character): rendered \(page.url.path) (\(page.sizeBytes) bytes)") }
      } catch {
        failed += 1
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        reports.append([
          "character": member.character, "status": "failed",
          "bundle": directory.map { $0.path as Any } ?? NSNull(),
          "error": ["code": String(String(describing: error).prefix { $0 != "(" }), "message": message],
        ])
        if !io.json { io.note("\(member.character): failed: \(message)") }
      }
    }
    if io.json {
      var object: [String: Any] = ["members": reports]
      if failed > 0 {
        object["error"] = ["code": "render-failed", "message": "\(failed) of \(reports.count) renders failed"]
      }
      io.emit(object)
    } else {
      io.line("\(reports.count - failed) of \(reports.count) rendered")
    }
    return failed > 0 ? 1 : 0
  }

  private static func object(member: Cast.Member, bundle: URL, page: RenderedPage) -> [String: Any] {
    [
      "character": member.character, "status": "rendered", "bundle": bundle.path, "page": page.url.path,
      "sizeBytes": page.sizeBytes, "role": member.fields.role.map { $0.rawValue as Any } ?? NSNull(),
      "banner": page.banner.map { ["code": $0.code.rawValue, "path": $0.path.map { $0 as Any } ?? NSNull()] },
    ]
  }
}

struct MigrateCommand: DossierSubcommand {
  static let configuration = CommandConfiguration(
    commandName: "migrate", abstract: "Migrate a version 1 bundle. Not available yet.")
  @Argument(help: "The bundle.") var bundle: String?
  @Option(help: "The CAST.md.") var cast: String?
  @Flag(help: "Perform the migration; a dry run otherwise.") var apply = false
  @OptionGroup var output: OutputOptions

  func execute(io: CommandIO) throws -> Int32 {
    throw CLIFailure(
      "not-available", "migrate is not available: it is phase 4 of the plan and has not been built", status: 69)
  }
}

struct PreviewCommand: AsyncDossierSubcommand {
  static let configuration = CommandConfiguration(
    commandName: "preview", abstract: "Build a bundle's page for viewing, writing only into the bundle's .preview/.",
    discussion: """
      dossier preview <bundle>                 the page, stored in the bundle's .preview/; prints its path
      dossier preview <bundle> --cast CAST.md  the same, with the bundle's cast member on the page
      dossier preview <bundle> --rebuild       brings the manifest up to the disk, then builds and \
      stores the page even when it is already stored
      dossier preview <bundle> --to F          the page, written to F; nothing is stored in the bundle

      The page is built from the bundle as it is, ignoring any page it holds. A file that \
      doesn't match its entry is listed on the page rather than refusing it, and an image or \
      sample that can't be read is left off. Without --cast the page has no CAST.md member; no \
      CAST.md is looked for. --to and --rebuild can't be combined: --rebuild writes to the bundle.

      With --json: character, bundle, page, key, hit (the stored page was already there) and \
      member, plus refreshError (code, message) when --rebuild's refresh refused; the page was \
      then built from the manifest as it was, and the exit status is still 0.

      Exits 0, or 1 when the page can't be built (CHARACTER.md missing or not UTF-8) or can't \
      be stored.
      """)

  @Argument(help: "The bundle.") var bundle: String
  @Option(help: "The project's CAST.md, for the page's cast member.") var cast: String?
  @Flag(help: "Refresh the manifest, then build and store the page even when it is stored.") var rebuild = false
  @Option(help: "Where to write the page, instead of the bundle's .preview/.") var to: String?
  @OptionGroup var output: OutputOptions

  func validate() throws {
    if rebuild && to != nil {
      throw ValidationError("--rebuild writes to the bundle's .preview/ and can't be combined with --to.")
    }
  }

  func execute(io: CommandIO) throws -> Int32 {
    throw CLIFailure("async-required", "preview must be run through DossierCLI.runAsync", status: 70)
  }

  func executeAsync(io: CommandIO) async throws -> Int32 {
    let directory = fileURL(bundle)
    // The member is the one `--cast` names, and nothing is looked for without it (PV-3, PV-27).
    var target = try DossierBundle.openForPreview(at: directory, cast: cast.map(fileURL))
    var file: URL
    var key: String
    var hit = false
    var refreshError: (any Error)?
    if let to {
      file = fileURL(to)
      key = try target.previewKey()
      try Data(try target.previewPage().html.utf8).write(to: file, options: .atomic)
    } else {
      let result: PreviewResult
      if rebuild {
        let rebuilt = try await target.rebuild(cast: cast.map(fileURL))
        result = rebuilt.preview
        refreshError = rebuilt.refreshError
      } else {
        result = try target.showPreview()
      }
      guard let stored = result.pageURL else {
        throw CLIFailure(
          "preview-not-stored",
          "the page was built but couldn't be stored in \(PreviewStore(bundle: directory).directory.path): "
            + (result.storeError?.localizedDescription ?? "unknown error"))
      }
      file = stored
      key = result.key
      hit = result.hit
    }
    if io.json {
      var object: [String: Any] = [
        "character": target.manifest.character, "bundle": directory.path, "page": file.path,
        "key": key, "hit": hit, "member": target.member != nil,
      ]
      if let refreshError {
        let name = String(String(describing: refreshError).prefix { $0 != "(" })
        object["refreshError"] = [
          "code": name,
          "message": (refreshError as? LocalizedError)?.errorDescription ?? refreshError.localizedDescription,
        ]
      }
      io.emit(object)
    } else {
      if let refreshError {
        io.note("warning: the manifest wasn't refreshed: \((refreshError as? LocalizedError)?.errorDescription ?? refreshError.localizedDescription)")
      }
      io.line(file.path)
    }
    return 0
  }
}

---
type: doc
title: Integrating SwiftDossier
updated: 2026-11-21
---

# Integrating SwiftDossier

For app and tool developers who read, write or show `.dossier` character bundles. The format
is defined by [dossier-format](https://github.com/intrusive-memory/dossier-format)
(`docs/DOSSIER-FORMAT.md`, format version 2); `§` numbers below refer to that document.

## 1. Choose a product

| Product | Use it to | Depends on |
|---------|-----------|------------|
| `DossierCore` | Read bundles and `CAST.md`: assets, selections, staleness, completeness, update status. No writers. | Foundation, CryptoKit, SwiftReparto, Yams |
| `Dossier` | Create and write bundles, refresh, crop faces, check `CHARACTER.md`, validate, render the committed page, and build the preview. | `DossierCore`, SwiftReparto, Yams, ImageIO, Vision, CoreGraphics, UniformTypeIdentifiers |
| `DossierUI` | Show one bundle in SwiftUI with `DossierView`. | `Dossier`, `DossierCore`, SwiftUI, WebKit |
| `dossier` | Use the command-line tool from scripts. Run `dossier help`; build it with `make release`. | `Dossier`, swift-argument-parser |

Link the smallest product that does the job. A read-only app should link `DossierCore`
alone, so ImageIO and Vision stay out of its build. `Dossier` links `DossierCore` but doesn't
re-export it: `import Dossier` and `import DossierCore` when you use both.

```swift
.package(url: "https://github.com/intrusive-memory/SwiftDossier.git", .upToNextMinor(from: "0.11.0"))
// in a target: .product(name: "Dossier", package: "SwiftDossier")   // or DossierCore, DossierUI
```

Requirements: macOS 26 or iOS 26, Swift 6.2 (Swift 6 language mode, strict concurrency).

Some public types come from SwiftReparto and are not re-exported: `Cast.Member.fields` is a
`CastMember`, and `completeness(tier:)` takes a `CastRole`. If you name those types, add
SwiftReparto as a direct dependency and `import SwiftReparto`.

## 2. Open and read a bundle (`DossierCore`)

Open a bundle directly, or through the project's `CAST.md`. Going through `CAST.md` attaches
the member, which staleness and completeness need.

```swift
import DossierCore

// Directly. No member, so member-dependent checks are left out.
let bundle = try DossierBundle.open(at: bundleURL)

// Through CAST.md.
let cast = try Cast.load(castURL)
for member in cast.members {
  guard let bundle = try cast.openBundle(for: member) else { continue }  // nil: no dossier
  let portrait = bundle.selectedAsset(kind: .portrait)
  let portraitFile = portrait.flatMap { bundle.fileURL(forPath: $0.path) }
  let neutral = bundle.sampleURL(variant: "neutral")
  let stale = bundle.stale()                    // [StaleFinding]
  let report = try bundle.completeness()        // CompletenessReport?, nil without a role
}
```

Reading API at a glance:

| API | Returns |
|-----|---------|
| `bundle.manifest` | `Manifest`: `character`, `role`, `assets`, `files`, `prompts`, ... |
| `bundle.assets(kind:variant:)` | `[Asset]` in manifest order; `nil` arguments match anything |
| `bundle.selectedAsset(kind:variant:)` | The `selected` asset, or `nil` |
| `bundle.fileURL(forPath:)` | A file URL inside the bundle, or `nil` for a path that breaks §5.2 |
| `bundle.sampleURL(variant:model:)` | The selected voice sample's file |
| `bundle.identityPrompt`, `bundle.artStyle`, `bundle.pageURL` | Convenience reads |
| `bundle.stale(template:)` | `[StaleFinding]`. Pass `try DossierTemplate.current` (from `Dossier`) to include the page template. |
| `bundle.completeness()` / `completeness(tier:)` | `CompletenessReport?` |
| `bundle.updateStatus(at:)` | `UpdateStatus`; `isUpdating` is true while another writer holds a marker (§5.7) |
| `bundle.displayName` | How people name the character (§5.1): the member's `displayName`, else the manifest's copy; `nil` for a location |
| `asset.storyboardLabel` | The phrase a storyboard tool sends with the image as a reference (§5.4) |
| `bundle.dossierType`, `bundle.isLocation` | Character or location (§16.1); see section 11 |
| `CanonicalName.canonicalize(_:)` / `isCanonical(_:)` | §2 names |

`Asset`, `Manifest` and the other model types are read-only views over the manifest JSON.
Their setters are not public.

### Inputs, staleness and completeness

`asset.derivedFrom` is the asset's `[DerivedInput]` (§7). Most inputs name a file or record by
its `sha256`. A hosted voice, one a service keeps, is a `voice` input instead, with `provider`
(lowercase, as the member's normal-form `voices` key) and `voiceId`, and no hash. A
`voiceSample` has a `vox` or a `voice` input. `asset.provenance.instructMethod` says how a
sample's delivery instruction was sent (`parameter`, `audio-tag`, or a tool's own word; any
string is returned).

`stale(template:)` reports each selected asset whose input no longer matches (§7):

- A file input is stale when its hash differs from the current selection of that role, or the
  role has none (`.input(role:recorded:current:)`).
- A `voice` input is stale when the member's normal-form `voices[provider]` doesn't hold its
  `voiceId`, including when the member has no key for that provider
  (`.voice(provider:voiceId:current:)`; `current` is `nil` when the key is absent).
- `castMember` and `voice` inputs are read from the member. Open the bundle without one and
  neither is checked, so neither makes anything stale.
- An image whose `provenance.artStyle` differs from `CHARACTER.md`'s is stale (`.artStyle`).
- An imported `face`, `view` or `expression`, one with `provenance.copiedFrom`
  (`asset.isImported`), is never stale: neither its inputs nor its `artStyle` are compared. A
  portrait with `copiedFrom` keeps its `artStyle` check.
- An accepted mismatch isn't reported (format 2.2.0, §7, DF-100). `asset.accepted` lists the
  asset's `AcceptedEntry`s. A file input of `portrait`, `face`, `vox` or `description` role is
  current when an entry for that role has the hash of the role's current selection, and a
  differing `artStyle` is current when an entry has `CHARACTER.md`'s. A later change matches no
  entry, and the asset is stale again.

To let a person accept a stale asset as it is ("accept as is"), call
`try bundle.acceptStale(path: asset.path)` (or `dossier accept <bundle> <path>`). It adds an
entry for each mismatch that can be accepted and writes only `manifest.json`: `derivedFrom` and
`provenance` still say what was sent, and the page doesn't go out of date. A `castMember`,
`bundle`, `template` or `voice` input, a role with no selection, and an `artStyle` when
`CHARACTER.md` has none can't be accepted and stay stale; with nothing to accept, nothing is
written. A page can't be accepted (`DossierWriteError.acceptanceNotAllowed`): render it again.
Call it only when a person asks; never accept on their behalf.

`completeness()` reads the rows of `data/tiers.json` against the member's tier (§8.3). The voice
is hosted when a selected `voiceSample` has a current `voice` input. Then `vox.1.7b` and
`vox.0.6b` are satisfied, and one selected `neutral` sample with a current `voice` input, whatever
its `model`, satisfies both `sample.neutral` rows. A `neutral` sample made from a `.vox` counts
only for its own size. `sample.range` and `voicePrompt` don't change. Without a member, no voice
is hosted.

### Principals and the minor cast (format 3.0.0)

Only a **principal** gets a dossier: `lead`, `supporting`, `guest`, `narrator` and `costar`
(§8.3, DF-101). Read the list from the table rather than restating it:

```swift
let table = try TierTable.bundled()
table.principal                        // [.lead, .supporting, .guest, .narrator, .costar]
try TierTable.isPrincipal(.underfive)  // false
```

An under-five or background member has no bundle. Its voice rows (`voicePrompt`, `vox.*`,
`sample.neutral.*`) are checked against `CAST.md` and the **minor-cast folder**,
`characters/minor-cast/voice/` beside `CAST.md` (DF-102); every other row is `none`.

```swift
let folder = cast.minorCastFolder                         // or MinorCastFolder(castDirectory:)
folder.voxURL(character: "NIGHT PORTER")                  // …/voice/NIGHT PORTER.vox
folder.neutralSampleURL(character: "NIGHT PORTER", model: "1.7b")
                                                          // …/voice/sample-NIGHT PORTER-neutral-1.7b.m4a
for entry in try cast.minorCastCompleteness() where !entry.report.isComplete {
  print(entry.character, "missing", entry.report.missingRequired)
}
```

A `vox` row is met when a `model` in the `.vox`'s `embeddings` contains the size, a neutral row
when a sample's `<model>` contains it (both case-insensitively). A hosted voice (a `voices` key
other than `voxalta`) meets both `vox` rows, and then any neutral sample of the member meets both
neutral rows. A sample named without a model counts only for a hosted voice. A 2.x bundle such a
member already has is still read and validated, but its assets don't count: its `completeness()`
is the member's, it is never `W-INCOMPLETE`, and its page shows no completeness.

## 3. Validate and handle findings (`Dossier`)

Validation never changes anything. It throws only when a resource bundled with the package
can't be read. Problems in the bundle are findings, not errors.

```swift
import Dossier
import DossierCore

let template = try DossierTemplate.current
let report = try bundle.validate(template: template)
// Or: try DossierBundle.validate(at: url, template: template)    // any directory, no member
// Or: try DossierBundle.validate(cast: castURL, template: template) // whole project

for finding in report.findings where finding.level == .error {
  print(finding.code.rawValue, finding.path ?? "", finding.message)
}
for entry in report.completeness where !entry.report.isComplete {
  print(entry.bundlePath, "missing", entry.report.missingRequired)
}
for entry in report.minorCast where !entry.report.isComplete {  // under-five and background
  print(entry.character, "missing", entry.report.missingRequired)   // a report, not a finding
}
// report.exitStatus: 0 clean, 1 warnings only, 2 errors
```

`DossierBundle.validate(cast:)` also reports the project's locations, found from `PROJECT.md`
beside `CAST.md` (section 11). `DossierBundle.validate(project:)` takes the project directory and
works without a `CAST.md`.

`Finding.Code` holds §14's stable codes (`E-FILE-HASH`, `W-STALE`, ...); match on the code,
not the message. `template: nil` skips the template comparison. `E-FILE-HASH` and
`E-FILE-MISSING` usually mean "run `refresh`", not "the bundle is broken" (section 4).

## 4. Write and update a bundle (`Dossier`)

**SwiftDossier is the only writer of `manifest.json`.** Never edit, generate or patch it
yourself. Every write below copies or writes the file, rescans, recomputes the checksum,
writes the manifest atomically and reads it back. When a write throws, `manifest.json` holds
what it held before.

`DossierBundle` is a value type. The writing methods are `mutating` and leave your variable
holding the bundle as written, so keep it in a `var`.

```swift
import Dossier
import DossierCore

// Create an empty bundle and add its member to CAST.md (through SwiftReparto).
let created = try DossierBundle.create(
  character: "Mary Smith", role: "lead", in: charactersDirectory, cast: castURL
) { castReport in
  if let suggestion = castReport.suggestion { print(suggestion) }  // throw here to stop
}
var bundle = created.bundle

// Add a generated portrait and select it in the same write.
let portrait = try bundle.add(
  portraitPNG, kind: .portrait,
  options: AddOptions(sidecar: sidecarURL, select: true))

try bundle.reject(path: oldPath)              // kept, marked rejected
try bundle.setPrompt(.identity, "A tall woman in her forties")
```

| API | What it does |
|-----|--------------|
| `DossierBundle.create(character:role:in:cast:beforeCastWrite:)` | New empty bundle; canonicalizes the name; sets the member's `role` and `manifest` in `CAST.md`. Returns `CreatedBundle`. |
| `add(_:kind:options:)` | Copies a file in, names images by content, folds provenance from a sidecar or PNG metadata, records `derivedFrom`. Never overwrites. |
| `select(path:)` / `reject(path:)` | Status changes (§5.4). `select` demotes the previous selection to `candidate`. |
| `acceptStale(path:at:)` | Accepts a selected asset's current mismatches (§7, DF-100), so it no longer reads as stale. Changes only `accepted`. Not on a page. |
| `setPrompt(_:_:)` | Sets one `prompts` key (`PromptKey.identity`, `.portrait`, `.subject`). |
| `remove(path:)` | Deletes one asset and its file. Derived assets stay and read as stale. |
| `delete()` | Deletes the whole bundle. `CAST.md` is not changed. |
| `refresh(cast:beforeCastWrite:)` | Brings the manifest up to the disk. Returns `RefreshReport`. |
| `candidates(kind:variant:in:)` | Lists `.generations/<CHARACTER>/` (outside the bundle) so you can `add` from it. |

`AddOptions` carries `variant`, `model`, `sampleText`, `language`, `label`, `sidecar`,
`referenceRoles`, `provenance`, `derivedFrom`, `createdAt`, `select` and more. `JSONObject`
has no public initializer, so build `provenance` by parsing JSON:
`try JSONValue.parse(Data(#"{"notes":"hand-picked"}"#.utf8)).objectValue`.

Without `derivedFrom`, `add` works the inputs out from the current selection. A `voiceSample`
made with a hosted voice has no `.vox` to look up, so pass its `voice` input, parsed the same
way, as `DerivedInput(json:)`. An explicit list for a `voiceSample` must hold a `vox` or a `voice`
input. A `face`, `view` or `expression` whose `provenance` has `copiedFrom` is imported: `add`
records no inputs for it unless you pass some.

### How refresh works

The files on disk are the source of truth; the manifest is an index of them. Other writes
record exactly the files they wrote and leave every other entry alone, so a file someone
changed in Finder or a text editor stays `E-FILE-HASH` until you refresh.

`refresh(cast:)`:

- accepts listed files whose bytes changed (`report.accepted`), keeping their names and
  reporting names that no longer match their hash (`report.nameMismatches`);
- drops entries of listed files that are gone and have no asset (`report.dropped`);
- adopts files another tool put in the bundle, as `candidate`, by §5.6's rules
  (`report.adopted`), and says why the rest stay unclassified (`report.unclassified`);
- given `CAST.md`, points an orphan's member at the bundle when its name matches exactly
  (`report.orphan`). A near match is never adopted.

It writes nothing when there is nothing to accept, drop or adopt. If an asset's file is
missing it refuses the whole call with `DossierWriteError.assetFilesMissing(_:)`; every other
write refuses that bundle too, and `remove(path:)` is the way out.

```swift
do {
  let report = try bundle.refresh(cast: castURL)
  report.unclassified.forEach { print($0.path, $0.reason) }
} catch DossierWriteError.assetFilesMissing(let paths) {
  // Ask the user: restore the files, or remove those assets.
}
```

### Editing CHARACTER.md

```swift
var description = try CharacterDescription.read(from: bundle) ?? CharacterDescription(text: "")
try description.setFrontMatter("artStyle", .string("ink and wash"))  // edits one key only
try description.markEdited("artStyle")                               // leaves draft.generated
try description.write(to: &bundle)
```

`setSection(named:content:)` replaces one `##` section's content and leaves every other byte alone,
and `isEditable(key:)` says whether `setFrontMatter` can change a key without losing text. See
§12.

### Showing that a bundle is being updated

Each single write holds an update marker (§5.7) on its own. To make a sequence show as one
update to viewers, wrap it:

```swift
try bundle.withUpdate(label: "regenerate views") { bundle in
  _ = try bundle.add(front, kind: .view, options: AddOptions(variant: "front", select: true))
  _ = try bundle.add(back, kind: .view, options: AddOptions(variant: "back", select: true))
}
```

There is an `async` overload of `withUpdate(label:isolation:_:)` for a body that suspends.
For an update spanning separate calls or processes, use `beginUpdate(label:writer:lifetime:now:)`,
`renewUpdate(id:lifetime:now:)` and `endUpdate(id:)`. A marker is a signal, not a lock.

## 5. Crop faces and check descriptions (`Dossier`)

```swift
// Crop the face out of the selected portrait and select it.
let face = try bundle.deriveFace()                                    // Vision finds the face
let fixed = try bundle.deriveFace(box: FaceBox(x: 120, y: 80, width: 200, height: 200))
print(face.asset.path, face.crop.side, face.wasWritten, fixed.handSet)

// Check CHARACTER.md against the member's tier. Read-only.
let check = try bundle.checkDescription()
for issue in check.issues {
  print(issue.area.rawValue, issue.level.rawValue, issue.codeText ?? "", issue.message)
}
```

`deriveFace(box:detector:)` uses, in order: the box you pass, the selected face's recorded
box, or the largest face the detector finds. The default detector is `VisionFaceDetector()`;
pass your own `FaceDetector` in tests. With no selected portrait it throws
`DossierWriteError.noSelectedPortrait`; with no face, `.noFaceFound(_:)`.

`checkDescription()` reports front matter, sections against the tier, footnotes and open
questions in a `DescriptionCheckReport`. A missing or unreadable file is an issue in the
report, not a throw. `exitStatus` follows `ValidationReport`'s convention.

## 6. Render the committed page (`Dossier`)

`renderPage()` writes `<CHARACTER>-dossier.html` into the bundle and registers it as the
selected `dossier` asset. It needs the bundle's `CAST.md` member, so open the bundle through
the cast:

```swift
let cast = try Cast.load(castURL)
guard let member = cast.members.first(where: { $0.character == name }),
  var bundle = try cast.openBundle(for: member)
else { return }

let page = try bundle.renderPage()         // RenderedPage: asset, url, sizeBytes, banner
```

Without a member it throws `DossierWriteError.missingDerivedInput(kind:role:)`. It also refuses
when the integrity check finds changed or missing files (`renderRefusedByIntegrity`); run
`refresh` first. The same inputs and template give the same bytes. On failure the previous
page and manifest are left as they were.

## 7. Build and show the preview (`Dossier`)

The preview is the page built for viewing only. It never touches the committed page, works
without a `CAST.md` member, and lists integrity problems in a banner instead of refusing.

```swift
// The member comes from the CAST.md you pass. Nothing searches for one; nil means no member.
let bundle = try DossierBundle.openForPreview(at: bundleURL, cast: castURL)
let result = try bundle.showPreview()      // PreviewResult
// Show result.pageURL (<bundle>/.preview/<key>.html), or result.html when it couldn't be stored.
```

`PreviewResult`:

| Property | Meaning |
|----------|---------|
| `key` | The preview key (§11.1): a hash of `manifest.json`'s bytes, the member's hash and the template's hash. |
| `hit` | `true` when `.preview/<key>.html` was already there. Nothing was built or written. |
| `pageURL` | The stored page, or `nil` when it was built but couldn't be stored. |
| `html` | The page built this time; `nil` on a hit. Self-contained (images as `data:` URIs). |
| `banner` | Integrity findings shown on the page; `nil` on a hit. |
| `storeError` | Why storing failed (read-only volume, no permission), or `nil`. Not thrown. |

**What a hit means.** The key reads only `manifest.json`. A hit means the manifest, member
and template are unchanged since the stored page was built. An edit that bypasses the writer,
such as `CHARACTER.md` saved from a text editor, leaves the key as it was, so the stale page
still hits. That is what **Rebuild** is for.

**Rebuild** refreshes the manifest, then builds and stores the page even on a hit, while
holding an update marker:

```swift
var bundle = try DossierBundle.openForPreview(at: bundleURL, cast: castURL)
let rebuilt = try await bundle.rebuild(cast: castURL)   // RebuildResult
// rebuilt.preview: hit is always false. rebuilt.refreshError: the refresh refused (say, an
// asset's file is missing); the page was still built, from the manifest as it was.
```

### Showing a stored page without building

`showPreview()` builds on a miss, which reads every file in the bundle. Two calls only look
at what is already stored, so a viewer can show something at once and build later, off the
main actor.

| API | Returns | Use it when |
|-----|---------|-------------|
| `bundle.storedPreview()` (throws) | A `PreviewResult` with `hit == true`, `pageURL` set and `html`/`banner` `nil` when `.preview/<key>.html` exists; `nil` on a miss. Reads only `manifest.json` (for the key) and the file's metadata. Builds and writes nothing. | You are on the main actor or must stay cheap: show a hit at once, and on `nil` start `showPreview()` off the main actor. |
| `PreviewStore(bundle: url).anyStoredPage()` | The URL of a `.preview/*.html` file whatever its key (the most recently modified if there are several), or `nil`. Reads only the directory listing and metadata. Doesn't open the bundle or compute a key. | The bundle is being updated (`updateStatus(at:).isUpdating`): the manifest may be mid-change, so don't compute a key or build. Show the last stored page and wait for the marker to clear. |

```swift
// The order DossierView follows (§11.1, Showing a bundle).
if UpdateStatus.read(bundle: bundleURL, at: Date()).isUpdating {
  show(PreviewStore(bundle: bundleURL).anyStoredPage())         // may be out of date, or nil
} else if let hit = try bundle.storedPreview(), let page = hit.pageURL {
  show(page)                                                    // current; nothing built
} else {
  let result = try await buildOffMain(bundle)                   // your wrapper around showPreview()
  show(result)
}
```

`previewPage()` builds a `PreviewPage` (`html`, `key`, `banner`) and writes nothing;
`previewKey()` gives the key alone. `PreviewStore(bundle:)` also has `directory`,
`storedPage(forKey:)` and `store(_:)`. `showPreview`, `storedPreview`, `previewPage` and `previewKey` each have a `template:`
overload. The ones without it use `DossierTemplate.current`.

**The `.preview/` store.** Previews live in `<bundle>/.preview/` as `<key>.html`. Storing a
page writes it to a temporary file, renames it into place, then removes everything else in
`.preview/` except `.gitignore`. The library creates `.preview/.gitignore` containing `*`, so
previews are never committed. Building writes nothing in the bundle outside `.preview/`.
`manifest.json` changes only on a rebuild, and only when its refresh finds something to change.

## 8. Embed the viewer (`DossierUI`)

The README shows the basics: `DossierView(bundleURL:cast:)`, the `refreshToken` variant, the
standard header, the accessory, `project:`, `onField:`, `header:`, and a `Commands` that reads
`@FocusedValue(\.dossierRebuild)`. This section adds what you need to wire it into an app.

```swift
import DossierUI

// In the accessory, with the project's title and a field handler:
//   DossierView(bundleURL: url, cast: castURL,
//               project: DossierProjectContext(title: "The Lighthouse Keepers"),
//               onField: { key in selectedField = key }) { RebuildBadge() }
struct RebuildBadge: View {
  @Environment(\.dossierRebuild) private var rebuild
  var body: some View {
    if rebuild.isRebuilding { Text("Rebuilding...") }
  }
}
```

- **The header (DH-3 to DH-8).** The standard `DossierHeader` shows the breadcrumb (project
  title, then the character), the role badge, an update state, Rebuild and your accessory. The
  character's name is `CastMember.displayName` from `CAST.md`, else the canonical name; that is
  why SwiftReparto 0.3.0 is the floor. Pass `project: DossierProjectContext(title:bundlePath:)`
  to fill the breadcrumb and its help text. The package never reads `PROJECT.md`, so read it
  in the host. With no title the breadcrumb is the character alone.
- **`onField` (DH-12).** `onField: (@MainActor (String) -> Void)?` receives the key of a field
  clicked in the page, such as `expressions.happy`. Messages other than a string body from the
  page's `dossier` handler are ignored, and the handler is installed only when `onField` is
  non-nil.
- **A custom header (DH-9).** `header: (DossierHeaderModel) -> some View` replaces the standard
  header. `DossierHeader(model:)` is public, so a custom header can wrap it.
  `DossierHeaderModel` carries `project`, `character`, `displayName`, `role`, `update` and
  `rebuild`. The notes stay under whichever header is used.
- **What it shows.** On a hit the stored page appears at once. On a miss it builds off the
  main actor and shows a spinner. While another writer holds an update marker it shows the
  last stored page with a note, and computes nothing until the marker clears.
- **When it reloads.** It watches the bundle directory for `manifest.json` replacements and
  update markers coming and going, without polling. Changing `refreshToken` forces a recheck.
  Changing `bundleURL` or `cast` cancels any build in flight. An edit that doesn't go through
  the writer isn't seen; that's what Rebuild is for.
- **`DossierRebuildAction`.** The view publishes it in the environment (`\.dossierRebuild`,
  non-optional, a no-op outside a `DossierView`) and as a focused scene value
  (`\.dossierRebuild`, `nil` when no `DossierView` is in the focused scene). Calling it is
  `@MainActor` and does nothing while `isRebuilding` is true.
- **Notes.** A refresh refusal and a failure to store the preview appear as dismissible notes
  above the page. The view has no other controls; put app actions in the accessory.
- **Links.** The page's `http`, `https` and `mailto` links open in the system browser or mail
  app. Other navigation is cancelled. The web view gets read access to `.preview/` only.
- **Security scope.** The view asks for nothing new. The app's existing security scope on
  the project folder covers its reads and its writes to `.preview/` and `manifest.json`, so
  the bundle and the `CAST.md` you pass must be inside a folder the app already holds.

`DossierViewModel`, `PreviewWebView`, `ManifestWatcher` and the `PreviewBuilding` protocol are
public so the view can be tested. Prefer `DossierView`; build your own UI on the `Dossier`
preview API instead of these pieces.

## 9. Errors and concurrency

### What throws

| Error type | Module | Thrown by |
|------------|--------|-----------|
| `DossierError` | `DossierCore` | Opening and reading: missing or invalid manifest, unknown version, not a `.dossier` directory, unreadable `CAST.md`, bad pointer, unreadable bundled resource. |
| `DossierWriteError` | `Dossier` | Every write: schema violations, missing asset files, duplicates, name and cast problems, face cropping, render refusals, update markers. |
| `DescriptionError` (alias `CharacterDescriptionError`) | `Dossier` | Reading or editing `CHARACTER.md` or `LOCATION.md`; also preview and rebuild when `CHARACTER.md` is missing or not UTF-8. |
| `PreviewStoreError` | `Dossier` | `PreviewStore.store(_:)` with an invalid key. |

All of them conform to `LocalizedError` except `PreviewStoreError`. Validation findings,
description-check issues, refresh refusals during a rebuild and preview store failures are
reported in results, not thrown. `DossierTemplate.current`, `.version` and `.sha256` are
throwing getters: write `try DossierTemplate.current`.

### What is async

Only `rebuild(cast:)`, `rebuild(cast:template:)` and the `async` overload of `withUpdate` are
`async`. Everything else in `DossierCore` and `Dossier` is synchronous, does file I/O, and is
not bound to any actor.

### The main actor

- `DossierView`, `DossierViewModel` and `DossierRebuildAction.callAsFunction()` are
  `@MainActor`. The `perform` closure you give `DossierRebuildAction(isRebuilding:perform:)`
  must be `@MainActor @Sendable`.
- Don't build previews, render, refresh, crop faces or validate on the main actor; they read
  every file in the bundle and may decode images. `rebuild(cast:)` is `nonisolated`; `await`
  it. Wrap the synchronous calls in a `@concurrent` function or a task off the main actor.
- `storedPreview()` and `updateStatus(at:)` read only `manifest.json`, metadata and markers,
  and are fine on the main actor.

### Sendable

`DossierBundle`, `Cast`, `Manifest`, `Asset`, every report and result type, and the error
enums are `Sendable`; `RebuildResult.refreshError` and `PreviewResult.storeError` are
`(any Error)?`. `FaceDetector`, `PreviewBuilding` and `ManifestWatchStarting` require
`Sendable` conformers. `beforeCastWrite` closures are synchronous and not `Sendable`.
Copies of a `DossierBundle` share no state: reopen to see another writer's changes.

## 10. Rules for integrators

- **The format belongs to dossier-format.** What a bundle is, what a field means and what a
  code means are defined in
  [dossier-format `docs/DOSSIER-FORMAT.md`](https://github.com/intrusive-memory/dossier-format).
  If it is silent on something you need, raise it there. Don't encode your own rule in an app.
- **Don't hand-edit `manifest.json`.** Write through `Dossier` or the `dossier` CLI. To bring
  the manifest up to files changed on disk, call `refresh`.
- **Don't write `.preview/` yourself, and don't commit it.** The library owns the store and
  writes its `.gitignore`.
- **Write `CAST.md` through SwiftReparto.** SwiftDossier sets only a member's `role` and
  `manifest`, and only through Reparto.
- **The format is 3.0.0.** This package pins dossier-format `v3.0.0`: principal replaces major,
  and under-five and background voices live in the minor-cast folder (DF-101, DF-102).
- **Make a dossier only for a principal.** `DossierBundle.create` refuses an under-five or
  background role (`DossierWriteError.roleNotPrincipal`). Put their voices in the minor-cast folder.
- **Don't write `.locations-page/` yourself, and don't commit it.** As with `.preview/`, the
  library owns the store and writes its `.gitignore`.
- **`PROJECT.md` belongs to SwiftProyecto.** SwiftDossier reads its `locations` and `title`
  keys and writes neither.

## 11. Locations

A **location bundle** (§16) is a `.dossier` bundle whose manifest has `dossierType: "location"`.
Its name is in the manifest's `character`, its description is `LOCATION.md`, and it holds
**plates**: empty sets, one per camera setup, that a storyboard tool paints a scene's people
onto. It has no member, no tier, no completeness and no page of its own.

### Finding a project's locations

Locations are found from `PROJECT.md`'s front-matter key `locations`, the path of the locations
index (`LOCATIONS.md` by convention), and from nothing else.

```swift
import DossierCore

let project = DossierProject(directory: projectURL)   // the directory holding CAST.md
switch project.discoverLocations() {
case .none: break                                       // no PROJECT.md, or no locations key
case .projectUnreadable(let error), .indexUnreadable(_, let error): print(error)  // E-CAST
case .indexMissing(let path): print("no index at", path)                          // W-POINTER
case .index(let index):
  for entry in index.entries {                          // index order
    guard let bundle = try index.openBundle(for: entry), bundle.isLocation else { continue }
    for plate in bundle.selectedPlates {                // location.views order, then byte order
      print(entry.location, plate.variant ?? "", bundle.fileURL(forPath: plate.path) as Any)
    }
  }
}
```

| API | Returns |
|-----|---------|
| `DossierProject.title` | `PROJECT.md`'s `title`, when it is a non-empty string |
| `DossierProject.discoverLocations()` | `LocationsDiscovery`, §16.2's five outcomes; `.index` holds a `LocationsIndex` |
| `LocationsIndex.entries` | Each `Entry`: `location` (the name), `pointer`, and the entry's other keys in `fields` |
| `index.manifestURL(of:)`, `index.openBundle(for:)` | As `Cast`'s, relative to the index's directory |
| `bundle.manifest.location` | The `LocationRecord`: `name`, `description`, `theme`, `views` (in manifest order) |
| `bundle.plates(variant:)` | Every plate, takes included |
| `bundle.selectedPlate(variant:)` | The selected plate for a view |
| `bundle.selectedPlates` | One selected plate per variant, in the LOCATIONS page's order |

A `CAST.md` member that points at a location bundle, or an entry that points at a character
bundle, is `E-TYPE-MISMATCH`. Validation of a location bundle alone, with
`DossierBundle.validate(at:)`, applies §16's rules from its `dossierType`.

### The LOCATIONS page

A project's locations share one synthesized page (§16.6), built on demand from the index and the
bundles and cached in `.locations-page/<key>.html` beside the index. It works like the preview:

```swift
import Dossier

if let result = try DossierProject(directory: projectURL).showLocationsPage() {
  // Show result.pageURL, or result.html when it couldn't be stored (result.storeError).
  // To show one location, scroll to LocationsIndex.sectionID(forLocation: entry.location).
}
```

`showLocationsPage(title:)` on a `LocationsIndex` does the same with a title you pass;
`storedLocationsPage(title:)` returns a hit without building; `rebuildLocationsPage(title:)`
builds and stores even on a hit; `buildLocationsPage(title:)` builds without writing. While
`index.isUpdatingABundle()` is true, show `LocationsPageStore(index:).anyStoredPage()` and build
nothing (§16.6 step 1). Nothing is ever written in a bundle. `renderPage()` and the preview
calls throw `DossierWriteError.kindNotWritable` for a location bundle, which has no page of its
own.

A host shows the page when the index or the `locations/` directory beside it is selected, and
at the location's section when a location bundle is (§16.7). `DossierUI` doesn't do this yet.

## 12. Single-file views

A host that holds the text of one loose `CHARACTER.md`, `LOCATION.md` or `LOCATIONS.md` (no bundle,
no manifest) shows it with the single-file views. A view takes the file's text from the host and
never reads or writes the file. Every edit goes into the text you bound; saving is yours.

### The views (`DossierUI`)

| View | Takes |
|---|---|
| `CharacterPreview(text:context:)` | A character file's text; its header fields and sections as a page |
| `LocationPreview(text:context:)` | A location file's text |
| `CharacterEditor(text:context:)` | A `Binding<String>` of a character file |
| `LocationEditor(text:context:)` | A `Binding<String>` of a location file |
| `LocationsIndexPreview(text:context:refreshToken:accessory:)` | A `LOCATIONS.md` text. With `context.projectFolder` it shows the project's LOCATIONS page; without, the entries read from the text |

`SingleFileContext(fileURL:projectFolder:)` is display data only: the file's URL for a title, and
the project folder, which only `LocationsIndexPreview` uses. It is not `DossierProjectContext`,
which describes a bundle inside a project. Each view has a static `identity`
(`SingleFileViewIdentity`: a label and an SF Symbol) for a host's tab or sidebar. A file whose front
matter can't be read is shown with its problem and its body as it is, and an editor refuses to edit
it.

### The key rule (D-4, D-6)

An editor writes only these front-matter keys. Every other key is listed read-only, with the reason.

- CHARACTER.md: the keys `fields.json` takes from front matter, plus `role`.
- LOCATION.md: `location` and `theme`.

A key whose lines hold a YAML comment, an anchor or an alias is read-only too, since setting it would
replace those lines. Ask `isEditable(key:)` on `CharacterDescription` or `LocationDescription`.
Sections are edited as a whole: `setSection(named:content:)` changes that section's content, its
heading and every other section stay as written, and a section the file lacks is added at the end.

### Notes under a field

`CharacterEditor` shows what the file alone can't say, if you give it: a line under a field, by
front-matter key, with a ✓ when it confirms the value.

```swift
CharacterEditor(text: $text)
  .editorFieldNotes(["sampleLine": EditorFieldNote("Found in EP103, scene 4", isConfirmed: true)])
```

### Suggestions in empty boxes (`SuggestiveTextEditor`)

The section boxes of `CharacterEditor` and `LocationEditor` can suggest their own text. Give the
editor a provider and an empty box that loses focus asks it, then shows the answer as dimmed text
in the box: Tab or **Accept** puts it in (committed like typed text), **Another suggestion** asks
again, typing drops it, and a failed ask shows the error's `localizedDescription` under the box.
Nothing changes in your text until a suggestion is accepted. Without a provider the boxes are
plain text editors.

```swift
struct ModelSuggestions: SuggestionProvider {
  func suggest(_ request: SuggestionRequest) async throws -> String {
    // request.field is the section's name ("Appearance"); request.rejected holds the
    // suggestions passed over with Another suggestion, oldest first.
    try await myModel.suggestText(for: request.field, avoiding: request.rejected)
  }
}

CharacterEditor(text: $text)
  .suggestionProvider(ModelSuggestions())
```

`DossierUI` makes no network or model calls of its own: what to ask, and of what, is yours.
`SuggestiveTextEditor(text:field:provider:identifier:onAccept:onFocusLost:)` is public, for
your own boxes. Accessibility identifiers: the editor's own (`section.<name>` in the editors), then
`.suggestion`, `.accept`, `.another`, `.progress` and `.message` after it.

### Without a view (`Dossier`)

```swift
import Dossier

var location = LocationDescription(text: text)         // frontMatter, frontMatterProblem, sections
try location.setFrontMatter("theme", .string("COAST"))
location.setSection(named: "Blocking", content: "The door is on the left.\n")
let edited = location.text                              // only those lines differ
try location.write(to: fileURL)

let page = SingleFilePage(text: text)                   // the HTML the previews draw
```

`CharacterDescription` also edits two sections by item. Each returns `false`, with the text
unchanged, when there is no such item:

```swift
var character = CharacterDescription(text: text)
character.openQuestions[0].questions[1].answer          // nil until it's answered
character.setAnswer("Slight", group: 0, question: 1)    // adds "  Answer: Slight" under the question
character.canonFacts?.first?.sources                    // [.author]; canonFacts is nil when it's text only
character.addCanonFact("Left-handed", source: .author, note: "2026-12-27")
character.setCanonFact(at: 0, markdown: "")             // removes it, and the footnotes only it used
```

The `Answer:` line is SwiftDossier's convention: dossier-format says nothing about answers. A tool
that decides whether questions are open should read `questions` and `isAnswered`, not `items`.

`CharacterDescription` has the same `setSection` and `isEditable`. Both throw `DescriptionError`
(`CharacterDescriptionError` is an alias of it). From `DossierCore`,
`LocationsIndex(text:url:)` reads a locations index from its text with the checks `load(_:)` makes
and reads nothing from disk; `url` says where the file is.

### Checking against a real project

`make acceptance PROJECT=<path>` ends by running `DossierTests/RealProjectRoundTripTests` on the
project's `characters/HUNTER.dossier/CHARACTER.md`. The suite copies the file, changes one key and
one section, and checks that only those lines differ and the `aliases:` lines are byte-identical.
It runs only when `DOSSIER_ACCEPTANCE_PROJECT` is set, which the script does through
`TEST_RUNNER_DOSSIER_ACCEPTANCE_PROJECT`, the prefix xcodebuild needs to forward a variable to the
test process. The project is never written.

# Task State To WinGet Manifest Contract

## Contents

- [Data Flow](#data-flow)
- [Installer Entry Matching](#installer-entry-matching)
- [Update Mode And Replace Mode](#update-mode-and-replace-mode)
- [Explicit Installer Overrides](#explicit-installer-overrides)
- [Download And Parser Updates](#download-and-parser-updates)
- [Release Date](#release-date)
- [Locale Entries](#locale-entries)
- [Default Locale](#default-locale)
- [Rewriting A Published Version](#rewriting-a-published-version)
- [Post-Processing](#post-processing)

## Data Flow

```text
Script.ps1
  `-- CurrentState.Version / Installer[] / Locale[] / ReleaseTime / DefaultLocale
          |
          v
PackageTask.Submit()
  `-- Send-WinGetManifest
        +-- read latest reference manifest
        +-- move the default locale the state states
        +-- Update-WinGetManifest
        |    +-- match installer entries
        |    +-- download or reuse cached installers
        |    +-- hash and statically parse installers
        |    `-- apply locale entries
        +-- optimize field levels and redundant ARP fields
        +-- serialize and validate
        `-- write dry output or submit a pull request
```

Task state is an update description, not a replacement YAML manifest. Existing author intent remains the baseline unless an entry explicitly overrides it or a trusted parser refreshes a field that already exists.

## Installer Entry Matching

Without `Query`, these fields select an existing effective installer:

- `InstallerLocale`
- `Architecture`
- `InstallerType`
- `NestedInstallerType`
- `Scope`

They are matching keys and are not copied back as overrides. All matching keys present in the task entry must exist with the same case-sensitive value in the old effective installer. The last matching task entry wins. Every old installer must match an entry, or update mode throws.

An omitted matching key acts as a wildcard: it places no restriction on that field. Do not write `Scope = '*'` or use `$null` for this purpose. When one installer asset supports both existing scopes, omit `Scope` and use one task entry to update both `user` and `machine` entries while preserving their scopes:

```powershell
$this.CurrentState.Installer += [ordered]@{
  Architecture  = 'x64'
  InstallerType = 'nullsoft'
  InstallerUrl  = $Release.X64Url
}
```

Keep selectors that distinguish different assets, such as `Architecture` or `InstallerType`. Add `Scope` only when scope-specific assets or updates require it. These wildcard rules apply to normal update mode. Replace mode builds the installer set from task entries and needs explicit entries for the scopes to retain.

Example for two existing WiX entries:

```powershell
$this.CurrentState.Installer += [ordered]@{
  Architecture  = 'x86'
  InstallerType = 'wix'
  InstallerUrl  = $Release.X86Url
}
$this.CurrentState.Installer += [ordered]@{
  Architecture  = 'x64'
  InstallerType = 'wix'
  InstallerUrl  = $Release.X64Url
}
```

The architecture and type identify the old entries. `InstallerUrl` is applied. The updater removes the old hash and release date, downloads each new URL, and recomputes them.

Use `Query` when the selector differs from the values to write:

```powershell
$this.CurrentState.Installer += [ordered]@{
  Query        = [ordered]@{ Architecture = 'x64'; Scope = 'machine' }
  InstallerUrl = $Release.X64Url
}
```

A dictionary `Query` requires exact values. A scriptblock `Query` receives an old installer and must return a truthy value. When `Query` exists, other fields update values without selecting entries. Include only intended changes. `RawTherapee.RawTherapee` demonstrates a dictionary query.

## Update Mode And Replace Mode

Normal mode iterates over every old installer and updates it from the last matching current-state entry. It preserves the installer set and is safest for routine release updates.

`WinGetReplaceMode: true` iterates over current-state entries and builds the new installer set from matching old entries. Use it when architectures or installer families can be added or removed, and supply explicit `Query` values whenever the correct base entry is not unambiguous. `Xmind.Xmind` demonstrates a release whose ARM64 entry is retained only when its version matches x64.

## Explicit Installer Overrides

Any non-`Query` key must be a valid installer schema property. Explicit values take priority over parser output. Use this for source-authoritative data or an intentional manifest change, not to repeat data the installer parser can read.

Omit unchanged author-controlled fields from task entries. The updater copies the existing effective installer before applying changes, so a ZIP task can omit `NestedInstallerFiles` entirely when every `RelativeFilePath` and `PortableCommandAlias` stays unchanged. Include that array when a nested path changes with the version, preserving any aliases and other entries that still apply. Do not supply an empty array to mean unchanged. Omission of static fields does not remove the requirement that every existing installer match a task entry in normal update mode. Volatile hashes and release dates are recomputed, and existing parser-owned fields may still be refreshed.

Useful explicit cases include:

- `NestedInstallerFiles` when a release changes the path inside an archive.
- `InstallerSwitches` when the new release changes verified behavior.
- `ProductCode` or `AppsAndFeaturesEntries` only when authoritative source or VM evidence is stronger than the parser and the existing manifest must change.
- `ReleaseDate` when one installer has a date different from `ReleaseTime`.

Do not put task-only keys beside installer schema fields. Persist ETags and other change evidence at the top level of `CurrentState`.

## Download And Parser Updates

For an installer without a supplied hash, manifest generation downloads it with the WinGet-compatible downloader, computes `InstallerSha256`, and reuses the file for analysis. A file registered in `$this.InstallerFiles` takes priority and avoids a second download.

For ZIP installers, analysis extracts only the first authored `NestedInstallerFiles` path. Known types (`msi`, `wix`, `burn`, `nullsoft`, `inno`, `msix`, and `appx`) are checked against their declared type before parsing. A definitive mismatch throws. Incomplete metadata warns and preserves existing fields. Generic `exe` parsing is best effort.

Parser metadata refreshes these authored fields when they already exist and the task did not override them:

- installer `ProductCode`
- `InstallationMetadata.DefaultInstallLocation`
- existing `AppsAndFeaturesEntries` values such as `DisplayName`, `DisplayVersion`, `Publisher`, `ProductCode`, and `UpgradeCode`
- MSIX/AppX identity, signature, minimum OS, platform, and capability fields
- an existing non-package `MinimumOSVersion` when the parser proves it

The updater may remove redundant `AppsAndFeaturesEntries.InstallerType` and structurally empty values. It also removes `ElevationRequirement: elevationRequired` from effective MSI/WiX routes, including ZIP-contained MSI/WiX, under the [current elevation policy](../../../author-winget-manifest/references/manifest/defaults-and-return-codes.md#elevationrequirement). Other elevation values, EXE-wrapper requirements, `Scope`, `Protocols`, `FileExtensions`, `Dependencies`, locale `PackageName`, and locale `Publisher` remain author-controlled.

The parser also does not add every absent optional field. Author the desired manifest shape first. Subsequent task runs keep parser-owned fields current.

## Release Date

`CurrentState.ReleaseTime` is formatted as `yyyy-MM-dd` and copied to every installer entry unless that entry supplies `ReleaseDate`. If neither source is available, the downloader may use a valid installer `Last-Modified` header. Task scripts must not duplicate this fallback by assigning that header to `CurrentState.ReleaseTime`.

```powershell
$this.CurrentState.ReleaseTime = $Release.published_at.ToUniversalTime()
```

## Locale Entries

Each locale entry has this contract:

```powershell
[ordered]@{
  Locale = 'en-US'       # optional
  Key    = 'ReleaseNotes'
  Value  = $ReleaseNotes
}
```

- `Key` and `Value` are required. `Locale` is optional.
- With `Locale`, the entry applies only to an existing locale document with that exact locale. It does not create a new locale manifest.
- Without `Locale`, the entry applies to every locale document whose schema accepts that key. Use this only for genuinely shared values.
- A scalar or collection replaces the field after schema validation.
- `$null` removes the field.
- A scriptblock transforms each existing value and receives that value through the pipeline.

Targeted release notes:

```powershell
$this.CurrentState.Locale += [ordered]@{
  Locale = 'en-US'
  Key    = 'ReleaseNotes'
  Value  = $HtmlNodes | Get-TextContent | Format-Text
}
```

Targeted release-notes URL:

```powershell
$this.CurrentState.Locale += [ordered]@{
  Locale = 'en-US'
  Key    = 'ReleaseNotesUrl'
  Value  = $Release.html_url
}
```

Shared release-notes URL:

```powershell
$this.CurrentState.Locale += [ordered]@{
  Key   = 'ReleaseNotesUrl'
  Value = $Release.html_url
}
```

Transform an existing field during an intentional identifier migration:

```powershell
$this.CurrentState.Locale += [ordered]@{
  Locale = 'en-US'
  Key    = 'PackageName'
  Value  = { $_ -replace '2025', '2026' }
}
```

Before applying locale entries, the updater removes old `ReleaseNotes`. A task must provide notes for the new release or leave them absent. It moves the last year of an inherited copyright statement to the year of the release being written, which is the year the installer of that release states; a version rewritten years after it shipped therefore keeps its own year instead of claiming the current one. It normalizes tags, and keeps `Moniker` only in the default locale. Installer parser names and publishers never overwrite locale `PackageName` or `Publisher`.

## Default Locale

A package states one language as its default: WinGet falls back to it, and its document carries the moniker. A task that knows the language better than the reference set does states it once and the submission applies it for every package the same way.

```powershell
$this.CurrentState['DefaultLocale'] = 'zh-CN'
```

- The stated language becomes the default localization and the reference default is demoted to an additional localization; both documents keep every field they hold.
- The set has to declare a document for the stated language. A task that reads a language the published set does not declare reports that instead of inventing a document for it.
- The installer is the product's own statement of the language its strings are written in, so a task reads the translation of the installer's version resource (`Get-PEVersionTranslation`) instead of guessing from the publisher's page or from the reference set.
- `Send-WinGetManifest` applies the statement with `Set-WinGetManifestDefaultLocale` before the update, so a task neither reorders localizations nor edits the documents it stages.
- A task that states nothing inherits the default locale of the reference, which is what an ordinary version update wants.

## Rewriting A Published Version

A run that rewrites a published version inherits that version's documents: the installer entries keep their hashes, the locale documents keep every field the task does not author, and the submission replaces only what the state supplies. Two rules follow from that inheritance.

- Evidence that depends on when the release shipped must be dated from the version being rewritten, not from today. A release line documented by one article for the whole line states no date of its own, so the published `ReleaseDate` is the date release-era pages are looked up with.
- Text that was written for a release, such as a marketing tagline, must not be taken from a page that states a later release. When no dated copy of it can be read, the task authors nothing and the inherited statement stays: a value that is merely current is a wrong statement about the release, which is worse than the statement the published manifests already hold.
- Publisher copy is authored as the publisher writes it, with one exception: a misspelling that the publisher repeats is corrected through a documented table in the task that states what the page writes and what it means. A package describes the product, and a hand correction in a delivered manifest would be undone by the next run that reads the page again.
- A value that is a convention of the package rather than a publisher statement, such as the license name each locale document states, must not be authored by the task. Authoring one value for every language replaces the convention, and a run that authored it while another did not would let the two drift apart.
- The version a rewrite inherits from is resolved from the published version list rather than assumed: a build the publisher no longer serves has no documents of its own, so the newest published version of its release line supplies them, and the run fails instead of describing the build from another release line.
- The default locale is the language the installer states for itself, not the language the published set chose. A rewrite states that language in `CurrentState.DefaultLocale` (see [Default Locale](#default-locale)) and reports a language the published set does not declare instead of inventing a document for it.

The submission also carries the comment blocks of the published documents into the documents it writes, because a comment is not manifest data and cannot be regenerated. That is how a package keeps recording why a field it deliberately does not state is absent, such as a help-centre URL whose host answers automated validation with HTTP 403. The header of the published document is not carried, because the generated document writes its own header and an older header names the manifest version the document no longer states. A block of field placeholders is filtered line by line: the placeholder of a field the rewrite fills is dropped, and the placeholders of the fields it still omits survive beside the values it now states.

A URL field is authored per locale only when the publisher serves a separate page per language that does not answer the visitor's own language. A help centre that redirects by `Accept-Language` is stated once for every locale, because the redirect already lands each reader on their language, and naming the localized page instead pins every reader to one language. A publisher's home page that always serves one language, or that offers the other languages on their own paths, keeps the localized page each document states: replacing it with the site root sends a reader of the other language to the wrong page. Test the candidate address with an `Accept-Language` of each language the package declares before choosing between one value and a value per locale.

Text that a page states for a release is only evidence when the capture is the publisher's own page for that market. A crawl that answers from outside the market can be redirected to the publisher's international site, which describes another product in another language and carries another menu. A capture of that redirect still holds the publisher's own page, because the crawl stores the page the publisher served before redirecting beside the redirect it answered with, so read the archived response without following its redirect and read the body: the reader must follow only the archive's own answer that resolves a dated request to a capture, and must report the address a capture redirected its visitor to instead of treating the redirect as the page. Check the language the captured document states before reading its menu or its wording, and report a capture that states no page at all, rather than authoring text from a redirect that stored none. A marketing site also changes how it states a menu between builds: the same page can carry the pairs as JSON in a script block, as escaped JSON inside hydration data, and with the address keyed by `path` in one build and `link` in another, so read the pairs through one helper that normalizes the form rather than through a per-task pattern. A footer also names fewer pages in some builds, such as a seasonal promotion layout, so a list read from it states the pages that build names and reports the ones it does not, rather than completing the list from a capture of another date. Another page of the same site in the same era is not a substitute for the footer either: a product page states the pages its own navigation names, which is a shorter list than the footer of the home page. A build can also assemble the page from a script instead of stating the menu in its markup, so a capture whose document states no anchor and no footer names the scripts it loads and the menu is then a literal inside one of them, which the archive keeps beside the page: read the pairs from that literal rather than running the script, and read the script address from the page, because it is content-addressed and changes with the page. A script states no page, so it is read from the capture the date resolves to instead of through a search for the nearest capture that stored one, and a capture that states neither a menu nor a script states no evidence for that build. A build that names its scripts and the chunks they load by their content states the file in the address itself, so an asset the captured page names but the archive never stored is read from the publisher's own address, which answers with the bytes that build loaded; the page is never read that way, because its address states today's page rather than the release's.

A tagline is read the same way across builds. A redesigned page states its product summary in the description metadata and sets the sentence that summary closes with as its headline, and the headline drops the punctuation of that sentence to space the characters, so the wording comes from the metadata and the heading only proves the page presents it as the tagline. Only a build that states one component with two halves separates the tagline from the sentence under it. Read both forms before concluding that a page states no tagline.

A task authors a help-centre URL anyway, because it is where the notes or the documentation live, and lets the submission comment the field. The submission tests each link into a help centre and writes the field as a comment with the reason when the host refuses the request, so the manifest keeps the link for a reader and states no URL that validation rejects. It tests only a help-centre path, because a publisher's own pages answer automated clients and a field whose URL validates must keep its value.

## Post-Processing

After installer and locale updates, `Optimize-WinGetManifest` removes redundant common `InstallerLocale`, ProductCode, InstallerType, normalized name, and publisher values where allowed. Serialization then moves common installer values to manifest level, preserves installer-level overrides, sorts fields, and emits the fixed current headers. Offline validation runs before dry output or submission.

For packages already in the reference repository, [existing-package PR updates](../../../author-winget-manifest/references/submission/existing-packages.md) can reuse a trusted unmerged version with `WinGetExistingPackageAction: UpdatePullRequest`. The default remains normal new-PR submission. A PR can add one version and remove one older published version, but cannot modify unrelated published files. A metadata rewrite edits the documents of a version that is already published rather than adding a version, so the same action rewrites the PR that already edits exactly that version instead of opening a second one: the reference accepts those edited files, the recheck matches them by their own status, and the run replaces the documents on the existing branch.

# BlueStack.BlueStacks
#
# The download article carries the current installer, and the release-notes article lists one
# heading per build. The publisher publishes both articles in every language its help centre
# serves, and each localized page states the language it is written in, so the task reads the
# page's own <html lang> instead of guessing a locale from the URL. Only the publisher's own text
# is authored: nothing is translated by this task, which is why no Simplified Chinese text is
# derived from the Traditional Chinese page (see microsoft/winget-pkgs#445891).
#
# A TargetVersion run rewrites a version that is already published instead of the version the
# download article serves, which is how a published locale tag is corrected (see
# microsoft/winget-pkgs#488216). That run keeps the published installer entries and notes as they
# are, renames the locale tags the publisher states differently today and re-authors the publisher
# metadata for every language, using the languages of the download article because the help centre
# serves the same language set for every release. It writes no state, because the task must keep
# tracking the version the download article serves. A normal run can only change the locales the
# previous version declares, so a tag the publisher restates is carried forward until a TargetVersion
# run corrects it.
#
# The help centre answers some automated clients with HTTP 403, so every page read falls back to
# the shared stealth browser lease. The canonical /hc/articles/<id> and /hc/categories/<id> URLs are
# authored, because they are where the notes and the documentation live, and the submission then
# writes each of them as a comment: winget-pkgs URL validation reports a help centre as Forbidden, so
# a manifest names the page without stating a URL that validation rejects (see
# microsoft/winget-pkgs#446568).

function Get-BlueStacksPageContent {
  <#
  .SYNOPSIS
    Read a BlueStacks help-centre page
  .PARAMETER Uri
    The page to read
  .NOTES
    A failed plain request is retried through the shared stealth browser lease, because the help
    centre answers some automated clients with HTTP 403. An archived copy is read over the plain
    transport only: the archive is a third party that never refuses the client, it only answers
    slowly or stops answering, and a browser waits just as long as a plain request does for a host
    that has gone away.
  #>
  param (
    [Parameter(Position = 0, Mandatory)]
    [string]$Uri
  )

  # A plain request is retried once: a transient error is far more likely than the publisher blocking
  # the client, and the browser lease is the expensive fallback.
  for ($Attempt = 1; ; $Attempt++) {
    try {
      # The archived copies answer more slowly than the publisher, so the shared 15 second limit is
      # raised here instead of failing over to the browser lease.
      return (Invoke-WebRequest -Uri $Uri -OperationTimeoutSeconds 45 -ErrorAction Stop).Content
    } catch {
      if ($Attempt -ge 2) {
        # The browser lease pays for itself only against a host that blocks automated clients. The archive
        # refuses nobody, so its slow or absent answer is not retried with a browser, which would cost
        # minutes per page without ever succeeding.
        if ($Uri -match '^https?://(?:web\.)?archive\.org/') { throw }
        return (Invoke-PlaywrightFetch -Uri $Uri -Headless -Stealth -WaitUntil Load).Content
      }
      Start-Sleep -Seconds 2
    }
  }
}

function Get-BlueStacksArchiveContent {
  <#
  .SYNOPSIS
    Read an Internet Archive service
  .DESCRIPTION
    The archive builds an index when it is asked for one and rate-limits the callers that ask too
    often, so an answer can be a refusal or a cancellation rather than a record even though the
    capture exists. It refuses nobody, so the read is a plain request with spaced attempts, and the
    failure is reported to the caller rather than retried with a browser.
  .PARAMETER Uri
    The archive service to read
  .OUTPUTS
    The response content.
  #>
  param (
    [Parameter(Position = 0, Mandatory)]
    [string]$Uri
  )

  for ($Attempt = 1; ; $Attempt++) {
    try {
      return (Invoke-WebRequest -Uri $Uri -ConnectionTimeoutSeconds 60 -OperationTimeoutSeconds 60 -ErrorAction Stop).Content
    } catch {
      if ($Attempt -ge 3) { throw }
      Start-Sleep -Seconds (3 * $Attempt)
    }
  }
}

function Get-BlueStacksArchivedPage {
  <#
  .SYNOPSIS
    Read the archived copy of a page nearest a date
  .DESCRIPTION
    The archive answers a request for a date with the capture closest to it, so one request returns a
    dated copy of a page where asking the index first would build one. The capture that answered is
    reported with the page, because a copy taken long after a release is not that release's copy.
  .PARAMETER Uri
    The page to read as the archive captured it
  .PARAMETER Date
    The date whose capture to read, as a date or as the text a task state holds
  .OUTPUTS
    An object with Content, the page, and Date with Stamp, the capture the archive answered with.
  #>
  param (
    [Parameter(Position = 0, Mandatory)]
    [string]$Uri,
    [Parameter(Position = 1)]
    $Date
  )

  # A state holds the date as text, and a run without one has no date to aim at.
  $StampDate = Get-Date
  switch ($Date) {
    { $_ -is [datetime] } { $StampDate = $_; break }
    { $_ -is [datetimeoffset] } { $StampDate = $_.Date; break }
    default { foreach ($ParsedDate in [datetime]::MinValue) { if ([datetime]::TryParse([string]$Date, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$ParsedDate)) { $StampDate = $ParsedDate } } }
  }

  for ($Attempt = 1; ; $Attempt++) {
    try {
      # The id_ form returns the page as it was, without the archive's own banner.
      $Response = Invoke-WebRequest -Uri "https://web.archive.org/web/$($StampDate.ToString('yyyyMMdd'))id_/${Uri}" -MaximumRedirection 5 -ConnectionTimeoutSeconds 60 -OperationTimeoutSeconds 60 -ErrorAction Stop
      $Stamp = [regex]::Match($Response.BaseResponse.RequestMessage.RequestUri.AbsoluteUri, '/web/(?<Stamp>\d{8,14})').Groups['Stamp'].Value
      $CaptureDate = $null
      $CaptureDay = [datetime]::MinValue
      if ($Stamp.Length -ge 8 -and [datetime]::TryParseExact($Stamp.Substring(0, 8), 'yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$CaptureDay)) {
        $CaptureDate = $CaptureDay
      }
      return [pscustomobject]@{
        Content = $Response.Content
        Date    = $CaptureDate
        Stamp   = $Stamp
      }
    } catch {
      if ($Attempt -ge 3) { throw }
      Start-Sleep -Seconds (3 * $Attempt)
    }
  }
}

# Installer
$DownloadArticle = Get-BlueStacksPageContent -Uri 'https://support.bluestacks.com/hc/en-us/articles/4402611273485' | ConvertFrom-Html
$DownloadArticleBody = $DownloadArticle.SelectSingleNode("//div[@itemprop='articleBody']")
if (-not $DownloadArticleBody) {
  throw 'The download article has no article body'
}

$InstallerLinks = @(
  foreach ($Link in $DownloadArticleBody.SelectNodes('.//a[@href]')) {
    $Match = [regex]::Match($Link.Attributes['href'].Value, '_(?<Version>\d+\.\d+\.\d+\.\d+)_(?<Architecture>amd64|x86|arm64)_native\.exe$')
    if ($Match.Success) {
      [ordered]@{
        Version      = $Match.Groups['Version'].Value
        Architecture = $Match.Groups['Architecture'].Value
        InstallerUrl = Join-Uri 'https://support.bluestacks.com/' $Link.Attributes['href'].Value
      }
    }
  }
)
if ($InstallerLinks.Count -eq 0) {
  throw 'The download article lists no installer link'
}

# The publisher leaves the x86 link at an older build, so only the entries of the newest version
# describe this release.
$LatestVersion = ($InstallerLinks | Sort-Object -Property { [version]$_.Version } -Bottom 1).Version
$MajorMinorVersion = ($LatestVersion -split '\.')[0..1] -join '.'
$BuildVersion = ($LatestVersion -split '\.')[0..2] -join '.'

$TargetVersion = $Global:DumplingsPreference['TargetVersion']
# A targeted rewrite points the submission pipeline at a staged copy of the published manifests;
# both values let the run restore the shared preference and remove the copy when it is done.
$ReferenceRoot = $null
$PreviousLocalRepoPath = $null
# The release date the archived marketing page is looked up near. A targeted rewrite states it in
# the manifests it rewrites, while a normal run takes it from the notes of the build it delivers.
$TaglineReleaseTime = $null
# A targeted run either rewrites a published version in place or delivers a build the publisher no
# longer serves; the two differ in where the installers, the release date, and the locale set come
# from, so the branch is recorded once here for the code that runs after it.
$BackfilledBuild = $false

# Release notes
# A normal run reads the notes of the build the download article serves, while a targeted rewrite
# reads the notes of the build it rewrites, whose release line the article below documents; that run
# strips the published locale documents of their notes before the delivery, so its notes are filled
# for every language the article documents.
# The two help-centre pages the notes name are stated here as well: the article that documents the
# release line, and the category that documents the product line. Both are authored because a reader
# needs them, and the submission writes them as comments because validation rejects a help centre.
$ReleaseNotesUrl = $null
$Documentations = $null
if ($TargetVersion) {
  $NotesMajorMinorVersion = ($TargetVersion -split '\.')[0..1] -join '.'
  $NotesBuildVersion = ($TargetVersion -split '\.')[0..2] -join '.'
  $NotesMissingLogLevel = 'Verbose'
} else {
  $NotesMajorMinorVersion = $MajorMinorVersion
  $NotesBuildVersion = $BuildVersion
  $NotesMissingLogLevel = 'Warning'
}

try {
  # The release-notes article names the languages the publisher serves and carries the notes of each
  # of them, so its alternates are the language set of the release line it documents. A page states
  # the language it is written in; a language the publisher has not translated answers with the
  # English page, which is left out because the page disagrees with its own hreflang. The article of
  # the rewritten release line is used, falling back to the language set of the download article when
  # the publisher lists no article for that line.
  # The release-notes section lists one article per release line, so the article is looked up by the
  # heading the publisher gives it. A build the publisher folds into an article is read from that
  # article: the article of older versions states the notes of a build by its full version, and the
  # article of a major version documents every build of the line it covers.
  # The help centre files the notes of a product line under the category of that line, so the home
  # page names the category, the category names its release-notes section, and the section lists the
  # articles the notes of a build can come from. The category is also what the package documents, so
  # it is the same page a reader follows to reach the help centre.
  $NotesCategoryLabel = "BlueStacks $(($NotesMajorMinorVersion -split '\.')[0])"
  # The category of a product line carries that name in its link, and the newest categories state it
  # as their text, so both are read.
  $CategoryLink = (Get-BlueStacksPageContent -Uri 'https://support.bluestacks.com/hc/en-us' | ConvertFrom-Html).SelectNodes('//a[@href]') |
    Where-Object -FilterScript {
      ($_.Attributes['href'].Value -match "/categories/\d+-$([regex]::Escape($NotesCategoryLabel) -replace '\\ ', '-')$") -or
      (($_.InnerText -replace '\s+', ' ').Trim() -ceq $NotesCategoryLabel)
    } |
    Select-Object -First 1
  $NotesSectionLink = $null
  if ($CategoryLink) {
    $CategoryId = [regex]::Match($CategoryLink.Attributes['href'].Value, '/categories/(?<Id>\d+)').Groups['Id'].Value
    if ($CategoryId) {
      $Documentations = @(
        [ordered]@{
          DocumentLabel = $NotesCategoryLabel
          DocumentUrl   = "https://support.bluestacks.com/hc/categories/${CategoryId}"
        }
      )
    }
    $NotesSectionLink = (Get-BlueStacksPageContent -Uri (Join-Uri 'https://support.bluestacks.com/' $CategoryLink.Attributes['href'].Value) | ConvertFrom-Html).SelectNodes('//a[@href]') | Where-Object -FilterScript { ($_.InnerText -replace '\s+', ' ').Trim() -ceq 'Release Notes' } | Select-Object -First 1
    if (-not $NotesSectionLink) { $this.Log("The help centre states no release-notes section for ${NotesCategoryLabel}", 'Warning') }
  } else {
    $this.Log("The help centre states no category for ${NotesCategoryLabel}", 'Warning')
  }
  $NotesSectionLinks = if ($NotesSectionLink) {
    @((Get-BlueStacksPageContent -Uri (Join-Uri 'https://support.bluestacks.com/' $NotesSectionLink.Attributes['href'].Value) | ConvertFrom-Html).SelectNodes("//ul[contains(@class, 'article-list')]//a"))
  } else {
    @()
  }
  # The section lists one article for every release line it still serves, titled with that line, and
  # one article that keeps the notes of the builds it no longer lists. The article of this line is
  # read first and the article of older versions is read when a heading of it does not name the
  # build, so a build the publisher folded into the older notes is read from there while a line that
  # states its own notes is not read twice. The line's own article is kept when neither names the
  # build, because its notes are the notes of the line the build belongs to.
  $NotesLineArticleLink = $NotesSectionLinks | Where-Object -FilterScript { ($_.InnerText -replace '\s+', ' ').Trim() -match "^BlueStacks $([regex]::Escape($NotesMajorMinorVersion))(?![\d.])" } | Select-Object -First 1
  $NotesOlderArticleLink = $NotesSectionLinks | Where-Object -FilterScript { ($_.InnerText -replace '\s+', ' ').Trim() -match '(?i)\bolder versions\b' } | Select-Object -First 1
  # The line's own article is the reference until a heading of an article names the build, and a build
  # the publisher folded into the older notes is documented by that article instead.
  $NotesArticleLink = $NotesLineArticleLink ?? $NotesOlderArticleLink
  $NotesArticle = $null
  $NotesReadLinks = @()
  foreach ($NotesCandidateLink in @($NotesLineArticleLink, $NotesOlderArticleLink)) {
    if (-not $NotesCandidateLink) { continue }
    # A section that lists one page under both titles is read once.
    $NotesCandidateHref = $NotesCandidateLink.Attributes['href'].Value
    if ($NotesReadLinks -ccontains $NotesCandidateHref) { continue }
    $NotesReadLinks += $NotesCandidateHref
    $NotesCandidateArticle = Get-BlueStacksPageContent -Uri (Join-Uri 'https://support.bluestacks.com/' $NotesCandidateHref) | ConvertFrom-Html
    # The publisher states the notes of a build under a heading that names it, so a candidate article
    # documents the build only when a heading of it carries the version. The first article that names
    # the build wins; the line's own article is kept when none does, because its notes are the notes
    # of the line the build belongs to. The count is taken from the matches themselves, because a
    # lookup that finds nothing answers nothing, and an absent answer counted as one would report
    # every page as documenting the build.
    $NotesHeading = $NotesCandidateArticle ? $NotesCandidateArticle.SelectNodes("//*[self::h1 or self::h2 or self::h3 or self::h4][contains(., '${NotesBuildVersion}')]") : $null
    if ($NotesHeading -and $NotesHeading.Count -gt 0) {
      $NotesArticleLink = $NotesCandidateLink
      $NotesArticle = $NotesCandidateArticle
      break
    }
    if (-not $NotesArticle) { $NotesArticle = $NotesCandidateArticle }
  }
  if (-not $NotesArticle) {
    $this.Log("The release-notes section lists no article for BlueStacks $NotesMajorMinorVersion", 'Warning')
  }
  if ($NotesArticle) {
    # A series article links the per-line article it serves, and a line without one is documented by
    # the series article itself. The canonical /hc/articles/<id> form is used because the publisher's
    # own URLs carry a locale and a slug that both change.
    $NotesUrlId = [regex]::Match($NotesArticleLink.Attributes['href'].Value, '/articles/(?<Id>\d+)').Groups['Id'].Value
    $NotesLineLink = $NotesArticle.SelectNodes('//a[@href]') |
      Where-Object -FilterScript { ($_.InnerText -replace '\s+', ' ').Trim() -ceq "BlueStacks ${NotesMajorMinorVersion} Release Notes" } |
      Select-Object -First 1
    if ($NotesLineLink) {
      $NotesUrlId = [regex]::Match($NotesLineLink.Attributes['href'].Value, '/articles/(?<Id>\d+)').Groups['Id'].Value
    }
    if ($NotesUrlId) {
      $ReleaseNotesUrl = "https://support.bluestacks.com/hc/articles/${NotesUrlId}"
    }

  }
  $Alternates = @(
    ($NotesArticle ?? $DownloadArticle).SelectNodes('//link[@rel="alternate"][@hreflang][@href]') |
      Where-Object -FilterScript { $_.GetAttributeValue('hreflang', '') -cne 'x-default' } |
      ForEach-Object -Process {
        [pscustomobject]@{
          Locale = $_.GetAttributeValue('hreflang', '')
          Url    = $_.GetAttributeValue('href', '')
        }
      }
  )
  if ($Alternates.Count -eq 0) { throw 'The article lists no hreflang alternate' }

  # A page that reports a language other than its own hreflang is the English page the publisher
  # serves for a language it has not translated, so only the pages that agree are kept.
  $LocalizedPages = @(
    $Alternates | ForEach-Object -Process {
      $LocaleName = $_.Locale

      try {
        $LocaleArticle = Get-BlueStacksPageContent -Uri $_.Url | ConvertFrom-Html
        $PageLanguage = $LocaleArticle.SelectSingleNode('//html')?.GetAttributeValue('lang', '')

        # Only a page of the release-notes article supplies notes; the download article it falls
        # back to describes the installer of the line rather than the build being rewritten.
        [pscustomobject]@{
          Locale  = $PageLanguage
          Article = $NotesArticle ? $LocaleArticle : $null
        }
      } catch {
        $this.Log("Failed to read the ${LocaleName} page: ${_}", 'Warning')
      }
    }
  )
} catch {
  $this.Log($_, 'Warning')
  $LocalizedPages = @()
}
$LiveLocale = @($LocalizedPages | ForEach-Object -Process { $_.Locale })

# The notes are keyed by the locale of the document that delivers them.
$Notes = [ordered]@{}
if ($TargetVersion) {
  # The published manifests of the requested version are the reference of this submission, so the
  # rewrite applies to that version instead of the newest one. The set is staged byte for byte and
  # LocalRepoPath points the submission pipeline at the staged copy.
  # Whether the requested version is published at all is asked of the versions API, because a build
  # the publisher no longer serves has no manifests of its own: the newest published version of its
  # release line describes it, since the installer type, the switches, the scope, and the file
  # associations of the line are what the build itself states. The API lists the versions in
  # ascending order.
  $PublishedVersions = @(Get-WinGetGitHubPackageVersion -PackageIdentifier 'BlueStack.BlueStacks' -RepoOwner ($Global:DumplingsPreference['WinGetUpstreamRepoOwner'] ?? 'microsoft') -RepoName ($Global:DumplingsPreference['WinGetUpstreamRepoName'] ?? 'winget-pkgs') -RepoBranch ($Global:DumplingsPreference['WinGetUpstreamRepoBranch'] ?? 'master') -RootPath 'manifests')
  $TargetMajorVersion = ([version]$TargetVersion).Major
  $ReferenceVersion = if ($PublishedVersions -ccontains $TargetVersion) {
    $TargetVersion
  } else {
    @($PublishedVersions | Where-Object -FilterScript { ([version]$_).Major -eq $TargetMajorVersion })[-1]
  }
  if (-not $ReferenceVersion) { throw "Version ${TargetVersion} is not published and version ${TargetMajorVersion}.x publishes no version to describe it" }
  if ($ReferenceVersion -cne $TargetVersion) {
    $this.Log("Version ${TargetVersion} has no manifests of its own, so version ${ReferenceVersion} of its release line describes it", 'Info')
    # Nothing is rewritten in place, so the installers, the release date, and the locale set come from
    # the build itself rather than from the published set that describes the line.
    $BackfilledBuild = $true
  }
  $PublishedManifests = @(Read-WinGetGitHubManifests -PackageIdentifier 'BlueStack.BlueStacks' -PackageVersion $ReferenceVersion -RepoOwner ($Global:DumplingsPreference['WinGetUpstreamRepoOwner'] ?? 'microsoft') -RepoName ($Global:DumplingsPreference['WinGetUpstreamRepoName'] ?? 'winget-pkgs') -RepoBranch ($Global:DumplingsPreference['WinGetUpstreamRepoBranch'] ?? 'master') -RootPath 'manifests')
  if ($PublishedManifests.Count -ne 1) { throw "The published manifests of version ${ReferenceVersion} could not be read" }
  $PublishedManifests = $PublishedManifests[0]

  $ReferenceRoot = Join-Path $Env:TEMP "bluestacks-reference-$([guid]::NewGuid().ToString('N'))"
  # The staged copy keeps the identity of the version it was published as, because the submission
  # reads that version from this copy and then writes the version of this run on top of it.
  $ReferenceVersionPath = Get-WinGetLocalPackagePath -PackageIdentifier 'BlueStack.BlueStacks' -PackageVersion $ReferenceVersion -RootPath (Join-Path $ReferenceRoot 'manifests')
  $null = New-Item -Path $ReferenceVersionPath -ItemType Directory -Force
  $PublishedManifests['Version'] | Set-Content -Path (Join-Path $ReferenceVersionPath 'BlueStack.BlueStacks.yaml') -NoNewline
  if ($PublishedManifests['Installer']) {
    $PublishedManifests['Installer'] | Set-Content -Path (Join-Path $ReferenceVersionPath 'BlueStack.BlueStacks.installer.yaml') -NoNewline
  }
  $PublishedManifests['Locale'].GetEnumerator() | ForEach-Object {
    $_.Value | Set-Content -Path (Join-Path $ReferenceVersionPath "BlueStack.BlueStacks.locale.$($_.Key).yaml") -NoNewline
  }
  $PreviousLocalRepoPath = $Global:DumplingsPreference['LocalRepoPath']
  $Global:DumplingsPreference['LocalRepoPath'] = $ReferenceRoot

  $PublishedModel = $PublishedManifests | ConvertFrom-WinGetManifestYaml

  # Version
  $this.CurrentState.Version = $TargetVersion

  if ($BackfilledBuild) {
    # The publisher no longer serves this build from its download article, so its links come from the
    # publisher's own download host as the archive recorded them, and the file itself states the date
    # the publisher uploaded it, which is what dates the marketing page the tagline is read from.
    # The address of a build carries a per-build hash that no page states once the download article
    # has moved on, so it is read from the archive index rather than guessed, and the index is far
    # larger than one build needs, so the version is handed to the service as a filter.
    $ArchivedInstallerLinks = @(
      Get-BlueStacksArchiveContent -Uri "https://web.archive.org/cdx/search/cdx?url=ak-build.bluestacks.com&matchType=domain&output=json&filter=statuscode:200&filter=original:.*$([regex]::Escape($TargetVersion)).*&collapse=urlkey&limit=200" | ConvertFrom-Json | Select-Object -Skip 1 | ForEach-Object -Process {
        $ArchiveUrl = [string]$_[2]
        $ArchiveMatch = [regex]::Match($ArchiveUrl, "/windows/[^/]+/$([regex]::Escape($TargetVersion))(?:/[0-9a-f]{16,})?/(?:x64|x86)/BlueStacks-Installer_$([regex]::Escape($TargetVersion))_(?<Architecture>amd64|x86)_native\.exe$")
        if ($ArchiveMatch.Success) {
          [pscustomobject]@{
            Architecture = $ArchiveMatch.Groups['Architecture'].Value
            InstallerUrl = $ArchiveUrl
          }
        }
      } | Sort-Object -Property Architecture -Unique
    )
    if ($ArchivedInstallerLinks.Count -eq 0) { throw "The download host of the publisher states no installer for version ${TargetVersion}" }
    $ArchivedInstallerLinks | ForEach-Object -Process {
      $this.CurrentState.Installer += [ordered]@{
        Architecture = $_.Architecture -ceq 'amd64' ? 'x64' : $_.Architecture
        InstallerUrl = $_.InstallerUrl
      }
    }
    try {
      $InstallerReleaseTime = [datetime]::MinValue
      if ([datetime]::TryParse([string](Invoke-WebRequest -Uri $this.CurrentState.Installer[0].InstallerUrl -Method Head -OperationTimeoutSeconds 45 -ErrorAction Stop).Headers['Last-Modified'], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$InstallerReleaseTime)) {
        $this.CurrentState.ReleaseTime = $InstallerReleaseTime
        $TaglineReleaseTime = $InstallerReleaseTime
      }
    } catch {
      $this.Log("Failed to read the release date of version ${TargetVersion} from its installer: ${_}", 'Warning')
    }

    # The published set describes its own release line, so its locale tags are the tags of this build
    # as well and nothing is aligned, added, or carried over from another version's notes.
    $AlignedLocale = [ordered]@{}
    $AddedLocale = @()
  } else {
    # Release time
    # The version being rewritten publishes the date it was released, while the release line it
    # belongs to is documented by one article for the whole line rather than by an article per build,
    # so the notes of this run name no date. The published date selects the archived marketing page
    # that supplies the tagline, because that page has to describe the release it shipped with. It is
    # not written back: the published installer manifest already states it, and the submission keeps
    # the fields of the version it rewrites.
    $PublishedReleaseTime = [datetime]::MinValue
    if ([datetime]::TryParseExact([string]$PublishedModel.InstallerDefaults['ReleaseDate'], 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$PublishedReleaseTime)) {
      $TaglineReleaseTime = $PublishedReleaseTime
    }

    # Installer
    # The published entries carry their own hashes, so the submission reuses them instead of
    # downloading and analysing the installers of an unchanged version.
    $this.CurrentState.Installer = @($PublishedModel.Installers | ForEach-Object -Process { Copy-Object -Value $_ })

    # Locale alignment
    $PublishedLocale = [ordered]@{}
    $PublishedNotes = [ordered]@{}
    @($PublishedModel.DefaultLocalization) + @($PublishedModel.Localizations) | ForEach-Object {
      $PublishedTag = [string]$_['PackageLocale']
      $PublishedLocale[$PublishedTag] = $true
      if ($_.Contains('ReleaseNotes')) { $PublishedNotes[$PublishedTag] = $_['ReleaseNotes'] }
    }

    $AlignedLocale = [ordered]@{}
    foreach ($PublishedLocaleTag in $PublishedLocale.Keys) {
      if ($LiveLocale -ccontains $PublishedLocaleTag) {
        $AlignedLocale[$PublishedLocaleTag] = $PublishedLocaleTag
        continue
      }

      $Candidates = @($LiveLocale | Where-Object -FilterScript { ($_ -split '-')[0] -ieq ($PublishedLocaleTag -split '-')[0] })
      if ($Candidates.Count -ne 1) {
        $this.Log("The publisher states no single language for the published ${PublishedLocaleTag} locale", 'Warning')
        $AlignedLocale[$PublishedLocaleTag] = $PublishedLocaleTag
        continue
      }

      $AlignedLocale[$PublishedLocaleTag] = $Candidates[0]
      # A locale document is inherited from the reference and can only be changed, so the published
      # tag is renamed in place. The entry has to precede the notes below, which already target the
      # aligned tag.
      $this.CurrentState.Locale += [ordered]@{
        Locale = $PublishedLocaleTag
        Key    = 'PackageLocale'
        Value  = $Candidates[0]
      }
    }
    # A locale document is inherited from the reference, so a language the published set does not
    # declare is added by writing its identity into the staged reference. The copyright statement and
    # the notes below fill it, and the submission then delivers it like any other document.
    $AddedLocale = @($LiveLocale | Where-Object -FilterScript { $AlignedLocale.Values -cnotcontains $_ })
    $AddedLocale | ForEach-Object -Process {
      [IO.File]::WriteAllText((Join-Path $ReferenceVersionPath "BlueStack.BlueStacks.locale.${_}.yaml"), "PackageIdentifier: BlueStack.BlueStacks`nPackageVersion: ${TargetVersion}`nPackageLocale: ${_}`nManifestType: locale`nManifestVersion: $([string]$PublishedModel.ManifestVersion)`n")
      $this.Log("Adding the ${_} locale document the published set does not declare", 'Info')
    }

    # The inherited locale documents are stripped of their notes before the delivery, so the notes of
    # a language the article documents are read for every language that has none yet, while the notes
    # the published set already states are kept as they are.
    $PublishedNotes.Keys | ForEach-Object -Process { $Notes[$AlignedLocale[$_]] = $PublishedNotes[$_] }
  }
} else {
  # Version
  $this.CurrentState.Version = $LatestVersion

  # Installer
  $InstallerLinks | Where-Object -FilterScript { $_.Version -ceq $LatestVersion } | ForEach-Object {
    $this.CurrentState.Installer += [ordered]@{
      Architecture = $_.Architecture -ceq 'amd64' ? 'x64' : $_.Architecture
      InstallerUrl = $_.InstallerUrl
    }
  }
}

# Release notes
$ReleaseTime = $null
foreach ($Page in $LocalizedPages) {
  # Only a page of the release-notes article supplies notes, and notes the set already holds keep
  # the language of the locale document they belong to.
  if (-not $Page.Article -or $Notes.Contains($Page.Locale)) { continue }

  try {
    # The notes of the build start at its heading and run to the next heading or horizontal rule,
    # which is where the publisher closes an entry before naming the next build in a paragraph.
    $Note = $null
    $TitleNode = @($Page.Article.SelectNodes("//div[@itemprop='articleBody']//*[self::h3 or self::h4]") ?? @()) |
      Where-Object -FilterScript { ($_.InnerText -replace '\s+', ' ') -like "*$NotesBuildVersion*" } |
      Select-Object -First 1
    if ($TitleNode) {
      $ReleaseNotesNodes = @(
        for ($Node = $TitleNode.NextSibling; $Node; $Node = $Node.NextSibling) {
          if ($Node.Name -cin @('h1', 'h2', 'h3', 'h4', 'hr')) { break }
          # A blank node, or the download button an entry repeats, is not part of the notes. The
          # button is a classed link on some lines and a plain installer link on others.
          $NodeLinks = @($Node.SelectNodes('.//a[@href]') ?? @())
          if (
            [string]::IsNullOrWhiteSpace($Node.InnerText) -or
            @($NodeLinks | Where-Object -FilterScript { $_.GetAttributeValue('href', '') -match '\.exe(\?|$)' }).Count -gt 0
          ) { continue }
          $Node
        }
      )

      # An entry closes with a localized "released on" line carrying a calendar year. It supplies
      # the release date and is not part of the notes.
      $NoteReleaseTime = $null
      if ($ReleaseNotesNodes.Count -gt 0) {
        # The closing line states the date in the language of the page, so the month comes from
        # that culture's own month names while the day and the year come from the numbers of the
        # line. The line is not handed to DateTime.TryParse: the label around the date differs per
        # language, and the culture's calendar is applied silently, so the Thai page reads its 2026
        # as a Buddhist year and answers a date three centuries earlier. The loop below runs once
        # and only gives the guards a way to leave the parse.
        $Line = ($ReleaseNotesNodes[-1].InnerText -replace '\s+', ' ').Trim()
        $ReleasedDate = $null
        do {
          # An entry whose last paragraph is notes rather than a date line is left to the notes.
          if ($Line.Length -gt 80) { break }

          try {
            $Culture = [System.Globalization.CultureInfo]::GetCultureInfo($Page.Locale)
          } catch {
            break
          }
          $Format = $Culture.DateTimeFormat

          $Numbers = @(
            [regex]::Matches($Line, '\d+') | ForEach-Object -Process {
              $Value = 0
              if ([int]::TryParse($_.Value, [ref]$Value)) {
                [pscustomobject]@{ Start = $_.Index; End = $_.Index + $_.Length; Value = $Value }
              }
            }
          )

          # The longest matching name wins, so a month whose name carries another month's name,
          # such as the numeric December and February names of Japanese, resolves to the longer one. The genitive names are included
          # because a date writes the month in that form in several languages.
          $MonthMatch = @(
            for ($MonthIndex = 1; $MonthIndex -le 12; $MonthIndex++) {
              'MonthNames', 'MonthGenitiveNames', 'AbbreviatedMonthNames', 'AbbreviatedMonthGenitiveNames' | ForEach-Object {
                $Name = $Format.$_[$MonthIndex - 1]
                if ([string]::IsNullOrWhiteSpace($Name)) { continue }
                $Start = $Culture.CompareInfo.IndexOf($Line, $Name, [System.Globalization.CompareOptions]::IgnoreCase)
                if ($Start -lt 0) { continue }
                [pscustomobject]@{
                  Month = $MonthIndex
                  Start = $Start
                  End   = $Start + $Name.Length
                }
              }
            }
          ) | Sort-Object -Property { $_.End - $_.Start } -Descending | Select-Object -First 1

          # A number the month name itself writes, such as the 2 of the numeric February name, is not part of the date.
          $Numbers = @($Numbers | Where-Object -FilterScript { -not $MonthMatch -or $_.End -le $MonthMatch.Start -or $_.Start -ge $MonthMatch.End })
          $Years = @($Numbers | Where-Object -FilterScript { $_.Value -ge 1900 -and $_.Value -le 2100 })
          if ($Years.Count -ne 1) { break }
          $Year = $Years[0].Value
          $Remaining = @($Numbers | Where-Object -FilterScript { $_.Value -ne $Year })

          if ($MonthMatch) {
            $Days = @($Remaining | Where-Object -FilterScript { $_.Value -ge 1 -and $_.Value -le 31 })
            if ($Days.Count -ne 1) { break }
            $Month, $Day = $MonthMatch.Month, $Days[0].Value
          } else {
            # Without a spelled month the line writes three numbers, and the culture's short date
            # pattern says whether it writes the month or the day first.
            if ($Remaining.Count -ne 2) { break }
            if (($Format.ShortDatePattern -replace '[^Md]', '')[0] -eq 'M') {
              $Month, $Day = $Remaining[0].Value, $Remaining[1].Value
            } else {
              $Month, $Day = $Remaining[1].Value, $Remaining[0].Value
            }
            if ($Month -lt 1 -or $Month -gt 12 -or $Day -lt 1 -or $Day -gt 31) { $Month, $Day = $Day, $Month }
          }

          try {
            $ReleasedDate = [datetime]::new($Year, $Month, $Day).ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
          } catch {
            # A day the culture's calendar does not have is not an attributable date.
            $ReleasedDate = $null
          }
        } while ($false)
        if ($ReleasedDate) {
          $NoteReleaseTime = $ReleasedDate
          $ReleaseNotesNodes = @($ReleaseNotesNodes | Select-Object -SkipLast 1)
        }
      }

      $ReleaseNotes = $ReleaseNotesNodes | Get-TextContent | Format-Text
      # The schema bounds the field, so an entry longer than that is not attributable to one build.
      if ($ReleaseNotes -and $ReleaseNotes.Length -le [int](Get-WinGetManifestSchema -ManifestType locale -Raw).properties.ReleaseNotes.maxLength) {
        $Note = [pscustomobject]@{
          ReleaseNotes = $ReleaseNotes
          ReleaseTime  = $NoteReleaseTime
        }
      }
    }
  } catch {
    $this.Log("Failed to read the $($Page.Locale) release notes: ${_}", 'Warning')
    continue
  }
  if (-not $Note -or -not $Note.ReleaseNotes) {
    $this.Log("The release-notes article states no $NotesBuildVersion notes in $($Page.Locale)", $NotesMissingLogLevel)
    continue
  }

  $Notes[$Page.Locale] = $Note.ReleaseNotes
  # Every locale states the same release date, so the first one is kept.
  if (-not $ReleaseTime -and $Note.ReleaseTime) { $ReleaseTime = $Note.ReleaseTime }
}

if (-not $this.CurrentState['ReleaseTime'] -and $ReleaseTime) {
  $this.CurrentState.ReleaseTime = $ReleaseTime
}
$Notes.Keys | ForEach-Object -Process {
  $this.CurrentState.Locale += [ordered]@{
    Locale = $_
    Key    = 'ReleaseNotes'
    Value  = $Notes[$_]
  }
}

$Status = $this.Check()
if ($TargetVersion -and $Status -notmatch 'New|Changed|Updated') {
  # A targeted rewrite resubmits a version that is already published, which is ordered at or below
  # the tracked version, so the version comparison alone would skip the submission.
  $this.Status.AddRange([string[]]@('Changed', 'Updated'))
  $Status = $this.Status -join '|'
}

if ($Status -match 'New|Changed|Updated') {
  # The locale documents this run authors: the published set of a targeted rewrite, and every
  # language the download article serves otherwise.
  # A build the publisher no longer serves is described by the article that documents it, so its
  # languages are the languages of that article rather than of a published locale set.
  $AuthoredTags = ($TargetVersion -and -not $BackfilledBuild) ? @(@($AlignedLocale.Values) + $AddedLocale | Sort-Object -Unique) : $LiveLocale

  # Copyright
  # The statement is the installer's own localized text, so it is read from the installer rather
  # than carried over from the previous version: the submission pipeline moves the year of an
  # inherited statement to the current year, which would replace what the publisher states (see
  # microsoft/winget-pkgs#488216). A language the installer does not carry keeps the statement the
  # published manifests already hold, and nothing is translated here.
  $CopyrightInstaller = @($this.CurrentState.Installer | Where-Object -FilterScript { $_.InstallerUrl -and $_.Architecture -ceq 'x64' })[0]
  if (-not $CopyrightInstaller) {
    $CopyrightInstaller = @($this.CurrentState.Installer | Where-Object -FilterScript { $_.InstallerUrl })[0]
  }
  if ($CopyrightInstaller) {
    try {
      $CopyrightInstallerUrl = $CopyrightInstaller.InstallerUrl
      if (-not $this.InstallerFiles[$CopyrightInstallerUrl]) {
        # The installment artifact is hundreds of megabytes, so it is read through the package's own
        # downloader instead of a plain web request, which caps one operation at the configured timeout.
        $this.InstallerFiles[$CopyrightInstallerUrl] = (Invoke-WinGetInstallerDownload -Uri $CopyrightInstallerUrl -DestinationPath (New-TempFile)).DestinationPath
      }
      $CopyrightInstallerFile = $this.InstallerFiles[$CopyrightInstallerUrl]

      # The published hash is the evidence that the statement belongs to this release, so a download
      # that does not match it is not read. A release that is not published yet has no such hash.
      $CopyrightInstallerSha256 = $CopyrightInstaller['InstallerSha256']
      if ($CopyrightInstallerSha256 -and (Get-FileHash -Path $CopyrightInstallerFile -Algorithm SHA256).Hash -ine $CopyrightInstallerSha256) {
        throw "The installer downloaded from ${CopyrightInstallerUrl} does not match the SHA256 ${CopyrightInstallerSha256}"
      }

      # The installer carries one Locales/i18n.<language>.txt per language, and the STRING_INSTALLER
      # value of that file is the statement its UI shows. Only the statements the installer carries
      # are used, so nothing is translated or guessed here.
      $InstallerCopyright = [ordered]@{}
      # Reading the embedded range leaves the installer in place: expanding the SFX would copy its
      # whole payload first, which is over half a gigabyte for the full installer of this package.
      $CopyrightRange = @(Get-EmbeddedSevenZipArchiveRange -Path $CopyrightInstallerFile)[0]
      if (-not $CopyrightRange) { throw 'The installer carries no embedded 7-Zip archive' }
      $CopyrightArchiveContext = Open-InstallerArchiveRange -Path $CopyrightInstallerFile -Offset $CopyrightRange.Offset -Length $CopyrightRange.Length
      $CopyrightExtractPath = New-TempFolder
      try {
        # The full installer of the 5.x line nests the installer that carries the locales, so the
        # nested executable is read when the outer archive holds no locale file.
        $CopyrightLocaleFile = @((Export-InstallerArchiveSelection -Archive $CopyrightArchiveContext.Archive -DestinationPath $CopyrightExtractPath -Name 'Locales/i18n.*.txt' -CollisionAction Overwrite).Files)
        if ($CopyrightLocaleFile.Count -eq 0) {
          $CopyrightNestedEntry = @($CopyrightArchiveContext.Archive.Entries | Where-Object -FilterScript { -not $_.IsDirectory -and $_.Key -match '^[^/]+\.exe$' })
          if ($CopyrightNestedEntry.Count -ne 1) { throw 'The installer carries no locale file' }
          $CopyrightNestedFile = @((Export-InstallerArchiveSelection -Archive $CopyrightArchiveContext.Archive -DestinationPath $CopyrightExtractPath -Name $CopyrightNestedEntry[0].Key -CollisionAction Overwrite).Files)[0]
          $CopyrightNestedRange = @(Get-EmbeddedSevenZipArchiveRange -Path $CopyrightNestedFile.FullName)[0]
          if (-not $CopyrightNestedRange) { throw 'The nested installer carries no embedded 7-Zip archive' }
          $CopyrightNestedContext = Open-InstallerArchiveRange -Path $CopyrightNestedFile.FullName -Offset $CopyrightNestedRange.Offset -Length $CopyrightNestedRange.Length
          try {
            $CopyrightLocaleFile = @((Export-InstallerArchiveSelection -Archive $CopyrightNestedContext.Archive -DestinationPath (Join-Path $CopyrightExtractPath 'nested') -Name 'Locales/i18n.*.txt' -CollisionAction Overwrite).Files)
          } finally {
            Close-InstallerArchiveRange -Context $CopyrightNestedContext
          }
        }
        $CopyrightLocaleFile | ForEach-Object {
          $CopyrightMatch = [regex]::Match([IO.File]::ReadAllText($_.FullName), '(?m)^STRING_INSTALLER[ \t]*=[ \t]*(?<Value>.*?)[ \t]*\r?$')
          if ($CopyrightMatch.Success -and $CopyrightMatch.Groups['Value'].Value.Trim()) {
            $InstallerCopyright[$_.BaseName -replace '^i18n\.', ''] = $CopyrightMatch.Groups['Value'].Value.Trim()
          }
        }
      } finally {
        Close-InstallerArchiveRange -Context $CopyrightArchiveContext
        Remove-Item -LiteralPath $CopyrightExtractPath -Recurse -Force -ErrorAction Ignore
      }

      foreach ($LocaleTag in $AuthoredTags) {
        # The installer names a language and a region, while a locale document may name only the
        # language, so an exact tag is preferred and a single regional file is the fallback.
        $Language = @($InstallerCopyright.Keys | Where-Object -FilterScript { $_ -ceq $LocaleTag })
        if ($Language.Count -eq 0) {
          $Language = @($InstallerCopyright.Keys | Where-Object -FilterScript { ($_ -split '-')[0] -ieq ($LocaleTag -split '-')[0] })
        }
        if ($Language.Count -ne 1) {
          $this.Log("The installer carries no single copyright statement for the ${LocaleTag} locale", 'Verbose')
          continue
        }
        $this.CurrentState.Locale += [ordered]@{
          Locale = $LocaleTag
          Key    = 'Copyright'
          Value  = $InstallerCopyright[$Language[0]]
        }
      }
    } catch {
      $this.Log("Failed to read the copyright statement from the installer: ${_}", 'Warning')
    }
  }

  # Publisher metadata
  # The default language is captured at the site root. The root answers with the Chinese page today,
  # so the download page stands in for it when the archive has no capture.
  $MarketingTagline = @(
    # The archive answers a client that asks for many pages in a row by dropping some requests, so a
    # page that was not read is asked for again once the rest are done: the pages that were read in
    # between give the archive the time it needed, which is what a wait inside one page cannot do.
    $TaglinePendingPages = @(
      [pscustomobject]@{
        ArchiveUrl = 'https://www.bluestacks.com/'
        LiveUrl    = 'https://www.bluestacks.com/download.html'
        Answered   = $false
      }
      (Get-BlueStacksPageContent -Uri 'https://www.bluestacks.com/download.html' | ConvertFrom-Html).SelectNodes('//link[@rel="alternate"][@href][@hreflang]') | Where-Object -FilterScript { $_.GetAttributeValue('hreflang', '') -cne 'x-default' } | ForEach-Object -Process {
        $_.GetAttributeValue('href', '') -replace '/download\.html$', '/index.html' | ForEach-Object {
          [pscustomobject]@{
            ArchiveUrl = $_
            LiveUrl    = $_
            Answered   = $false
          }
        }
      }
    )
    for ($TaglinePass = 1; $TaglinePass -le 2 -and $TaglinePendingPages.Count -gt 0; $TaglinePass++) {
      $TaglineUnreadPages = @()
      foreach ($TaglinePage in $TaglinePendingPages) {
        # The tagline is marketing copy, so it belongs to the release it shipped with. A targeted run
        # describes a release the site no longer serves, so its live page states a later release and is
        # never read for it: the capture the archive holds nearest the release date supplies it instead,
        # and a capture taken outside the release window is not that release's copy either, so the
        # language keeps the statement the published manifests already hold rather than borrowing one
        # from today. A normal run delivers the release the site serves, so its live page is that
        # release's own statement and the archive only stands in for a page it never captured.
        $TaglineWindow = $null
        if ($TargetVersion -and $TaglineReleaseTime) {
          # A page carries the copy of the release it was captured near, so a capture two months before
          # the release is the statement the release shipped with while one taken much later is not.
          $TaglineWindow = @($TaglineReleaseTime.AddDays(-60), $TaglineReleaseTime.AddDays(120))
        }
        $TaglineContent = $null
        if ($TargetVersion) {
          if ($TaglineWindow) {
            try {
              $TaglineArchived = Get-BlueStacksArchivedPage -Uri $TaglinePage.ArchiveUrl -Date $TaglineReleaseTime
              # The archive answered, so the copy it holds nearest the release is known and a second
              # request would return the same one.
              $TaglinePage | Add-Member -NotePropertyName Answered -NotePropertyValue $true -Force
              if (-not $TaglineArchived.Date -or $TaglineArchived.Date -lt $TaglineWindow[0] -or $TaglineArchived.Date -gt $TaglineWindow[1]) {
                $this.Log("The archive states no capture of $($TaglinePage.ArchiveUrl) near this release; the nearest is $($TaglineArchived.Stamp)", 'Verbose')
              } else {
                $TaglineContent = $TaglineArchived.Content
              }
            } catch {
              $this.Log("Failed to read the archived copy of $($TaglinePage.ArchiveUrl): ${_}", 'Verbose')
            }
          } else {
            $this.Log("The release date is unknown, so the archived copy of $($TaglinePage.ArchiveUrl) cannot be dated", 'Verbose')
          }
        } else {
          try {
            $TaglineContent = Get-BlueStacksPageContent -Uri $TaglinePage.LiveUrl
            $TaglinePage | Add-Member -NotePropertyName Answered -NotePropertyValue $true -Force
          } catch {
            $this.Log("Failed to read the marketing page $($TaglinePage.LiveUrl): ${_}", 'Warning')
          }
          if (-not $TaglineContent) {
            # The site serves this release, so the archive is only read for a page that did not answer.
            try {
              $TaglineContent = (Get-BlueStacksArchivedPage -Uri $TaglinePage.ArchiveUrl -Date ($TaglineReleaseTime ?? $this.CurrentState['ReleaseTime'])).Content
              $TaglinePage | Add-Member -NotePropertyName Answered -NotePropertyValue $true -Force
            } catch {
              $this.Log("Failed to read the archived copy of $($TaglinePage.ArchiveUrl): ${_}", 'Warning')
            }
          }
        }

        if ($TaglineContent) {
          try {
            $SourcePage = $TaglineContent | ConvertFrom-Html
            $TaglineLanguage = $SourcePage.SelectSingleNode('//html')?.GetAttributeValue('lang', '')
            $TaglineDescription = [System.Net.WebUtility]::HtmlDecode($SourcePage.SelectSingleNode('//meta[@name="description"]')?.GetAttributeValue('content', '') ?? '').Trim()
            if ([string]::IsNullOrWhiteSpace($TaglineLanguage) -or [string]::IsNullOrWhiteSpace($TaglineDescription)) {
              $this.Log("The marketing page of $($TaglinePage.ArchiveUrl) states no tagline", 'Verbose')
            } else {
              [pscustomobject]@{
                Language    = $TaglineLanguage
                Description = $TaglineDescription
              }
            }
          } catch {
            $this.Log("Failed to read the marketing page of $($TaglinePage.ArchiveUrl): ${_}", 'Verbose')
          }
        } else {
          $TaglineUnreadPages += $TaglinePage
        }
      }
      # A page that answered with a capture outside the window is not asked for again, because the
      # archive already said which copy it holds nearest the release.
      $TaglinePendingPages = @($TaglineUnreadPages | Where-Object -FilterScript { -not $_.Answered })
    }
  )

  $PublisherLocale = [ordered]@{
    Publisher           = 'BlueStack Systems, Inc.'
    PublisherUrl        = 'https://www.bluestacks.com/'
    PublisherSupportUrl = 'https://support.bluestacks.com/'
    PrivacyUrl          = 'https://www.bluestacks.com/terms-and-privacy.html#privacy'
    Author              = 'BlueStack Systems, Inc.'
    PackageName         = 'BlueStacks'
    PackageUrl          = 'https://www.bluestacks.com/download.html'
    LicenseUrl          = 'https://www.bluestacks.com/terms-and-privacy.html#terms'
    CopyrightUrl        = 'https://www.bluestacks.com/copyright-dispute-policy.html'
  }
  # The two help-centre pages are stated for the default locale only, because they are not localized:
  # a locale document without them reads the value of the default one.
  if ($ReleaseNotesUrl) { $PublisherLocale['ReleaseNotesUrl'] = $ReleaseNotesUrl }
  if ($Documentations) { $PublisherLocale['Documentations'] = $Documentations }
  # The license name is a convention of this package's locale set: the publisher states one license
  # for the package and no localized name for it, so every locale document names it in its own
  # language. A locale document is inherited from the reference, so the name travels with the
  # language and needs no authoring here. Authoring one English name would replace the name each
  # language states, and a run that authored it while another did not would let the two drift apart.
  $PublisherLocale.Keys | ForEach-Object {
    $this.CurrentState.Locale += [ordered]@{
      Key   = $_
      Value = $PublisherLocale[$_]
    }
  }

  foreach ($AuthoredTag in $AuthoredTags) {
    # The marketing page names a script or a region where a locale document names only the
    # language, so an exact tag is preferred and a single language is the fallback.
    $Tagline = @($MarketingTagline | Where-Object -FilterScript { $_.Language -ieq $AuthoredTag })
    if ($Tagline.Count -eq 0) {
      $Tagline = @($MarketingTagline | Where-Object -FilterScript { ($_.Language -split '-')[0] -ieq ($AuthoredTag -split '-')[0] })
    }
    if ($Tagline.Count -ne 1) {
      $this.Log("The marketing site states no single tagline for the ${AuthoredTag} locale", 'Verbose')
      continue
    }
    # The schema bounds the short description, so a tagline that exceeds it is cut at a sentence or
    # word boundary instead of being dropped: the platform requires the field for the default locale.
    $TaglineValue = $Tagline[0].Description
    $ShortDescription = $TaglineValue
    $ShortDescriptionLimit = [int](Get-WinGetManifestSchema -ManifestType locale -Raw).properties.ShortDescription.maxLength
    if ($ShortDescription.Length -gt $ShortDescriptionLimit) {
      $WithinLimit = $ShortDescription.Substring(0, $ShortDescriptionLimit)
      $SentenceEnd = [regex]::Match($WithinLimit, '^.*[.!?]\s').Value.Trim()
      $ShortDescription = $SentenceEnd ? $SentenceEnd : $WithinLimit.LastIndexOf(' ') -gt 0 ? $WithinLimit.Substring(0, $WithinLimit.LastIndexOf(' ')).Trim() : $WithinLimit.Trim()
    }
    'ShortDescription', 'Description' | ForEach-Object {
      $this.CurrentState.Locale += [ordered]@{
        Locale = $AuthoredTag
        Key    = $_
        Value  = $_ -ceq 'ShortDescription' ? $ShortDescription : $TaglineValue
      }
    }
  }
}

try {
  switch -Regex ($Status) {
    'New|Changed|Updated' {
      $this.Print()
      # A targeted rewrite must not replace the state that tracks the version the publisher serves.
      if (-not $TargetVersion) {
        $this.Write()
      }
    }
    'Changed|Updated' {
      if (-not $TargetVersion) {
        $this.Message()
      }
    }
    'Updated' {
      $this.Submit()
    }
  }
} finally {
  # The staged reference is an input of this run only. Leaving it in place would point the next
  # task of this worker at a repository that publishes nothing but this package.
  if ($ReferenceRoot) {
    if ($PreviousLocalRepoPath) {
      $Global:DumplingsPreference['LocalRepoPath'] = $PreviousLocalRepoPath
    } else {
      $null = $Global:DumplingsPreference.Remove('LocalRepoPath')
    }
    Remove-Item -LiteralPath $ReferenceRoot -Recurse -Force -ErrorAction Ignore
  }
}

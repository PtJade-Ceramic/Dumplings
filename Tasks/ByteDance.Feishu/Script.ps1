# ByteDance.Feishu
#
# The download API states the installers the publisher serves for each architecture, and the
# changelog article keeps one tab per year whose monthly sections carry the notes of the release
# lines that shipped that month.
#
# A TargetVersion run rewrites a version that is already published instead of the version the API
# serves, which is how the metadata of a published version is corrected (see
# microsoft/winget-pkgs#497040). The published documents are staged as the reference of this
# submission, so the installer entries keep their hashes and every locale field the run does not
# author is inherited. The run writes no state, because the task must keep tracking the version the
# API serves.
#
# The home page states the product's own tagline and navigation, and the page the publisher serves
# today states a later product, so a rewrite reads the archived copy of the release instead. The
# release is dated by its installer, and the archive answers that date with the capture nearest to
# it. The publisher redesigned the page during the year the rewritten version shipped, so a capture
# that dropped the headline supplies no tagline and the published statement stays in place.

function ConvertTo-FeishuReleaseTag {
  <#
  .SYNOPSIS
    Convert a version to the tag the changelog article titles a release line with
  .DESCRIPTION
    The article titles the entry of a line with V and the major and minor numbers of the version, so
    a version converts to that tag before the article is read.
  .PARAMETER Version
    The version to convert
  .OUTPUTS
    The V prefix and the major and minor numbers of the version, joined by dots.
  #>
  param (
    [Parameter(Position = 0, Mandatory)]
    [string]$Version
  )

  $ParsedVersion = [version]$Version
  # Version.ToString(2) states the major and minor numbers rather than the whole version.
  'V{0}' -f $ParsedVersion.ToString(2)
}

function Get-FeishuReleaseNotes {
  <#
  .SYNOPSIS
    Read the notes of one release line from the changelog article
  .DESCRIPTION
    The article keeps one tab per year, and a tab is split into the section of each month. A section
    can carry several entries, so the entry of a release line starts at the block that titles the
    line and ends at the line that dates the entry. The title links the article that documents the
    line, so Href keeps the address the publisher gives that article and Url states the canonical
    address of it, because the publisher's own address carries a locale that changes with the
    language the article is read in.
  .PARAMETER Locale
    The locale of the article to read
  .PARAMETER Version
    The version whose release line to read
  .OUTPUTS
    An object with Notes, Url and Href, or nothing when the article documents no such line.
  #>
  param (
    [Parameter(Position = 0, Mandatory)]
    [string]$Locale,
    [Parameter(Position = 1, Mandatory)]
    [string]$Version
  )

  $ReleaseTag = ConvertTo-FeishuReleaseTag $Version
  $TabSet = ((Invoke-WebRequest -Uri "https://www.feishu.cn/hc/${Locale}/articles/360043073734" -OperationTimeoutSeconds 45 -ErrorAction Stop).Content | Get-EmbeddedJson -StartsFrom 'window._templateValue = ' | ConvertFrom-Json -AsHashtable).GetEnumerator().Where({ $_.Value -is [array] -and $_.Value.Where({ $_ -is [hashtable] -and $_.Contains('tabName') }) }, 'First')
  if (-not $TabSet) { return }

  foreach ($Tab in $TabSet[0].Value) {
    if (-not ($Tab.Contains('html') -and $Tab.html.Contains('html') -and $Tab.html.html.Contains($ReleaseTag))) { continue }
    # The article renders a node for each line, and the list of an entry is a node of its own beside
    # the lines rather than inside one of them, so the entry is read from the rendered nodes.
    $Nodes = @(($Tab.html.html | ConvertFrom-Html).SelectNodes('//div[contains(@class, "heraAdit-renderContainer")]/div/*'))
    if ($Nodes.Count -eq 0) { continue }

    # A note that merely mentions the version is not a title, so the title is the link the publisher
    # gives the line.
    $TitleIndex = -1
    $Title = $null
    for ($Index = 0; $Index -lt $Nodes.Count; $Index++) {
      $Title = @($Nodes[$Index].SelectNodes('.//a[@href]') | Where-Object -FilterScript { $_ -and ($_.InnerText -replace '\s+', ' ').Trim() -match "^[^\w]*$([regex]::Escape($ReleaseTag))(?![0-9.])" }) | Select-Object -First 1
      if ($Title) {
        $TitleIndex = $Index
        break
      }
    }
    if ($TitleIndex -lt 0) { continue }

    $NoteNodes = @(
      for ($Index = $TitleIndex + 1; $Index -lt $Nodes.Count; $Index++) {
        $Text = ($Nodes[$Index].InnerText -replace '\s+', ' ').Trim()
        if ([string]::IsNullOrWhiteSpace($Text)) { continue }
        # An entry closes with the line that dates it, the rule that follows it, or the title of the
        # next one.
        if ($Text -match '^(?:发布于|Updated|Released)\b' -or $Text -match '^\d{4}\.\d{2}(?:\.\d{2})?$' -or $Text -match "^[^\w]*V\d+\.\d+(?![0-9.])") { break }
        if ($Nodes[$Index].SelectSingleNode('.//hr')) { break }
        $Nodes[$Index]
      }
    )
    if ($NoteNodes.Count -eq 0) { continue }

    $Href = $Title.Attributes['href'].Value
    $ArticleId = [regex]::Match($Href, '/articles/(?<Id>\d+)').Groups['Id'].Value
    return [pscustomobject]@{
      Notes = $NoteNodes | Get-TextContent | Format-Text
      Url   = $ArticleId ? "https://www.feishu.cn/hc/articles/${ArticleId}" : $Href
      Href  = $Href
    }
  }
}

$TargetVersion = $Global:DumplingsPreference['TargetVersion']

if ($TargetVersion) {
  $PackageIdentifier = 'ByteDance.Feishu'
  # The published manifests of the requested version are the reference of this submission, so the
  # rewrite applies to that version instead of the newest one. The set is staged byte for byte and
  # LocalRepoPath points the submission pipeline at the staged copy.
  if (@(Get-WinGetGitHubPackageVersion -PackageIdentifier $PackageIdentifier -RepoOwner ($Global:DumplingsPreference['WinGetUpstreamRepoOwner'] ?? 'microsoft') -RepoName ($Global:DumplingsPreference['WinGetUpstreamRepoName'] ?? 'winget-pkgs') -RepoBranch ($Global:DumplingsPreference['WinGetUpstreamRepoBranch'] ?? 'master') -RootPath 'manifests') -cnotcontains $TargetVersion) {
    throw "Version ${TargetVersion} is not published, so there is no published document to rewrite"
  }
  $PublishedManifests = @(Read-WinGetGitHubManifests -PackageIdentifier $PackageIdentifier -PackageVersion $TargetVersion -RepoOwner ($Global:DumplingsPreference['WinGetUpstreamRepoOwner'] ?? 'microsoft') -RepoName ($Global:DumplingsPreference['WinGetUpstreamRepoName'] ?? 'winget-pkgs') -RepoBranch ($Global:DumplingsPreference['WinGetUpstreamRepoBranch'] ?? 'master') -RootPath 'manifests')
  if ($PublishedManifests.Count -ne 1) {
    throw "The published manifests of version ${TargetVersion} could not be read"
  }
  $PublishedManifests = $PublishedManifests[0]

  $ReferenceRoot = Join-Path $Env:TEMP "feishu-reference-$([guid]::NewGuid().ToString('N'))"
  $ReferenceManifestRoot = Join-Path $ReferenceRoot 'manifests'
  # The staged copy keeps the identity of the version it was published as, because the submission
  # reads that version from this copy and then writes the version of this run on top of it.
  $null = New-Item -Path (Get-WinGetLocalPackagePath -PackageIdentifier $PackageIdentifier -PackageVersion $TargetVersion -RootPath $ReferenceManifestRoot) -ItemType Directory -Force
  $PublishedManifests['Version'] | Set-Content -Path (Get-WinGetLocalPackagePath -PackageIdentifier $PackageIdentifier -PackageVersion $TargetVersion -ManifestType 'version' -RootPath $ReferenceManifestRoot) -NoNewline
  if ($PublishedManifests['Installer']) {
    $PublishedManifests['Installer'] | Set-Content -Path (Get-WinGetLocalPackagePath -PackageIdentifier $PackageIdentifier -PackageVersion $TargetVersion -ManifestType 'installer' -RootPath $ReferenceManifestRoot) -NoNewline
  }
  $PublishedManifests['Locale'].GetEnumerator() | ForEach-Object -Process {
    $_.Value | Set-Content -Path (Get-WinGetLocalPackagePath -PackageIdentifier $PackageIdentifier -PackageVersion $TargetVersion -ManifestType 'locale' -Locale $_.Key -RootPath $ReferenceManifestRoot) -NoNewline
  }
  $PreviousLocalRepoPath = $Global:DumplingsPreference['LocalRepoPath']
  $Global:DumplingsPreference['LocalRepoPath'] = $ReferenceRoot

  $PublishedModel = $PublishedManifests | ConvertFrom-WinGetManifestYaml

  # Version
  $this.CurrentState.Version = $TargetVersion

  # Installer
  # The published entries carry their own hashes, so the submission does not download and analyse
  # the installers of a version whose files are unchanged.
  $this.CurrentState.Installer = @($PublishedModel.Installers | ForEach-Object -Process { Copy-Object -Value $_ })

  # The languages of the published set are the languages this rewrite authors: a rewrite inherits
  # the documents of the version, so the language set of the site the publisher serves today says
  # nothing about the version being rewritten.
  $PublishedLocales = @((@($PublishedModel.DefaultLocalization) + @($PublishedModel.Localizations)) | Where-Object -FilterScript { $_ -and $_['PackageLocale'] } | ForEach-Object -Process { [string]$_['PackageLocale'] })

  # DefaultLocale
  # The version manifest states the language the package falls back to, and the installer is the
  # product's own statement of it: the version resource of the installer carries the language its
  # strings are written in. The published set can state a language a hand-written manifest chose, so
  # a rewrite states the language it reads from the installer and the submission moves the default
  # locale of the reference set to it.
  $LocaleInstaller = $this.CurrentState.Installer | Where-Object -FilterScript { $_.InstallerUrl -and $_.Architecture -ceq 'x64' } | Select-Object -First 1
  if (-not $LocaleInstaller) {
    $LocaleInstaller = $this.CurrentState.Installer | Where-Object -FilterScript { $_.InstallerUrl } | Select-Object -First 1
  }
  if ($LocaleInstaller) {
    try {
      $LocaleInstallerUrl = $LocaleInstaller.InstallerUrl
      if (-not $this.InstallerFiles[$LocaleInstallerUrl]) {
        # The artifact is hundreds of megabytes, so it is read through the package's own downloader
        # instead of a plain web request.
        $this.InstallerFiles[$LocaleInstallerUrl] = (Invoke-WinGetInstallerDownload -Uri $LocaleInstallerUrl -DestinationPath (New-TempFile)).DestinationPath
      }
      $LocaleInstallerFile = $this.InstallerFiles[$LocaleInstallerUrl]

      # The published hash is the evidence that the language belongs to this release, so a download
      # that does not match it is not read.
      $LocaleInstallerSha256 = $LocaleInstaller['InstallerSha256']
      if ($LocaleInstallerSha256 -and (Get-FileHash -Path $LocaleInstallerFile -Algorithm SHA256).Hash -ine $LocaleInstallerSha256) {
        throw "The installer downloaded from ${LocaleInstallerUrl} does not match the SHA256 ${LocaleInstallerSha256}"
      }

      # A version resource can state a neutral language, which names no locale.
      $InstallerLocale = Get-PEVersionLanguage -Path $LocaleInstallerFile
      if (-not $InstallerLocale) { throw 'The installer states no language' }

      $PublishedDefaultLocale = [string]$PublishedModel.DefaultLocalization['PackageLocale']
      if ($InstallerLocale -ceq $PublishedDefaultLocale) {
        $this.Log("The installer states the published default locale ${InstallerLocale}", 'Info')
      } else {
        if ($PublishedLocales -cnotcontains $InstallerLocale) {
          throw "The installer states ${InstallerLocale}, but the published set declares no document for it"
        }
        # The submission moves the default locale of the reference set to the stated language and
        # demotes the authored default, so the staged documents are not edited here.
        $this.CurrentState['DefaultLocale'] = $InstallerLocale
        $this.Log("The installer states ${InstallerLocale}, so it replaces ${PublishedDefaultLocale} as the default locale", 'Info')
      }
    } catch {
      $this.Log("Failed to read the default locale from the installer: ${_}", 'Warning')
    }
  }
  # Publisher metadata
  # The package states the site root and the help centre rather than the localized entry pages the
  # published documents name, because those two pages are what a reader of any language reaches
  # first.
  $this.CurrentState.Locale += @(
    [ordered]@{Key = 'PublisherSupportUrl'; Value = 'https://www.feishu.cn/hc' }
    [ordered]@{Key = 'PackageUrl'; Value = 'https://www.feishu.cn' }
    # The moniker belongs to the default localization, which is the language the task states when
    # the installer replaces the authored default.
    [ordered]@{Locale = $this.CurrentState['DefaultLocale'] ?? [string]$PublishedModel.DefaultLocalization['PackageLocale']; Key = 'Moniker'; Value = 'feishu' }
  )

  # Release notes
  $ReleaseNotesUrl = $null
  foreach ($PublishedLocale in $PublishedLocales) {
    try {
      $Note = Get-FeishuReleaseNotes -Locale $PublishedLocale -Version $TargetVersion
    } catch {
      $this.Log("Failed to read the ${PublishedLocale} release notes: ${_}", 'Warning')
      continue
    }
    if (-not $Note) {
      $this.Log("The changelog article documents no notes of release line $(ConvertTo-FeishuReleaseTag $TargetVersion) in ${PublishedLocale}", 'Warning')
      continue
    }
    $this.CurrentState.Locale += [ordered]@{
      Locale = $PublishedLocale
      Key    = 'ReleaseNotes'
      Value  = $Note.Notes
    }
    if (-not $ReleaseNotesUrl) { $ReleaseNotesUrl = $Note.Url }
  }
  if ($ReleaseNotesUrl) {
    $this.CurrentState.Locale += [ordered]@{
      Key   = 'ReleaseNotesUrl'
      Value = $ReleaseNotesUrl
    }
  }

  # The home page of the release states the tagline of the product and the pages its navigation
  # documents, and the page the publisher serves today states a later product, so the archived copy
  # is read instead. The release is dated by the release date the published installer manifest
  # states, or by the date the publisher uploaded the installer when it states none, and the archive
  # answers that date with the capture nearest to it. It rate-limits the callers that ask too often
  # and answers slowly, so the read is a plain request with spaced attempts, and its failure is
  # reported rather than hidden.
  $EvidenceDate = [datetime]::MinValue
  if (-not [datetime]::TryParseExact([string]$PublishedModel.InstallerDefaults['ReleaseDate'], 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$EvidenceDate)) {
    try {
      # The file states when the publisher uploaded it, which is the release the page describes.
      $LastModified = (Invoke-WebRequest -Uri $this.CurrentState.Installer[0].InstallerUrl -Method Head -OperationTimeoutSeconds 45 -ErrorAction Stop).Headers['Last-Modified']
      if (-not [datetime]::TryParse($LastModified, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$EvidenceDate)) {
        throw "The installer states no usable Last-Modified header: ${LastModified}"
      }
    } catch {
      $this.Log("Failed to date the release from its installer: ${_}", 'Warning')
      $EvidenceDate = [datetime]::MinValue
    }
  }
  if ($EvidenceDate -eq [datetime]::MinValue) {
    throw 'The release date is unknown, so the archived home page cannot be dated'
  }

  $HomePage = $null
  $HomeCapture = $null
  for ($Attempt = 1; ; $Attempt++) {
    try {
      $HomeResponse = Invoke-WebRequest -Uri "https://web.archive.org/web/$($EvidenceDate.ToString('yyyyMMdd'))id_/https://www.feishu.cn/" -MaximumRedirection 5 -ConnectionTimeoutSeconds 20 -OperationTimeoutSeconds 60 -ErrorAction Stop
      $HomePage = $HomeResponse.Content
      # The archive answers with the capture nearest the date, so the capture it answered with is
      # reported instead of the date that was asked for.
      $HomeCapture = [regex]::Match($HomeResponse.BaseResponse.RequestMessage.RequestUri.AbsoluteUri, '/web/(?<Stamp>\d{8,14})').Groups['Stamp'].Value
      break
    } catch {
      if ($Attempt -ge 4) { throw }
      Start-Sleep -Seconds (5 * $Attempt)
    }
  }
  $this.Log("The home page of $($EvidenceDate.ToString('yyyy-MM-dd')) is read from the capture ${HomeCapture}", 'Info')
  # The page names the language it is written in, so the text it states belongs to the published
  # locale of that language rather than to a locale guessed from the address.
  $HomeLanguage = [regex]::Match($HomePage, '<html[^>]+lang="(?<Language>[^"]+)"').Groups['Language'].Value
  $HomeLocale = @($PublishedLocales | Where-Object -FilterScript { $HomeLanguage -and ($_ -split '-')[0] -ieq ($HomeLanguage -split '-')[0] }) | Select-Object -First 1
  if (-not $HomeLocale) {
    $this.Log("The published set states no locale for the language the home page is written in (${HomeLanguage})", 'Warning')
  }

  # ShortDescription and Description
  # The home page states the tagline and the sentence under it as the two halves of its headline.
  $HomeHero = [regex]::Match($HomePage, '"tag":"FeishuHomeH1Title".*?"property":(?<Property>\{[^{}]*\})', 'Singleline')
  if (-not $HomeHero.Success) {
    $this.Log('The archived home page states no tagline', 'Verbose')
  } elseif ($HomeLocale) {
    try {
      $HeroProperty = $HomeHero.Groups['Property'].Value | ConvertFrom-Json -AsHashtable
      if ([string]::IsNullOrWhiteSpace([string]$HeroProperty['first']) -or [string]::IsNullOrWhiteSpace([string]$HeroProperty['second'])) {
        $this.Log('The archived home page states no tagline', 'Verbose')
      } else {
        $this.CurrentState.Locale += [ordered]@{
          Locale = $HomeLocale
          Key    = 'ShortDescription'
          Value  = ([string]$HeroProperty['first']).Trim()
        }
        $this.CurrentState.Locale += [ordered]@{
          Locale = $HomeLocale
          Key    = 'Description'
          Value  = ([string]$HeroProperty['second']).Trim()
        }
      }
    } catch {
      $this.Log("Failed to read the tagline of the archived home page: ${_}", 'Verbose')
    }
  }

  # Documentations
  # The home page states the pages the package documents in its footer menu, and each entry is
  # labelled with the page's own wording, so the manifest states the publisher's text rather than a
  # translation of it. The header menu names some of the same pages with shorter wording, so the
  # footer menu is read: it is the publisher's own list of the pages a reader can visit. A page the
  # menu does not name is left out of the list, and the address is the one the page states, because
  # the publisher moves the section a page lives in between releases.
  $FooterStart = $HomePage.IndexOf('copyrights')
  $FooterMenu = $FooterStart -ge 0 ? $HomePage.Substring($FooterStart) : $HomePage
  $HomeLinks = @(
    [regex]::Matches($FooterMenu, '\\"label\\":\s*\\"(?<Label>[^"\\]+)\\",\s*(?:\\n\s*)?\\"path\\":\s*\\"(?<Path>[^"\\]+)\\"') | ForEach-Object -Process {
      $Href = ($_.Groups['Path'].Value -split '\?')[0]
      [pscustomobject]@{
        Label = $_.Groups['Label'].Value
        Href  = $Href
        Path  = $Href.TrimEnd('/')
      }
    }
  )
  $DocumentationPages = [ordered]@{
    '/product/overview'          = @()
    '/customers'                 = @()
    '/service'                   = @()
    'https://okr.feishu.cn/'     = @('https://okr.feishu.cn')
    '/solutions/internet'        = @()
    '/solutions/high-tech'       = @()
    '/solutions/media'           = @()
    '/solutions/human-resources' = @()
    '/solutions/sales'           = @()
    '/apps'                      = @('https://app.feishu.cn')
    'https://open.feishu.cn'     = @()
    '/partners'                  = @()
    '/security'                  = @()
  }
  $Documentations = @(
    foreach ($DocumentationPage in $DocumentationPages.Keys) {
      $Link = $HomeLinks | Where-Object -FilterScript { $_.Path -cin (@($DocumentationPage) + @($DocumentationPages[$DocumentationPage])) } | Select-Object -First 1
      if (-not $Link) {
        $this.Log("The archived home page names no label for ${DocumentationPage}", 'Verbose')
        continue
      }
      [ordered]@{
        DocumentLabel = $Link.Label
        DocumentUrl   = $Link.Href -match '^https?://' ? $Link.Href : "https://www.feishu.cn$($Link.Href)"
      }
    }
  )
  if ($Documentations.Count -gt 0 -and $HomeLocale) {
    $this.CurrentState.Locale += [ordered]@{
      Locale = $HomeLocale
      Key    = 'Documentations'
      Value  = $Documentations
    }
  }
} else {
  $Object1 = Invoke-RestMethod -Uri 'https://www.feishu.cn/api/downloads' -Headers @{ cookie = '__tea__ug__uid=1' }

  # The API names the release object of each architecture, so the architecture is stated once and
  # the version and address of every release are read the same way.
  $ArchMap = [ordered]@{
    x86 = 'Windows'
    x64 = 'Windows_x64'
  }
  $Releases = @(
    foreach ($Arch in $ArchMap.Keys) {
      $Release = $Object1.versions.($ArchMap[$Arch])
      [ordered]@{
        Architecture = $Arch
        Version      = [regex]::Match($Release.version_number, 'V([\d\.]+)').Groups[1].Value
        InstallerUrl = $Release.download_link
      }
    }
  )

  $Versions = @($Releases | ForEach-Object -Process { $_.Version } | Select-Object -Unique)
  if ($Versions.Count -ne 1) {
    $this.Log("Inconsistent versions: $(($Releases | ForEach-Object -Process { "$($_.Architecture): $($_.Version)" }) -join ', ')", 'Warning')
    return
  }

  # Version
  $this.CurrentState.Version = $Versions[0]

  # Installer
  $this.CurrentState.Installer += @(
    foreach ($Release in $Releases) {
      $Installer = [ordered]@{}
      'Architecture', 'InstallerUrl' | ForEach-Object {
        $Installer[$_] = $Release[$_]
      }
      $Installer
    }
  )
}

$Status = $this.Check()
if ($TargetVersion -and $Status -notmatch 'New|Changed|Updated') {
  # A targeted rewrite resubmits a version that is already published, which is ordered at or below
  # the tracked version, so the version comparison alone would skip the submission.
  $this.Status.AddRange([string[]]@('Changed', 'Updated'))
  $Status = $this.Status -join '|'
}

try {
  switch -Regex ($Status) {
    'New|Changed|Updated' {
      if (-not $TargetVersion) {
        try {
          # ReleaseTime
          $this.CurrentState.ReleaseTime = $Object1.versions.Windows.release_time | ConvertFrom-UnixTimeSeconds
        } catch {
          $_ | Out-Host
          $this.Log($_, 'Warning')
        }

        # Release notes
        # The article documents the release line in each language it is written in, so both locales
        # the package states are read. The article itself is the address a reader follows until the
        # entry of the line states its own.
        foreach ($Locale in 'en-US', 'zh-CN') {
          try {
            $Note = Get-FeishuReleaseNotes -Locale $Locale -Version $this.CurrentState.Version
          } catch {
            $_ | Out-Host
            $this.Log($_, 'Warning')
          }

          if ($Note) {
            $this.CurrentState.Locale += @(
              # ReleaseNotes ($Locale)
              [ordered]@{Locale = $Locale; Key = 'ReleaseNotes'; Value = $Note.Notes }
              # ReleaseNotesUrl ($Locale)
              [ordered]@{Locale = $Locale; Key = 'ReleaseNotesUrl'; Value = $Note.Href }
            )
          } else {
            $this.CurrentState.Locale += [ordered]@{
              Locale = $Locale
              Key    = 'ReleaseNotesUrl'
              Value  = "https://www.feishu.cn/hc/${Locale}/articles/360043073734"
            }
            $this.Log("No ReleaseNotes (${Locale}) and ReleaseNotesUrl (${Locale}) for version $($this.CurrentState.Version)", 'Warning')
          }
          $Note = $null
        }
      }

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
  # The staged reference is an input of this run only. Leaving it in place would point the next task
  # of this worker at a repository that publishes nothing but this package.
  if ($ReferenceRoot) {
    if ($PreviousLocalRepoPath) {
      $Global:DumplingsPreference['LocalRepoPath'] = $PreviousLocalRepoPath
    } else {
      $null = $Global:DumplingsPreference.Remove('LocalRepoPath')
    }
    Remove-Item -LiteralPath $ReferenceRoot -Recurse -Force -ErrorAction Ignore
  }
}

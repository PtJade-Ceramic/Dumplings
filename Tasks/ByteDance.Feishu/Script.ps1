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
#
# The footer that states the documentation links changed three times: the build of the 2023 releases
# states thirteen pages; the build of mid-2023 renames the download entry and adds a partner-sites
# link without touching them; a later build drops the product overview, which leaves twelve; and the
# redesign of 2024 replaces the list with product, industry, and company menus, where the pages to
# document are every solution the footer offers and the legal pages no other field states. A rewrite
# states the pages the footer of its own era names, so the counts differ between the eras.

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
        if ($Text -match '^(?:发布于|更新于|Updated|Released)(?=[\s\d]|$)' -or $Text -match "^[^\w]*V\d+\.\d+(?![0-9.])") { break }
        # The page dates an entry by month or day, and the date may carry the 更新 suffix.
        $DateText = $Text -replace '\s*更新$', ''
        $EntryDate = [datetime]::MinValue
        if ([datetime]::TryParseExact($DateText, [string]'yyyy.MM', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$EntryDate) -or [datetime]::TryParseExact($DateText, [string]'yyyy.MM.dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$EntryDate)) { break }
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

function Get-PublishedPageAsset {
  <#
  .SYNOPSIS
    Read a page asset the publisher names by its content from the publisher's own address
  .DESCRIPTION
    A build names the script that assembles a page, and the chunks that script loads, by their
    content, so the name states the file: the publisher's own address for that name answers with the
    same bytes the build loaded, whether or not the archive stored a copy of it. The address is read
    only for a file the page names, and never for the page itself, whose address states today's page.
  .PARAMETER Uri
    Address the page states for the asset
  .OUTPUTS
    The text the address answers with, or nothing when it cannot be read.
  #>
  [OutputType([string])]
  param (
    [Parameter(Position = 0, Mandatory)]
    [uri]$Uri
  )

  try {
    return (Invoke-WebRequest -Uri $Uri -TimeoutSec 240).Content
  } catch {
    return $null
  }
}

$TargetVersion = $Global:DumplingsPreference['TargetVersion']

if ($TargetVersion) {
  $PackageIdentifier = 'ByteDance.Feishu'
  # The published manifests of the requested version are the reference of this submission, so the
  # rewrite applies to that version instead of the newest one: the set is staged byte for byte and
  # LocalRepoPath points the submission pipeline at the staged copy.
  $Checkout = New-WinGetReferenceCheckout -PackageIdentifier $PackageIdentifier -PackageVersion $TargetVersion -RepoOwner ($Global:DumplingsPreference['WinGetUpstreamRepoOwner'] ?? 'microsoft') -RepoName ($Global:DumplingsPreference['WinGetUpstreamRepoName'] ?? 'winget-pkgs') -RepoBranch ($Global:DumplingsPreference['WinGetUpstreamRepoBranch'] ?? 'master') -RootPath 'manifests'
  $PublishedModel = $Checkout.Model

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
      # The published hash is the evidence that the language belongs to this release, so a download
      # that does not match it is not read. A version resource can state a neutral language, which
      # names no locale.
      $InstallerLocale = Get-PEVersionLanguage -Path (Get-WinGetInstallerFile -Task $this -InstallerEntry $LocaleInstaller)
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
  # The help centre states one address for every language because it answers each reader in their own:
  # asked with an en-US visitor it serves /hc/en-US/, and with a zh-CN visitor /hc/zh-CN/. The package
  # page is left to the documents the rewrite inherits, because the site does not answer a visitor in
  # their language: the root always serves the Chinese page, so a localized address is what the
  # publisher states. The release era's own page links its primary 立即下载 button, its header button,
  # and its footer entry to /download, which is the address the Chinese document carries.
  $this.CurrentState.Locale += @(
    [ordered]@{Key = 'PublisherSupportUrl'; Value = 'https://www.feishu.cn/hc' }
    # The moniker belongs to the default localization, which is the language the task states when
    # the installer replaces the authored default.
    [ordered]@{Locale = $this.CurrentState['DefaultLocale'] ?? [string]$PublishedModel.DefaultLocalization['PackageLocale']; Key = 'Moniker'; Value = 'feishu' }
  )

  # Release notes
  # The changelog article is one living document that the publisher edits after a release ships, so its
  # text today is not necessarily the text of the release this rewrite documents: the en-US entry of
  # 6.4.4 read "Add Lingo to Workspace" when the release shipped and reads "Wiki space" now, while the
  # Chinese entry still states 工作台. The published documents hold what the release stated, so the
  # rewrite keeps them and reads the article only where a document states no notes at all. The address
  # is still authored, because the published one carries the locale the article redirects by language.
  $PublishedNotes = @{}
  $PublishedNoteUrls = @{}
  foreach ($Document in @($PublishedModel.DefaultLocalization) + @($PublishedModel.Localizations)) {
    if (-not $Document -or -not $Document['PackageLocale']) { continue }
    $PublishedNotes[[string]$Document['PackageLocale']] = [string]$Document['ReleaseNotes']
    $PublishedNoteUrls[[string]$Document['PackageLocale']] = [string]$Document['ReleaseNotesUrl']
  }
  $ReleaseNotesUrl = $null
  foreach ($PublishedLocale in $PublishedLocales) {
    if (-not [string]::IsNullOrWhiteSpace([string]$PublishedNotes[$PublishedLocale])) {
      $this.Log("The published ${PublishedLocale} documents state the notes of this release, so they are kept", 'Verbose')
      $this.CurrentState.Locale += [ordered]@{
        Locale = $PublishedLocale
        Key    = 'ReleaseNotes'
        Value  = [string]$PublishedNotes[$PublishedLocale]
      }
      if (-not $ReleaseNotesUrl) { $ReleaseNotesUrl = [string]$PublishedNoteUrls[$PublishedLocale] -replace '^(https://www\.feishu\.cn)/hc/[^/]+/articles/', '$1/hc/articles/' }
      continue
    }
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
    # The file states when the publisher uploaded it, which is the release the page describes. The
    # submission dates the release the same way, so the header is read through the same helper.
    if (-not [datetime]::TryParseExact([string](Get-WinGetInstallerReleaseDate -Uri $this.CurrentState.Installer[0].InstallerUrl -Logger $this.Log), 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$EvidenceDate)) {
      $this.Log('Failed to date the release from its installer', 'Warning')
      $EvidenceDate = [datetime]::MinValue
    }
  }
  if ($EvidenceDate -eq [datetime]::MinValue) {
    throw 'The release date is unknown, so the archived home page cannot be dated'
  }

  # The archive answers with the capture nearest the date, so the capture it answered with is reported
  # instead of the date that was asked for, and a slow or rate-limited answer is retried.
  # A crawl that answered with the recorded redirect without the page states nothing, so the read
  # continues with the nearest capture that stored a page: the publisher ships a release every few
  # weeks and rewrites the page a few times a year, so a capture within four months still states the
  # page of that era, while a run that cannot read one states no page at all.
  $ArchivedPage = Get-WinGetArchivedPage -Uri 'https://www.feishu.cn/' -Date $EvidenceDate -FallbackDays 120
  $HomePage = $ArchivedPage.Content
  $this.Log("The home page of $($EvidenceDate.ToString('yyyy-MM-dd')) is read from the capture $($ArchivedPage.Capture)", 'Info')
  # The capture that answered can be the nearest one that stored a page rather than the one the date
  # resolved to, so the distance is reported: a reviewer reads how far the page is from the release
  # below the evidence it is asked to believe.
  $CaptureDate = if ($ArchivedPage.Capture.Length -ge 8) { [datetime]::ParseExact($ArchivedPage.Capture.Substring(0, 8), 'yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture) } else { [datetime]::MinValue }
  if ($CaptureDate -ne [datetime]::MinValue -and [math]::Abs(($CaptureDate - $EvidenceDate.Date).TotalDays) -ge 7) {
    $this.Log("The capture nearest that date states no page, so the page is read from the capture of $($CaptureDate.ToString('yyyy-MM-dd')) instead", 'Warning')
  }
  # A crawl answers a visitor from outside the publisher's market with the international site, and the
  # capture of that answer states both: the redirect the publisher sent and, beside it, the page the
  # publisher served the visitor before redirecting. The reader keeps that page and names the address
  # of the redirect, so the capture still states this package's own menu and wording.
  if ($ArchivedPage.Redirect) {
    $this.Log("The capture $($ArchivedPage.Capture) redirected its visitor to $($ArchivedPage.Redirect) and states the page of the publisher's own site beside the redirect", 'Info')
  }
  # The page names the language it is written in, so the text it states belongs to the published
  # locale of that language rather than to a locale guessed from the address. A capture that states
  # no page of the publisher's own site is reported instead of being read.
  $HomeLanguage = [regex]::Match($HomePage, '<html[^>]+lang="(?<Language>[^"]+)"').Groups['Language'].Value
  $HomeLocale = Resolve-WinGetLocaleTag -Language $HomeLanguage -DeclaredTag $PublishedLocales
  if (-not $HomeLocale) {
    $this.Log("The published set states no locale for the language the home page is written in (${HomeLanguage})", 'Warning')
  }
  # The page states the site it belongs to through the addresses it links, so the site a page
  # belongs to is compared instead of searched for: a page of the publisher's own site can carry a
  # link to a related service on the international host, and the international page links to it
  # everywhere.
  $OwnSiteLinks = ([regex]::Matches($HomePage, 'https?://(?:[\w-]+\.)*feishu\.cn')).Count
  $ForeignSiteLinks = ([regex]::Matches($HomePage, 'https?://(?:[\w-]+\.)*larksuite\.com')).Count
  # A build that assembles the page from a bundle states a document of its own that links nothing at
  # all, so the site is read from what the document says about itself as well: a page that links no
  # other site and names this product in its title is the publisher's own page, while a page of the
  # international site links that site everywhere.
  $HomeTitle = [regex]::Match($HomePage, '<title[^>]*>(?<Title>[^<]*)</title>').Groups['Title'].Value.Trim()
  $HomeIsOwnSite = ($OwnSiteLinks -gt 0 -and $OwnSiteLinks -gt $ForeignSiteLinks) -or ($ForeignSiteLinks -eq 0 -and $HomeTitle -match '飞书' -and $HomeLanguage -match '^zh')
  # A capture that states neither site, or one the reader cannot classify, is reported with what the
  # page does state, because the reason a later build is unreadable is the shape of its own document.
  $this.Log("The capture $($ArchivedPage.Capture) states $($HomePage.Length) bytes, language '${HomeLanguage}', $OwnSiteLinks own-site and $ForeignSiteLinks foreign-site addresses, $(@([regex]::Matches($HomePage, '<a\b')).Count) anchors, and $(@([regex]::Matches($HomePage, 'window\._templateValue')).Count) embedded value blocks", 'Verbose')
  if (-not $HomeIsOwnSite) {
    $this.Log("The capture $($ArchivedPage.Capture) states no page of the publisher's own site, so it states neither this package's menu nor its wording", 'Warning')
  }

  # ShortDescription and Description
  # The page states the product summary in its description metadata and closes that summary with the
  # sentence it sets as its headline, which is the tagline. An older build states the headline as two
  # halves instead, a short tagline and the sentence under it. Both forms are read, so the fields come
  # from the release era's own words rather than from the documents the rewrite inherits.
  if ($HomeIsOwnSite) {
    $PageStatement = Get-HtmlPageTagline -Content $HomePage -HeroLabel 'FeishuHomeH1Title'
    $Tagline = $PageStatement.Tagline
    $Summary = $PageStatement.Summary ? $PageStatement.Summary : $PageStatement.Subtitle
    if (-not $Tagline -or -not $Summary) {
      $this.Log('The archived home page states no tagline', 'Verbose')
    } elseif ($HomeLocale) {
      $this.CurrentState.Locale += [ordered]@{
        Locale = $HomeLocale
        Key    = 'ShortDescription'
        Value  = $Tagline
      }
      $this.CurrentState.Locale += [ordered]@{
        Locale = $HomeLocale
        Key    = 'Description'
        Value  = $Summary
      }
    }
  }

  # Documentations
  # The home page states the pages the package documents in its footer menu, and each entry is
  # labelled with the page's own wording, so the manifest states the publisher's text rather than a
  # translation of it. The header menu names some of the same pages with shorter wording, so the
  # footer menu is read: it is the publisher's own list of the pages a reader can visit. A page the
  # menu does not name is left out of the list, and the address is the one the page states, because
  # the publisher moves the section a page lives in between releases.
  $HomeMenu = @(
    if ($HomeIsOwnSite) {
      Get-HtmlMenuLink -Content $HomePage -Anchor 'copyrights'
    }
  )
  # A later build assembles the page from a script instead of stating the menu in its markup, so a
  # page that states no menu is read through the scripts it loads: the menu is a literal of one of
  # them and the archive keeps each of them beside the page. The scripts are content-addressed, so
  # their names change with the page and are read from the page rather than written down here.
  if ($HomeIsOwnSite -and $HomeMenu.Count -eq 0) {
    # The page names its scripts in the order it loads them, and the page states a handful, so the
    # search stops once a script states the menu and reads no more than a dozen that do not.
    $ScriptSources = @(
      [regex]::Matches($HomePage, '<script[^>]+src="(?<Source>[^"]+\.js[^"]*)"') | ForEach-Object -Process {
        $Source = $_.Groups['Source'].Value
        if ($Source.StartsWith('//')) {
          "https:$Source"
        } elseif ($Source.StartsWith('/')) {
          "https://www.feishu.cn$Source"
        } else {
          $Source
        }
      } | Where-Object -FilterScript { $_ -like 'http*' } | Select-Object -Unique | Select-Object -First 12
    )
    $this.Log("The capture states no menu of its own, so the menu is read from the $($ScriptSources.Count) scripts it loads", 'Verbose')
    # A bundle splits the page into chunks and names them, so the chunk that states the menu is named
    # by the script that loads it: the chunks the scripts state are read as well, beside the scripts
    # themselves, and the search stops at the chunk that states the menu.
    $ChunkSources = [Collections.Generic.List[string]]::new()
    $ChunkSeen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    # The archive refuses a read now and then, so the addresses it refused are kept and read again
    # before the page is reported as stating no menu, while an address that answered is not read twice.
    $Refused = [Collections.Generic.List[string]]::new()
    $Tried = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($Pass in 1..2) {
      foreach ($ScriptSource in $ScriptSources) {
        if ($Pass -gt 1 -and $ScriptSource -cnotin $Refused) { continue }
        try {
          # A script states no page, so the fallback a page read uses to look past a capture that
          # stored no page would search for one that cannot be there, while the date still resolves to
          # the capture of the script that is nearest to it.
          $ScriptPage = Get-WinGetArchivedPage -Uri $ScriptSource -Date $EvidenceDate
        } catch {
          $this.Log("Failed to read the script $ScriptSource beside the page of $($EvidenceDate.ToString('yyyy-MM-dd')): $_", 'Warning')
          $ScriptPage = $null
        }
        # The build names the script by its content, so the address the page states is the file
        # itself: an archive that stored no copy of it is answered by the publisher's own address.
        $ScriptMenu = @()
        if ($ScriptPage) {
          # A script that answered states the chunks it loads, and a script the archive refused the
          # first time is collected when it answers, so the names are read whenever a script is read.
          foreach ($ChunkImport in (Get-ScriptImportPath -Content $ScriptPage.Content)) {
            $ChunkUri = [uri]::new([uri]$ScriptSource, $ChunkImport).AbsoluteUri
            if ($ChunkSeen.Add($ChunkUri)) { $ChunkSources.Add($ChunkUri) }
          }
          $ScriptMenu = @(Get-ScriptMenuLink -Content $ScriptPage.Content)
        }
        if ($ScriptMenu.Count -eq 0) {
          $PublishedScript = Get-PublishedPageAsset -Uri $ScriptSource
          if ($PublishedScript) {
            if (-not $ScriptPage) {
              $ScriptPage = [pscustomobject]@{ Content = $PublishedScript; Capture = '' }
              foreach ($ChunkImport in (Get-ScriptImportPath -Content $PublishedScript)) {
                $ChunkUri = [uri]::new([uri]$ScriptSource, $ChunkImport).AbsoluteUri
                if ($ChunkSeen.Add($ChunkUri)) { $ChunkSources.Add($ChunkUri) }
              }
            }
            $ScriptMenu = @(Get-ScriptMenuLink -Content $PublishedScript)
            if ($ScriptMenu.Count -gt 0) {
              $this.Log("The capture $($ArchivedPage.Capture) states no menu and stored no script that states one, so the menu is read from the script $ScriptSource at the publisher's own address for the content the page names, which states $($ScriptMenu.Count) entries", 'Info')
              $HomeMenu = $ScriptMenu
              break
            }
          }
        }
        if ($ScriptMenu.Count -eq 0) {
          if (-not $ScriptPage) { $Refused.Add($ScriptSource) }
          continue
        }
        $this.Log("The capture $($ArchivedPage.Capture) states no menu, so the menu is read from the script $ScriptSource of the capture $($ScriptPage.Capture), which states $($ScriptMenu.Count) entries", 'Info')
        $HomeMenu = $ScriptMenu
        break
      }
      if ($HomeMenu.Count -eq 0) {
        if ($Pass -eq 1) {
          $this.Log("The scripts the page loads state no menu, so it is read from the $($ChunkSources.Count) chunks they name", 'Verbose')
        }
        foreach ($ChunkSource in ($ChunkSources | Select-Object -First 8)) {
          if ($Pass -gt 1 -and $Tried.Contains($ChunkSource)) { continue }
          $null = $Tried.Add($ChunkSource)
          try {
            # A chunk states no document, so a capture that stored part of it answers less than one
            # that stored the file, and the file is content-addressed, so another capture of the same
            # address states the same bytes and answers for a partial one.
            $ChunkPage = Get-WinGetArchivedPage -Uri $ChunkSource -Date $EvidenceDate -FallbackDays 120 -MinimumContentLength 20000
          } catch {
            $this.Log("Failed to read the chunk $ChunkSource beside the page of $($EvidenceDate.ToString('yyyy-MM-dd')): $_", 'Warning')
            $ChunkPage = $null
          }
          $ChunkMenu = @()
          if ($ChunkPage) {
            $ChunkMenu = @(Get-ScriptMenuLink -Content $ChunkPage.Content)
          }
          if ($ChunkMenu.Count -eq 0) {
            # The build names the chunk by its content too, so the publisher's own address for it
            # states the same bytes when the archive stored none of it.
            $PublishedChunk = Get-PublishedPageAsset -Uri $ChunkSource
            if ($PublishedChunk) {
              $ChunkMenu = @(Get-ScriptMenuLink -Content $PublishedChunk)
              if ($ChunkMenu.Count -gt 0) {
                $this.Log("The capture $($ArchivedPage.Capture) states no menu and stored no chunk that states one, so the menu is read from the chunk $ChunkSource at the publisher's own address for the content the page names, which states $($ChunkMenu.Count) entries", 'Info')
                $HomeMenu = $ChunkMenu
                break
              }
            }
          }
          if ($ChunkMenu.Count -eq 0) {
            if (-not $ChunkPage) { $Refused.Add($ChunkSource) }
            continue
          }
          $this.Log("The capture $($ArchivedPage.Capture) states no menu, so the menu is read from the chunk $ChunkSource of the capture $($ChunkPage.Capture), which states $($ChunkMenu.Count) entries", 'Info')
          $HomeMenu = $ChunkMenu
          break
        }
      }
      if ($HomeMenu.Count -gt 0) { break }
      if ($Pass -lt 2 -and $Refused.Count -gt 0) {
        $this.Log("The archive refused $($Refused.Count) of the addresses the page names, so they are read once more", 'Warning')
      } elseif ($Pass -lt 2) {
        $this.Log('The scripts and chunks the page names state no menu, and the archive refused none of them, so the page states none', 'Warning')
        break
      } else {
        $this.Log('The capture states no menu and no script or chunk it loads states one either', 'Warning')
      }
    }
  }
  # The menu names a page with the address of the section it lives in, and a builder states the
  # address it was given, so the query a link carries is kept for the link and left out of the
  # comparison a page is recognized by.
  $HomeLinks = @(
    $HomeMenu | ForEach-Object -Process {
      $Href = ($_.Path -split '\?')[0]
      [pscustomobject]@{
        Label = $_.Label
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
  # The 2024 footer groups its links into product, solution, company, and legal columns, and it names
  # every solution the publisher offers instead of the five it named before, so a reader is sent to all
  # of them. Of the legal column, the pages another field already states are left out, because the
  # terms are LicenseUrl and the privacy policy is PrivacyUrl, while the rest carry information no
  # field states: the security page, the security white paper, and the code of conduct the footer added
  # when it dropped the white paper.
  $RedesignedFooter = @($HomeLinks | Where-Object -FilterScript { $_.Path -like '/industry_solutions/*' }).Count -gt 0
  $SolutionLinkPattern = $RedesignedFooter ? '^/(?:industry_)?solutions/' : $null
  $LegalPageStates = @{
    '/terms'                                         = 'LicenseUrl'
    '/privacy'                                        = 'PrivacyUrl'
    '/security'                                       = $null
    '/feishu-security-and-compliance-whitepaper'      = $null
    '/privacy-code-of-conduct'                        = $null
  }
  $DocumentedPaths = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($DocumentationPage in $DocumentationPages.Keys) {
    $null = $DocumentedPaths.Add($DocumentationPage)
    foreach ($Alias in $DocumentationPages[$DocumentationPage]) { $null = $DocumentedPaths.Add($Alias) }
  }
  if ($RedesignedFooter) {
    foreach ($LegalPath in $LegalPageStates.Keys) {
      if (-not $LegalPageStates[$LegalPath]) { $null = $DocumentedPaths.Add($LegalPath) }
    }
  }
  # The footer states its own order, so the list follows the page rather than the order the paths are
  # named here, and a page the footer names twice is documented once.
  $DocumentedLinks = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $Documentations = @(
    foreach ($Link in $HomeLinks) {
      $IsSolution = $SolutionLinkPattern -and $Link.Path -match $SolutionLinkPattern
      if (-not $IsSolution -and -not $DocumentedPaths.Contains($Link.Path)) { continue }
      if (-not $DocumentedLinks.Add($Link.Path)) { continue }
      [ordered]@{
        DocumentLabel = $Link.Label
        DocumentUrl   = $Link.Href -match '^https?://' ? $Link.Href : "https://www.feishu.cn$($Link.Href)"
      }
    }
  )
  foreach ($DocumentationPage in $DocumentationPages.Keys) {
    if ($DocumentedPaths.Contains($DocumentationPage) -and -not @($HomeLinks | Where-Object -FilterScript { $_.Path -cin (@($DocumentationPage) + @($DocumentationPages[$DocumentationPage])) }).Count) {
      $this.Log("The archived home page names no label for ${DocumentationPage}", 'Verbose')
    }
  }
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
  # The staged reference is an input of this run only, so it is released after the submission.
  if ($Checkout) { $Checkout | Close-WinGetReferenceCheckout }
}

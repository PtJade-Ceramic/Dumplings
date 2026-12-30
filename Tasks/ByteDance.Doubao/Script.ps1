$Object1 = Invoke-RestMethod -Uri 'https://www.doubao.com/service/settings/v3/?device_platform=web&brand=doubao&aid=582478'

$TargetVersion = $Global:DumplingsPreference['TargetVersion']
$Checkout = $null

if ($TargetVersion) {
  # The published manifests of the requested version are the reference of this submission, so the
  # rewrite applies to that version instead of the newest one: the set is staged byte for byte and
  # LocalRepoPath points the submission pipeline at the staged copy.
  $Checkout = New-WinGetReferenceCheckout -PackageIdentifier 'ByteDance.Doubao' -PackageVersion $TargetVersion -RepoOwner ($Global:DumplingsPreference['WinGetUpstreamRepoOwner'] ?? 'microsoft') -RepoName ($Global:DumplingsPreference['WinGetUpstreamRepoName'] ?? 'winget-pkgs') -RepoBranch ($Global:DumplingsPreference['WinGetUpstreamRepoBranch'] ?? 'master') -RootPath 'manifests'
  $PublishedModel = $Checkout.Model

  # Version
  $this.CurrentState.Version = $TargetVersion

  # The release note this site states belongs to the version it serves today, so the notes and the
  # copyright statement of the published locales are carried into the rewrite instead.
  foreach ($Document in @($PublishedModel.DefaultLocalization) + @($PublishedModel.Localizations)) {
    if (-not $Document -or -not $Document['PackageLocale']) { continue }
    foreach ($Key in 'ReleaseNotes', 'Copyright') {
      if ($Document.Contains($Key) -and -not [string]::IsNullOrWhiteSpace([string]$Document[$Key])) {
        $this.CurrentState.Locale += [ordered]@{
          Locale = [string]$Document['PackageLocale']
          Key    = $Key
          Value  = [string]$Document[$Key]
        }
      }
    }
  }
} else {
  # Version
  $this.CurrentState.Version = $Object1.data.settings.saman_update_address.version
}

# Installer
$this.CurrentState.Installer += [ordered]@{
  Architecture = 'x64'
  InstallerUrl = Join-Uri $Object1.data.settings.saman_update_address.win_x64_url "../$($this.CurrentState.Version)/Doubao_installer_$($this.CurrentState.Version).exe"
}
$this.CurrentState.Installer += [ordered]@{
  Architecture = 'arm64'
  InstallerUrl = Join-Uri $Object1.data.settings.saman_update_address.win_x64_url "../$($this.CurrentState.Version)/Doubao_Arm64_installer_$($this.CurrentState.Version).exe"
}

$Status = $this.Check()

try {
  switch -Regex ($Status) {
    'New|Changed|Updated' {
      if (-not $TargetVersion) {
        try {
          # ReleaseNotes (zh-CN)
          $this.CurrentState.Locale += [ordered]@{
            Locale = 'zh-CN'
            Key    = 'ReleaseNotes'
            Value  = $Object1.data.settings.saman_update_address.release_note | Format-Text
          }
        } catch {
          $_ | Out-Host
          $this.Log($_, 'Warning')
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
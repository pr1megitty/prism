# Replaces the slim libmpv-2.dll that media_kit bundles with the full build, which has the PGS
# (Blu-ray image subtitle) decoder. Never fails the build: on any problem the bundled DLL stays.
$ErrorActionPreference = "Stop"
try {
  $release = "build\windows\x64\runner\Release"
  $h = @{ "User-Agent" = "prism-ci" }
  if ($env:GITHUB_TOKEN) { $h["Authorization"] = "Bearer $($env:GITHUB_TOKEN)" }
  # Pinned: "latest" is a nightly, so every build could ship a different mpv. Bump on purpose.
  $tag = if ($env:MPV_WIN_TAG) { $env:MPV_WIN_TAG } else { "20261210" }
  $rel = Invoke-RestMethod -Headers $h "https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/tags/$tag"
  $asset = $rel.assets | Where-Object { $_.name -match '^mpv-dev-x86_64-\d{8}-git-[0-9a-f]+\.7z$' } | Select-Object -First 1
  if (-not $asset) { throw "no mpv-dev x86_64 asset in release $($rel.tag_name)" }
  $base = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
  $tmp = Join-Path $base "fullmpv"
  New-Item -ItemType Directory -Force $tmp | Out-Null
  Invoke-WebRequest -Headers $h -Uri $asset.browser_download_url -OutFile "$tmp\mpv.7z"
  7z x "$tmp\mpv.7z" "-o$tmp\x" -y | Out-Null
  $dll = Get-ChildItem "$tmp\x" -Recurse -Filter "libmpv-2.dll" | Select-Object -First 1
  if (-not $dll) { throw "libmpv-2.dll not found in $($asset.name)" }
  Copy-Item $dll.FullName (Join-Path $release "libmpv-2.dll") -Force
  Write-Host "Full libmpv installed from $($asset.name)"
} catch {
  Write-Host "::warning::Keeping the bundled libmpv (PGS subtitles may not show): $_"
}

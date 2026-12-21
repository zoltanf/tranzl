# Disposable hosted runner only. Install in a path with spaces as the current user.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:TRANZL_RUNNER -ne 'github-hosted') { throw 'Hosted runner required' }
$dir = Join-Path $env:LOCALAPPDATA 'Tranzl Test\Tranzl'
$env:TRANZL_EXECUTABLE = Join-Path $dir 'Tranzl.exe'
$env:TRANZL_UPGRADE_ROOT = Join-Path ([System.IO.Path]::GetTempPath()) "tranzl-upgrade-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $env:TRANZL_UPGRADE_ROOT | Out-Null
$link = Join-Path ([Environment]::GetFolderPath('Programs')) 'Tranzl.lnk'
if ((Test-Path $dir) -or (Test-Path $link)) { throw 'Expected a fresh runner' }

function Install-Candidate([string]$version) {
  $setup = Join-Path $env:RUNNER_TEMP "candidates\Tranzl-$version-win-x64.exe"
  $job = Start-Process -FilePath $setup -ArgumentList "/S /currentuser /D=$dir" -PassThru -Wait
  if ($job.ExitCode -ne 0) { throw "Installer exit $($job.ExitCode)" }
  $metadata = Get-Content (Join-Path $dir 'resources\app\package.json') -Raw | ConvertFrom-Json
  if ($metadata.version -ne $version) { throw 'Installed version mismatch' }
  $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
  if ($shortcut.TargetPath -ne $env:TRANZL_EXECUTABLE) { throw "Invalid Start menu link: $($shortcut.TargetPath)" }
  Write-Host "Verified $version and Start menu shortcut"
}
function Test-Candidate([string]$mode) {
  $env:TRANZL_UPGRADE_STEP = $mode
  node --test tests/app-smoke.cjs
  if ($LASTEXITCODE -ne 0) { throw "Smoke test failed ($mode)" }
}
Install-Candidate '0.3.0-rc.3'
Test-Candidate 'seed'
Install-Candidate '0.3.0-rc.4'
Test-Candidate 'read'
Test-Candidate 'read'
$job = Start-Process -FilePath (Join-Path $dir 'Uninstall Tranzl.exe') -ArgumentList '/S /currentuser' -PassThru -Wait
if ($job.ExitCode -ne 0 -or (Test-Path $link) -or (Test-Path $env:TRANZL_EXECUTABLE)) { throw 'Uninstall failed' }
foreach ($file in 'history.enc', 'chats.enc') {
  if (!(Test-Path (Join-Path $env:TRANZL_UPGRADE_ROOT "Test profile ü\$file"))) { throw "Lost fixture: $file" }
}

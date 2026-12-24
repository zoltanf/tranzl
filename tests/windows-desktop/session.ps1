# Invoked by host.ps1 inside the disposable non-administrator account.
param([ValidateSet('prepare', 'restart')][string]$Phase)
$ErrorActionPreference = 'Stop'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if ($identity.Name -ne "$env:COMPUTERNAME\TranzlTest" -or $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw 'Expected the disposable standard user'
}
$work = (Get-Location).Path
$homeDir = [Environment]::GetFolderPath('UserProfile')
if (!(Split-Path $homeDir -Leaf).StartsWith('TranzlTest')) { throw 'Test profile was not loaded' }
# Start-Process with alternate credentials can inherit runneradmin's environment.
# Build these paths from the fresh account's loaded profile before starting apps.
$env:USERPROFILE = $homeDir
$env:USERNAME = 'TranzlTest'
$env:HOMEDRIVE = Split-Path $homeDir -Qualifier
$env:HOMEPATH = Split-Path $homeDir -NoQualifier
$env:LOCALAPPDATA = Join-Path $homeDir 'AppData\Local'
$env:APPDATA = Join-Path $homeDir 'AppData\Roaming'
$env:TEMP = $env:TMP = Join-Path $env:LOCALAPPDATA 'Temp'
New-Item -ItemType Directory -Force $env:TEMP | Out-Null
Write-Host "Running as a standard user in $homeDir"
$dir = Join-Path $env:LOCALAPPDATA 'Tranzl Test ü\Tranzl'
$exe = Join-Path $dir 'Tranzl.exe'
$start = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Tranzl.lnk'
$desktop = Join-Path $homeDir 'Desktop\Tranzl.lnk'
$links = @($start, $desktop)
$candidate = Get-ChildItem "$work\candidates\*-win-x64.exe" | Where-Object Name -NotMatch '-rc\.3-'
$baseline = Get-Item "$work\candidates\Tranzl-0.3.0-rc.3-win-x64.exe"
if (@($candidate).Count -ne 1) { throw 'Expected one candidate' }

function Install-Tranzl($setup) {
  Write-Host "Installing $($setup.Name)"
  $job = Start-Process -FilePath $setup.FullName -ArgumentList "/S /currentuser /D=$dir" -PassThru
  if (!$job.WaitForExit(120000)) { throw "Installer timed out at $($job.MainWindowTitle)" }
  if ($job.ExitCode -ne 0) { throw "Installer exit $($job.ExitCode)" }
  $metadata = Get-Content "$dir\resources\app\package.json" -Raw | ConvertFrom-Json
  if ($setup.Name -ne "Tranzl-$($metadata.version)-win-x64.exe") { throw 'Installed version mismatch' }
  foreach ($link in $links) {
    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
    if ($shortcut.TargetPath -ne $exe) { throw "Invalid link $link" }
    $folder = (New-Object -ComObject Shell.Application).NameSpace((Split-Path $link))
    $id = $folder.ParseName('Tranzl.lnk').ExtendedProperty('System.AppUserModel.ID')
    if ($id -ne 'com.tranzl.app') { throw "Unexpected AppUserModelID for $link ($id)" }
  }
  $info = (Get-Item $exe).VersionInfo
  if ($info.ProductName -ne 'Tranzl' -or $info.ProductVersion -ne $metadata.version) { throw 'Wrong product metadata' }
  if ($setup.Name -eq $candidate.Name -and ($info.CompanyName -ne $metadata.author -or $info.LegalCopyright -ne $metadata.license)) {
    throw 'Windows file properties do not match the application package'
  }
  Write-Host "Verified $($metadata.version) and both shell shortcuts"
}

function Uninstall-Tranzl {
  $job = Start-Process -FilePath "$dir\Uninstall Tranzl.exe" -ArgumentList '/S /currentuser' -PassThru -Wait
  if ($job.ExitCode -ne 0) { throw "Uninstaller exit $($job.ExitCode)" }
  foreach ($path in @($exe) + $links) { if (Test-Path $path) { throw "Uninstall left $path" } }
  foreach ($file in 'history.enc', 'chats.enc') {
    if (!(Test-Path "$env:TRANZL_UPGRADE_ROOT\Test profile ü\$file")) { throw "Lost fixture $file" }
  }
  Write-Host 'Uninstalled without removing encrypted test data'
}

function Test-StartMenu {
  Write-Host 'Opening the Start menu shortcut'
  $env:TRANZL_TEST_PROFILE = Join-Path $env:TEMP "tranzl-link-$([guid]::NewGuid())"
  New-Item -ItemType Directory $env:TRANZL_TEST_PROFILE | Out-Null
  # Simulate the last window being on a disconnected monitor.
  $settings = Join-Path $env:TRANZL_TEST_PROFILE 'settings.json'
  Set-Content $settings '{"windowBounds":{"x":-20000,"y":0,"width":800,"height":540}}'
  Start-Process -FilePath $start
  for ($i = 0; $i -lt 120; $i++) {
    Start-Sleep -Milliseconds 250
    $window = Get-Process Tranzl -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe -and $_.MainWindowHandle -ne 0 }
    if ($window) { break }
  }
  if (!$window -or !$window.CloseMainWindow() -or !$window.WaitForExit(30000)) { throw 'Shortcut launch or window close failed' }
  $bounds = (Get-Content $settings -Raw | ConvertFrom-Json).windowBounds
  if ($bounds.x -eq -20000 -or $bounds.width -lt 720 -or $bounds.height -lt 480) { throw 'Window placement was not recovered' }
  Remove-Item Env:TRANZL_TEST_PROFILE
  Write-Host 'Opened the Start menu link and closed the installed window'
}

function Test-Tranzl([string]$step) {
  Write-Host "Checking $step ($Phase)"
  $env:TRANZL_UPGRADE_STEP = $step
  & "$work\node.exe" --test tests/app-smoke.cjs
  if ($LASTEXITCODE -ne 0) { throw "Smoke test failed ($step)" }
}

$env:TRANZL_EXECUTABLE = $exe
$inference = (Get-Content "$work\inference.txt" -Raw).Trim()
$upgradeRoot = Join-Path $env:TEMP ((Split-Path $work -Leaf) -replace '^Tranzl-', 'tranzl-upgrade-')
if ($Phase -eq 'restart') {
  $env:TRANZL_UPGRADE_INFERENCE = $inference
  $env:TRANZL_UPGRADE_ROOT = $upgradeRoot
  if ($env:TRANZL_UPGRADE_INFERENCE -eq 'true') {
    # A fresh process prevents HTTP connection reuse across the firewall change.
    $blocked = $false
    try { Invoke-WebRequest https://github.com -Method Head -NoProxy -TimeoutSec 15 | Out-Null }
    catch [System.Net.Http.HttpRequestException] { $blocked = $true }
    if (!$blocked) { throw 'The test user can still reach the internet' }
    Write-Host 'Confirmed the external HTTPS check failed after blocking outbound internet access'
  }
  Test-StartMenu
  Test-Tranzl read
  Uninstall-Tranzl
  exit 0
}

# Clean install, real shortcut, clipboard and persistence across restarts.
if ((Test-Path $dir) -or (Test-Path $start) -or (Test-Path $desktop)) { throw 'Expected a fresh desktop' }
$env:TRANZL_UPGRADE_INFERENCE = 'false'
$env:TRANZL_UPGRADE_ROOT = Join-Path $env:TEMP "tranzl-upgrade-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory $env:TRANZL_UPGRADE_ROOT | Out-Null
Install-Tranzl $candidate
Test-StartMenu
Add-Type -AssemblyName System.Windows.Forms
$image = [Drawing.Image]::FromFile("$work\icon.png")
try { [Windows.Forms.Clipboard]::SetImage($image) } finally { $image.Dispose() }
$env:TRANZL_SMOKE_CLIPBOARD = 'true'
Test-Tranzl seed
Remove-Item Env:TRANZL_SMOKE_CLIPBOARD
[Windows.Forms.Clipboard]::SetText('Clipboard test ü')
$env:TRANZL_SMOKE_KEYS = 'true'
Test-Tranzl read
Remove-Item Env:TRANZL_SMOKE_KEYS
Uninstall-Tranzl

# The ZIP is independent of the installed path. Reopen the same protected stores.
$portable = Join-Path $env:TEMP 'Unpacked Tranzl ü'
Expand-Archive -Path "$work\candidates\*-win-x64.zip" -DestinationPath $portable
$env:TRANZL_EXECUTABLE = Join-Path $portable 'Tranzl.exe'
Test-Tranzl read

# Upgrade the original RC3 binary in place under a separate synthetic profile.
$env:TRANZL_EXECUTABLE = $exe
$env:TRANZL_UPGRADE_INFERENCE = $inference
$env:TRANZL_UPGRADE_ROOT = $upgradeRoot
New-Item -ItemType Directory $upgradeRoot | Out-Null
Install-Tranzl $baseline
Test-Tranzl seed
Install-Tranzl $candidate
if ($env:TRANZL_UPGRADE_INFERENCE -eq 'true') {
  Invoke-WebRequest https://github.com -Method Head -NoProxy -TimeoutSec 15 | Out-Null
  Write-Host 'Confirmed external HTTPS before the offline restart'
}

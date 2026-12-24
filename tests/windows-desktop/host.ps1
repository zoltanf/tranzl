# Run only on a fresh hosted machine. Hand the new standard user only test inputs.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:TRANZL_RUNNER -ne 'github-hosted') { throw 'Hosted runner required' }
$os = Get-CimInstance Win32_OperatingSystem
Write-Host "$($os.Caption) build $($os.BuildNumber), host $env:RUNNER_ARCH, application x64"
if ($env:RUNNER_ARCH -eq 'ARM64' -and ($os.ProductType -ne 1 -or [int]$os.BuildNumber -lt 22000)) {
  throw 'Expected a Windows 11 desktop runner'
}

$account = 'TranzlTest'
$work = Join-Path $env:SystemDrive "Tranzl-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path "$work\tests\installed", "$work\tests\windows-desktop" | Out-Null
Copy-Item "$env:RUNNER_TEMP\candidates" $work -Recurse
Copy-Item tests\app-smoke.cjs "$work\tests"
Copy-Item tests\installed\profile.cjs "$work\tests\installed"
Copy-Item tests\windows-desktop\session.ps1 "$work\tests\windows-desktop"
Copy-Item tests\windows-desktop\keys.cjs "$work\tests\windows-desktop"
Copy-Item build\icon.png $work
Copy-Item (Get-Command node.exe).Source $work
Set-Content "$work\inference.txt" $env:TRANZL_UPGRADE_INFERENCE

# Use a unique disposable credential in memory. Never pass it on the command line.
$password = ConvertTo-SecureString ("aA1!" + [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(24))) -AsPlainText -Force
$user = New-LocalUser -Name $account -Password $password
try {
  Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $user
  $credential = [pscredential]::new("$env:COMPUTERNAME\$account", $password)
  $job = Start-Process -FilePath "$PSHOME\pwsh.exe" -Credential $credential -LoadUserProfile -UseNewEnvironment `
    -WorkingDirectory $work -ArgumentList "-STA -NoProfile -NonInteractive -File $work\tests\windows-desktop\session.ps1" `
    -Wait -PassThru -RedirectStandardOutput "$work\out.log" -RedirectStandardError "$work\err.log"
  Get-Content "$work\out.log", "$work\err.log"
  if ($job.ExitCode -ne 0) { throw "Windows standard-user checks exited $($job.ExitCode)" }
} finally {
  Remove-LocalUser -SID $user.SID
  $password.Dispose()
}

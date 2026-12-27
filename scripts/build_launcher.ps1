[CmdletBinding()]
param(
    [switch]$CreateDesktopShortcut,
    [string]$OutputPath = ""
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$SourceFile = Join-Path $RepoRoot "launcher\TargetLockLauncher.cs"

if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path $RepoRoot "TargetLockDemo.exe"
}

if (-not (Test-Path $SourceFile)) {
    throw "Launcher source file not found: $SourceFile"
}

$CscCandidates = @(
    "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
    "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
)

$CscExe = $null
foreach ($candidate in $CscCandidates) {
    if (Test-Path $candidate) {
        $CscExe = $candidate
        break
    }
}

if (-not $CscExe) {
    throw "Built-in .NET Framework csc.exe was not found in C:\Windows\Microsoft.NET\Framework*."
}

$PlatformFlag = if ($CscExe -like "*\Framework64\*") { "/platform:x64" } else { "/platform:anycpu" }

Write-Host "[build_launcher] Compiling $SourceFile"
Write-Host "[build_launcher] Compiler : $CscExe ($PlatformFlag)"
Write-Host "[build_launcher] Output   : $OutputPath"

$OutDir = Split-Path -Parent $OutputPath
if ($OutDir -and -not (Test-Path $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}

& $CscExe `
    /nologo `
    /target:winexe `
    /optimize+ `
    $PlatformFlag `
    /codepage:65001 `
    /utf8output `
    "/out:$OutputPath" `
    /reference:System.dll `
    /reference:System.Core.dll `
    /reference:System.Drawing.dll `
    /reference:System.Windows.Forms.dll `
    /reference:System.Management.dll `
    $SourceFile

if ($LASTEXITCODE -ne 0) {
    throw "csc.exe failed with exit code $LASTEXITCODE"
}

if (-not (Test-Path $OutputPath)) {
    throw "Build reported success but output binary does not exist: $OutputPath"
}

$ExeInfo = Get-Item $OutputPath
if ($ExeInfo.Length -le 0) {
    throw "Compiled binary is empty (0 bytes): $OutputPath"
}

Write-Host "[build_launcher] PASS: Built $($ExeInfo.FullName) ($($ExeInfo.Length) bytes)"

if ($CreateDesktopShortcut) {
    $DesktopDir = [Environment]::GetFolderPath("Desktop")
    $ShortcutPath = Join-Path $DesktopDir "Target-Lock Demo.lnk"

    $WshShell = New-Object -ComObject WScript.Shell
    $Shortcut = $WshShell.CreateShortcut($ShortcutPath)
    $Shortcut.TargetPath = $ExeInfo.FullName
    $Shortcut.WorkingDirectory = $RepoRoot
    $Shortcut.Description = "Launch Target-Lock Live Demo (YOLO26 + Godot 4 HUD + ESP32)"
    $Shortcut.IconLocation = "$($ExeInfo.FullName),0"
    $Shortcut.Save()

    if (-not (Test-Path $ShortcutPath)) {
        throw "Failed to create Desktop shortcut at: $ShortcutPath"
    }
    Write-Host "[build_launcher] PASS: Desktop shortcut created at $ShortcutPath"
}

#Requires -RunAsAdministrator

# WSL Disk Compacter
# Compacts WSL2 .vhdx files to reclaim unused space

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# 1. Elevation check
$currentPrincipal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Error "This script must be run as Administrator. Right-click PowerShell and select 'Run as administrator'."
    exit 1
}

# 2. Distro discovery
$lxssPath = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Lxss'
if (-not (Test-Path $lxssPath)) {
    Write-Error "No WSL installations found (registry key missing)."
    exit 1
}

$distros = @()
foreach ($subkey in Get-ChildItem $lxssPath) {
    $props = Get-ItemProperty $subkey.PSPath
    $name = $props.DistributionName
    $basePath = $props.BasePath -replace '^\\\\\?\\', ''
    $vhdx = Join-Path $basePath 'ext4.vhdx'
    if ($name -and (Test-Path $vhdx)) {
        $distros += [PSCustomObject]@{ Name = $name; VhdxPath = $vhdx }
    }
}

if ($distros.Count -eq 0) {
    Write-Error "No WSL2 distros with a valid ext4.vhdx found."
    exit 1
}

# 3. Distro selection
$selected = $null
if ($distros.Count -eq 1) {
    $selected = $distros[0]
    Write-Host "Found distro: $($selected.Name)"
} else {
    Write-Host "Multiple WSL distros found:"
    for ($i = 0; $i -lt $distros.Count; $i++) {
        Write-Host "  [$($i + 1)] $($distros[$i].Name)"
    }
    do {
        $input = Read-Host "Select distro (1-$($distros.Count))"
        $choice = $input -as [int]
    } while (-not $choice -or $choice -lt 1 -or $choice -gt $distros.Count)
    $selected = $distros[$choice - 1]
}

$distroName = $selected.Name
$vhdxPath = $selected.VhdxPath

# 3b. Detect compact method upfront (so it can be shown in confirmation)
$useOptimizeVhd = [bool](Get-Command Optimize-VHD -ErrorAction SilentlyContinue)
$compactMethod = if ($useOptimizeVhd) { 'Optimize-VHD (Hyper-V)' } else { 'diskpart' }

# 3c. Confirmation
$vhdxItem = Get-Item $vhdxPath
$currentSizeMB = $vhdxItem.Length / 1MB
$currentSizeGB = $vhdxItem.Length / 1GB
$lastModified = $vhdxItem.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
$sizeDisplay = "{0:N1} MB ({1:N1} GB)" -f $currentSizeMB, $currentSizeGB

Write-Host ""
Write-Host "Distro:         $distroName"
Write-Host "VHDX path:      $vhdxPath"
Write-Host "Current size:   $sizeDisplay"
Write-Host "Last modified:  $lastModified"
Write-Host "Compact method: $compactMethod"
Write-Host ""
$confirm = Read-Host "Proceed with compaction? [Y/N]"
if ($confirm -ne 'Y' -and $confirm -ne 'y') {
    Write-Host "Aborted."
    exit 0
}

Write-Host ""
Write-Host "WARNING: Do not stop or close this terminal window during compaction."
Write-Host "         Interrupting the process may leave the VHDX in an inconsistent state."
Write-Host ""

# 4. fstrim — mark freed blocks inside the distro
Write-Host "Running fstrim inside $distroName..." -ForegroundColor White
Write-Host "> wsl -d $distroName -u root -- fstrim -v /" -ForegroundColor Cyan
try {
    $fstrimOutput = wsl -d $distroName -u root -- fstrim -v / 2>&1
    Write-Host "fstrim: $fstrimOutput"
} catch {
    Write-Warning "fstrim failed (non-fatal): $_"
}

# 5. WSL shutdown — release VHDX lock
Write-Host ""
Write-Host "Shutting down WSL..." -ForegroundColor White
Write-Host "> wsl --shutdown" -ForegroundColor Cyan
wsl --shutdown
Start-Sleep -Seconds 2

# 6. Record size before
$sizeBefore = (Get-Item $vhdxPath).Length
$sizeBeforeMB = [math]::Round($sizeBefore / 1MB, 1)
Write-Host "Size before: $sizeBeforeMB MB"

# 7. Compact
Write-Host ""
if ($useOptimizeVhd) {
    Write-Host "> Optimize-VHD -Path `"$vhdxPath`" -Mode Full" -ForegroundColor Cyan
    Optimize-VHD -Path $vhdxPath -Mode Full
} else {
    Write-Host "> diskpart" -ForegroundColor Cyan
    Write-Host "    select vdisk file=`"$vhdxPath`"" -ForegroundColor Cyan
    Write-Host "    attach vdisk readonly" -ForegroundColor Cyan
    Write-Host "    compact vdisk" -ForegroundColor Cyan
    Write-Host "    detach vdisk" -ForegroundColor Cyan
    $script = @"
select vdisk file="$vhdxPath"
attach vdisk readonly
compact vdisk
detach vdisk
exit
"@
    $script | diskpart
}

# 8. Report
$sizeAfter = (Get-Item $vhdxPath).Length
$sizeAfterMB = [math]::Round($sizeAfter / 1MB, 1)
$savedMB = [math]::Round(($sizeBefore - $sizeAfter) / 1MB, 1)

Write-Host ""
Write-Host "--- Results ---" -ForegroundColor White
Write-Host "Before: $sizeBeforeMB MB"
Write-Host "After:  $sizeAfterMB MB"
Write-Host "Saved:  $savedMB MB" -ForegroundColor Green

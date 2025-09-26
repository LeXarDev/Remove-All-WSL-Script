<#
    remove-all-wsl.ps1
    WARNING: Destructive. Deletes ALL WSL distributions, their files (VHDs), registry entries related to WSL,
    appx packages for common distros, and disables WSL-related Windows features.
    Use only if you understand and accept total data loss from WSL.
#>

function Ensure-RunningAsAdmin {
    $current = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($current)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host "Requesting administrator privileges. Restarting script as Admin..." -ForegroundColor Yellow
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "powershell.exe"
        $psi.Arguments = "-ExecutionPolicy Bypass -NoProfile -File `"$PSCommandPath`""
        $psi.Verb = "runas"
        try { [System.Diagnostics.Process]::Start($psi) | Out-Null } catch {
            Write-Error "Administrator privileges not granted. Exiting."
        }
        exit
    }
}

Ensure-RunningAsAdmin

Write-Host "!!! WARNING: This script will completely remove ALL WSL data (distributions, VHD files, registry entries, Appx packages, and related Windows features)." -ForegroundColor Red
Write-Host "If you need to keep any data, stop now and back it up (e.g., wsl --export <distro> file.tar)." -ForegroundColor Yellow
Write-Host ""

$confirm = Read-Host "To proceed, type exactly: DELETE_ALL_WSL_NOW"
if ($confirm -ne "DELETE_ALL_WSL_NOW") {
    Write-Host "Confirmation string not entered. Aborting." -ForegroundColor Yellow
    exit 0
}

# --- Stop WSL services ---
Write-Host "`nShutting down WSL..." -ForegroundColor Cyan
try { wsl --shutdown } catch { Write-Warning ('Failed to run wsl --shutdown: ' + $_) }
Start-Sleep -Seconds 2

# --- Unregister all WSL distros ---
Write-Host "`nUnregistering all WSL distributions..." -ForegroundColor Cyan
try { $distros = @(& wsl --list --quiet 2>$null) } catch { $distros = @() }
if ($distros -eq $null -or $distros.Count -eq 0) {
    Write-Host "No distributions found." -ForegroundColor Yellow
} else {
    foreach ($d in $distros) {
        if ([string]::IsNullOrWhiteSpace($d)) { continue }
        Write-Host "-> Unregistering: $d" -ForegroundColor Magenta
        try {
            wsl --unregister $d 2>$null
            if ($LASTEXITCODE -eq 0) {
                Write-Host "   Successfully removed $d"
            } else {
                Write-Warning "   Failed to remove $d (exit code $LASTEXITCODE)."
            }
        } catch { Write-Warning ('   Error unregistering ' + $d + ': ' + $_) }
    }
}

# --- Registry cleanup ---
Write-Host "`nCleaning registry Lxss entries..." -ForegroundColor Cyan
$lxssKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss"
try {
    if (Test-Path $lxssKey) {
        $sub = Get-ChildItem -Path $lxssKey -ErrorAction SilentlyContinue
        foreach ($s in $sub) {
            $basePath = (Get-ItemProperty -Path $s.PSPath -Name BasePath -ErrorAction SilentlyContinue).BasePath
            if ($basePath) {
                Write-Host "-> Removing BasePath folder: $basePath" -ForegroundColor Magenta
                try { Remove-Item -LiteralPath $basePath -Recurse -Force -ErrorAction SilentlyContinue } catch {
                    Write-Warning ('   Could not remove ' + $basePath + ': ' + $_)
                }
            }
            try { Remove-Item -Path $s.PSPath -Recurse -Force -ErrorAction SilentlyContinue } catch {}
        }
        try { Remove-Item -Path $lxssKey -Recurse -Force -ErrorAction SilentlyContinue } catch {}
    } else {
        Write-Host "No Lxss key found in registry." -ForegroundColor Yellow
    }
} catch { Write-Warning ('Error cleaning registry: ' + $_) }

# --- Delete VHD files ---
Write-Host "`nSearching and deleting WSL VHD files under %LOCALAPPDATA%\Packages..." -ForegroundColor Cyan
$localPackages = Join-Path $env:LOCALAPPDATA "Packages"
if (Test-Path $localPackages) {
    try {
        $vhdFiles = Get-ChildItem -Path $localPackages -Recurse -Include "ext4.vhdx","rootfs.vhdx","*.vhdx" -ErrorAction SilentlyContinue
        foreach ($f in $vhdFiles) {
            Write-Host "-> Deleting VHD file: $($f.FullName)" -ForegroundColor Magenta
            try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue } catch {
                Write-Warning ('   Could not delete: ' + $f.FullName + ': ' + $_)
            }
        }
    } catch { Write-Warning ('Error searching for VHD files: ' + $_) }
} else {
    Write-Host "Packages folder not found." -ForegroundColor Yellow
}

# --- Legacy lxss folder ---
$lxssFolder = Join-Path $env:LOCALAPPDATA "lxss"
if (Test-Path $lxssFolder) {
    Write-Host "`nRemoving legacy lxss folder: $lxssFolder" -ForegroundColor Magenta
    try { Remove-Item -LiteralPath $lxssFolder -Recurse -Force -ErrorAction SilentlyContinue } catch {
        Write-Warning ('Failed to remove lxss folder: ' + $_)
    }
}

# --- Remove Appx packages ---
Write-Host "`nRemoving common Appx packages (Ubuntu, Debian, etc.)..." -ForegroundColor Cyan
$patterns = @("*Ubuntu*","*Canonical*","*Debian*","*Kali*","*openSUSE*","*Alpine*","*Pengwin*")
foreach ($p in $patterns) {
    try {
        $pkgs = Get-AppxPackage -Name $p -ErrorAction SilentlyContinue
        foreach ($pkg in $pkgs) {
            Write-Host "-> Removing AppxPackage: $($pkg.Name)" -ForegroundColor Magenta
            try { Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction SilentlyContinue } catch {
                Write-Warning ('   Could not remove ' + $pkg.Name + ': ' + $_)
            }
        }
    } catch { Write-Warning ('Get-AppxPackage failed for pattern ' + $p + ': ' + $_) }
}

# --- Remove provisioned packages ---
Write-Host "`nRemoving provisioned Appx packages (if any)..." -ForegroundColor Cyan
try {
    foreach ($p in $patterns) {
        $prov = Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -like $p } -ErrorAction SilentlyContinue
        foreach ($x in $prov) {
            Write-Host "-> Removing provisioned package: $($x.DisplayName)" -ForegroundColor Magenta
            try { Remove-AppxProvisionedPackage -Online -PackageName $x.PackageName -ErrorAction SilentlyContinue } catch {
                Write-Warning ('   Could not remove provisioned package ' + $x.DisplayName + ': ' + $_)
            }
        }
    }
} catch { Write-Warning ('Provisioned package removal failed: ' + $_) }

# --- ProgramData WSL ---
$programDataWSL = "C:\ProgramData\Microsoft\Windows\WSL"
if (Test-Path $programDataWSL) {
    Write-Host "`nRemoving ProgramData WSL folder: $programDataWSL" -ForegroundColor Magenta
    try { Remove-Item -LiteralPath $programDataWSL -Recurse -Force -ErrorAction SilentlyContinue } catch {
        Write-Warning ('Failed to remove ProgramData WSL folder: ' + $_)
    }
}

# --- Disable WSL features ---
Write-Host "`nDisabling Windows features related to WSL..." -ForegroundColor Cyan
$features = @("VirtualMachinePlatform","Microsoft-Windows-Subsystem-Linux","HypervisorPlatform")
foreach ($f in $features) {
    Write-Host "-> Disabling: $f"
    try { dism.exe /online /disable-feature /featurename:$f /norestart | Out-Null } catch {
        Write-Warning ('   Failed to disable ' + $f + ': ' + $_)
    }
}

Write-Host "`nAll removal steps executed. A reboot is recommended." -ForegroundColor Green
$reboot = Read-Host "Do you want to reboot now? (y/N)"
if ($reboot -match '^[Yy]') { Restart-Computer } else { Write-Host "Please reboot manually later." -ForegroundColor Yellow }

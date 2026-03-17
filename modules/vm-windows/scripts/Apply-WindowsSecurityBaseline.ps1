#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Applies Windows OS security baseline (GPC/Account Lockout, Password Policy, Audit Policy, User Rights, Security Options).
.DESCRIPTION
  Implements MANDATORY controls from security baseline: account lockout, password policy,
  audit policy, user rights assignment, and security options. Uses secedit, auditpol, and registry.
.NOTES
  Run once per VM (e.g. via Azure VM Run Command or Custom Script Extension).
  Reboot may be required for some settings; script does not reboot automatically.
#>

$ErrorActionPreference = 'Stop'
$script:LogPath = "$env:SystemRoot\Temp\Apply-WindowsSecurityBaseline.log"

function Write-Log { param([string]$Message) Add-Content -Path $script:LogPath -Value "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $Message" -ErrorAction SilentlyContinue; Write-Host $Message }

try {
    Write-Log "Starting Windows Security Baseline application."

    # -------------------------------------------------------------------------
    # 1. Account Lockout Policy (GPC.01.01, GPC.01.02, GPC.01.03)
    # -------------------------------------------------------------------------
    Write-Log "Applying Account Lockout Policy..."
    $secEditTemplate = "$env:TEMP\secbaseline.cfg"
    secedit /export /cfg $secEditTemplate | Out-Null

    $content = Get-Content $secEditTemplate -Raw
    $content = $content -replace 'LockoutDuration\s*=\s*\d+', 'LockoutDuration = 10'
    $content = $content -replace 'LockoutBadCount\s*=\s*\d+', 'LockoutBadCount = 10'
    $content = $content -replace 'ResetLockoutCount\s*=\s*\d+', 'ResetLockoutCount = 10'
    if ($content -notmatch 'LockoutDuration\s*=') { $content = $content -replace '\[System Access\]', "[System Access]`r`nLockoutDuration = 10" }
    if ($content -notmatch 'LockoutBadCount\s*=') { $content = $content -replace '\[System Access\]', "[System Access]`r`nLockoutBadCount = 10" }
    if ($content -notmatch 'ResetLockoutCount\s*=') { $content = $content -replace '\[System Access\]', "[System Access]`r`nResetLockoutCount = 10" }
    Set-Content -Path $secEditTemplate -Value $content -NoNewline
    secedit /configure /db $env:SystemRoot\security\secedit.sdb /cfg $secEditTemplate /areas SECURITYPOLICY | Out-Null
    Remove-Item $secEditTemplate -Force -ErrorAction SilentlyContinue
    Write-Log "Account Lockout Policy applied (duration 10 min, threshold 10, reset 10 min)."

    # -------------------------------------------------------------------------
    # 2. Password Policy (GPC.02.x)
    # -------------------------------------------------------------------------
    Write-Log "Applying Password Policy..."
    $secEditTemplate = "$env:TEMP\secpwd.cfg"
    secedit /export /cfg $secEditTemplate | Out-Null
    $content = Get-Content $secEditTemplate -Raw
    $content = $content -replace 'PasswordComplexity\s*=\s*\d+', 'PasswordComplexity = 1'
    $content = $content -replace 'MinimumPasswordLength\s*=\s*\d+', 'MinimumPasswordLength = 14'
    $content = $content -replace 'MaximumPasswordAge\s*=\s*\d+', 'MaximumPasswordAge = 90'
    $content = $content -replace 'MinimumPasswordAge\s*=\s*\d+', 'MinimumPasswordAge = 1'
    $content = $content -replace 'PasswordHistorySize\s*=\s*\d+', 'PasswordHistorySize = 24'
    if ($content -notmatch 'PasswordComplexity\s*=') { $content = $content -replace '\[System Access\]', "[System Access]`r`nPasswordComplexity = 1" }
    if ($content -notmatch 'MinimumPasswordLength\s*=') { $content = $content -replace '\[System Access\]', "[System Access]`r`nMinimumPasswordLength = 14" }
    if ($content -notmatch 'MaximumPasswordAge\s*=') { $content = $content -replace '\[System Access\]', "[System Access]`r`nMaximumPasswordAge = 90" }
    if ($content -notmatch 'MinimumPasswordAge\s*=') { $content = $content -replace '\[System Access\]', "[System Access]`r`nMinimumPasswordAge = 1" }
    if ($content -notmatch 'PasswordHistorySize\s*=') { $content = $content -replace '\[System Access\]', "[System Access]`r`nPasswordHistorySize = 24" }
    Set-Content -Path $secEditTemplate -Value $content -NoNewline
    secedit /configure /db $env:SystemRoot\security\secedit.sdb /cfg $secEditTemplate /areas SECURITYPOLICY | Out-Null
    Remove-Item $secEditTemplate -Force -ErrorAction SilentlyContinue
    Write-Log "Password Policy applied (complexity, length 14, max age 90, history 24)."

    # -------------------------------------------------------------------------
    # 3. User Rights Assignment (secedit)
    # Deny access to this computer from the network: Guest, local accounts (typical baseline)
    # -------------------------------------------------------------------------
    Write-Log "Applying User Rights Assignment..."
    $secEditTemplate = "$env:TEMP\secura.cfg"
    secedit /export /cfg $secEditTemplate | Out-Null
    $content = Get-Content $secEditTemplate -Raw
    # Secedit names: SeDenyNetworkLogonRight = "Deny access to this computer from the network"
    $denyNetwork = "SeDenyNetworkLogonRight"
    $targetSids = "*S-1-5-32-546"  # Guests (typical baseline: deny Guest network logon)
    if ($content -match "($denyNetwork\s*=\s*)(.*)") {
        $content = $content -replace "($denyNetwork\s*=\s*).*", "`$1$targetSids"
    } else {
        $content = $content -replace '\[Privilege Rights\]', "[Privilege Rights]`r`n$denyNetwork = $targetSids"
    }
    Set-Content -Path $secEditTemplate -Value $content -NoNewline
    secedit /configure /db $env:SystemRoot\security\secedit.sdb /cfg $secEditTemplate /areas USER_RIGHTS | Out-Null
    Remove-Item $secEditTemplate -Force -ErrorAction SilentlyContinue
    Write-Log "User Rights (Deny network logon for Guests) applied."

    # -------------------------------------------------------------------------
    # 4. Audit Policy (AuditPol) - category-based for compatibility
    # -------------------------------------------------------------------------
    Write-Log "Applying Audit Policy..."
    $auditCategories = @(
        "Logon/Logoff",
        "Account Logon",
        "Account Management",
        "Object Access",
        "Policy Change",
        "Privilege Use",
        "System"
    )
    foreach ($cat in $auditCategories) {
        auditpol /set /category:"$cat" /success:enable /failure:enable 2>$null
    }
    Write-Log "Audit Policy (logon/logoff, account logon, account management, object access, policy change, privilege use, system) applied."

    # -------------------------------------------------------------------------
    # 5. Security Options (Registry)
    # -------------------------------------------------------------------------
    Write-Log "Applying Security Options (registry)..."
    $basePath = "HKLM:\SYSTEM\CurrentControlSet\Control\Lsa"
    if (-not (Test-Path $basePath)) { New-Item -Path $basePath -Force | Out-Null }
    # NTLM: restrict NTLM (e.g. require NTLMv2, refuse LM)
    Set-ItemProperty -Path $basePath -Name "LmCompatibilityLevel" -Value 5 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $basePath -Name "NoLMHash" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    # Restrict anonymous access
    Set-ItemProperty -Path $basePath -Name "RestrictAnonymous" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $basePath -Name "RestrictAnonymousSam" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue

    # Microsoft network server: Digitally sign communications (always)
    $lanManServer = "HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters"
    if (-not (Test-Path $lanManServer)) { New-Item -Path $lanManServer -Force | Out-Null }
    Set-ItemProperty -Path $lanManServer -Name "RequireSecuritySignature" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue

    # Microsoft network client: Digitally sign communications (always)
    $lanManWorkstation = "HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters"
    if (-not (Test-Path $lanManWorkstation)) { New-Item -Path $lanManWorkstation -Force | Out-Null }
    Set-ItemProperty -Path $lanManWorkstation -Name "RequireSecuritySignature" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue

    Write-Log "Security Options (NTLM, anonymous restrict, SMB signing) applied."

    # -------------------------------------------------------------------------
    # 6. Optional: Disable high-risk services (SVC.01.xx - as per baseline)
    # Only disable if explicitly safe for your workload (e.g. Telnet, TFTP).
    # -------------------------------------------------------------------------
    $servicesToDisable = @("Telnet", "TlntSvr")  # Telnet client/server if present
    foreach ($svc in $servicesToDisable) {
        $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
        if ($s) {
            Set-Service -Name $svc -StartupType Disabled -ErrorAction SilentlyContinue
            if ($s.Status -eq 'Running') { Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue }
            Write-Log "Service $svc set to Disabled."
        }
    }

    Write-Log "Windows Security Baseline application completed successfully."
    exit 0
} catch {
    Write-Log "ERROR: $_"
    exit 1
}

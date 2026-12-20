<#
.SYNOPSIS
    Vasl Wizard - Interactive Windows PowerShell CLI Installer & Updater for Cloudflare Workers & Pages.

.DESCRIPTION
    Downloads official Vasl Panel release artifacts from GitHub Releases, verifies SHA-256
    checksums (SHA256SUMS.txt), provisions/preserves PANEL_KV with nodejs_compat
    (compatibility_date = "2025-01-15"), deploys via Wrangler, cleans up all temporary files,
    and displays your direct live panel URL.

    Compatible with Windows PowerShell 5.1 and PowerShell 7+.

.PARAMETER Version
    Release tag to deploy ("latest" or a specific tag such as "v1.0.0"). Defaults to "latest".

.PARAMETER NoAnimation
    Skip the startup ANSI banner animation.

.PARAMETER Help
    Display usage information and exit immediately.
#>

[CmdletBinding()]
param(
    [string]$Version = "latest",
    [switch]$NoAnimation,
    [switch]$Help
)

$GITHUB_REPO = "https://github.com/MadCoder42/VaslPanel"

$ErrorActionPreference = "Stop"

# Ensure TLS 1.2+ is enabled in Windows PowerShell 5.1
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
    # Ignore on runtimes where ServicePointManager is restricted
}

try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
} catch {
    # Ignore if console handle is unavailable
}

# ==============================================================================
# Global State & ANSI Terminal Setup (PS 5.1 + PS 7+ safe via [char]27)
# ==============================================================================
$script:ESC = [char]27
$script:AnsiEnabled = $false
$script:IsInteractive = $false
$script:WranglerMode = ""      # "global" or "npx"
$script:CurrentAccountId = ""
$script:CurrentAccountName = ""
$script:CurrentAuthType = ""   # "OAuth" or "API Token"
$script:CurrentEmail = ""
$script:AvailableAccounts = @()
$script:CompatDate = "2025-01-15"

function Initialize-Terminal {
    $redirected = $false
    try {
        $redirected = [Console]::IsOutputRedirected
    } catch {
        $redirected = $true
    }

    $script:IsInteractive = (-not $redirected)

    if ($redirected -or (-not [string]::IsNullOrEmpty($env:NO_COLOR)) -or ($env:TERM -eq "dumb")) {
        $script:AnsiEnabled = $false
        return
    }

    # Enable ENABLE_VIRTUAL_TERMINAL_PROCESSING (0x0004) on Windows console safely
    $vtReady = $false
    if ((-not [string]::IsNullOrEmpty($env:WT_SESSION)) -or
        (-not [string]::IsNullOrEmpty($env:ANSICON)) -or
        ($env:TERM_PROGRAM -eq "vscode") -or
        ($PSVersionTable.PSVersion.Major -ge 7)) {
        $vtReady = $true
    }

    if (-not $vtReady) {
        try {
            if (-not ("VaslWizardVtHelper" -as [type])) {
                $vtCode = @"
using System;
using System.Runtime.InteropServices;

public static class VaslWizardVtHelper {
    private const int STD_OUTPUT_HANDLE = -11;
    private const uint ENABLE_VIRTUAL_TERMINAL_PROCESSING = 0x0004;

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GetStdHandle(int nStdHandle);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);

    public static bool EnableVT() {
        IntPtr handle = GetStdHandle(STD_OUTPUT_HANDLE);
        if (handle == IntPtr.Zero) {
            return false;
        }
        if (handle == new IntPtr(-1)) {
            return false;
        }
        uint mode;
        if (!GetConsoleMode(handle, out mode)) {
            return false;
        }
        if ((mode & ENABLE_VIRTUAL_TERMINAL_PROCESSING) != 0) {
            return true;
        }
        return SetConsoleMode(handle, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING);
    }
}
"@
                Add-Type -TypeDefinition $vtCode -ErrorAction Stop | Out-Null
            }
            $vtReady = [VaslWizardVtHelper]::EnableVT()
        } catch {
            $vtReady = $false
        }
    }

    $script:AnsiEnabled = $vtReady
}

function Get-Ansi {
    param([string]$Code)
    if ($script:AnsiEnabled) {
        return ($script:ESC + "[" + $Code + "m")
    }
    return ""
}

function Get-Ansi256 {
    param([int]$Color)
    if ($script:AnsiEnabled) {
        return ($script:ESC + "[38;5;" + $Color + "m")
    }
    return ""
}

function Strip-Ansi {
    param([string]$Text)
    if ($null -eq $Text) { return "" }
    $pattern = ([string]$script:ESC) + '\[[0-9;?]*[a-zA-Z]'
    return ($Text -replace $pattern, "")
}

Initialize-Terminal

$script:C_RESET   = Get-Ansi "0"
$script:C_BOLD    = Get-Ansi "1"
$script:C_DIM     = Get-Ansi "2"
$script:C_CYAN    = Get-Ansi "96"
$script:C_BLUE    = Get-Ansi "94"
$script:C_MAGENTA = Get-Ansi "95"
$script:C_GREEN   = Get-Ansi "92"
$script:C_YELLOW  = Get-Ansi "93"
$script:C_RED     = Get-Ansi "91"
$script:C_WHITE   = Get-Ansi "97"
$script:C_GRAY    = Get-Ansi "90"

# ==============================================================================
# Help & Usage Output
# ==============================================================================
function Show-Usage {
    $b = $script:C_BOLD
    $c = $script:C_CYAN
    $g = $script:C_GREEN
    $y = $script:C_YELLOW
    $d = $script:C_DIM
    $r = $script:C_RESET

    Write-Host ""
    Write-Host "${b}${c}Vasl Wizard${r} ${d}- Cloudflare Workers & Pages Interactive Installer / Updater${r}"
    Write-Host ""
    Write-Host "${b}USAGE:${r}"
    Write-Host "  powershell -ExecutionPolicy Bypass -File .\install.ps1 [OPTIONS]"
    Write-Host ""
    Write-Host "${b}OPTIONS:${r}"
    Write-Host "  ${g}-Version <tag>${r}           Release tag to deploy (default: ${y}latest${r}; e.g. v1.0.0)."
    Write-Host "  ${g}-NoAnimation${r}             Skip the startup ANSI color-wave banner animation."
    Write-Host "  ${g}-Help${r}                    Show this help message and exit."
    Write-Host ""
    Write-Host "${b}EXAMPLES:${r}"
    Write-Host "  .\install.ps1"
    Write-Host "  .\install.ps1 -Version `"v1.0.0`""
    Write-Host "  .\install.ps1 -NoAnimation"
    Write-Host ""
    Write-Host "${b}ENVIRONMENT:${r}"
    Write-Host "  Optional env vars: CLOUDFLARE_API_TOKEN, CLOUDFLARE_ACCOUNT_ID, GITHUB_TOKEN."
    Write-Host ""
}

if ($Help) {
    Show-Usage
    exit 0
}

# ==============================================================================
# UI Helpers & Animated ASCII Banner
# ==============================================================================
$script:BannerLines = @(
    ' __     __        _   __        ___                  _ '
    ' \ \   / /_ _ ___| |  \ \      / (_)______ _ _ __ __| |'
    '  \ \ / / _` / __| |   \ \ /\ / /| |_  / _` | ''__/ _` |'
    '   \ V / (_| \__ \ |    \ V  V / | |/ / (_| | | | (_| |'
    '    \_/ \__,_|___/_|     \_/\_/  |_/___\__,_|_|  \__,_|'
)

$script:WavePalette = @(39, 45, 51, 87, 123, 159, 147, 141, 135, 177, 213, 177, 141, 75)

function Write-Info {
    param([string]$Message)
    Write-Host ("  " + $script:C_CYAN + "[i]" + $script:C_RESET + " " + $Message)
}

function Write-Ok {
    param([string]$Message)
    Write-Host ("  " + $script:C_GREEN + "[+]" + $script:C_RESET + " " + $Message)
}

function Write-Warn {
    param([string]$Message)
    Write-Host ("  " + $script:C_YELLOW + "[!]" + $script:C_RESET + " " + $Message)
}

function Write-Err {
    param([string]$Message)
    Write-Host ("  " + $script:C_RED + "[x]" + $script:C_RESET + " " + $Message)
}

function Write-Step {
    param([string]$Message)
    Write-Host ""
    Write-Host ("  " + $script:C_BOLD + $script:C_MAGENTA + ">>> " + $script:C_WHITE + $Message + $script:C_RESET)
}

function Write-Divider {
    Write-Host ("  " + $script:C_GRAY + ("-" * 66) + $script:C_RESET)
}

function Format-BannerFrame {
    param([int]$Phase)
    $paletteLen = $script:WavePalette.Count
    $sb = New-Object System.Text.StringBuilder
    $lineIdx = 0
    foreach ($line in $script:BannerLines) {
        [void]$sb.Append("  ")
        if ($script:AnsiEnabled) {
            # Color in 4-character segments for smooth, fast color wave
            $segSize = 4
            $len = $line.Length
            for ($col = 0; $col -lt $len; $col += $segSize) {
                $take = [Math]::Min($segSize, $len - $col)
                $chunk = $line.Substring($col, $take)
                $colorIdx = ([int][Math]::Floor($col / $segSize) + $lineIdx + $Phase) % $paletteLen
                if ($colorIdx -lt 0) { $colorIdx += $paletteLen }
                $code = $script:WavePalette[$colorIdx]
                [void]$sb.Append((Get-Ansi256 $code))
                [void]$sb.Append($script:C_BOLD)
                [void]$sb.Append($chunk)
            }
            [void]$sb.Append($script:C_RESET)
        } else {
            [void]$sb.Append($line)
        }
        [void]$sb.AppendLine()
        $lineIdx++
    }
    return $sb.ToString()
}

function Show-AnimatedBanner {
    if ((-not $script:IsInteractive) -or (-not $script:AnsiEnabled) -or $NoAnimation) {
        Show-StaticBanner -IncludeStatus:$false
        return
    }

    $frames = 14
    $delayMs = 65   # ~0.91s smooth wave
    $lineCount = $script:BannerLines.Count

    Write-Host ""
    try {
        [Console]::Write($script:ESC + "[?25l")
        for ($f = 0; $f -lt $frames; $f++) {
            if ($f -gt 0) {
                [Console]::Write($script:ESC + "[" + $lineCount + "A")
            }
            $frameText = Format-BannerFrame -Phase $f
            [Console]::Write($frameText)
            Start-Sleep -Milliseconds $delayMs
        }
    } catch {
        # Degrade gracefully if console write fails
        Show-StaticBanner -IncludeStatus:$false
        return
    } finally {
        try { [Console]::Write($script:ESC + "[?25h") } catch {}
    }

    Write-Host ("  " + $script:C_DIM + "Cloudflare Workers & Pages Installer / Updater  |  PowerShell Edition" + $script:C_RESET)
    Write-Divider
}

function Get-AccountStatusPill {
    if ([string]::IsNullOrEmpty($script:CurrentAccountId)) {
        return ($script:C_YELLOW + "[ Cloudflare: Not Connected ]" + $script:C_RESET)
    }

    $shortId = $script:CurrentAccountId
    if ($shortId.Length -ge 12) {
        $shortId = $shortId.Substring(0, 6) + "..." + $shortId.Substring($shortId.Length - 4)
    }
    $namePart = if (-not [string]::IsNullOrEmpty($script:CurrentAccountName)) { $script:CurrentAccountName } else { "Account" }
    $authPart = if (-not [string]::IsNullOrEmpty($script:CurrentAuthType)) { " | " + $script:CurrentAuthType } else { "" }

    return ($script:C_GREEN + "[ Cloudflare: " + $script:C_BOLD + $namePart + $script:C_RESET + $script:C_GREEN + " (" + $shortId + ")" + $authPart + " ]" + $script:C_RESET)
}

function Show-StaticBanner {
    param([switch]$IncludeStatus = $true)

    Write-Host ""
    if ($script:AnsiEnabled) {
        $staticColors = @(51, 45, 39, 75, 141)
        for ($i = 0; $i -lt $script:BannerLines.Count; $i++) {
            $col = Get-Ansi256 $staticColors[$i]
            Write-Host ("  " + $script:C_BOLD + $col + $script:BannerLines[$i] + $script:C_RESET)
        }
    } else {
        foreach ($line in $script:BannerLines) {
            Write-Host ("  " + $line)
        }
    }

    Write-Host ("  " + $script:C_DIM + "Cloudflare Workers & Pages Installer / Updater  |  PowerShell Edition" + $script:C_RESET)
    if ($IncludeStatus) {
        Write-Host ("  " + (Get-AccountStatusPill))
    }
    Write-Divider
}

function Pause-ReturnToMenu {
    Write-Host ""
    try {
        [void](Read-Host "  Press Enter to return to the main menu")
    } catch {
        # Non-interactive stream ended
    }
}

# ==============================================================================
# Prerequisites & Wrangler Discovery
# ==============================================================================
function Initialize-Prerequisites {
    Write-Step "Checking prerequisites..."

    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
    if ($null -eq $nodeCmd) {
        Write-Err "Node.js was not found in PATH."
        Write-Host ""
        Write-Host ("  " + $script:C_YELLOW + "Node.js 18+ is required to run Cloudflare Wrangler." + $script:C_RESET)
        Write-Host "  Install Node.js using one of the options below, then reopen PowerShell:"
        Write-Host ("    1) Winget:   " + $script:C_CYAN + "winget install OpenJS.NodeJS.LTS" + $script:C_RESET)
        Write-Host ("    2) Download: " + $script:C_CYAN + "https://nodejs.org/" + $script:C_RESET)
        Write-Host ""
        exit 1
    }

    $nodeVer = ""
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $nodeVer = (& node -v 2>&1 | Out-String).Trim()
    } finally {
        $ErrorActionPreference = $prevEap
    }
    Write-Ok ("Node.js detected: " + $script:C_WHITE + $nodeVer + $script:C_RESET)

    $wranglerCmd = Get-Command wrangler -ErrorAction SilentlyContinue
    if ($null -ne $wranglerCmd) {
        $script:WranglerMode = "global"
        Write-Ok ("Wrangler detected: " + $script:C_WHITE + "global wrangler" + $script:C_RESET)
        return
    }

    $npxCmd = Get-Command npx -ErrorAction SilentlyContinue
    if ($null -ne $npxCmd) {
        $script:WranglerMode = "npx"
        Write-Info ("Global wrangler not found; will use " + $script:C_WHITE + "npx --yes wrangler" + $script:C_RESET)
        return
    }

    Write-Err "Neither 'wrangler' nor 'npx' was found in PATH."
    Write-Host ("  Install Wrangler globally: " + $script:C_CYAN + "npm install -g wrangler" + $script:C_RESET)
    exit 1
}

function Invoke-WranglerCapture {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $exe = if ($script:WranglerMode -eq "global") { "wrangler" } else { "npx" }
    $fullArgs = New-Object System.Collections.Generic.List[string]
    if ($script:WranglerMode -eq "npx") {
        $fullArgs.Add("--yes")
        $fullArgs.Add("wrangler")
    }
    foreach ($arg in $Arguments) {
        $fullArgs.Add($arg)
    }

    $lines = New-Object System.Collections.Generic.List[string]
    $prevEap = $ErrorActionPreference
    $exitCode = 1
    try {
        $ErrorActionPreference = "Continue"
        $global:LASTEXITCODE = 0
        $raw = & $exe @($fullArgs.ToArray()) 2>&1
        $exitCode = $LASTEXITCODE
        foreach ($item in $raw) {
            if ($null -ne $item) {
                $lines.Add($item.ToString())
            }
        }
    } catch {
        $lines.Add($_.Exception.Message)
        if ($exitCode -eq 0) { $exitCode = 1 }
    } finally {
        $ErrorActionPreference = $prevEap
    }

    return [PSCustomObject]@{
        ExitCode = $exitCode
        Lines    = @($lines.ToArray())
        RawText  = ($lines.ToArray() -join "`n")
    }
}

function Invoke-WranglerStream {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $exe = if ($script:WranglerMode -eq "global") { "wrangler" } else { "npx" }
    $fullArgs = New-Object System.Collections.Generic.List[string]
    if ($script:WranglerMode -eq "npx") {
        $fullArgs.Add("--yes")
        $fullArgs.Add("wrangler")
    }
    foreach ($arg in $Arguments) {
        $fullArgs.Add($arg)
    }

    $lines = New-Object System.Collections.Generic.List[string]
    $prevEap = $ErrorActionPreference
    $exitCode = 1
    try {
        $ErrorActionPreference = "Continue"
        $global:LASTEXITCODE = 0
        & $exe @($fullArgs.ToArray()) 2>&1 | ForEach-Object {
            if ($null -ne $_) {
                $s = $_.ToString()
                $lines.Add($s)
                Write-Host ("    " + $s)
            }
        }
        $exitCode = $LASTEXITCODE
    } catch {
        $errLine = $_.Exception.Message
        $lines.Add($errLine)
        Write-Host ("    " + $errLine)
        if ($exitCode -eq 0) { $exitCode = 1 }
    } finally {
        $ErrorActionPreference = $prevEap
    }

    return [PSCustomObject]@{
        ExitCode = $exitCode
        Lines    = @($lines.ToArray())
        RawText  = ($lines.ToArray() -join "`n")
    }
}

function Format-ProcessArgument {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) {
        return '""'
    }
    if ($Value -match '[\s"&|<>^()]') {
        return '"' + ($Value -replace '"', '\"') + '"'
    }
    return $Value
}

function Invoke-WranglerInteractive {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $cmdName = if ($script:WranglerMode -eq "global") { "wrangler" } else { "npx" }
    $cmdInfo = Get-Command "$cmdName.cmd" -ErrorAction SilentlyContinue
    if (-not $cmdInfo) {
        $cmdInfo = Get-Command "$cmdName.exe" -ErrorAction SilentlyContinue
    }
    if (-not $cmdInfo) {
        $cmdInfo = Get-Command $cmdName -ErrorAction SilentlyContinue
    }
    $filePath = if ($cmdInfo) { $cmdInfo.Source } else { $cmdName }

    $argList = New-Object System.Collections.Generic.List[string]
    if ($script:WranglerMode -eq "npx") {
        $argList.Add("--yes")
        $argList.Add("wrangler")
    }
    foreach ($arg in $Arguments) {
        $argList.Add((Format-ProcessArgument $arg))
    }

    $workDir = (Get-Location).Path
    $argString = ($argList.ToArray() -join " ")

    # Use Start-Process -NoNewWindow -Wait -PassThru so Wrangler inherits the real interactive
    # Win32 console TTY (process.stdin.isTTY & process.stdout.isTTY = true) without pipeline pollution.
    if ($filePath -match "\.ps1$") {
        $psExe = if (Get-Command "pwsh.exe" -ErrorAction SilentlyContinue) { "pwsh.exe" } else { "powershell.exe" }
        $psArgs = "-NoProfile -ExecutionPolicy Bypass -File " + (Format-ProcessArgument $filePath) + " " + $argString
        $proc = Start-Process -FilePath $psExe -ArgumentList $psArgs -WorkingDirectory $workDir -NoNewWindow -Wait -PassThru
    } else {
        $proc = Start-Process -FilePath $filePath -ArgumentList $argString -WorkingDirectory $workDir -NoNewWindow -Wait -PassThru
    }

    if ($null -eq $proc) {
        return 1
    }
    return [int]$proc.ExitCode
}

# ==============================================================================
# Cloudflare Authentication & Account Selection
# ==============================================================================
function Parse-WranglerWhoami {
    param([object]$Result)

    $cleanLines = New-Object System.Collections.Generic.List[string]
    foreach ($line in $Result.Lines) {
        $cleanLines.Add((Strip-Ansi $line))
    }
    $cleanText = ($cleanLines.ToArray() -join "`n")

    $isAuth = $false
    if ($Result.ExitCode -eq 0 -and
        ($cleanText -match "You are logged in") -and
        ($cleanText -notmatch "You are not authenticated")) {
        $isAuth = $true
    }

    $authType = ""
    if ($cleanText -match "OAuth Token") {
        $authType = "OAuth"
    } elseif ($cleanText -match "API Token") {
        $authType = "API Token"
    } elseif (-not [string]::IsNullOrEmpty($env:CLOUDFLARE_API_TOKEN)) {
        $authType = "API Token"
    } elseif ($isAuth) {
        $authType = "Wrangler"
    }

    $email = ""
    if ($cleanText -match "email\s+([^\s,]+@[^\s,]+)") {
        $email = $Matches[1].TrimEnd(".")
    }

    $accounts = New-Object System.Collections.Generic.List[object]
    $seenIds = @{}
    $boxBar = [char]0x2502

    foreach ($line in $cleanLines) {
        # Match Unicode box table or ASCII pipe table: │ Name │ 32-hex │
        $escapedBar = [regex]::Escape([string]$boxBar)
        $rowPattern = "[\|$escapedBar]\s*([^\|$escapedBar]+?)\s*[\|$escapedBar]\s*([a-fA-F0-9]{32})\s*[\|$escapedBar]"
        if ($line -match $rowPattern) {
            $accName = $Matches[1].Trim()
            $accId = $Matches[2].Trim().ToLowerInvariant()
            if ($accName -ne "Account Name" -and (-not $seenIds.ContainsKey($accId))) {
                $seenIds[$accId] = $true
                $accounts.Add([PSCustomObject]@{
                    Name = $accName
                    Id   = $accId
                })
            }
        }
    }

    # Fallback: scan for any 32-hex Account ID if table borders differed
    if ($accounts.Count -eq 0 -and $isAuth) {
        foreach ($line in $cleanLines) {
            if ($line -match "([a-fA-F0-9]{32})") {
                $accId = $Matches[1].ToLowerInvariant()
                if (-not $seenIds.ContainsKey($accId)) {
                    $seenIds[$accId] = $true
                    $accounts.Add([PSCustomObject]@{
                        Name = "Cloudflare Account"
                        Id   = $accId
                    })
                }
            }
        }
    }

    return [PSCustomObject]@{
        Authenticated = $isAuth
        AuthType      = $authType
        Email         = $email
        Accounts      = @($accounts.ToArray())
        CleanText     = $cleanText
    }
}

function Select-CloudflareAccount {
    param(
        [object[]]$Accounts,
        [switch]$ForcePrompt
    )

    $script:AvailableAccounts = @($Accounts)

    if ($Accounts.Count -eq 0) {
        if (-not [string]::IsNullOrEmpty($env:CLOUDFLARE_ACCOUNT_ID)) {
            $script:CurrentAccountId = $env:CLOUDFLARE_ACCOUNT_ID.Trim().ToLowerInvariant()
            $script:CurrentAccountName = "Configured Account"
            return $true
        }
        Write-Warn "Authenticated, but no Account ID was returned by wrangler whoami."
        while ($true) {
            $manualId = (Read-Host "  Enter your Cloudflare Account ID (32-char hex, or 'q' to cancel)").Trim()
            if ($manualId -eq "q" -or $manualId -eq "Q") { return $false }
            if ($manualId -match "^[a-fA-F0-9]{32}$") {
                $script:CurrentAccountId = $manualId.ToLowerInvariant()
                $script:CurrentAccountName = "Cloudflare Account"
                $env:CLOUDFLARE_ACCOUNT_ID = $script:CurrentAccountId
                return $true
            }
            Write-Err "Invalid Account ID format. Expected 32 hexadecimal characters."
        }
    }

    if ($Accounts.Count -eq 1 -and (-not $ForcePrompt)) {
        $chosen = $Accounts[0]
        $script:CurrentAccountId = $chosen.Id
        $script:CurrentAccountName = $chosen.Name
        $env:CLOUDFLARE_ACCOUNT_ID = $chosen.Id
        Write-Ok ("Active account: " + $script:C_WHITE + $chosen.Name + $script:C_RESET + " (" + $chosen.Id + ")")
        return $true
    }

    # Check if CLOUDFLARE_ACCOUNT_ID already matches one account (when not forcing prompt)
    if ((-not $ForcePrompt) -and (-not [string]::IsNullOrEmpty($env:CLOUDFLARE_ACCOUNT_ID))) {
        $envId = $env:CLOUDFLARE_ACCOUNT_ID.Trim().ToLowerInvariant()
        foreach ($acc in $Accounts) {
            if ($acc.Id -eq $envId) {
                $script:CurrentAccountId = $acc.Id
                $script:CurrentAccountName = $acc.Name
                Write-Ok ("Using CLOUDFLARE_ACCOUNT_ID: " + $script:C_WHITE + $acc.Name + $script:C_RESET + " (" + $acc.Id + ")")
                return $true
            }
        }
    }

    Write-Host ""
    Write-Info "Multiple Cloudflare accounts detected. Choose one:"
    for ($i = 0; $i -lt $Accounts.Count; $i++) {
        $num = $i + 1
        Write-Host ("    [" + $script:C_CYAN + $num + $script:C_RESET + "] " + $script:C_WHITE + $Accounts[$i].Name + $script:C_RESET + "  " + $script:C_DIM + "(" + $Accounts[$i].Id + ")" + $script:C_RESET)
    }

    while ($true) {
        $choice = (Read-Host "  Select account [1-$($Accounts.Count)]").Trim()
        $parsed = 0
        if ([int]::TryParse($choice, [ref]$parsed) -and $parsed -ge 1 -and $parsed -le $Accounts.Count) {
            $chosen = $Accounts[$parsed - 1]
            $script:CurrentAccountId = $chosen.Id
            $script:CurrentAccountName = $chosen.Name
            $env:CLOUDFLARE_ACCOUNT_ID = $chosen.Id
            Write-Ok ("Selected account: " + $script:C_WHITE + $chosen.Name + $script:C_RESET + " (" + $chosen.Id + ")")
            return $true
        }
        Write-Err "Invalid selection. Enter a number between 1 and $($Accounts.Count)."
    }
}

function Read-SecretInput {
    param([string]$PromptText)
    try {
        $sec = Read-Host -Prompt $PromptText -AsSecureString
        if ($null -eq $sec -or $sec.Length -eq 0) { return "" }
        $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        try {
            return [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
        } finally {
            [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
        }
    } catch {
        return (Read-Host -Prompt $PromptText)
    }
}

function Start-CloudflareLoginFlow {
    param([switch]$AllowCancel)

    while ($true) {
        Write-Host ""
        Write-Host ("  " + $script:C_BOLD + "Cloudflare Authentication:" + $script:C_RESET)
        Write-Host ("    [" + $script:C_CYAN + "1" + $script:C_RESET + "] Browser OAuth Login (" + $script:C_WHITE + "wrangler login" + $script:C_RESET + ")")
        Write-Host ("    [" + $script:C_CYAN + "2" + $script:C_RESET + "] API Token Login (" + $script:C_WHITE + "CLOUDFLARE_API_TOKEN" + $script:C_RESET + " + optional Account ID)")
        if ($AllowCancel) {
            Write-Host ("    [" + $script:C_GRAY + "3" + $script:C_RESET + "] Back to Main Menu")
        } else {
            Write-Host ("    [" + $script:C_GRAY + "3" + $script:C_RESET + "] Exit")
        }
        Write-Host ""

        $choice = (Read-Host "  Choose authentication method [1-3]").Trim()

        if ($choice -eq "1") {
            # Clear API token override so Wrangler uses OAuth login
            $env:CLOUDFLARE_API_TOKEN = $null
            $env:CLOUDFLARE_ACCOUNT_ID = $null
            Write-Info "Launching Cloudflare browser OAuth login..."
            $rc = Invoke-WranglerInteractive -Arguments @("login")
            if ($rc -ne 0) {
                Write-Err "wrangler login exited with code $rc."
                continue
            }

            Write-Info "Verifying login via wrangler whoami..."
            $who = Parse-WranglerWhoami (Invoke-WranglerCapture -Arguments @("whoami"))
            if ($who.Authenticated) {
                $script:CurrentAuthType = $who.AuthType
                $script:CurrentEmail = $who.Email
                if (-not [string]::IsNullOrEmpty($who.Email)) {
                    Write-Ok ("Logged in as " + $script:C_WHITE + $who.Email + $script:C_RESET)
                }
                if (Select-CloudflareAccount -Accounts $who.Accounts) {
                    return $true
                }
            } else {
                Write-Err "Could not verify Cloudflare session after login. Please try again."
            }
        } elseif ($choice -eq "2") {
            Write-Host ""
            Write-Info "Required API Token permissions: Workers Scripts (Edit), Workers KV Storage (Edit), Cloudflare Pages (Edit), Account Settings (Read)."
            $token = (Read-SecretInput -PromptText "  Enter CLOUDFLARE_API_TOKEN").Trim()
            if ([string]::IsNullOrEmpty($token)) {
                Write-Err "API token cannot be empty."
                continue
            }

            $optAccountId = (Read-Host "  Optional Cloudflare Account ID (32-char hex, Enter to auto-detect)").Trim()
            if (-not [string]::IsNullOrEmpty($optAccountId)) {
                if ($optAccountId -notmatch "^[a-fA-F0-9]{32}$") {
                    Write-Err "Invalid Account ID format. Expected 32 hexadecimal characters."
                    continue
                }
            }

            $prevToken = $env:CLOUDFLARE_API_TOKEN
            $prevAccId = $env:CLOUDFLARE_ACCOUNT_ID
            $env:CLOUDFLARE_API_TOKEN = $token
            if (-not [string]::IsNullOrEmpty($optAccountId)) {
                $env:CLOUDFLARE_ACCOUNT_ID = $optAccountId.ToLowerInvariant()
            } else {
                $env:CLOUDFLARE_ACCOUNT_ID = $null
            }

            Write-Info "Verifying API token via wrangler whoami..."
            $who = Parse-WranglerWhoami (Invoke-WranglerCapture -Arguments @("whoami"))
            if ($who.Authenticated) {
                $script:CurrentAuthType = "API Token"
                $script:CurrentEmail = $who.Email
                Write-Ok "Cloudflare API Token verified."
                if (Select-CloudflareAccount -Accounts $who.Accounts) {
                    return $true
                }
            } else {
                Write-Err "API Token verification failed."
                if (-not [string]::IsNullOrEmpty($who.CleanText)) {
                    $firstErr = ($who.CleanText -split "`n" | Where-Object { $_.Trim() -ne "" } | Select-Object -Last 3) -join " | "
                    Write-Warn $firstErr
                }
                $env:CLOUDFLARE_API_TOKEN = $prevToken
                $env:CLOUDFLARE_ACCOUNT_ID = $prevAccId
            }
        } elseif ($choice -eq "3") {
            if ($AllowCancel) {
                return $false
            }
            Write-Info "Goodbye."
            exit 0
        } else {
            Write-Err "Please enter 1, 2, or 3."
        }
    }
}

function Initialize-CloudflareAuth {
    Write-Step "Checking existing Cloudflare login (wrangler whoami)..."
    $res = Invoke-WranglerCapture -Arguments @("whoami")
    $who = Parse-WranglerWhoami $res

    if ($who.Authenticated) {
        $script:CurrentAuthType = $who.AuthType
        $script:CurrentEmail = $who.Email
        $detail = if (-not [string]::IsNullOrEmpty($who.Email)) { " (" + $who.Email + ")" } else { "" }
        Write-Ok ("Reusing existing Cloudflare session: " + $script:C_WHITE + $who.AuthType + $detail + $script:C_RESET)
        if (Select-CloudflareAccount -Accounts $who.Accounts) {
            return $true
        }
    } else {
        Write-Warn "No active Cloudflare Wrangler session detected."
    }

    return (Start-CloudflareLoginFlow)
}

function Invoke-SwitchAccountMenu {
    Write-Step "Switch/Re-login "
    Write-Host ("    [" + $script:C_CYAN + "1" + $script:C_RESET + "] Select a different Account ID from current login")
    Write-Host ("    [" + $script:C_CYAN + "2" + $script:C_RESET + "] Re-login with Browser OAuth (wrangler logout + login)")
    Write-Host ("    [" + $script:C_CYAN + "3" + $script:C_RESET + "] Login with Cloudflare API Token")
    Write-Host ("    [" + $script:C_GRAY + "4" + $script:C_RESET + "] Back to Main Menu")
    Write-Host ""

    $choice = (Read-Host "  Choose option [1-4]").Trim()
    switch ($choice) {
        "1" {
            $who = Parse-WranglerWhoami (Invoke-WranglerCapture -Arguments @("whoami"))
            if ($who.Authenticated -and $who.Accounts.Count -gt 0) {
                $script:CurrentAuthType = $who.AuthType
                $script:CurrentEmail = $who.Email
                [void](Select-CloudflareAccount -Accounts $who.Accounts -ForcePrompt)
            } else {
                Write-Warn "No accounts found in current session. Please log in again."
                [void](Start-CloudflareLoginFlow -AllowCancel)
            }
        }
        "2" {
            $env:CLOUDFLARE_API_TOKEN = $null
            $env:CLOUDFLARE_ACCOUNT_ID = $null
            Write-Info "Logging out of previous Wrangler OAuth session..."
            [void](Invoke-WranglerCapture -Arguments @("logout"))
            Write-Info "Opening browser OAuth login..."
            $rc = Invoke-WranglerInteractive -Arguments @("login")
            if ($rc -eq 0) {
                $who = Parse-WranglerWhoami (Invoke-WranglerCapture -Arguments @("whoami"))
                if ($who.Authenticated) {
                    $script:CurrentAuthType = $who.AuthType
                    $script:CurrentEmail = $who.Email
                    [void](Select-CloudflareAccount -Accounts $who.Accounts -ForcePrompt)
                } else {
                    Write-Err "Could not verify new OAuth login."
                }
            } else {
                Write-Err "wrangler login failed with exit code $rc."
            }
        }
        "3" {
            [void](Start-CloudflareLoginFlow -AllowCancel)
        }
        default {
            return
        }
    }
}

# ==============================================================================
# OpSec-Safe Neutral Subdomain Generator & Input Validators
# ==============================================================================
# Strictly neutral nature/color words - ZERO proxy/vpn/panel/vasl/tunnel/xray/sub tokens!
$script:NeutralAdjectives = @(
    "amber", "autumn", "birch", "breezy", "bright", "brisk", "calm", "cedar",
    "clear", "cobalt", "copper", "coral", "crisp", "dawn", "dusky", "fern",
    "frosty", "gentle", "golden", "harbor", "hazel", "ivory", "jade", "linen",
    "lunar", "maple", "meadow", "misty", "mossy", "nordic", "ochre", "olive",
    "opal", "pastel", "pebble", "pine", "quiet", "rustic", "sage", "sandy",
    "scarlet", "sienna", "silent", "silver", "slate", "solar", "spruce", "starry",
    "steady", "stone", "sunny", "swift", "timber", "velvet", "vernal", "warm",
    "willow", "winter"
)

$script:NeutralNouns = @(
    "acorn", "alder", "arbor", "aspen", "basin", "bluff", "bough", "brook",
    "cairn", "canyon", "cove", "creek", "crest", "dale", "delta", "drift",
    "dune", "elm", "field", "fjord", "flora", "forest", "gable", "garden",
    "glade", "glen", "grove", "haven", "heath", "hill", "hollow", "inlet",
    "island", "knoll", "lagoon", "larch", "laurel", "ledge", "lichen", "linden",
    "marsh", "mesa", "moor", "orchard", "peak", "petal", "plain", "pond",
    "prairie", "quail", "quartz", "rapids", "reef", "ridge", "river", "robin",
    "shore", "sparrow", "spring", "stream", "summit", "terrace", "thicket", "trail",
    "vale", "valley", "vista", "woods"
)

function New-NeutralSubdomain {
    $adj = $script:NeutralAdjectives[(Get-Random -Minimum 0 -Maximum $script:NeutralAdjectives.Count)]
    $noun = $script:NeutralNouns[(Get-Random -Minimum 0 -Maximum $script:NeutralNouns.Count)]
    $digits = Get-Random -Minimum 1000 -Maximum 10000
    return ("$adj-$noun-$digits").ToLowerInvariant()
}

function Test-CloudflareSlug {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return $false }
    return ($Value -cmatch "^[a-z0-9][a-z0-9-]{1,56}[a-z0-9]$")
}

function Test-PanelPath {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return $false }
    return ($Value -match "^[a-zA-Z0-9_-]{2,64}$")
}

function Prompt-ProjectName {
    param([string]$TargetLabel = "project/subdomain")
    Write-Host ""
    while ($true) {
        $raw = (Read-Host "  Enter $TargetLabel name (Enter for random neutral name, 'q' to cancel)").Trim()
        if ($raw -eq "q" -or $raw -eq "Q") {
            return ""
        }
        if ([string]::IsNullOrEmpty($raw)) {
            $generated = New-NeutralSubdomain
            Write-Ok ("Generated neutral name: " + $script:C_CYAN + $script:C_BOLD + $generated + $script:C_RESET)
            return $generated
        }
        $normalized = $raw.ToLowerInvariant()
        if (Test-CloudflareSlug $normalized) {
            return $normalized
        }
        Write-Err "Invalid name. Use 3-58 lowercase letters, digits, or hyphens (must start & end with letter/digit)."
    }
}

function Prompt-PanelPath {
    param([switch]$IsUpdate)
    $promptMsg = if ($IsUpdate) {
        "  Custom panel path for final URL display (Enter for default: panel)"
    } else {
        "  Panel path (Enter for default: panel)"
    }

    while ($true) {
        $raw = (Read-Host $promptMsg).Trim()
        if ([string]::IsNullOrEmpty($raw)) {
            return "panel"
        }
        $cleaned = $raw.Trim("/")
        if (Test-PanelPath $cleaned) {
            return $cleaned
        }
        Write-Err "Invalid panel path. Use 2-64 characters: letters, digits, underscores (_), or hyphens (-)."
    }
}

# ==============================================================================
# GitHub Repo Normalization, Latest Release Download & SHA256 Verification
# ==============================================================================
function Normalize-GitHubRepo {
    param([string]$InputRepo)
    if ([string]::IsNullOrWhiteSpace($InputRepo)) { return "" }
    $val = $InputRepo.Trim()
    $val = $val -replace "^https?://(www\.)?github\.com/", ""
    $val = $val -replace "^github\.com/", ""
    $val = $val -replace "\.git$", ""
    $val = $val.Trim("/")
    if ($val -match "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$") {
        return $val
    }
    return ""
}

function Resolve-GitHubRepo {
    if ([string]::IsNullOrWhiteSpace($GITHUB_REPO)) {
        throw "GitHub repository (`$GITHUB_REPO) is not set in install.ps1."
    }
    $norm = Normalize-GitHubRepo $GITHUB_REPO
    if ([string]::IsNullOrEmpty($norm)) {
        throw "Invalid GitHub repository '$GITHUB_REPO' in install.ps1."
    }
    return $norm
}

function Invoke-GitHubApiJson {
    param([string]$Url)

    $headers = @{
        "User-Agent" = "Vasl-Wizard/1.0"
        "Accept"     = "application/vnd.github+json"
    }
    if (-not [string]::IsNullOrEmpty($env:GITHUB_TOKEN)) {
        $headers["Authorization"] = "Bearer " + $env:GITHUB_TOKEN
    }

    $params = @{
        Uri         = $Url
        Headers     = $headers
        Method      = "Get"
        ErrorAction = "Stop"
    }
    if ((Get-Command Invoke-RestMethod).Parameters.ContainsKey("UseBasicParsing")) {
        $params["UseBasicParsing"] = $true
    }

    $prevProgress = $ProgressPreference
    try {
        $ProgressPreference = "SilentlyContinue"
        return (Invoke-RestMethod @params)
    } finally {
        $ProgressPreference = $prevProgress
    }
}

function Invoke-FileDownload {
    param(
        [string]$Url,
        [string]$OutFile
    )

    $headers = @{
        "User-Agent" = "Vasl-Wizard/1.0"
    }
    if (-not [string]::IsNullOrEmpty($env:GITHUB_TOKEN)) {
        $headers["Authorization"] = "Bearer " + $env:GITHUB_TOKEN
    }

    $params = @{
        Uri         = $Url
        OutFile     = $OutFile
        Headers     = $headers
        ErrorAction = "Stop"
    }
    if ((Get-Command Invoke-WebRequest).Parameters.ContainsKey("UseBasicParsing")) {
        $params["UseBasicParsing"] = $true
    }

    $prevProgress = $ProgressPreference
    try {
        $ProgressPreference = "SilentlyContinue"
        Invoke-WebRequest @params | Out-Null
    } finally {
        $ProgressPreference = $prevProgress
    }
}

function Test-Sha256FromSumsFile {
    param(
        [string]$SumsFilePath,
        [string]$AssetName,
        [string]$DownloadedFilePath
    )

    $lines = Get-Content -LiteralPath $SumsFilePath -ErrorAction Stop
    $expectedHash = ""
    foreach ($line in $lines) {
        if ($line -match "^\s*([0-9a-fA-F]{64})\s+\*?(.+?)\s*$") {
            $hashCandidate = $Matches[1].ToLowerInvariant()
            $fileCandidate = $Matches[2].Trim()
            # Match exact filename or basename (e.g. ./worker.js or worker.js)
            $baseCandidate = [System.IO.Path]::GetFileName($fileCandidate)
            if (($fileCandidate -eq $AssetName) -or ($baseCandidate -eq $AssetName)) {
                $expectedHash = $hashCandidate
                break
            }
        }
    }

    if ([string]::IsNullOrEmpty($expectedHash)) {
        throw "SHA256SUMS.txt does not contain an entry for '$AssetName'. Aborting for safety."
    }

    $actualHash = (Get-FileHash -LiteralPath $DownloadedFilePath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -ne $expectedHash) {
        throw "SHA-256 checksum MISMATCH for '$AssetName'! Expected: $expectedHash, Actual: $actualHash. Aborting deployment."
    }

    Write-Ok ("SHA-256 verified (" + $AssetName + "): " + $script:C_DIM + $actualHash.Substring(0, 16) + "..." + $script:C_RESET)
}

function Get-ReleaseArtifact {
    param(
        [string]$OwnerRepo,
        [string]$TargetVersion,
        [string]$AssetName,   # "worker.js" or "pages.zip"
        [string]$TempDir
    )

    $apiUrl = if ([string]::IsNullOrWhiteSpace($TargetVersion) -or ($TargetVersion -eq "latest")) {
        "https://api.github.com/repos/$OwnerRepo/releases/latest"
    } else {
        "https://api.github.com/repos/$OwnerRepo/releases/tags/$TargetVersion"
    }

    Write-Info ("Fetching GitHub release metadata from " + $script:C_CYAN + $OwnerRepo + $script:C_RESET + " (" + $TargetVersion + ")...")
    $release = $null
    try {
        $release = Invoke-GitHubApiJson -Url $apiUrl
    } catch {
        $msg = $_.Exception.Message
        if ($msg -match "404") {
            throw "Release not found for '$OwnerRepo' (version: $TargetVersion). Verify the repository name and that a GitHub Release has been published."
        } elseif ($msg -match "403") {
            throw "GitHub API rate limit or access denied (HTTP 403). You can set `$env:GITHUB_TOKEN and retry."
        } else {
            throw "Failed to fetch GitHub release metadata: $msg"
        }
    }

    $tagName = if ($null -ne $release.tag_name) { [string]$release.tag_name } else { $TargetVersion }
    Write-Ok ("Found release: " + $script:C_WHITE + $tagName + $script:C_RESET)

    $assets = @()
    if ($null -ne $release.assets) {
        $assets = @($release.assets)
    }

    $targetAsset = $null
    $sumsAsset = $null
    foreach ($a in $assets) {
        if ($a.name -eq $AssetName) { $targetAsset = $a }
        if ($a.name -eq "SHA256SUMS.txt") { $sumsAsset = $a }
    }

    if ($null -eq $targetAsset) {
        throw "Release '$tagName' does not contain required asset '$AssetName'."
    }

    $assetPath = Join-Path $TempDir $AssetName
    Write-Info ("Downloading " + $script:C_WHITE + $AssetName + $script:C_RESET + "...")
    Invoke-FileDownload -Url $targetAsset.browser_download_url -OutFile $assetPath

    if (-not (Test-Path -LiteralPath $assetPath)) {
        throw "Downloaded file '$AssetName' is missing."
    }

    if ($null -ne $sumsAsset) {
        $sumsPath = Join-Path $TempDir "SHA256SUMS.txt"
        Write-Info "Downloading SHA256SUMS.txt and verifying checksum..."
        Invoke-FileDownload -Url $sumsAsset.browser_download_url -OutFile $sumsPath
        Test-Sha256FromSumsFile -SumsFilePath $sumsPath -AssetName $AssetName -DownloadedFilePath $assetPath
    } else {
        Write-Warn "Release '$tagName' has no SHA256SUMS.txt asset; skipping checksum verification."
    }

    return [PSCustomObject]@{
        TagName   = $tagName
        AssetPath = $assetPath
    }
}

# ==============================================================================
# Cloudflare API Helpers (for Worker Listing & PANEL_KV Auto-Detection)
# ==============================================================================
function Get-CloudflareAuthToken {
    if (-not [string]::IsNullOrEmpty($env:CLOUDFLARE_API_TOKEN)) {
        return $env:CLOUDFLARE_API_TOKEN.Trim()
    }

    $candidatePaths = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrEmpty($env:XDG_CONFIG_HOME)) {
        $candidatePaths.Add((Join-Path $env:XDG_CONFIG_HOME ".wrangler\config\default.toml"))
    }
    if (-not [string]::IsNullOrEmpty($env:APPDATA)) {
        $candidatePaths.Add((Join-Path $env:APPDATA "xdg.config\.wrangler\config\default.toml"))
    }
    if (-not [string]::IsNullOrEmpty($env:USERPROFILE)) {
        $candidatePaths.Add((Join-Path $env:USERPROFILE ".wrangler\config\default.toml"))
    }
    if (-not [string]::IsNullOrEmpty($env:LOCALAPPDATA)) {
        $candidatePaths.Add((Join-Path $env:LOCALAPPDATA "xdg.config\.wrangler\config\default.toml"))
        $candidatePaths.Add((Join-Path $env:LOCALAPPDATA ".wrangler\config\default.toml"))
    }

    foreach ($cfgPath in $candidatePaths) {
        if (Test-Path -LiteralPath $cfgPath) {
            try {
                $content = Get-Content -LiteralPath $cfgPath -Raw -ErrorAction Stop
                if ($content -match 'oauth_token\s*=\s*"([^"]+)"') {
                    return $Matches[1].Trim()
                }
            } catch {
                # Try next candidate
            }
        }
    }

    return ""
}

function Invoke-CloudflareApiGet {
    param([string]$EndpointPath)

    $token = Get-CloudflareAuthToken
    if ([string]::IsNullOrEmpty($token)) { return $null }

    $url = "https://api.cloudflare.com/client/v4" + $EndpointPath
    $headers = @{
        "Authorization" = "Bearer " + $token
        "Accept"        = "application/json"
        "User-Agent"    = "Vasl-Wizard/1.0"
    }

    $params = @{
        Uri         = $url
        Headers     = $headers
        Method      = "Get"
        ErrorAction = "Stop"
    }
    if ((Get-Command Invoke-RestMethod).Parameters.ContainsKey("UseBasicParsing")) {
        $params["UseBasicParsing"] = $true
    }

    $prevProgress = $ProgressPreference
    try {
        $ProgressPreference = "SilentlyContinue"
        $resp = Invoke-RestMethod @params
        if ($null -ne $resp -and $resp.success -eq $true) {
            return $resp.result
        }
        return $null
    } catch {
        return $null
    } finally {
        $ProgressPreference = $prevProgress
    }
}

function Get-CloudflareWorkersList {
    if ([string]::IsNullOrEmpty($script:CurrentAccountId)) { return @() }
    $result = Invoke-CloudflareApiGet -EndpointPath ("/accounts/" + $script:CurrentAccountId + "/workers/scripts")
    if ($null -eq $result) { return @() }

    $workers = New-Object System.Collections.Generic.List[object]
    foreach ($item in @($result)) {
        if ($null -ne $item -and (-not [string]::IsNullOrEmpty($item.id))) {
            $modified = ""
            if ($item.PSObject.Properties["modified_on"] -and $null -ne $item.modified_on) {
                $modified = [string]$item.modified_on
            }
            $workers.Add([PSCustomObject]@{
                Name       = [string]$item.id
                ModifiedOn = $modified
            })
        }
    }
    return @($workers.ToArray())
}

function Get-WorkerPanelKvId {
    param([string]$WorkerName)
    if ([string]::IsNullOrEmpty($script:CurrentAccountId)) { return "" }

    $encodedName = [Uri]::EscapeDataString($WorkerName)
    $settings = Invoke-CloudflareApiGet -EndpointPath ("/accounts/" + $script:CurrentAccountId + "/workers/scripts/" + $encodedName + "/settings")
    if ($null -eq $settings) { return "" }

    if ($settings.PSObject.Properties["bindings"] -and $null -ne $settings.bindings) {
        foreach ($binding in @($settings.bindings)) {
            if ($binding.type -eq "kv_namespace" -and $binding.name -eq "PANEL_KV") {
                if ($binding.PSObject.Properties["namespace_id"] -and (-not [string]::IsNullOrEmpty($binding.namespace_id))) {
                    return ([string]$binding.namespace_id).Trim()
                }
            }
        }
    }
    return ""
}

# ==============================================================================
# KV Namespace Management
# ==============================================================================
function Extract-JsonArrayFromText {
    param([string]$Text)
    $clean = Strip-Ansi $Text
    $start = $clean.IndexOf("[")
    $end = $clean.LastIndexOf("]")
    if ($start -ge 0 -and $end -gt $start) {
        return $clean.Substring($start, ($end - $start + 1))
    }
    return ""
}

function Get-KvNamespaces {
    $res = Invoke-WranglerCapture -Arguments @("kv", "namespace", "list")
    if ($res.ExitCode -ne 0) {
        # Fallback for older Wrangler v3 syntax
        $res = Invoke-WranglerCapture -Arguments @("kv:namespace", "list")
    }
    if ($res.ExitCode -ne 0) {
        return @()
    }

    $jsonStr = Extract-JsonArrayFromText $res.RawText
    if ([string]::IsNullOrEmpty($jsonStr)) {
        return @()
    }

    try {
        $parsed = $jsonStr | ConvertFrom-Json
        $list = New-Object System.Collections.Generic.List[object]
        foreach ($ns in @($parsed)) {
            if ($null -ne $ns -and (-not [string]::IsNullOrEmpty($ns.id))) {
                $list.Add([PSCustomObject]@{
                    Id    = ([string]$ns.id).Trim()
                    Title = if ($null -ne $ns.title) { ([string]$ns.title).Trim() } else { "(untitled)" }
                })
            }
        }
        return @($list.ToArray())
    } catch {
        return @()
    }
}

function New-NeutralKvNamespace {
    param([string]$ProjectName)

    # OpSec: strictly neutral KV namespace title (<project>-store), bound in code as PANEL_KV
    $kvTitle = "$ProjectName-store"
    Write-Info ("Creating KV namespace '" + $script:C_WHITE + $kvTitle + $script:C_RESET + "' (binding: PANEL_KV)...")

    # Run inside an empty temp dir so Wrangler never prefixes the title from any local wrangler.toml
    $kvTmpDir = New-WizardTempDir
    $origLoc = (Get-Location).Path
    $res = $null
    try {
        Set-Location -LiteralPath $kvTmpDir
        $res = Invoke-WranglerCapture -Arguments @("kv", "namespace", "create", $kvTitle)
        if ($res.ExitCode -ne 0) {
            $res = Invoke-WranglerCapture -Arguments @("kv:namespace", "create", $kvTitle)
        }
    } finally {
        try { Set-Location -LiteralPath $origLoc -ErrorAction SilentlyContinue } catch {}
        if ($kvTmpDir -and (Test-Path -LiteralPath $kvTmpDir)) {
            Remove-Item -LiteralPath $kvTmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    $clean = Strip-Ansi $res.RawText
    if ($res.ExitCode -ne 0) {
        throw "Failed to create KV namespace '$kvTitle': $clean"
    }

    $kvId = ""
    if ($clean -match '"id"\s*:\s*"([a-fA-F0-9]{32})"') {
        $kvId = $Matches[1]
    } elseif ($clean -match 'id\s*=\s*"([a-fA-F0-9]{32})"') {
        $kvId = $Matches[1]
    } elseif ($clean -match '([a-fA-F0-9]{32})') {
        $kvId = $Matches[1]
    }

    if ([string]::IsNullOrEmpty($kvId)) {
        # Fallback: re-list and find by title suffix
        $allKv = Get-KvNamespaces
        foreach ($ns in $allKv) {
            if ($ns.Title -eq $kvTitle -or $ns.Title -like "*$kvTitle") {
                $kvId = $ns.Id
                break
            }
        }
    }

    if ([string]::IsNullOrEmpty($kvId)) {
        throw "KV namespace was created, but its 32-char ID could not be parsed from Wrangler output."
    }

    Write-Ok ("Created KV namespace '" + $kvTitle + "' -> ID: " + $script:C_WHITE + $kvId + $script:C_RESET)
    return $kvId
}

function Select-OrCreateKvNamespace {
    param(
        [string]$ProjectName,
        [switch]$PreferExisting
    )

    Write-Info "Loading existing Cloudflare KV namespaces..."
    $existing = @(Get-KvNamespaces)

    if ($existing.Count -eq 0) {
        if ($PreferExisting) {
            Write-Warn "No existing KV namespaces found in account."
            $confirm = (Read-Host "  Create a new neutral KV namespace ($ProjectName-store)? [Y/n]").Trim()
            if ($confirm -eq "n" -or $confirm -eq "N") { return "" }
        }
        return (New-NeutralKvNamespace -ProjectName $ProjectName)
    }

    Write-Host ""
    Write-Host ("  " + $script:C_BOLD + "KV Namespace for PANEL_KV binding:" + $script:C_RESET)
    Write-Host ("    [" + $script:C_CYAN + "1" + $script:C_RESET + "] Create new neutral KV namespace (" + $script:C_WHITE + "$ProjectName-store" + $script:C_RESET + ")")
    Write-Host ("    [" + $script:C_CYAN + "2" + $script:C_RESET + "] Reuse existing KV namespace (" + $existing.Count + " available)")
    Write-Host ("    [" + $script:C_GRAY + "0" + $script:C_RESET + "] Cancel")
    Write-Host ""

    $defaultOpt = if ($PreferExisting) { "2" } else { "1" }
    while ($true) {
        $choice = (Read-Host "  Choose option [1/2/0] (Enter = $defaultOpt)").Trim()
        if ([string]::IsNullOrEmpty($choice)) { $choice = $defaultOpt }

        if ($choice -eq "0") { return "" }
        if ($choice -eq "1") {
            return (New-NeutralKvNamespace -ProjectName $ProjectName)
        }
        if ($choice -eq "2") {
            Write-Host ""
            for ($i = 0; $i -lt $existing.Count; $i++) {
                $num = $i + 1
                Write-Host ("    [" + $script:C_CYAN + $num + $script:C_RESET + "] " + $script:C_WHITE + $existing[$i].Title + $script:C_RESET + "  " + $script:C_DIM + "(" + $existing[$i].Id + ")" + $script:C_RESET)
            }
            Write-Host ("    [" + $script:C_GRAY + "0" + $script:C_RESET + "] Back")
            Write-Host ""
            while ($true) {
                $pick = (Read-Host "  Select KV namespace [1-$($existing.Count)]").Trim()
                if ($pick -eq "0") { break }
                $idx = 0
                if ([int]::TryParse($pick, [ref]$idx) -and $idx -ge 1 -and $idx -le $existing.Count) {
                    $chosen = $existing[$idx - 1]
                    Write-Ok ("Reusing KV namespace: " + $script:C_WHITE + $chosen.Title + $script:C_RESET + " (" + $chosen.Id + ")")
                    return $chosen.Id
                }
                Write-Err "Invalid selection."
            }
        } else {
            Write-Err "Please enter 1, 2, or 0."
        }
    }
}

# ==============================================================================
# Pages Project Listing
# ==============================================================================
function Get-PagesProjectsList {
    $projects = New-Object System.Collections.Generic.List[object]
    $seen = @{}

    # 1. Primary: wrangler pages project list
    $res = Invoke-WranglerCapture -Arguments @("pages", "project", "list")
    if ($res.ExitCode -eq 0) {
        $boxBar = [char]0x2502
        $escapedBar = [regex]::Escape([string]$boxBar)
        $rowRegex = "^\s*[\|$escapedBar]\s*([^\|$escapedBar]+?)\s*[\|$escapedBar]\s*([^\|$escapedBar]*?)\s*[\|$escapedBar]"
        foreach ($rawLine in $res.Lines) {
            $line = Strip-Ansi $rawLine
            if ($line -match $rowRegex) {
                $pName = $Matches[1].Trim()
                $pDomain = $Matches[2].Trim()
                if ([string]::IsNullOrEmpty($pName) -or
                    $pName -eq "Project Name" -or
                    $pName -match "^[-=\u2500]+$") {
                    continue
                }
                if (-not $seen.ContainsKey($pName)) {
                    $seen[$pName] = $true
                    $projects.Add([PSCustomObject]@{
                        Name   = $pName
                        Domain = $pDomain
                    })
                }
            }
        }
    }

    # 2. Fallback: Cloudflare API if wrangler table parsing returned empty
    if ($projects.Count -eq 0 -and (-not [string]::IsNullOrEmpty($script:CurrentAccountId))) {
        $apiResult = Invoke-CloudflareApiGet -EndpointPath ("/accounts/" + $script:CurrentAccountId + "/pages/projects")
        if ($null -ne $apiResult) {
            foreach ($item in @($apiResult)) {
                if ($null -ne $item -and (-not [string]::IsNullOrEmpty($item.name))) {
                    $pName = [string]$item.name
                    $pDomain = if ($item.PSObject.Properties["subdomain"] -and $null -ne $item.subdomain) { [string]$item.subdomain } else { "$pName.pages.dev" }
                    if (-not $seen.ContainsKey($pName)) {
                        $seen[$pName] = $true
                        $projects.Add([PSCustomObject]@{
                            Name   = $pName
                            Domain = $pDomain
                        })
                    }
                }
            }
        }
    }

    return @($projects.ToArray())
}

# ==============================================================================
# TOML Generation (UTF-8 without BOM), URL Parsing & Final Summary Box
# ==============================================================================
function Write-Utf8NoBom {
    param(
        [string]$Path,
        [string]$Content
    )
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
}

function Format-TomlValue {
    param([string]$Value)
    return ($Value -replace "\\", "\\\\" -replace '"', '\"')
}

function Write-WorkerWranglerToml {
    param(
        [string]$Path,
        [string]$WorkerName,
        [string]$KvNamespaceId,
        [string]$PanelPath = "",
        [switch]$IncludeVars
    )

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('name = "' + (Format-TomlValue $WorkerName) + '"')
    [void]$sb.AppendLine('main = "worker.js"')
    [void]$sb.AppendLine('compatibility_date = "' + $script:CompatDate + '"')
    [void]$sb.AppendLine('compatibility_flags = ["nodejs_compat"]')
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[[kv_namespaces]]")
    [void]$sb.AppendLine('binding = "PANEL_KV"')
    [void]$sb.AppendLine('id = "' + (Format-TomlValue $KvNamespaceId) + '"')

    if ($IncludeVars -and (-not [string]::IsNullOrEmpty($PanelPath)) -and ($PanelPath -ne "panel")) {
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine("[vars]")
        [void]$sb.AppendLine('PANEL_PATH = "' + (Format-TomlValue $PanelPath) + '"')
    }

    Write-Utf8NoBom -Path $Path -Content $sb.ToString()
}

function Write-PagesWranglerToml {
    param(
        [string]$Path,
        [string]$ProjectName,
        [string]$KvNamespaceId,
        [string]$PanelPath = ""
    )

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('name = "' + (Format-TomlValue $ProjectName) + '"')
    [void]$sb.AppendLine('pages_build_output_dir = "pages"')
    [void]$sb.AppendLine('compatibility_date = "' + $script:CompatDate + '"')
    [void]$sb.AppendLine('compatibility_flags = ["nodejs_compat"]')
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[[kv_namespaces]]")
    [void]$sb.AppendLine('binding = "PANEL_KV"')
    [void]$sb.AppendLine('id = "' + (Format-TomlValue $KvNamespaceId) + '"')

    if ((-not [string]::IsNullOrEmpty($PanelPath)) -and ($PanelPath -ne "panel")) {
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine("[vars]")
        [void]$sb.AppendLine('PANEL_PATH = "' + (Format-TomlValue $PanelPath) + '"')
    }

    Write-Utf8NoBom -Path $Path -Content $sb.ToString()
}

function Parse-DeployedUrl {
    param(
        [string]$RawOutput,
        [string]$TargetType,   # "worker" or "pages"
        [string]$ProjectName
    )

    $clean = Strip-Ansi $RawOutput
    $hostUrl = ""
    $previewUrl = ""

    if ($TargetType -eq "worker") {
        $urlMatches = [regex]::Matches($clean, "https://[a-zA-Z0-9.-]+\.workers\.dev")
        if ($urlMatches.Count -gt 0) {
            $hostUrl = $urlMatches[$urlMatches.Count - 1].Value.TrimEnd("/")
        } else {
            $hostUrl = "https://$ProjectName.workers.dev"
        }
    } else {
        $urlMatches = [regex]::Matches($clean, "https://[a-zA-Z0-9.-]+\.pages\.dev")
        if ($urlMatches.Count -gt 0) {
            $exactProd = "https://$ProjectName.pages.dev"
            foreach ($m in $urlMatches) {
                $u = $m.Value.TrimEnd("/")
                if ($u -ieq $exactProd) {
                    $hostUrl = $u
                } else {
                    $previewUrl = $u
                }
            }
            if ([string]::IsNullOrEmpty($hostUrl)) {
                # Derive stable production URL if Wrangler only printed preview hash URL (e.g. https://a1b2c3d4.name.pages.dev)
                if ($previewUrl -match "^https://[a-fA-F0-9]{8}\.(.+\.pages\.dev)$") {
                    $hostUrl = "https://" + $Matches[1]
                } else {
                    $hostUrl = $previewUrl
                    $previewUrl = ""
                }
            }
        } else {
            $hostUrl = "https://$ProjectName.pages.dev"
        }
    }

    return [PSCustomObject]@{
        BaseUrl    = $hostUrl
        PreviewUrl = $previewUrl
    }
}

function Resolve-DeployedUrls {
    param(
        [string]$TargetType,   # "worker" or "pages"
        [string]$ProjectName
    )

    $baseUrl = ""
    $previewUrl = ""

    if ($TargetType -eq "worker") {
        if (-not [string]::IsNullOrEmpty($script:CurrentAccountId)) {
            $subResp = Invoke-CloudflareApiGet -EndpointPath ("/accounts/" + $script:CurrentAccountId + "/workers/subdomain")
            if ($null -ne $subResp -and $subResp.PSObject.Properties["subdomain"] -and (-not [string]::IsNullOrEmpty($subResp.subdomain))) {
                $baseUrl = "https://" + $ProjectName + "." + ([string]$subResp.subdomain).Trim() + ".workers.dev"
            }
        }
        if ([string]::IsNullOrEmpty($baseUrl)) {
            $baseUrl = "https://" + $ProjectName + ".workers.dev"
        }
    } else {
        if (-not [string]::IsNullOrEmpty($script:CurrentAccountId)) {
            $encodedName = [Uri]::EscapeDataString($ProjectName)
            $projResp = Invoke-CloudflareApiGet -EndpointPath ("/accounts/" + $script:CurrentAccountId + "/pages/projects/" + $encodedName)
            if ($null -ne $projResp) {
                if ($projResp.PSObject.Properties["subdomain"] -and (-not [string]::IsNullOrEmpty($projResp.subdomain))) {
                    $sub = ([string]$projResp.subdomain).Trim()
                    $baseUrl = if ($sub -match "^https?://") { $sub.TrimEnd("/") } else { "https://" + $sub.TrimEnd("/") }
                }
                if ($projResp.PSObject.Properties["latest_deployment"] -and $null -ne $projResp.latest_deployment) {
                    $latest = $projResp.latest_deployment
                    if ($latest.PSObject.Properties["url"] -and (-not [string]::IsNullOrEmpty($latest.url))) {
                        $previewUrl = ([string]$latest.url).Trim().TrimEnd("/")
                    }
                }
            }
        }
        if ([string]::IsNullOrEmpty($baseUrl)) {
            $baseUrl = "https://" + $ProjectName + ".pages.dev"
        }
    }

    return [PSCustomObject]@{
        BaseUrl    = $baseUrl
        PreviewUrl = $previewUrl
    }
}

function Show-DeploymentSummary {
    param(
        [string]$ActionLabel,     # e.g. "Installed Cloudflare Worker"
        [string]$ProjectName,
        [string]$ReleaseTag,
        [string]$BaseUrl,
        [string]$PreviewUrl,
        [string]$PanelPath,
        [bool]$TempCleaned
    )

    $cleanBase = $BaseUrl.TrimEnd("/")
    $cleanPath = if ([string]::IsNullOrEmpty($PanelPath)) { "panel" } else { $PanelPath.Trim("/") }
    $panelUrl = "$cleanBase/$cleanPath"

    $border = "=" * 68
    Write-Host ""
    Write-Host ("  " + $script:C_GREEN + $script:C_BOLD + $border + $script:C_RESET)
    Write-Host ("  " + $script:C_GREEN + $script:C_BOLD + "  DEPLOYMENT SUCCESSFUL - " + $ActionLabel.ToUpperInvariant() + $script:C_RESET)
    Write-Host ("  " + $script:C_GREEN + $script:C_BOLD + $border + $script:C_RESET)
    Write-Host ("  " + $script:C_WHITE + "  Project      : " + $script:C_CYAN + $ProjectName + $script:C_RESET)
    Write-Host ("  " + $script:C_WHITE + "  Release Tag  : " + $script:C_CYAN + $ReleaseTag + $script:C_RESET)
    Write-Host ("  " + $script:C_WHITE + "  Base URL     : " + $script:C_CYAN + $cleanBase + $script:C_RESET)
    if (-not [string]::IsNullOrEmpty($PreviewUrl) -and ($PreviewUrl -ne $cleanBase)) {
        Write-Host ("  " + $script:C_WHITE + "  Deploy URL   : " + $script:C_DIM + $PreviewUrl + $script:C_RESET)
    }
    Write-Host ""
    Write-Host ("  " + $script:C_BOLD + $script:C_YELLOW + "  Direct Panel URL:" + $script:C_RESET)
    Write-Host ("    " + $script:C_BOLD + $script:C_GREEN + $panelUrl + $script:C_RESET)
    Write-Host ""
    if ($TempCleaned) {
        Write-Host ("  " + $script:C_DIM + "  Temporary download/build files have been permanently cleaned up." + $script:C_RESET)
    } else {
        Write-Host ("  " + $script:C_YELLOW + "  Note: Some temporary files may still be releasing handles in %TEMP%." + $script:C_RESET)
    }
    Write-Host ("  " + $script:C_GREEN + $script:C_BOLD + $border + $script:C_RESET)
}

function New-WizardTempDir {
    $id = [guid]::NewGuid().ToString("N").Substring(0, 10)
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("vw-" + $id)
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    return $dir
}

# ==============================================================================
# Core Action 1: Install New Cloudflare Worker
# ==============================================================================
function Invoke-InstallWorker {
    Write-Step "Install New Cloudflare Worker"

    $projectName = Prompt-ProjectName -TargetLabel "Worker name"
    if ([string]::IsNullOrEmpty($projectName)) {
        Write-Info "Cancelled."
        return
    }

    $panelPath = Prompt-PanelPath
    $ownerRepo = Resolve-GitHubRepo

    $kvId = Select-OrCreateKvNamespace -ProjectName $projectName
    if ([string]::IsNullOrEmpty($kvId)) {
        Write-Info "Cancelled."
        return
    }

    $tempDir = New-WizardTempDir
    $originalLocation = (Get-Location).Path
    $tempCleaned = $false
    $deployResult = $null
    $releaseInfo = $null

    try {
        $releaseInfo = Get-ReleaseArtifact -OwnerRepo $ownerRepo -TargetVersion $Version -AssetName "worker.js" -TempDir $tempDir

        $tomlPath = Join-Path $tempDir "wrangler.toml"
        Write-WorkerWranglerToml -Path $tomlPath -WorkerName $projectName -KvNamespaceId $kvId -PanelPath $panelPath -IncludeVars

        Write-Step ("Deploying Worker '" + $projectName + "' via Wrangler...")
        Set-Location -LiteralPath $tempDir
        $deployRc = Invoke-WranglerInteractive -Arguments @("deploy")
        if ($deployRc -ne 0) {
            throw "Wrangler deploy failed with exit code $deployRc."
        }
    } finally {
        try { Set-Location -LiteralPath $originalLocation -ErrorAction SilentlyContinue } catch {}
        if ($tempDir -and (Test-Path -LiteralPath $tempDir)) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        $tempCleaned = (-not $tempDir) -or (-not (Test-Path -LiteralPath $tempDir))
    }

    $urls = Resolve-DeployedUrls -TargetType "worker" -ProjectName $projectName
    Show-DeploymentSummary `
        -ActionLabel "Installed Cloudflare Worker" `
        -ProjectName $projectName `
        -ReleaseTag $releaseInfo.TagName `
        -BaseUrl $urls.BaseUrl `
        -PreviewUrl $urls.PreviewUrl `
        -PanelPath $panelPath `
        -TempCleaned $tempCleaned
}

# ==============================================================================
# Core Action 2: Install New Cloudflare Pages
# ==============================================================================
function Invoke-InstallPages {
    Write-Step "Install New Cloudflare Pages"

    $projectName = Prompt-ProjectName -TargetLabel "Pages project name"
    if ([string]::IsNullOrEmpty($projectName)) {
        Write-Info "Cancelled."
        return
    }

    $panelPath = Prompt-PanelPath
    $ownerRepo = Resolve-GitHubRepo

    $kvId = Select-OrCreateKvNamespace -ProjectName $projectName
    if ([string]::IsNullOrEmpty($kvId)) {
        Write-Info "Cancelled."
        return
    }

    $tempDir = New-WizardTempDir
    $originalLocation = (Get-Location).Path
    $tempCleaned = $false
    $deployResult = $null
    $releaseInfo = $null

    try {
        $releaseInfo = Get-ReleaseArtifact -OwnerRepo $ownerRepo -TargetVersion $Version -AssetName "pages.zip" -TempDir $tempDir

        $pagesDir = Join-Path $tempDir "pages"
        New-Item -ItemType Directory -Path $pagesDir -Force | Out-Null
        Write-Info "Extracting pages.zip..."
        Expand-Archive -LiteralPath $releaseInfo.AssetPath -DestinationPath $pagesDir -Force

        $workerEntry = Join-Path $pagesDir "_worker.js"
        $indexEntry = Join-Path $pagesDir "index.html"
        if ((-not (Test-Path -LiteralPath $workerEntry)) -or (-not (Test-Path -LiteralPath $indexEntry))) {
            throw "Extracted pages.zip is invalid: both '_worker.js' and 'index.html' must exist at the archive root."
        }
        Write-Ok "Verified pages bundle contents (_worker.js & index.html)."

        Write-Info ("Creating Cloudflare Pages project '" + $projectName + "'...")
        $createRes = Invoke-WranglerCapture -Arguments @("pages", "project", "create", $projectName, "--production-branch", "main")
        if ($createRes.ExitCode -ne 0) {
            $cleanErr = Strip-Ansi $createRes.RawText
            if ($cleanErr -match "already exists|8000007") {
                Write-Info "Pages project '$projectName' already exists; continuing deployment."
            } else {
                Write-Warn ("Project create returned notice: " + ($cleanErr.Trim()))
            }
        } else {
            Write-Ok ("Pages project '" + $projectName + "' created.")
        }

        $tomlPath = Join-Path $tempDir "wrangler.toml"
        Write-PagesWranglerToml -Path $tomlPath -ProjectName $projectName -KvNamespaceId $kvId -PanelPath $panelPath

        Write-Step ("Deploying Pages project '" + $projectName + "' via Wrangler...")
        Set-Location -LiteralPath $tempDir
        $deployRc = Invoke-WranglerInteractive -Arguments @("pages", "deploy", "pages", "--project-name", $projectName, "--branch", "main")
        if ($deployRc -ne 0) {
            throw "Wrangler pages deploy failed with exit code $deployRc."
        }
    } finally {
        try { Set-Location -LiteralPath $originalLocation -ErrorAction SilentlyContinue } catch {}
        if ($tempDir -and (Test-Path -LiteralPath $tempDir)) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        $tempCleaned = (-not $tempDir) -or (-not (Test-Path -LiteralPath $tempDir))
    }

    $urls = Resolve-DeployedUrls -TargetType "pages" -ProjectName $projectName
    Show-DeploymentSummary `
        -ActionLabel "Installed Cloudflare Pages" `
        -ProjectName $projectName `
        -ReleaseTag $releaseInfo.TagName `
        -BaseUrl $urls.BaseUrl `
        -PreviewUrl $urls.PreviewUrl `
        -PanelPath $panelPath `
        -TempCleaned $tempCleaned
}

# ==============================================================================
# Core Action 3: Update Existing Cloudflare Worker
# ==============================================================================
function Invoke-UpdateWorker {
    Write-Step "Update Existing Cloudflare Worker"

    Write-Info "Fetching existing Workers in your Cloudflare account..."
    $workers = @(Get-CloudflareWorkersList)
    $workerName = ""

    if ($workers.Count -gt 0) {
        Write-Host ""
        for ($i = 0; $i -lt $workers.Count; $i++) {
            $num = $i + 1
            Write-Host ("    [" + $script:C_CYAN + $num + $script:C_RESET + "] " + $script:C_WHITE + $workers[$i].Name + $script:C_RESET)
        }
        Write-Host ("    [" + $script:C_YELLOW + "M" + $script:C_RESET + "] Enter Worker name manually")
        Write-Host ("    [" + $script:C_GRAY + "0" + $script:C_RESET + "] Cancel")
        Write-Host ""

        while ($true) {
            $pick = (Read-Host "  Select Worker [1-$($workers.Count), M, or 0]").Trim()
            if ($pick -eq "0") { Write-Info "Cancelled."; return }
            if ($pick -eq "m" -or $pick -eq "M") { break }
            $idx = 0
            if ([int]::TryParse($pick, [ref]$idx) -and $idx -ge 1 -and $idx -le $workers.Count) {
                $workerName = $workers[$idx - 1].Name
                break
            }
            Write-Err "Invalid selection."
        }
    } else {
        Write-Warn "Could not list Workers automatically (falling back to manual entry)."
    }

    if ([string]::IsNullOrEmpty($workerName)) {
        while ($true) {
            $manual = (Read-Host "  Enter existing Worker name ('q' to cancel)").Trim().ToLowerInvariant()
            if ($manual -eq "q") { Write-Info "Cancelled."; return }
            if (Test-CloudflareSlug $manual) {
                $workerName = $manual
                break
            }
            Write-Err "Invalid Worker name."
        }
    }

    Write-Ok ("Target Worker: " + $script:C_WHITE + $workerName + $script:C_RESET)

    # Attempt to auto-detect existing PANEL_KV namespace ID bound to this Worker
    Write-Info "Checking existing PANEL_KV binding on '$workerName'..."
    $kvId = Get-WorkerPanelKvId -WorkerName $workerName
    if (-not [string]::IsNullOrEmpty($kvId)) {
        Write-Ok ("Auto-detected existing PANEL_KV namespace ID: " + $script:C_WHITE + $kvId + $script:C_RESET)
    } else {
        Write-Warn "Could not auto-detect PANEL_KV binding for '$workerName'. Please select its KV namespace to preserve data."
        $kvId = Select-OrCreateKvNamespace -ProjectName $workerName -PreferExisting
        if ([string]::IsNullOrEmpty($kvId)) {
            Write-Info "Cancelled."
            return
        }
    }

    $panelPath = Prompt-PanelPath -IsUpdate
    $ownerRepo = Resolve-GitHubRepo

    $tempDir = New-WizardTempDir
    $originalLocation = (Get-Location).Path
    $tempCleaned = $false
    $deployResult = $null
    $releaseInfo = $null

    try {
        $releaseInfo = Get-ReleaseArtifact -OwnerRepo $ownerRepo -TargetVersion $Version -AssetName "worker.js" -TempDir $tempDir

        # Do NOT write [vars] and deploy with --keep-vars to preserve existing vars/secrets/KV
        $tomlPath = Join-Path $tempDir "wrangler.toml"
        Write-WorkerWranglerToml -Path $tomlPath -WorkerName $workerName -KvNamespaceId $kvId

        Write-Step ("Updating Worker '" + $workerName + "' via Wrangler (--keep-vars)...")
        Set-Location -LiteralPath $tempDir
        $deployRc = Invoke-WranglerInteractive -Arguments @("deploy", "--keep-vars")
        if ($deployRc -ne 0) {
            throw "Wrangler deploy --keep-vars failed with exit code $deployRc."
        }
    } finally {
        try { Set-Location -LiteralPath $originalLocation -ErrorAction SilentlyContinue } catch {}
        if ($tempDir -and (Test-Path -LiteralPath $tempDir)) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        $tempCleaned = (-not $tempDir) -or (-not (Test-Path -LiteralPath $tempDir))
    }

    $urls = Resolve-DeployedUrls -TargetType "worker" -ProjectName $workerName
    Show-DeploymentSummary `
        -ActionLabel "Updated Cloudflare Worker" `
        -ProjectName $workerName `
        -ReleaseTag $releaseInfo.TagName `
        -BaseUrl $urls.BaseUrl `
        -PreviewUrl $urls.PreviewUrl `
        -PanelPath $panelPath `
        -TempCleaned $tempCleaned
}

# ==============================================================================
# Core Action 4: Update Existing Cloudflare Pages
# ==============================================================================
function Invoke-UpdatePages {
    Write-Step "Update Existing Cloudflare Pages"

    Write-Info "Fetching existing Pages projects via wrangler pages project list..."
    $projects = @(Get-PagesProjectsList)
    $projectName = ""

    if ($projects.Count -gt 0) {
        Write-Host ""
        for ($i = 0; $i -lt $projects.Count; $i++) {
            $num = $i + 1
            $domSuffix = if (-not [string]::IsNullOrEmpty($projects[$i].Domain)) { "  " + $script:C_DIM + "(" + $projects[$i].Domain + ")" + $script:C_RESET } else { "" }
            Write-Host ("    [" + $script:C_CYAN + $num + $script:C_RESET + "] " + $script:C_WHITE + $projects[$i].Name + $script:C_RESET + $domSuffix)
        }
        Write-Host ("    [" + $script:C_YELLOW + "M" + $script:C_RESET + "] Enter Pages project name manually")
        Write-Host ("    [" + $script:C_GRAY + "0" + $script:C_RESET + "] Cancel")
        Write-Host ""

        while ($true) {
            $pick = (Read-Host "  Select Pages project [1-$($projects.Count), M, or 0]").Trim()
            if ($pick -eq "0") { Write-Info "Cancelled."; return }
            if ($pick -eq "m" -or $pick -eq "M") { break }
            $idx = 0
            if ([int]::TryParse($pick, [ref]$idx) -and $idx -ge 1 -and $idx -le $projects.Count) {
                $projectName = $projects[$idx - 1].Name
                break
            }
            Write-Err "Invalid selection."
        }
    } else {
        Write-Warn "No Pages projects returned automatically (falling back to manual entry)."
    }

    if ([string]::IsNullOrEmpty($projectName)) {
        while ($true) {
            $manual = (Read-Host "  Enter existing Pages project name ('q' to cancel)").Trim().ToLowerInvariant()
            if ($manual -eq "q") { Write-Info "Cancelled."; return }
            if (Test-CloudflareSlug $manual) {
                $projectName = $manual
                break
            }
            Write-Err "Invalid Pages project name."
        }
    }

    Write-Ok ("Target Pages project: " + $script:C_WHITE + $projectName + $script:C_RESET)
    Write-Info "Dashboard KV bindings, compatibility flags, and environment variables will be preserved."

    $panelPath = Prompt-PanelPath -IsUpdate
    $ownerRepo = Resolve-GitHubRepo

    $tempDir = New-WizardTempDir
    $originalLocation = (Get-Location).Path
    $tempCleaned = $false
    $deployResult = $null
    $releaseInfo = $null

    try {
        $releaseInfo = Get-ReleaseArtifact -OwnerRepo $ownerRepo -TargetVersion $Version -AssetName "pages.zip" -TempDir $tempDir

        $pagesDir = Join-Path $tempDir "pages"
        New-Item -ItemType Directory -Path $pagesDir -Force | Out-Null
        Write-Info "Extracting pages.zip..."
        Expand-Archive -LiteralPath $releaseInfo.AssetPath -DestinationPath $pagesDir -Force

        $workerEntry = Join-Path $pagesDir "_worker.js"
        $indexEntry = Join-Path $pagesDir "index.html"
        if ((-not (Test-Path -LiteralPath $workerEntry)) -or (-not (Test-Path -LiteralPath $indexEntry))) {
            throw "Extracted pages.zip is invalid: both '_worker.js' and 'index.html' must exist at the archive root."
        }
        Write-Ok "Verified pages bundle contents (_worker.js & index.html)."

        # Deploy WITHOUT a wrangler.toml so existing Dashboard KV/var bindings are never overwritten
        Write-Step ("Updating Pages project '" + $projectName + "' via Wrangler...")
        Set-Location -LiteralPath $tempDir
        $deployRc = Invoke-WranglerInteractive -Arguments @("pages", "deploy", $pagesDir, "--project-name", $projectName, "--branch", "main")
        if ($deployRc -ne 0) {
            throw "Wrangler pages deploy failed with exit code $deployRc."
        }
    } finally {
        try { Set-Location -LiteralPath $originalLocation -ErrorAction SilentlyContinue } catch {}
        if ($tempDir -and (Test-Path -LiteralPath $tempDir)) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        $tempCleaned = (-not $tempDir) -or (-not (Test-Path -LiteralPath $tempDir))
    }

    $urls = Resolve-DeployedUrls -TargetType "pages" -ProjectName $projectName
    Show-DeploymentSummary `
        -ActionLabel "Updated Cloudflare Pages" `
        -ProjectName $projectName `
        -ReleaseTag $releaseInfo.TagName `
        -BaseUrl $urls.BaseUrl `
        -PreviewUrl $urls.PreviewUrl `
        -PanelPath $panelPath `
        -TempCleaned $tempCleaned
}

# ==============================================================================
# Main Menu Loop & Entrypoint
# ==============================================================================
function Show-MainMenu {
    Write-Host ""
    Write-Host ("  " + $script:C_BOLD + $script:C_WHITE + "Main Menu:" + $script:C_RESET)
    Write-Host ("    [" + $script:C_CYAN + "1" + $script:C_RESET + "] Install")
    Write-Host ("    [" + $script:C_CYAN + "2" + $script:C_RESET + "] Update")
    Write-Host ("    [" + $script:C_YELLOW + "3" + $script:C_RESET + "] Switch/Re-login ")
    Write-Host ("    [" + $script:C_GRAY + "4" + $script:C_RESET + "] Exit")
    Write-Host ""
}

function Invoke-InstallSubmenu {
    while ($true) {
        if ($script:IsInteractive) {
            try { Clear-Host } catch {}
        }
        Show-StaticBanner -IncludeStatus
        Write-Host ""
        Write-Host ("  " + $script:C_BOLD + $script:C_WHITE + "Install:" + $script:C_RESET)
        Write-Host ("    [" + $script:C_CYAN + "1" + $script:C_RESET + "] Worker")
        Write-Host ("    [" + $script:C_CYAN + "2" + $script:C_RESET + "] Pages")
        Write-Host ("    [" + $script:C_GRAY + "0" + $script:C_RESET + "] Back to Main Menu")
        Write-Host ""

        $sub = ""
        try {
            $sub = (Read-Host "  Choose an option [0-2]").Trim()
        } catch {
            return
        }

        switch ($sub) {
            "1" {
                Invoke-InstallWorker
                Pause-ReturnToMenu
                return
            }
            "2" {
                Invoke-InstallPages
                Pause-ReturnToMenu
                return
            }
            "0" {
                return
            }
            default {
                Write-Err "Invalid option '$sub'. Please enter 0, 1, or 2."
                Start-Sleep -Milliseconds 900
            }
        }
    }
}

function Invoke-UpdateSubmenu {
    while ($true) {
        if ($script:IsInteractive) {
            try { Clear-Host } catch {}
        }
        Show-StaticBanner -IncludeStatus
        Write-Host ""
        Write-Host ("  " + $script:C_BOLD + $script:C_WHITE + "Update:" + $script:C_RESET)
        Write-Host ("    [" + $script:C_CYAN + "1" + $script:C_RESET + "] Worker")
        Write-Host ("    [" + $script:C_CYAN + "2" + $script:C_RESET + "] Pages")
        Write-Host ("    [" + $script:C_GRAY + "0" + $script:C_RESET + "] Back to Main Menu")
        Write-Host ""

        $sub = ""
        try {
            $sub = (Read-Host "  Choose an option [0-2]").Trim()
        } catch {
            return
        }

        switch ($sub) {
            "1" {
                Invoke-UpdateWorker
                Pause-ReturnToMenu
                return
            }
            "2" {
                Invoke-UpdatePages
                Pause-ReturnToMenu
                return
            }
            "0" {
                return
            }
            default {
                Write-Err "Invalid option '$sub'. Please enter 0, 1, or 2."
                Start-Sleep -Milliseconds 900
            }
        }
    }
}

function Start-VaslWizard {
    Show-AnimatedBanner
    Initialize-Prerequisites
    [void](Initialize-CloudflareAuth)

    while ($true) {
        if ($script:IsInteractive) {
            try { Clear-Host } catch {}
        }
        Show-StaticBanner -IncludeStatus
        Show-MainMenu

        $selection = ""
        try {
            $selection = (Read-Host "  Choose an option [1-4]").Trim()
        } catch {
            # EOF / closed stdin
            break
        }

        try {
            switch ($selection) {
                "1" {
                    Invoke-InstallSubmenu
                }
                "2" {
                    Invoke-UpdateSubmenu
                }
                "3" {
                    Invoke-SwitchAccountMenu
                    Pause-ReturnToMenu
                }
                "4" {
                    Write-Host ""
                    Write-Info "Exiting Vasl Wizard. Goodbye!"
                    Write-Host ""
                    return
                }
                default {
                    Write-Err "Invalid option '$selection'. Please enter a number from 1 to 4."
                    Start-Sleep -Milliseconds 900
                }
            }
        } catch {
            Write-Host ""
            Write-Err ("Operation failed: " + $_.Exception.Message)
            Pause-ReturnToMenu
        }
    }
}

Start-VaslWizard

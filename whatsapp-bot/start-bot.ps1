$ErrorActionPreference = "Stop"

$botDirectory = $PSScriptRoot
$envPath = Join-Path $botDirectory ".env"
$examplePath = Join-Path $botDirectory ".env.example"

if (-not (Test-Path -LiteralPath $envPath)) {
    if (-not (Test-Path -LiteralPath $examplePath)) {
        Write-Error "The .env.example file is missing."
        exit 1
    }
    Copy-Item -LiteralPath $examplePath -Destination $envPath
}

$envLines = New-Object 'System.Collections.Generic.List[string]'
foreach ($line in [System.IO.File]::ReadAllLines($envPath)) {
    $envLines.Add($line)
}

function Get-EnvValue {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [string]$Name
    )

    $pattern = '^\s*' + [regex]::Escape($Name) + '\s*=(.*)$'
    foreach ($line in $Lines) {
        $match = [regex]::Match($line, $pattern)
        if ($match.Success) {
            $value = $match.Groups[1].Value.Trim()
            if ($value.Length -ge 2 -and
                (($value.StartsWith('"') -and $value.EndsWith('"')) -or
                    ($value.StartsWith("'") -and $value.EndsWith("'")))) {
                $value = $value.Substring(1, $value.Length - 2)
            }
            return $value
        }
    }

    return $null
}

function Test-Placeholder {
    param(
        [string]$Name,
        [AllowNull()]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $true
    }

    switch ($Name) {
        "SUPABASE_URL" {
            return $Value -match "YOUR_PROJECT_REF|replace-"
        }
        "SUPABASE_SERVICE_ROLE_KEY" {
            return $Value -match "^(set-this-only|replace-|your[-_])"
        }
        default {
            return $Value -match "^(replace-|your[-_])"
        }
    }
}

function Set-EnvValue {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [string]$Name,
        [string]$Value
    )

    $pattern = '^\s*' + [regex]::Escape($Name) + '\s*='
    for ($index = 0; $index -lt $Lines.Count; $index++) {
        if ($Lines[$index] -match $pattern) {
            $Lines[$index] = "$Name=$Value"
            return
        }
    }

    $Lines.Add("$Name=$Value")
}

function New-RandomHex {
    $bytes = New-Object byte[] 32
    $generator = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $generator.GetBytes($bytes)
    }
    finally {
        $generator.Dispose()
    }

    return [System.BitConverter]::ToString($bytes).Replace("-", "").ToLowerInvariant()
}

foreach ($name in @("BOT_API_KEY", "SESSION_ENCRYPTION_KEY")) {
    $value = Get-EnvValue -Lines $envLines -Name $name
    if (Test-Placeholder -Name $name -Value $value) {
        Set-EnvValue -Lines $envLines -Name $name -Value (New-RandomHex)
    }
}

$missingVariables = New-Object 'System.Collections.Generic.List[string]'
foreach ($name in @("SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY")) {
    $value = Get-EnvValue -Lines $envLines -Name $name
    if (Test-Placeholder -Name $name -Value $value) {
        $missingVariables.Add($name)
    }
}

[System.IO.File]::WriteAllLines(
    $envPath,
    $envLines.ToArray(),
    (New-Object System.Text.UTF8Encoding($false))
)

if ($missingVariables.Count -gt 0) {
    Write-Output "Missing required variables: $($missingVariables -join ', ')"
    exit 1
}

$nodeCommand = Get-Command node.exe -ErrorAction SilentlyContinue
$npmCommand = Get-Command npm.cmd -ErrorAction SilentlyContinue
if (-not $nodeCommand -or -not $npmCommand) {
    Write-Error "Node.js 22+ and npm are required."
    exit 1
}

$nodeVersion = & $nodeCommand.Source --version 2>$null
if ($LASTEXITCODE -ne 0 -or $nodeVersion -notmatch '^v(?<major>\d+)\.') {
    Write-Error "Unable to determine the Node.js version."
    exit 1
}
if ([int]$Matches.major -lt 22) {
    Write-Error "Node.js 22 or newer is required."
    exit 1
}

Push-Location $botDirectory
try {
    & $npmCommand.Source install
    if ($LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
    }

    $env:SHOW_WHATSAPP_QR = "false"
    & $npmCommand.Source start
    exit $LASTEXITCODE
}
finally {
    Pop-Location
}

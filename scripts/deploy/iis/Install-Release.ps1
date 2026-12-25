#Requires -Version 5.1
# Invoked by the local pull task after artifact and migration checks. Never run scripts from the package.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $ReleasePath,
    [Parameter(Mandatory)][string] $ConfigPath,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{40}$')][string] $CommitSha,
    [switch] $CheckOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-LocalDirectory([string] $Path) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or ![IO.Directory]::Exists($Path)) {
        throw 'Use existing absolute paths on the local server.'
    }
    $directory = [IO.DirectoryInfo]::new($Path)
    if (!$directory.Parent) { throw 'A deployment directory cannot be a drive root.' }
    for ($node = $directory; $node; $node = $node.Parent) {
        if ($node.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Use physical directories without junctions or symbolic links.'
        }
    }
    return $directory.FullName.TrimEnd('\')
}

function Assert-ApiConfiguration($Section, $Pool) {
    # The server must pin this override above all JSON files, including Production.local.
    if ($Section.GetAttributeValue('arguments') -match 'ApplyMigrationsOnStartup|--environment') {
        throw 'Remove startup configuration overrides from API command-line arguments.'
    }

    $guard = $false
    $settings = @($Pool.GetCollection('environmentVariables')) + @($Section.GetCollection('environmentVariables'))
    foreach ($setting in $settings) {
        $key = $setting.GetAttributeValue('name')
        $value = $setting.GetAttributeValue('value')
        if ($key -in 'ASPNETCORE_ENVIRONMENT', 'DOTNET_ENVIRONMENT' -and $value -ne 'Production') {
            throw 'Only Production API environments are supported.'
        }
        if ($key -match '^Database(__|:)ApplyMigrationsOnStartup$') {
            if ($value -ne 'false' -or $guard) {
                throw 'Set the API migration override once, to false.'
            }
            $guard = $true
        }
    }
    if (!$guard -or [Environment]::GetEnvironmentVariable('Database__ApplyMigrationsOnStartup', 'Machine')) {
        throw 'Set Database__ApplyMigrationsOnStartup=false only in the API web.config or its IIS pool.'
    }
}

function Test-ServerOwned([string] $Name) {
    # Keep state in place across both install and rollback, including writes during the health check.
    return ($Name -in 'web.config', 'App_Data', 'logs', 'uploads', '.well-known' -or $Name -like 'appsettings*.json')
}

function Get-ReleaseTarget($Manager, [string] $SiteName, [string] $Role, [string] $Assembly) {
    $site = $Manager.Sites[$SiteName]
    if (!$site -or $site.State -ne 'Started' -or $site.Applications.Count -ne 1) {
        throw "Expected a running, dedicated $Role site."
    }
    $app = $site.Applications['/']
    $pool = $Manager.ApplicationPools[$app.ApplicationPoolName]
    if (!$pool -or $pool.State -ne 'Started' -or $app.VirtualDirectories.Count -ne 1) {
        throw "Expected a running $Role pool and a single physical root."
    }
    foreach ($other in $Manager.Sites) {
        if ($other.Name -eq $SiteName) { continue }
        foreach ($application in $other.Applications) {
            if ($application.ApplicationPoolName -eq $pool.Name) { throw "The $Role pool is shared." }
        }
    }
    $live = Get-LocalDirectory ([Environment]::ExpandEnvironmentVariables($app.VirtualDirectories['/'].PhysicalPath))
    $source = Get-LocalDirectory (Join-Path $ReleasePath $Role)
    foreach ($root in $live, $source) {
        if (![IO.File]::Exists((Join-Path $root $Assembly))) { throw "Unexpected $Role publish folder." }
    }
    if (![IO.File]::Exists((Join-Path $live 'web.config')) -or (Test-Path -LiteralPath (Join-Path $live 'app_offline.htm'))) {
        throw "Missing IIS configuration or maintenance in progress for $Role."
    }
    foreach ($item in Get-ChildItem -LiteralPath $source -Force) {
        if ((Test-ServerOwned $item.Name) -or $item.Name -eq 'app_offline.htm') {
            throw "The $Role package includes server-owned files."
        }
    }
    # Build-WebRelease publishes framework-dependent DLLs without a Windows apphost.
    $section = $Manager.GetWebConfiguration($SiteName).GetSection('system.webServer/aspNetCore')
    if ([IO.Path]::GetFileName($section.GetAttributeValue('processPath')) -notin 'dotnet', 'dotnet.exe' -or
        $section.GetAttributeValue('arguments') -notmatch [regex]::Escape($Assembly)) {
        throw "Configure the $Role IIS site to run dotnet with $Assembly."
    }
    if ($Role -eq 'api') {
        Assert-ApiConfiguration $section $pool
    } elseif (![IO.File]::Exists((Join-Path $source 'wwwroot\OperationsSystem.Blazor.modules.json'))) {
        throw 'Missing published Blazor initializer manifest.'
    }
    return [pscustomobject]@{ Role = $Role; Pool = $pool; Live = $live; Source = $source; BackedUp = $false }
}

function Set-ReleasePoolState($Pool, [string] $Desired) {
    $deadline = [DateTime]::UtcNow.AddSeconds(100)
    while ($Pool.State -ne $Desired) {
        if ([DateTime]::UtcNow -gt $deadline) { throw "Pool did not reach $Desired." }
        if ($Pool.State -eq 'Started' -and $Desired -eq 'Stopped') { [void]$Pool.Stop() }
        if ($Pool.State -eq 'Stopped' -and $Desired -eq 'Started') { [void]$Pool.Start() }
        Start-Sleep -Milliseconds 500
    }
}

function Confirm-WebResponse($Client, [string] $Url, [int] $Expected, [string] $BodyPattern = '') {
    if ($Url.Contains('/negotiate?')) {
        $response = $Client.PostAsync($Url, $null).GetAwaiter().GetResult()
    } else {
        $response = $Client.GetAsync($Url).GetAwaiter().GetResult()
    }
    try {
        if ([int]$response.StatusCode -ne $Expected -or
            ($BodyPattern -and $response.Content.ReadAsStringAsync().GetAwaiter().GetResult() -notmatch $BodyPattern)) {
            throw "Unexpected response on $Url."
        }
    } finally {
        $response.Dispose()
    }
}

function Confirm-ReleaseHealth($Config, [switch] $IncludeMobile) {
    $api = $Config.ApiBaseUrl.TrimEnd('/')
    $portal = $Config.PortalBaseUrl.TrimEnd('/')
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $handler.UseProxy = $false
    $handler.UseCookies = $false
    $client = [Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(10)
    try {
        for ($i = 1; $i -le 4; $i++) {
            try {
                Confirm-WebResponse $client "$api/health/ready" 200 '^Healthy\s*$'
                Confirm-WebResponse $client "$portal/login" 200 '<html\b'
                Confirm-WebResponse $client "$portal/_blazor/initializers" 200 '(?s)^\uFEFF?\s*\[.*\]\s*$'
                Confirm-WebResponse $client "$portal/api/v1/identity/me" 401
                if ($IncludeMobile) {
                    $path = '/hubs/mobile-sync/negotiate?negotiateVersion=1'
                    Confirm-WebResponse $client "$api$path" 401
                    Confirm-WebResponse $client "$portal$path" 401
                }
                return
            } catch {
                if ($i -eq 4) { throw }
                Start-Sleep -Seconds 3
            }
        }
    } finally {
        $client.Dispose()
    }
}

function Move-ReleaseFiles([string] $From, [string] $To) {
    [void][IO.Directory]::CreateDirectory($To)
    foreach ($item in Get-ChildItem -LiteralPath $From -Force) {
        if (Test-ServerOwned $item.Name) { continue }
        # FileInfo/DirectoryInfo.MoveTo uses same-volume renames and refuses to overwrite.
        $item.MoveTo((Join-Path $To $item.Name))
    }
}

function Install-IisRelease($Config, $Api, $Portal, [string] $Backup) {
    if (Test-Path -LiteralPath $Backup) { throw 'Backup destination already exists.' }
    [void][IO.Directory]::CreateDirectory($Backup)
    try {
        foreach ($target in $Portal, $Api) { Set-ReleasePoolState $target.Pool 'Stopped' }
        foreach ($target in $Api, $Portal) {
            Move-ReleaseFiles $target.Live (Join-Path $Backup $target.Role)
            $target.BackedUp = $true
        }
        foreach ($target in $Api, $Portal) {
            Get-ChildItem -LiteralPath $target.Source -Force | Copy-Item -Destination $target.Live -Recurse -Force
        }
        foreach ($target in $Api, $Portal) { Set-ReleasePoolState $target.Pool 'Started' }
        Confirm-ReleaseHealth $Config -IncludeMobile
    } catch {
        $failure = $_
        try {
            # If stopping a pool failed, nothing moved. Restore just the previously running pools.
            foreach ($target in $Portal, $Api) {
                if ($target.BackedUp) { Set-ReleasePoolState $target.Pool 'Stopped' }
            }
            foreach ($target in $Api, $Portal) {
                $original = Join-Path $Backup $target.Role
                if ($target.BackedUp) {
                    Move-ReleaseFiles $target.Live (Join-Path $Backup "failed-$($target.Role)")
                }
                # A partial move during backup also needs to be undone.
                if ([IO.Directory]::Exists($original)) { Move-ReleaseFiles $original $target.Live }
            }
            foreach ($target in $Api, $Portal) { Set-ReleasePoolState $target.Pool 'Started' }
            Confirm-ReleaseHealth $Config
        } catch {
            throw "Deployment and recovery failed. Inspect the IIS pools and $Backup before retrying."
        }
        throw "Deployment failed and the previous sites were restored. $($failure.Exception.Message)"
    }
}

if ($MyInvocation.InvocationName -eq '.') { return } # Load functions for isolated filesystem tests.
Add-Type -AssemblyName System.Net.Http
Add-Type -Path "$env:windir\System32\inetsrv\Microsoft.Web.Administration.dll"
$config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($config.ApiBaseUrl -notmatch '^http://127\.0\.0\.1:\d{1,5}/?$' -or
    $config.PortalBaseUrl -notmatch '^https://[a-z0-9.-]+/?$') {
    throw 'Use the loopback HTTP API origin and the HTTPS portal origin.'
}
$manager = [Microsoft.Web.Administration.ServerManager]::new()
try {
    $api = Get-ReleaseTarget $manager $config.ApiSite 'api' 'OperationsSystem.Api.dll'
    $portal = Get-ReleaseTarget $manager $config.PortalSite 'portal' 'OperationsSystem.Blazor.dll'
    $backupRoot = Get-LocalDirectory $config.BackupRoot
    $paths = @($api.Live, $portal.Live, $backupRoot, (Get-LocalDirectory $ReleasePath))
    foreach ($path in $paths) {
        if ([IO.Path]::GetPathRoot($path) -ne [IO.Path]::GetPathRoot($backupRoot) -or
            @($paths | Where-Object { "$path\".StartsWith("$_\", [StringComparison]::OrdinalIgnoreCase) }).Count -ne 1) {
            throw 'Release, backup and both IIS sites need distinct, non-nested folders on one drive.'
        }
    }
    Confirm-ReleaseHealth $config
    if ($CheckOnly) {
        Write-Output "IIS configuration, package layout and current site health checks passed for $CommitSha."
        return
    }
    $backup = Join-Path $backupRoot "$([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff'))-$CommitSha"
    Install-IisRelease $config $api $portal $backup
    Write-Output "IIS readiness and proxy checks passed. Previous binaries saved to $backup."
} finally {
    $manager.Dispose()
}

# Script-only tests. No IIS, network, database, or elevated privileges required.
. "$PSScriptRoot/Install-Release.ps1" -ReleasePath unused -ConfigPath unused -CommitSha ('a' * 40)

function Set-ReleasePoolState($Pool, $Desired) { $Pool.State = $Desired }
function Confirm-ReleaseHealth($Config, [switch] $IncludeMobile) {
    if ($IncludeMobile) {
        # Simulate an attachment saved while the upgraded pool is online, before rollback.
        [IO.File]::WriteAllText((Join-Path $Config.ApiData 'new.txt'), 'new data')
        if ($Config.FailHealth) { throw 'Simulated failure' }
    }
}
function Assert-File($Root, $Name, $Expected) {
    if ([IO.File]::ReadAllText((Join-Path $Root $Name)) -ne $Expected) { throw "Unexpected $Name." }
}

$base = Join-Path ([IO.Path]::GetTempPath()) "iis-tests-$([guid]::NewGuid())"
try {
    foreach ($scenario in 'success', 'health-failure', 'copy-failure') {
        $root = Join-Path $base $scenario
        $targets = foreach ($role in 'api', 'portal') {
            $live = Join-Path $root $role
            $source = Join-Path $root "new-$role"
            foreach ($dir in $live, $source) {
                [void][IO.Directory]::CreateDirectory((Join-Path $dir 'wwwroot'))
                [IO.File]::WriteAllText((Join-Path $dir 'test.dll'), $dir)
            }
            [IO.File]::WriteAllText((Join-Path $live 'wwwroot/obsolete'), 'old')
            [IO.File]::WriteAllText((Join-Path $source 'wwwroot/current'), 'new')
            [IO.File]::WriteAllText((Join-Path $live 'appsettings.Production.json'), 'server')
            [IO.File]::WriteAllText((Join-Path $live 'web.config'), 'rewrite')
            [void][IO.Directory]::CreateDirectory((Join-Path $live 'App_Data'))
            [IO.File]::WriteAllText((Join-Path $live 'App_Data/original.txt'), 'old data')
            [pscustomobject]@{ Role = $role; Pool = @{State='Started'}; Live = $live; Source = $source; BackedUp = $false }
        }
        if ($scenario -eq 'copy-failure') { $targets[1].Source = Join-Path $root 'missing' }
        $config = @{ ApiData = Join-Path $targets[0].Live 'App_Data'; FailHealth = $scenario -eq 'health-failure' }
        $backup = Join-Path $root 'previous'
        $failed = $false
        try {
            Install-IisRelease $config $targets[0] $targets[1] $backup
        } catch {
            if ($_.Exception.Message -notlike '*previous sites were restored*') { throw }
            $failed = $true
        }
        if ($failed -ne ($scenario -ne 'success')) { throw "Unexpected result in $scenario." }
        foreach ($site in $targets) {
            if ($site.Pool.State -ne 'Started') { throw 'Pool left offline.' }
            Assert-File $site.Live 'web.config' 'rewrite'
            Assert-File $site.Live 'appsettings.Production.json' 'server'
            Assert-File $site.Live 'App_Data/original.txt' 'old data'
            if ($failed) {
                Assert-File $site.Live 'test.dll' $site.Live
                Assert-File $site.Live 'wwwroot/obsolete' 'old'
                if (Test-Path (Join-Path $site.Live 'wwwroot/current')) { throw 'Stale files after rollback.' }
            } else {
                Assert-File $site.Live 'test.dll' $site.Source
                Assert-File $site.Live 'wwwroot/current' 'new'
                Assert-File (Join-Path $backup $site.Role) 'test.dll' $site.Live
                if (Test-Path (Join-Path $site.Live 'wwwroot/obsolete')) { throw 'Stale files after deploy.' }
            }
        }
        if ($scenario -ne 'copy-failure') { Assert-File $config.ApiData 'new.txt' 'new data' }
        Write-Output "PASS $scenario"
    }
} finally {
    if ([IO.Directory]::Exists($base)) { [IO.Directory]::Delete($base, $true) }
}

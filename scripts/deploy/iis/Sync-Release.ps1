#Requires -Version 5.1
# Scheduled locally. The workflow sends data only, never PowerShell commands.
[CmdletBinding()]
param([switch] $CheckOnly, [switch] $SetReadToken)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = 'https://api.github.com/repos/houranigit/NAGS.OperationSystem'
$repositoryId = 1273684766
$workflowId = 301175866 # Existing .github/workflows/ci.yml
$tokenPath = Join-Path $PSScriptRoot 'actions.dpapi'

function Get-MainSha {
    # The repository is public. A dedicated Actions-read token needs no Contents permission.
    $branch = Invoke-RestMethod "$repo/branches/main" -TimeoutSec 30
    if ($branch.name -cne 'main' -or $branch.commit.sha -cnotmatch '^[0-9a-f]{40}$') {
        throw 'Unexpected response for main.'
    }
    return $branch.commit.sha
}

function Get-VerifiedArtifact([string] $Sha) {
    $url = "$repo/actions/workflows/$workflowId/runs?event=push&branch=main&head_sha=$Sha&per_page=1"
    $runs = (Invoke-RestMethod $url -Headers $headers -TimeoutSec 30).workflow_runs
    if (!$runs -or $runs[0].status -ne 'completed' -or $runs[0].conclusion -ne 'success') { return }
    $run = $runs[0]
    if ($run.repository.id -ne $repositoryId -or $run.head_repository.id -ne $repositoryId -or
        $run.workflow_id -ne $workflowId -or $run.path -cne '.github/workflows/ci.yml' -or
        $run.event -cne 'push' -or $run.head_branch -cne 'main' -or $run.head_sha -cne $Sha) {
        throw 'Workflow is not a main push to the configured repository.'
    }
    $name = "iis-$Sha-$($run.run_attempt)"
    $url = "$repo/actions/runs/$($run.id)/artifacts?name=$name"
    $response = Invoke-RestMethod $url -Headers $headers -TimeoutSec 30
    if ($response.total_count -ne 1) { throw 'No unique IIS package for this attempt.' }
    $file = $response.artifacts[0]
    if ($file.expired -or $file.name -cne $name -or $file.workflow_run.id -ne $run.id -or
        $file.workflow_run.head_sha -cne $Sha -or $file.workflow_run.repository_id -ne $repositoryId -or
        $file.digest -cnotmatch '^sha256:[0-9a-f]{64}$' -or $file.size_in_bytes -gt 512MB) {
        throw 'Expired or unexpected GitHub artifact.'
    }
    return $file
}

function Save-Artifact($Artifact, [string] $Path) {
    # HttpClient clears the Authorization header when GitHub redirects to blob storage.
    $client = [Net.Http.HttpClient]::new()
    try {
        $client.Timeout = [TimeSpan]::FromMinutes(5)
        $client.DefaultRequestHeaders.Add('User-Agent', 'NAGS-Deploy')
        $client.DefaultRequestHeaders.Add('Authorization', $headers.Authorization)
        $url = "$repo/actions/artifacts/$($Artifact.id)/zip"
        $stream = $client.GetStreamAsync($url).GetAwaiter().GetResult()
        try {
            $output = [IO.File]::Create($Path)
            try { $stream.CopyTo($output) } finally { $output.Dispose() }
        } finally { $stream.Dispose() }
    } finally { $client.Dispose() }
}

function Expand-VerifiedPackage($Artifact, [string] $Zip, [string] $Folder, [string] $Sha, [string] $Fingerprint) {
    if ((Get-Item -LiteralPath $Zip).Length -ne $Artifact.size_in_bytes -or
        "sha256:$((Get-FileHash -Algorithm SHA256 -LiteralPath $Zip).Hash)" -ne $Artifact.digest) {
        throw 'Downloaded package digest or length mismatch.'
    }
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $total = 0L
        foreach ($entry in $archive.Entries) {
            $name = $entry.FullName
            $total += $entry.Length
            if ($total -gt 1GB -or $name -cnotmatch '^(release\.json$|(api|portal)/)' -or
                $name -match '[:\\]|(^|/)\.{1,2}(/|$)|[. ](/|$)|//') {
                throw 'Invalid package layout or size.'
            }
        }
    } finally { $archive.Dispose() }
    [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $Folder)
    $manifest = Get-Content -Raw -LiteralPath (Join-Path $Folder 'release.json') | ConvertFrom-Json
    if ($manifest.commitSha -cne $Sha) { throw 'Package commit mismatch.' }
    if ($Fingerprint -cnotmatch '^[0-9a-f]{64}$' -or $manifest.migrationFingerprint -cne $Fingerprint) {
        throw 'Database migration files changed. Review and apply compatible changes separately before updating the baseline.'
    }
}

function Invoke-Deployment {
    $configPath = Join-Path $PSScriptRoot 'config.json'
    $settings = Get-Content -Raw -LiteralPath $configPath -Encoding UTF8 | ConvertFrom-Json
    $current = Join-Path $PSScriptRoot 'deployed.txt'
    $ready = Join-Path $PSScriptRoot 'ready.txt'
    $hold = Join-Path $PSScriptRoot 'hold.txt'
    if ($CheckOnly) {
        if (Test-Path -LiteralPath $ready) { Remove-Item -LiteralPath $ready }
    } elseif (Test-Path -LiteralPath $hold) {
        throw 'Deployment on hold. Inspect deployment.log and IIS before removing hold.txt.'
    }
    $sha = Get-MainSha
    if (!$CheckOnly -and (Test-Path -LiteralPath $current) -and (Get-Content -LiteralPath $current) -ceq $sha) { return }
    $artifact = Get-VerifiedArtifact $sha
    if (!$artifact) {
        if ($CheckOnly) { throw 'The current main push has not passed CI.' }
        return
    }
    if ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($PSScriptRoot)).AvailableFreeSpace -lt 3GB) {
        throw 'Insufficient space for a staged release and backup.'
    }
    $stage = Join-Path $PSScriptRoot ([guid]::NewGuid().ToString('N'))
    $zip = Join-Path $stage 'package.zip'
    $release = Join-Path $stage 'package'
    [void][IO.Directory]::CreateDirectory($stage)
    try {
        Save-Artifact $artifact $zip
        Expand-VerifiedPackage $artifact $zip $release $sha $settings.MigrationFingerprint
        if ((Get-MainSha) -cne $sha) { throw 'main advanced during staging. Skipping stale release.' }
        $installer = Join-Path $PSScriptRoot 'Install-Release.ps1'
        if ($CheckOnly) {
            & $installer -ReleasePath $release -ConfigPath $configPath -CommitSha $sha -CheckOnly
            [IO.File]::WriteAllText($ready, $sha)
        } else {
            if (!(Test-Path -LiteralPath $ready)) { throw 'Run initial -CheckOnly before enabling deployment.' }
            if (!(Test-Path -LiteralPath $current) -and (Get-Content -LiteralPath $ready) -cne $sha) {
                throw 'First deployment must match the dry run. Run -CheckOnly again.'
            }
            # Preserve the hold even across host shutdown or a failed rollback.
            [IO.File]::WriteAllText($hold, $sha)
            & $installer -ReleasePath $release -ConfigPath $configPath -CommitSha $sha
            [IO.File]::WriteAllText($current, $sha)
            Remove-Item -LiteralPath $hold
        }
    } finally {
        [IO.Directory]::Delete($stage, $true)
    }
}

if ($MyInvocation.InvocationName -eq '.') { return }
Add-Type -AssemblyName System.Security
Add-Type -AssemblyName System.Net.Http
Add-Type -AssemblyName System.IO.Compression.FileSystem
$scope = [Security.Cryptography.DataProtectionScope]::LocalMachine
$lock = [IO.File]::Open((Join-Path $PSScriptRoot 'deploy.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
$log = Join-Path $PSScriptRoot 'deployment.log'
try {
    if ($SetReadToken) {
        $secret = Read-Host 'Repository Actions read-only token' -AsSecureString
        if (!$secret.Length) { throw 'Empty token.' }
        $plain = [Text.Encoding]::UTF8.GetBytes([Net.NetworkCredential]::new('', $secret).Password)
        try {
            [IO.File]::WriteAllBytes($tokenPath, [Security.Cryptography.ProtectedData]::Protect($plain, $null, $scope))
        } finally { [Array]::Clear($plain, 0, $plain.Length) }
        return
    }
    $plain = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($tokenPath), $null, $scope)
    $headers = @{ Authorization = 'Bearer ' + [Text.Encoding]::UTF8.GetString($plain); Accept = 'application/vnd.github+json' }
    [Array]::Clear($plain, 0, $plain.Length)
    Invoke-Deployment | ForEach-Object {
        Add-Content -LiteralPath $log -Value "$([DateTime]::UtcNow.ToString('s')) $_"
        Write-Output $_
    }
} catch {
    $message = $_.Exception.Message
    if ($message -match 'https?://|Bearer |github_pat_|gh[pousr]_') { $message = 'Request failed. Check connectivity and Actions read permission.' }
    Add-Content -LiteralPath $log -Value "$([DateTime]::UtcNow.ToString('s')) ERROR $message"
    throw $message
} finally { $lock.Dispose() }

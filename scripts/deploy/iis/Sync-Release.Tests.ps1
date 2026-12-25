# Exercise release selection and package verification offline. Never import IIS or open a network connection.
. "$PSScriptRoot/Sync-Release.ps1"
$sha = 'a' * 40
$baseline = 'b' * 64
$headers = @{}
$run = @{
    repository = @{ id = $repositoryId }; head_repository = @{ id = $repositoryId }
    id = 12; workflow_id = $workflowId; path = '.github/workflows/ci.yml'
    head_branch = 'main'; head_sha = $sha; run_attempt = 2; event = 'push'
    status = 'completed'; conclusion = 'success'
}
$file = @{
    id = 100; name = "iis-$sha-2"; expired = $false; digest = 'sha256:' + ('0' * 64); size_in_bytes = 123
    workflow_run = @{ id = 12; head_sha = $sha; repository_id = $repositoryId }
}
function Invoke-RestMethod($Uri, $Headers, $TimeoutSec) {
    if ($Uri -like "*/workflows/$workflowId/runs?event=push&branch=main&head_sha=$sha&per_page=1") {
        return @{ workflow_runs = @($run) }
    }
    if ($Uri -like "*/runs/12/artifacts?name=iis-$sha-2") { return @{total_count = 1; artifacts = @($file)} }
    throw 'Unexpected request.'
}
function Assert-Rejected([scriptblock] $Operation, $Message) {
    try { & $Operation } catch {
        if ($_.Exception.Message -notlike "*$Message*") { throw }
        return
    }
    throw "Expected failure containing $Message."
}
if ((Get-VerifiedArtifact $sha).id -ne 100) { throw 'Missing approved artifact.' }
$run.conclusion = 'failure'
if (Get-VerifiedArtifact $sha) { throw 'Accepted failed run.' }
$run.conclusion = 'success'
$run.event = 'pull_request'
Assert-Rejected { Get-VerifiedArtifact $sha } 'not a main push'
$run.event = 'push'
$file.workflow_run.id = 11
Assert-Rejected { Get-VerifiedArtifact $sha } 'unexpected GitHub artifact'
$file.workflow_run.id = 12
Write-Output 'PASS main push, failed build, PR and artifact provenance'

$root = Join-Path ([IO.Path]::GetTempPath()) "sync-check-$([guid]::NewGuid())"
try {
    $src = Join-Path $root 'source'
    [void][IO.Directory]::CreateDirectory((Join-Path $src 'api'))
    [IO.File]::WriteAllText((Join-Path $src 'api/test.dll'), 'test')
    [IO.File]::WriteAllText((Join-Path $src 'release.json'), (@{commitSha=$sha; migrationFingerprint=$baseline} | ConvertTo-Json))
    $zip = Join-Path $root 'test.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($src, $zip)
    $file.size_in_bytes = (Get-Item -LiteralPath $zip).Length
    Assert-Rejected { Expand-VerifiedPackage $file $zip "$root/bad" $sha $baseline } 'digest'
    $file.digest = 'sha256:' + (Get-FileHash $zip).Hash.ToLowerInvariant()
    Assert-Rejected { Expand-VerifiedPackage $file $zip "$root/baseline" $sha ('c' * 64) } 'migration'
    Assert-Rejected { Expand-VerifiedPackage $file $zip "$root/stale" ('d' * 40) $baseline } 'commit mismatch'
    Expand-VerifiedPackage $file $zip "$root/good" $sha $baseline
    if (!(Test-Path -LiteralPath "$root/good/api/test.dll")) { throw 'Valid package not extracted.' }
    Write-Output 'PASS archive digest, approved migrations, commit and extraction'
} finally {
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root, $true) }
}

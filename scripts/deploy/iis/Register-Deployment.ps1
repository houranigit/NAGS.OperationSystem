#Requires -Version 5.1
#Requires -RunAsAdministrator
# Run from the reviewed local bootstrap folder. Prepare first, then run Sync-Release -CheckOnly before -Enable.
[CmdletBinding(DefaultParameterSetName = 'Prepare')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Prepare')]
    [ValidatePattern('^[a-fA-F0-9]{64}$')][string] $MigrationFingerprint,
    [Parameter(Mandatory, ParameterSetName = 'Enable')][switch] $Enable
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = 'C:\ProgramData\NAGS-Deploy'
$task = 'NAGS-AutoDeploy'
$files = 'Install-Release.ps1', 'Sync-Release.ps1'
$owners = 'S-1-5-32-544', 'S-1-5-18' # Administrators and SYSTEM
$os = Get-CimInstance Win32_OperatingSystem
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess -or
    $os.ProductType -ne 3 -or [int]$os.BuildNumber -lt 26100) {
    throw 'Use elevated 64-bit Windows PowerShell 5.1 on the Windows Server 2025 host.'
}
if (Get-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction SilentlyContinue) {
    throw 'The deployment task already exists. Do not overwrite a running installation.'
}

function Assert-PrivatePath([string] $Path) {
    $item = Get-Item -LiteralPath $Path -Force
    $acl = $item.GetAccessControl()
    $sid = [Security.Principal.SecurityIdentifier]
    $allowedOwners = $owners + [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        $acl.GetOwner($sid).Value -notin $allowedOwners -or
        ($acl.GetAccessRules($true, $true, $sid) | Where-Object { $_.IdentityReference.Value -notin $owners })) {
        throw 'Expected a private deployment path owned by SYSTEM or Administrators.'
    }
}

if ($PSCmdlet.ParameterSetName -eq 'Enable') {
    if (!$Enable) { throw 'Specify -Enable to register the task.' }
    Assert-PrivatePath $root
    foreach ($name in ($files + 'config.json' + 'ready.txt' + 'Backups' + 'actions.dpapi')) {
        Assert-PrivatePath (Join-Path $root $name)
    }
    if ([IO.File]::ReadAllText("$root\ready.txt").Trim() -notmatch '^[a-f0-9]{40}$') {
        throw 'Complete a successful Sync-Release.ps1 -CheckOnly before enabling.'
    }
    foreach ($name in $files) {
        if ((Get-FileHash -LiteralPath "$root\$name").Hash -ne (Get-FileHash -LiteralPath "$PSScriptRoot\$name").Hash) {
            throw 'The installed scripts differ from the reviewed bootstrap files.'
        }
    }
    $action = New-ScheduledTaskAction -Execute "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" `
        -WorkingDirectory $root -Argument "-NoProfile -NonInteractive -File $root\Sync-Release.ps1"
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $trigger = New-ScheduledTaskTrigger -Once -At ([DateTime]::Now.AddMinutes(1)) -RepetitionInterval ([TimeSpan]::FromMinutes(3))
    $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable
    Register-ScheduledTask -TaskName $task -Action $action -Trigger $trigger -Principal $principal -Settings $settings
    return
}

if ((Test-Path -LiteralPath $root) -or ((Get-Item -LiteralPath 'C:\ProgramData' -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'A fresh, physical deployment directory is required.'
}
foreach ($name in $files) {
    $script = Get-Item -LiteralPath "$PSScriptRoot\$name"
    if ($script.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Use reviewed local scripts.' }
    [void][scriptblock]::Create([IO.File]::ReadAllText($script.FullName))
}
$config = [ordered]@{
    ApiSite = 'OperationsSystem-API'
    PortalSite = 'OperationsSystem-Portal'
    ApiBaseUrl = 'http://127.0.0.1:5211'
    PortalBaseUrl = 'https://operation.nags-ksa.com'
    BackupRoot = "$root\Backups"
    MigrationFingerprint = $MigrationFingerprint.ToLowerInvariant()
}

Add-Type -Path "$env:windir\System32\inetsrv\Microsoft.Web.Administration.dll"
$manager = [Microsoft.Web.Administration.ServerManager]::new()
try {
    # Validate both existing sites before any changes. The CI artifact contains DLLs without apphosts.
    foreach ($role in 'Portal', 'Api') {
        $site = $manager.Sites[$config["${role}Site"]]
        if (!$site -or $site.State -ne 'Started' -or $site.Applications.Count -ne 1) { throw "Check the $role site." }
        $pool = $manager.ApplicationPools[$site.Applications['/'].ApplicationPoolName]
        if (!$pool -or $pool.State -ne 'Started') { throw "Check the $role pool." }
        foreach ($other in $manager.Sites) {
            foreach ($application in $other.Applications) {
                if ($other.Name -ne $site.Name -and $application.ApplicationPoolName -eq $pool.Name) {
                    throw "The $role pool must be dedicated."
                }
            }
        }
        $section = $manager.GetWebConfiguration($site.Name).GetSection('system.webServer/aspNetCore')
        $assembly = if ($role -eq 'Api') { 'OperationsSystem.Api.dll' } else { 'OperationsSystem.Blazor.dll' }
        if ([IO.Path]::GetFileName($section.GetAttributeValue('processPath')) -notin 'dotnet', 'dotnet.exe' -or
            $section.GetAttributeValue('arguments') -notmatch [regex]::Escape($assembly)) {
            throw "Expected dotnet with $assembly in the $role web.config."
        }
        if ($role -eq 'Api') { $apiPool = $pool; $apiSection = $section }
    }

    # Stage a single API-specific override in IIS.
    $key = 'Database__ApplyMigrationsOnStartup'
    $variables = $apiPool.GetCollection('environmentVariables')
    $existing = @((@($variables) + @($apiSection.GetCollection('environmentVariables'))) | Where-Object {
        $_.GetAttributeValue('name') -match '^Database(__|:)ApplyMigrationsOnStartup$'
    })
    if ($existing.Count -gt 1 -or [Environment]::GetEnvironmentVariable($key, 'Machine') -or
        $apiSection.GetAttributeValue('arguments') -match 'ApplyMigrationsOnStartup|--environment') {
        throw 'Resolve conflicting API configuration overrides before preparation.'
    }
    if (!$existing.Count) {
        $entry = $variables.CreateElement('add')
        $entry.SetAttributeValue('name', $key)
        $entry.SetAttributeValue('value', 'false')
        $variables.Add($entry)
    } elseif ($existing[0].GetAttributeValue('value') -ne 'false') {
        $existing[0].SetAttributeValue('value', 'false')
    }

    $security = [Security.AccessControl.DirectorySecurity]::new()
    $security.SetAccessRuleProtection($true, $false)
    $security.SetOwner([Security.Principal.SecurityIdentifier]::new($owners[0]))
    foreach ($owner in $owners) {
        $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
            [Security.Principal.SecurityIdentifier]::new($owner), 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
    }
    [void][IO.Directory]::CreateDirectory($root, $security)
    Assert-PrivatePath $root
    [void][IO.Directory]::CreateDirectory($config.BackupRoot)
    foreach ($name in $files) {
        [IO.File]::Copy("$PSScriptRoot\$name", "$root\$name")
        Assert-PrivatePath "$root\$name"
    }
    [IO.File]::WriteAllText("$root\config.json", ($config | ConvertTo-Json))
    $manager.CommitChanges()
    Write-Output "Prepared $root. Provision access and run Sync-Release.ps1 -CheckOnly before enabling."
} finally {
    $manager.Dispose()
}

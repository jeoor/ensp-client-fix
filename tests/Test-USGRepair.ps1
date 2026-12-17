#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$OriginalFile,
    [string]$OriginalPluginFile
)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$script = Join-Path $root 'Repair-eNSP.ps1'
$tokens=$null; $parseErrors=$null
[void][Management.Automation.Language.Parser]::ParseFile($script,[ref]$tokens,[ref]$parseErrors)
if ($parseErrors.Count) { throw ($parseErrors | Out-String) }

$clientOriginalHash = 'e2cdd4c77eaca23fbc84c9e466e6847988cc42a349df3ede0b65c1c1f8080b7e'
$clientAllHash = '50e64999d0f3e9937fb8131066dd22615eda90c64b7bbdd64d5b4b937d2e4ed7'
$pluginOriginalHash = 'a71b488ed31c038aae39863d47f253de8c7c46c2881f52d7868a83809defa14a'
$pluginPatchedHash = '0b174104d2404a512225331fab3f1a172ea818868ab5f65439ab65fc09ac37ed'
$pluginLegacyPatchedHash = 'c1d410348503a0920c6e00705d9ab7bc54e83e1d1b0538f15001006688551164'
$tempParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$tempRoot = Join-Path $tempParent ('ensp-usg-test-' + [Guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $tempRoot) { throw 'Temporary test directory already exists.' }
$nativePowerShell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'

function Invoke-Fixture([string]$Mode,[string]$Fix,[string]$Target,[bool]$ShouldSucceed) {
    $savedPreference=$ErrorActionPreference
    $ErrorActionPreference='Continue'
    try {
        $output = & $nativePowerShell -NoProfile -ExecutionPolicy Bypass -File $tool `
            -Mode $Mode -Fix $Fix -EnspPath $Target -NoElevation 2>&1
        $exitCode=$LASTEXITCODE
    } finally { $ErrorActionPreference=$savedPreference }
    if ($ShouldSucceed -and $exitCode -ne 0) { throw ($output | Out-String) }
    if (-not $ShouldSucceed -and $exitCode -eq 0) { throw 'An unsafe operation was accepted.' }
    return ($output | Out-String)
}

function Assert-Hash([string]$Path,[string]$ExpectedHash) {
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() -ne $ExpectedHash) {
        throw ('Unexpected file hash: ' + $Path)
    }
}

function New-Fixture([string]$Name) {
    $install=Join-Path $tempRoot $Name
    [void][IO.Directory]::CreateDirectory($install)
    $client=Join-Path $install 'eNSP_Client.exe'
    Copy-Item -LiteralPath $OriginalFile -Destination $client
    $pluginDirectory=Join-Path $install 'plugin\ngfw'
    [void][IO.Directory]::CreateDirectory($pluginDirectory)
    $plugin=Join-Path $pluginDirectory 'NGFW_Plugin.dll'
    Copy-Item -LiteralPath $OriginalPluginFile -Destination $plugin
    return [pscustomobject]@{Install=$install;Client=$client;Plugin=$plugin}
}

$result=[ordered]@{
    Syntax='passed'
    UnknownFileReadOnly='not-run'
    CombinedAll='not-run (requires private OriginalFile and OriginalPluginFile)'
    USGOnly='not-run'
    RetryBranch='not-run'
    IdempotentApply='not-run'
    ReadOnlyCheck='not-run'
    LegacyUpgrade='not-run'
    CorruptBackupRefusal='not-run'
    LockedFileRefusal='not-run'
}
try {
    [void][IO.Directory]::CreateDirectory($tempRoot)
    $toolDirectory=Join-Path $tempRoot 'tool 中文 空格'
    [void][IO.Directory]::CreateDirectory($toolDirectory)
    $tool=Join-Path $toolDirectory 'Repair-eNSP.ps1'
    Copy-Item -LiteralPath $script -Destination $tool

    $unknown=Join-Path $tempRoot 'unsupported.bin'
    [IO.File]::WriteAllBytes($unknown,[byte[]](1,2,3,4))
    $unknownHash=(Get-FileHash -LiteralPath $unknown -Algorithm SHA256).Hash
    foreach ($mode in @('Check','Apply','Restore')) {
        [void](Invoke-Fixture $mode 'USGBootWait' $unknown $false)
        if ((Get-FileHash -LiteralPath $unknown -Algorithm SHA256).Hash -ne $unknownHash) {
            throw 'An unsupported file was modified.'
        }
    }
    if (@(Get-ChildItem -LiteralPath $toolDirectory -Force).Count -ne 1) {
        throw 'Rejected operations created unexpected runtime files.'
    }
    $result.UnknownFileReadOnly='passed'
    Write-Host 'USG option refused unknown files without modification.'

    if ($OriginalFile -and $OriginalPluginFile) {
        Assert-Hash $OriginalFile $clientOriginalHash
        Assert-Hash $OriginalPluginFile $pluginOriginalHash

        $fixture=New-Fixture '合并测试 中文 空格'
        $fileCount=@(Get-ChildItem -LiteralPath $toolDirectory -Recurse -File).Count
        $clientTime=(Get-Item -LiteralPath $fixture.Client).LastWriteTimeUtc.Ticks
        $pluginTime=(Get-Item -LiteralPath $fixture.Plugin).LastWriteTimeUtc.Ticks
        $status=Invoke-Fixture 'Check' 'All' $fixture.Install $true | ConvertFrom-Json
        if ($status.State -ne 'Original' -or $status.VisualEffects -ne 'Original' -or
            $status.Clipboard -ne 'Original' -or $status.USGBootWait -ne 'Original' -or
            @(Get-ChildItem -LiteralPath $toolDirectory -Recurse -File).Count -ne $fileCount -or
            (Get-Item -LiteralPath $fixture.Client).LastWriteTimeUtc.Ticks -ne $clientTime -or
            (Get-Item -LiteralPath $fixture.Plugin).LastWriteTimeUtc.Ticks -ne $pluginTime) {
            throw 'Combined Check was not read-only or returned the wrong state.'
        }
        $result.ReadOnlyCheck='passed'

        $applied=Invoke-Fixture 'Apply' 'All' $fixture.Install $true | ConvertFrom-Json
        Assert-Hash $fixture.Client $clientAllHash
        Assert-Hash $fixture.Plugin $pluginPatchedHash
        if (-not $applied.Backup -or -not $applied.PluginBackup -or
            -not (Test-Path -LiteralPath $applied.Backup -PathType Leaf) -or
            -not (Test-Path -LiteralPath $applied.PluginBackup -PathType Leaf)) {
            throw 'Combined Apply did not create both backups.'
        }
        $result.CombinedAll='passed'

        $clientTime=(Get-Item -LiteralPath $fixture.Client).LastWriteTimeUtc.Ticks
        $pluginTime=(Get-Item -LiteralPath $fixture.Plugin).LastWriteTimeUtc.Ticks
        [void](Invoke-Fixture 'Apply' 'All' $fixture.Install $true)
        if ((Get-Item -LiteralPath $fixture.Client).LastWriteTimeUtc.Ticks -ne $clientTime -or
            (Get-Item -LiteralPath $fixture.Plugin).LastWriteTimeUtc.Ticks -ne $pluginTime) {
            throw 'Repeated Apply rewrote a target.'
        }
        $result.IdempotentApply='passed'

        [void](Invoke-Fixture 'Restore' 'All' $fixture.Install $true)
        Assert-Hash $fixture.Client $clientOriginalHash
        Assert-Hash $fixture.Plugin $pluginOriginalHash

        [void](Invoke-Fixture 'Apply' 'USGBootWait' $fixture.Install $true)
        Assert-Hash $fixture.Client $clientOriginalHash
        Assert-Hash $fixture.Plugin $pluginPatchedHash
        $result.USGOnly='passed'

        [byte[]]$patched=[IO.File]::ReadAllBytes($fixture.Plugin)
        if ($patched[0x61B8] -ne 0x74 -or $patched[0x61B9] -ne 0x55 -or
            [BitConverter]::ToString($patched,0x620F,6) -ne 'FF-15-10-15-04-10' -or
            [BitConverter]::ToString($patched,0x6215,7) -ne '3D-4C-27-00-00-75-0B' -or
            [BitConverter]::ToString($patched,0x621C,6) -ne '8B-8E-94-04-00-00' -or
            [BitConverter]::ToString($patched,0x6222,5) -ne 'E9-D8-FF-FF-FF' -or
            [BitConverter]::ToString($patched,0x5935A,4) -ne '00-00-00-00' -or
            [BitConverter]::ToString($patched,0x59358,2) -ne '11-32') {
            throw 'Patched branch bytes do not match the expected timeout retry.'
        }
        $displacement=[int]$patched[0x621B]
        if ($displacement -ge 128) { $displacement-=256 }
        if ((0x621C + $displacement) -ne 0x6227) {
            throw 'The non-timeout branch does not reach the failure state.'
        }
        $jumpDisplacement=[BitConverter]::ToInt32($patched,0x6223)
        if ((0x6227 + $jumpDisplacement) -ne 0x61FF) {
            throw 'The timeout branch does not return to the recv call.'
        }
        $result.RetryBranch='passed'

        $pluginApply=Invoke-Fixture 'Apply' 'USGBootWait' $fixture.Install $true | ConvertFrom-Json
        $pluginBackup=$pluginApply.PluginBackup
        if (-not $pluginBackup) {
            $pluginApplyStatus=Invoke-Fixture 'Check' 'USGBootWait' $fixture.Install $true | ConvertFrom-Json
            $pluginBackup=$pluginApplyStatus.PluginBackup
        }
        if (-not $pluginBackup -or -not (Test-Path -LiteralPath $pluginBackup -PathType Leaf)) {
            throw 'USG backup was not recorded.'
        }

        [void](Invoke-Fixture 'Restore' 'USGBootWait' $fixture.Install $true)
        Assert-Hash $fixture.Plugin $pluginOriginalHash
        Assert-Hash $fixture.Client $clientOriginalHash

        $legacyFixture=New-Fixture '旧版补丁升级 中文 空格'
        [byte[]]$legacyPatch=[byte[]](0xFF,0x15,0x10,0x15,0x04,0x10,0x3D,0x4C,0x27,0x00,0x00,
            0x74,0x8E,0xC7,0x46,0x08,0x01,0x00,0x00,0x00,0x88,0x5E,0x04,0xE9,0xF3,0x00,0x00,0x00)
        [byte[]]$legacyBytes=[IO.File]::ReadAllBytes($legacyFixture.Plugin)
        [Buffer]::BlockCopy($legacyPatch,0,$legacyBytes,0x620F,$legacyPatch.Length)
        [IO.File]::WriteAllBytes($legacyFixture.Plugin,$legacyBytes)
        Assert-Hash $legacyFixture.Plugin $pluginLegacyPatchedHash
        $legacyStatus=Invoke-Fixture 'Check' 'USGBootWait' $legacyFixture.Install $true | ConvertFrom-Json
        if ($legacyStatus.USGBootWait -ne 'LegacyBroken') {
            throw 'The legacy broken USG patch was not identified.'
        }
        [void](Invoke-Fixture 'Apply' 'USGBootWait' $legacyFixture.Install $true)
        Assert-Hash $legacyFixture.Plugin $pluginPatchedHash
        [void](Invoke-Fixture 'Restore' 'USGBootWait' $legacyFixture.Install $true)
        Assert-Hash $legacyFixture.Plugin $pluginOriginalHash
        $result.LegacyUpgrade='passed'

        [byte[]]$badBackup=[IO.File]::ReadAllBytes($pluginBackup)
        $badBackup[0]=$badBackup[0] -bxor 1
        [IO.File]::WriteAllBytes($pluginBackup,$badBackup)
        [void](Invoke-Fixture 'Apply' 'USGBootWait' $fixture.Install $false)
        Assert-Hash $fixture.Plugin $pluginOriginalHash
        $result.CorruptBackupRefusal='passed'

        $locked=New-Fixture '独占锁安装目录'
        $lock=[IO.File]::Open($locked.Plugin,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        try { [void](Invoke-Fixture 'Apply' 'USGBootWait' $locked.Install $false) }
        finally { $lock.Dispose() }
        Assert-Hash $locked.Plugin $pluginOriginalHash
        $result.LockedFileRefusal='passed'
    }
    $result | ConvertTo-Json
} finally {
    if (Test-Path -LiteralPath $tempRoot) {
        $resolved=[IO.Path]::GetFullPath((Resolve-Path -LiteralPath $tempRoot).ProviderPath)
        if (-not $resolved.StartsWith($tempParent+'\',[StringComparison]::OrdinalIgnoreCase) -or
            [IO.Path]::GetFileName($resolved) -notmatch '^ensp-usg-test-[a-f0-9]{32}$') {
            throw 'Refusing to clean an unexpected temporary path.'
        }
        $items=@((Get-Item -LiteralPath $resolved -Force))+@(Get-ChildItem -LiteralPath $resolved -Recurse -Force)
        if ($items | Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint}) {
            throw 'Refusing to clean a reparse point.'
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
exit 0

# Production executable/window lifecycle smoke only. No CDP, injected test
# capabilities, test update endpoint, signing or publication. Disposable runner.
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OldZip,
    [string]$CandidateReleaseDirectory,
    [string]$ActivationHelper = 'src-tauri/src/activate-update.ps1'
)
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT' -or $env:MOYANG_DISPOSABLE_RUNNER -ne '1') {
    throw 'Run only on a disposable Windows runner (MOYANG_DISPOSABLE_RUNNER=1).'
}
if (-not $CandidateReleaseDirectory) {
    $pointer = Get-Content -LiteralPath 'release/latest.json' -Raw | ConvertFrom-Json
    $CandidateReleaseDirectory = Join-Path 'release' $pointer.directory
}
$CandidateReleaseDirectory = (Resolve-Path -LiteralPath $CandidateReleaseDirectory).Path
$ActivationHelper = (Resolve-Path -LiteralPath $ActivationHelper).Path
$OldZip = (Resolve-Path -LiteralPath $OldZip).Path
$appName = 'Moyang Reader Next.exe'
$oldVersion = '0.18.1'
$oldZipHash = 'ad239019edb3265f9bccd3d9fedd82ea4a74fc523e4ba83bce2b8bb9a2445172'
function Assert-True($condition, [string]$message) { if (-not $condition) { throw $message } }
function Hash-File([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Assert-Manifest([string]$dir, [string]$version) {
    $m = Get-Content -LiteralPath (Join-Path $dir 'SHA256.json') -Raw | ConvertFrom-Json
    Assert-True ($m.version -ceq $version) "Wrong manifest version: $($m.version)"
    foreach ($name in @($appName, 'moyang-ai-mcp.exe')) {
        Assert-True (@($m.files | Where-Object name -CEQ $name).Count -eq 1) "Manifest lacks $name"
    }
    foreach ($f in $m.files) {
        Assert-True ((-not [IO.Path]::IsPathRooted($f.name)) -and ($f.name -notmatch '(^|[\\/])\.\.([\\/]|$)') -and ($f.name -notmatch ':')) 'Unsafe manifest path'
        $file = Join-Path $dir $f.name
        Assert-True ((Hash-File $file) -ceq $f.sha256) "Hash mismatch: $file"
        Assert-True ((Get-Item -LiteralPath $file).Length -eq $f.bytes) "Size mismatch: $file"
    }
}
function ReaderProcesses {
    @(Get-Process -Name 'Moyang Reader Next','moyang-reader' -ErrorAction SilentlyContinue)
}
Assert-True (@(ReaderProcesses).Count -eq 0) 'A Reader process already exists; no isolated rehearsal is possible.'
Assert-True ((Hash-File $OldZip) -ceq $oldZipHash) 'Wrong or corrupt official 0.18.1 archive.'
$candidateVersion = (Get-Content -LiteralPath (Join-Path $CandidateReleaseDirectory 'SHA256.json') -Raw | ConvertFrom-Json).version
Assert-True ($candidateVersion -match '^\d+\.\d+\.\d+-rc\.\d+$') 'Expected a prerelease candidate.'
Assert-Manifest $CandidateReleaseDirectory $candidateVersion

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ReaderNativeWindow {
    [DllImport("kernel32.dll", SetLastError=true)] public static extern IntPtr OpenProcess(uint access, bool inherit, int id);
    [DllImport("kernel32.dll", SetLastError=true)] public static extern bool GetExitCodeProcess(IntPtr process, out uint status);
    [DllImport("kernel32.dll", SetLastError=true)] public static extern uint WaitForSingleObject(IntPtr process, uint millis);
    [DllImport("kernel32.dll", SetLastError=true)] public static extern bool CloseHandle(IntPtr h);
    [StructLayout(LayoutKind.Sequential)]
    public struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsHungAppWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hWnd, out Rect rect);
}
'@

$root = Join-Path ([IO.Path]::GetTempPath()) ('moyang-real-window-hop-' + [Guid]::NewGuid().ToString('n'))
$existing = Join-Path $root 'existing'
$updateDir = Join-Path $existing 'updates'
$next = Join-Path $updateDir 'candidate'
$library = Join-Path $root 'library'
$doc = Join-Path $library 'synthetic-reading.md'
$entry = Join-Path $existing $appName
$candidateExe = Join-Path $next $appName
$env:MOYANG_DATA_DIR = Join-Path $root 'data'
$env:MOYANG_AI_DATA_DIR = Join-Path $root 'ai'
$env:WEBVIEW2_USER_DATA_FOLDER = Join-Path $root 'webview'
$env:CODEX_HOME = Join-Path $root 'codex'
$env:CLAUDE_CONFIG_DIR = Join-Path $root 'claude'
# This is intentionally not a remote-debugging run.
Remove-Item Env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS -ErrorAction SilentlyContinue
$utf8 = New-Object Text.UTF8Encoding($false)
$stages = New-Object System.Collections.Generic.List[object]
$bodyMarker="LifecycleBody"+[Guid]::NewGuid().ToString("n")
$knownDocument = "# Synthetic rehearsal`n`n$bodyMarker`n`nOriginal bytes must survive activation and rollback.`n"
$recordBody = 'Synthetic cross-version memory: original.'
$updatedBody = 'Synthetic cross-version memory: candidate update.'
$memoryId = $null
$stage = 'fixture setup'
$diagnostic = $null
function Wait-MainWindow([string]$expectedFile,[string]$label,[int]$seconds=75) {
    $expectedFile = [IO.Path]::GetFullPath($expectedFile)
    $deadline = [DateTime]::UtcNow.AddSeconds($seconds)
    $stable = 0
    $observed = @()
    $lastPid = 0
    while ([DateTime]::UtcNow -lt $deadline) {
        $observed = @()
        $qualifying = $false
        foreach ($p in @(ReaderProcesses)) {
            try {
                $p.Refresh()
                $path = $p.Path
                $handle = $p.MainWindowHandle
                $title = $p.MainWindowTitle
                $rect = New-Object ReaderNativeWindow+Rect
                $visible = ($handle -ne [IntPtr]::Zero) -and [ReaderNativeWindow]::IsWindowVisible($handle)
                $geometry = $visible -and [ReaderNativeWindow]::GetClientRect($handle,[ref]$rect)
                $responsive = $visible -and (-not [ReaderNativeWindow]::IsHungAppWindow($handle))
                $w = $rect.Right - $rect.Left; $h = $rect.Bottom - $rect.Top
                $observed += [ordered]@{ pid=$p.Id; path=$path; hwnd=$handle.ToInt64(); title=$title; visible=$visible; width=$w; height=$h; responsive=$responsive }
                if ($path -and $path -ieq $expectedFile -and $title -ceq 'Moyang Reader Next' -and $geometry -and $w -ge 320 -and $h -ge 200 -and $responsive) {
                    $qualifying = $true
                    if ($lastPid -eq $p.Id) { $stable++ } else { $lastPid=$p.Id; $stable=1 }
                    if ($stable -ge 3) {
                        $stages.Add([ordered]@{stage=$label; window=$observed[-1]})
                        Write-Host ("Observed production main window: {0}, pid={1}, HWND={2}, {3}x{4}" -f $label,$p.Id,$handle,$w,$h)
                        return $p
                    }
                    break
                }
            } catch {
                $observed += [ordered]@{ pid=$p.Id; error=$_.Exception.Message }
            }
        }
        if (-not $qualifying) { $stable=0; $lastPid=0 }
        Start-Sleep -Milliseconds 500
    }
    throw ("No qualifying production main window for {0}. Expected {1}. Last observed: {2}" -f $label,$expectedFile,(ConvertTo-Json -InputObject @($observed) -Depth 7 -Compress))
}
function Confirm-Body([Diagnostics.Process]$app,[string]$label) {
    $probeProgram=Join-Path $PSScriptRoot 'test-native-uia-render.ps1'
    $winPS=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $evidence=Join-Path $root ([Guid]::NewGuid().ToString('n')+'.json')
    $argsList=@('-NoProfile','-NonInteractive','-MTA','-File',('"'+$probeProgram+'"'),'-ProbePid',([string]$app.Id),'-ExpectedExe',('"'+$app.Path+'"'),'-Marker',$bodyMarker,'-ProbeReport',('"'+$evidence+'"'),'-TimeoutSeconds','35')
    $watcher=Start-Process -FilePath $winPS -ArgumentList $argsList -NoNewWindow -PassThru
    if (-not $watcher.WaitForExit(55000)) {$watcher.Kill();$watcher.WaitForExit()}
    $verified=$false; $proof=$null
    if (Test-Path -LiteralPath $evidence) {
        $proof=Get-Content -Raw -LiteralPath $evidence | ConvertFrom-Json
        $verified=($proof.result -ceq 'PASS' -and $proof.proof.observed -ceq $bodyMarker)
    }
    $stages.Add([ordered]@{stage=$label;visibleBody=$verified;method=$proof.proof.method;renderBounds=$proof.proof.bounds})
    if (-not $verified){Write-Warning "$label did not prove visible Markdown; continuing the independent data/launch checks."}
}
function Close-MainWindow([Diagnostics.Process]$app,[string]$label) {
    $app.Refresh()
    Assert-True (-not $app.HasExited) "$label exited before a clean close."
    # Retain a read/synchronize process handle before sending WM_CLOSE. .NET's
    # late Get-Process.ExitCode may be null for a non-child process after exit.
    $native=[ReaderNativeWindow]::OpenProcess(0x00101000,$false,$app.Id)
    Assert-True ($native -ne [IntPtr]::Zero) "$label could not open a scoped query/synchronization handle."
    try {
        Assert-True ($app.CloseMainWindow()) "$label could not receive WM_CLOSE."
        $didClose=([ReaderNativeWindow]::WaitForSingleObject($native,30000) -eq 0)
        if (-not $didClose) {
            $image=$app.Path
            Assert-True ($image -and $image.StartsWith($root + [IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) 'Unexpected executable path; will not stop it.'
            $message="$label did not exit in 30 seconds after WM_CLOSE; controlled stop used on isolated test process."
            Write-Warning $message
            $stages.Add([ordered]@{stage=$label;cleanExit=$false;warning=$message})
            $app.Kill();$app.WaitForExit()
        } else {
            [uint32]$processCode=0
            $validCode=[ReaderNativeWindow]::GetExitCodeProcess($native,[ref]$processCode)
            $stages.Add([ordered]@{stage=$label;cleanExit=($validCode -and $processCode -eq 0);confirmedExitCode=$validCode;exitCode=$processCode})
        }
    } finally {$null=[ReaderNativeWindow]::CloseHandle($native)}
    for ($i=0; $i -lt 20 -and @(ReaderProcesses).Count -gt 0; $i++) { Start-Sleep -Milliseconds 250 }
    Assert-True (@(ReaderProcesses).Count -eq 0) "$label left another Reader process."
}
function Start-Reader([string]$exe,[switch]$openFixture) {
    $launchArgs = @()
    if ($openFixture) { $launchArgs += ('"' + $doc + '"') }
    $options = @{FilePath=$exe; WorkingDirectory=(Split-Path -Parent $exe); PassThru=$true}
    if ($launchArgs.Count) { $options.ArgumentList=$launchArgs }
    Start-Process @options
}
function Invoke-Companion([string]$release,[string]$operation,[hashtable]$payload) {
    # Call the shipped MCP executable's native --request CLI; this verifies the
    # real persistence implementation, not a second SQLite fixture or fake MCP.
    $exe = Join-Path $release 'moyang-ai-mcp.exe'
    $in = Join-Path $root ('request-' + [Guid]::NewGuid().ToString('n') + '.json')
    $out = "$in.stdout"; $err = "$in.stderr"
    [IO.File]::WriteAllText($in, ($payload | ConvertTo-Json -Depth 20 -Compress), $utf8)
    $p = Start-Process -FilePath $exe -WorkingDirectory $release -ArgumentList @('--data-dir',('"'+$env:MOYANG_AI_DATA_DIR+'"'),'--request',$operation) -RedirectStandardInput $in -RedirectStandardOutput $out -RedirectStandardError $err -NoNewWindow -PassThru
    if (-not $p.WaitForExit(30000)) { $p.Kill(); $p.WaitForExit(); throw "MCP executable timed out: $operation" }
    Assert-True ($p.ExitCode -eq 0) ("MCP executable failed for {0}: {1}" -f $operation,(Get-Content -LiteralPath $err -Raw))
    Get-Content -LiteralPath $out -Raw -Encoding UTF8 | ConvertFrom-Json
}
function Read-PersistedSettings {
    # The runner's Python stdlib SQLite reads the real database in read-only
    # mode. If no preferences row exists, inspect the valid legacy JSON.
    # Never hide a corrupt database or invalid JSON with another fallback.
    $python = @(Get-Command python -CommandType Application -ErrorAction Stop)[0].Source
    $code = @'
import json
import pathlib
import sqlite3
import sys

root = pathlib.Path(sys.argv[1]).resolve()
database = root / "settings.sqlite"
row = None
if database.is_file():
    with sqlite3.connect(database.as_uri() + "?mode=ro", uri=True, timeout=10) as conn:
        table = conn.execute("SELECT name FROM sqlite_master WHERE type='table' AND name='preferences'").fetchone()
        if table:
            row = conn.execute("SELECT contents FROM preferences WHERE id=1").fetchone()
if row is not None:
    result = dict(source="settings.sqlite preferences id=1", snapshot=json.loads(row[0]))
else:
    result = dict(source="settings.json legacy fallback", snapshot=json.loads((root / "settings.json").read_text(encoding="utf-8-sig")))
print(json.dumps(result, ensure_ascii=True))
'@
    $raw = & $python -c $code $env:MOYANG_DATA_DIR
    Assert-True ($LASTEXITCODE -eq 0) 'Could not read native persisted settings.'
    ($raw -join "`n") | ConvertFrom-Json
}
function Assert-Data([string]$release,[string]$body,[int]$revision,[string]$label) {
    $record = Invoke-Companion $release 'get' @{id=$memoryId}
    Assert-True ($record.id -ceq $memoryId -and $record.body -ceq $body -and $record.revision -eq $revision -and $record.title -ceq 'Synthetic rehearsal memory') "$label lost or changed the real MCP record."
    Assert-True ((Hash-File $doc) -ceq $documentHash) "$label changed the source markdown bytes."
    $persisted = Read-PersistedSettings
    $s = $persisted.snapshot
    Assert-True ($s.format -ceq 'moyang-reader-app-settings' -and $s.version -eq 1 -and $s.theme -ceq 'dark') "$label lost persisted theme or snapshot format."
    Assert-True (($s.preferences.startupUpdateCheck -is [bool]) -and (-not $s.preferences.startupUpdateCheck)) "$label lost explicit disabled startup update setting."
    Assert-True (($s.preferences.autoDownloadUpdates -is [bool]) -and (-not $s.preferences.autoDownloadUpdates)) "$label lost explicit disabled auto-download setting."
    Assert-True ($s.preferences.readingWidth -ceq 'wide') "$label lost persisted reading width."
    $stages.Add([ordered]@{
        stage=$label; recordId=$memoryId; revision=$revision; markdownSha256=$documentHash
        persistedSettings=[ordered]@{source=$persisted.source;theme=$s.theme;startupUpdateCheck=$s.preferences.startupUpdateCheck;autoDownloadUpdates=$s.preferences.autoDownloadUpdates;readingWidth=$s.preferences.readingWidth}
    })
}

try {
    foreach ($dir in @($existing,$library,$env:MOYANG_DATA_DIR,$env:MOYANG_AI_DATA_DIR,$env:WEBVIEW2_USER_DATA_FOLDER,$env:CODEX_HOME,$env:CLAUDE_CONFIG_DIR)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    [IO.File]::WriteAllText($doc,$knownDocument,$utf8)
    $documentHash = Hash-File $doc
    Expand-Archive -LiteralPath $OldZip -DestinationPath $existing
    Assert-Manifest $existing $oldVersion
    $originalHash = Hash-File $entry
    New-Item -ItemType Directory -Path $next -Force | Out-Null
    Copy-Item -Path (Join-Path $CandidateReleaseDirectory '*') -Destination $next -Recurse -Force
    Assert-Manifest $next $candidateVersion
    $candidateHash = Hash-File $candidateExe
    Assert-True ($candidateHash -cne $originalHash) 'Old and candidate executables are identical.'
    # Genuine persisted format, with automatic calls to production update
    # endpoints turned off via the existing normal user preference.
    $settingsFixture = @{format='moyang-reader-app-settings'; version=1; savedAt=1720000000000; theme='dark'; locale='en-US'; preferences=@{startupUpdateCheck=$false; autoDownloadUpdates=$false; readingWidth='wide'; allowRemoteResources=$false}}
    [IO.File]::WriteAllText((Join-Path $env:MOYANG_DATA_DIR 'settings.json'),($settingsFixture | ConvertTo-Json -Depth 8),$utf8)

    $stage = 'official old executable window'
    $started = Start-Reader $entry -openFixture
    $app = Wait-MainWindow $entry $stage
    Confirm-Body $app $stage
    $stage = 'old companion creates real memory'
    $record = Invoke-Companion $existing 'save' @{kind='memory'; title='Synthetic rehearsal memory'; body=$recordBody; sharing='global'; source='synthetic native rehearsal'}
    $memoryId = $record.id
    Assert-True ((-not [string]::IsNullOrWhiteSpace($memoryId)) -and $record.revision -eq 1) 'No first revision receipt from official shipped companion.'
    Assert-Data $existing $recordBody 1 'old persisted data'
    $oldPid = $app.Id
    Close-MainWindow $app 'official old executable'

    $stage = 'real post-download activation helper'
    Copy-Item -LiteralPath $ActivationHelper -Destination (Join-Path $next 'activate-update.ps1')
    [IO.File]::WriteAllText((Join-Path $next 'online-update.json'),(@{version=$candidateVersion;previous_exe=$entry}|ConvertTo-Json),$utf8)
    & powershell.exe -NoProfile -NonInteractive -File (Join-Path $next 'activate-update.ps1') -OldProcessId $oldPid
    Assert-True ($LASTEXITCODE -eq 0) 'The production activation helper failed.'
    $pointerPath = Join-Path $updateDir 'latest.json'
    $switched = Get-Content -LiteralPath $pointerPath -Raw | ConvertFrom-Json
    Assert-True ($switched.directory -ceq 'candidate' -and $switched.version -ceq $candidateVersion) 'Wrong active pointer after activation.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $updateDir 'update-error.txt'))) 'Activation reported an error.'
    $stage = 'candidate window from activation helper'
    $app = Wait-MainWindow $candidateExe $stage
    $stage = 'candidate companion reads old memory and writes new revision'
    Assert-Data $next $recordBody 1 'candidate reads old data'
    $changed = Invoke-Companion $next 'save' @{id=$memoryId;expected_revision=1;kind='memory';title='Synthetic rehearsal memory';body=$updatedBody;sharing='global';source='synthetic native rehearsal';reason='synthetic cross-version edit'}
    Assert-True ($changed.revision -eq 2) 'No second revision receipt from candidate shipped companion.'
    Assert-Data $next $updatedBody 2 'candidate persisted new revision'
    Close-MainWindow $app 'candidate activated executable'

    $stage = 'original main executable forwards to candidate'
    $forwarder = Start-Reader $entry -openFixture
    $app = Wait-MainWindow $candidateExe $stage
    Confirm-Body $app $stage
    Assert-True ($forwarder.WaitForExit(10000) -and $forwarder.ExitCode -eq 0) 'Original entry process did not finish forwarding cleanly.'
    Assert-True ($forwarder.Id -ne $app.Id) 'Expected a new candidate process.'
    Assert-Data $next $updatedBody 2 'forwarded candidate data'
    Close-MainWindow $app 'forwarded candidate'

    $stage = 'documented first-upgrade rollback'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $updateDir 'previous.json'))) 'Expected first-upgrade rollback without previous.json.'
    Move-Item -LiteralPath $pointerPath -Destination (Join-Path $updateDir 'latest-before-rollback.json')
    $started = Start-Reader $entry -openFixture
    $app = Wait-MainWindow $entry $stage
    Confirm-Body $app $stage
    Assert-Data $existing $updatedBody 2 'old companion reads candidate data after rollback'
    Close-MainWindow $app 'rolled-back official executable'
    Assert-Manifest $existing $oldVersion
    Assert-Manifest $next $candidateVersion
    Assert-True ((Hash-File $entry) -ceq $originalHash -and (Hash-File $candidateExe) -ceq $candidateHash) 'Production binary contents changed.'
    $stage = 'complete'
    $closeWarnings=@($stages | Where-Object { ($_.Contains('cleanExit') -and -not $_.cleanExit) -or ($_.Contains('visibleBody') -and -not $_.visibleBody) })
    $outcome=if ($closeWarnings.Count) {'PARTIAL: window/data transitions completed; a close or rendered-content check did not pass'} else {'PASS'}
    [ordered]@{
        result=$outcome; old=$oldVersion; candidate=$candidateVersion; officialZipSha256=$oldZipHash
        verified=$stages
        notTested=@('Pixel or screenshot correctness beyond the visible Markdown accessibility marker','GUI settings or document interactions','MCP stdio protocol (used real shipped CLI)','Live signed remote update delivery','Application signing')
    } | ConvertTo-Json -Depth 10
    if ($closeWarnings.Count) { throw ('Native close or rendering checks not passed: '+$closeWarnings.Count) }
} catch {
    $diagnostic = $_.Exception.Message
    [ordered]@{ result='FAIL'; failedStage=$stage; diagnostic=$diagnostic; observed=$stages; warning='No full upgrade/rollback success is inferred from partial observations.' } | ConvertTo-Json -Depth 10
    throw
} finally {
    # Only clean up processes from the isolated fixture, never real user apps.
    foreach ($p in @(ReaderProcesses)) {
        try {
            if ($p.Path -and $p.Path.StartsWith($root + [IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) {
                $null = $p.CloseMainWindow()
                if (-not $p.WaitForExit(5000)) { $p.Kill(); $p.WaitForExit(5000) | Out-Null }
            }
        } catch { Write-Warning "Fixture process cleanup failed: $($_.Exception.Message)" }
    }
    # Keep the isolated synthetic fixture for runner failure diagnostics. It
    # expires with the disposable runner and never contains personal data.
    Write-Host "Isolated synthetic fixture: $root"
}

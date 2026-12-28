# Run on a disposable Windows desktop runner; all data is synthetic.
# Uses Windows PowerShell 5.1's built-in UI Automation assemblies, not CDP,
# WebDriver, test app capabilities, browser flags, screenshots or keystrokes.
[CmdletBinding(DefaultParameterSetName='Old')]
param(
    [Parameter(Mandatory=$true,ParameterSetName='Old')][string]$OldZip,
    [Parameter(Mandatory=$true,ParameterSetName='Release')][string]$ReleaseDirectory,
    [Parameter(Mandatory=$true,ParameterSetName='Probe')][int]$ProbePid,
    [Parameter(Mandatory=$true,ParameterSetName='Probe')][string]$ExpectedExe,
    [Parameter(Mandatory=$true,ParameterSetName='Probe')][string]$Marker,
    [Parameter(Mandatory=$true,ParameterSetName='Probe')][string]$ProbeReport,
    [ValidateRange(10,120)][int]$TimeoutSeconds=65
)
$ErrorActionPreference='Stop'
if ($env:OS -ne 'Windows_NT' -or $env:MOYANG_DISPOSABLE_RUNNER -ne '1') {
    throw 'Use only a disposable Windows runner (MOYANG_DISPOSABLE_RUNNER=1).'
}
$utf8=New-Object Text.UTF8Encoding($false)
function Assert-True($condition,[string]$message) { if (-not $condition) { throw $message } }
function Sha([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Write-Report([string]$path,$data) {
    [IO.File]::WriteAllText($path,(ConvertTo-Json -InputObject $data -Depth 10),$utf8)
}

if ($PSCmdlet.ParameterSetName -eq 'Probe') {
    # This subprocess is bounded by the parent even if a provider hangs.
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes
    Add-Type -AssemblyName WindowsBase
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ReaderUIANative {
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
}
'@
    function Intersects($r,$window) {
        ($r.Width -gt 0 -and $r.Height -gt 0 -and $window.Width -gt 0 -and $window.Height -gt 0 -and
         $r.Left -lt $window.Right -and $r.Right -gt $window.Left -and
         $r.Top -lt $window.Bottom -and $r.Bottom -gt $window.Top)
    }
    function RectangleEvidence($r) {
        [ordered]@{x=$r.X;y=$r.Y;width=$r.Width;height=$r.Height}
    }
    $closeGuideNames=@(
        'Close getting started guide',
        (-join @([char]0x5173,[char]0x95ed,[char]0x4f7f,[char]0x7528,[char]0x6559,[char]0x7a0b))
    )
    $deadline=[DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $guideInvoked=$false
    $lastWindow=$null
    $lastCount=0
    $lastTypes=@()
    $lastError=$null
    $observedMarker=$null
    $previousPid=0
    $consecutive=0
    $observedWin=$null
    while ([DateTime]::UtcNow -lt $deadline) {
        try {
            $p=Get-Process -Id $ProbePid -ErrorAction Stop
            $p.Refresh()
            $title=$p.MainWindowTitle
            $handle=$p.MainWindowHandle
            $lastWindow=[ordered]@{pid=$p.Id;path=$p.Path;title=$title;hwnd=$handle.ToInt64()}
            Assert-True ($p.Path -ieq $ExpectedExe) 'Unexpected executable process path.'
            if ($title -cne 'Moyang Reader Next' -or $handle -eq [IntPtr]::Zero -or -not [ReaderUIANative]::IsWindowVisible($handle)) {
                Start-Sleep -Milliseconds 500
                continue
            }
            $root=[System.Windows.Automation.AutomationElement]::FromHandle($handle)
            if ($null -eq $root) { throw 'UIA root unavailable for actual main HWND.' }
            $windowRect=$root.Current.BoundingRectangle
            $lastWindow.boundingRect=RectangleEvidence $windowRect
            if ($windowRect.Width -lt 320 -or $windowRect.Height -lt 200) { throw 'Main UIA window geometry too small.' }
            $all=$root.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)
            $lastCount=$all.Count
            $counts=@{}
            $guide=$null
            $match=$null
            foreach ($element in $all) {
                try {
                    $current=$element.Current
                    $kind=$current.ControlType.ProgrammaticName
                    if ($counts.ContainsKey($kind)) { $counts[$kind]++ } else { $counts[$kind]=1 }
                    $rect=$current.BoundingRectangle
                    if ($current.IsOffscreen -or -not (Intersects $rect $windowRect)) { continue }
                    if ($kind -eq 'ControlType.Button' -and $closeGuideNames -ccontains $current.Name) {
                        $guide=$element
                        continue
                    }
                    if ($match) { continue }
                    if ($kind -notin @('ControlType.Text','ControlType.Edit','ControlType.Document','ControlType.Pane','ControlType.Custom')) { continue }
                    # A leaf static-text UIA node can prove the exact body text
                    # is present with positive viewport geometry.
                    if ($kind -eq 'ControlType.Text' -and $current.Name.Trim() -ceq $Marker) {
                        $match=[ordered]@{method='UIA visible Text.Name exact';controlType=$kind;bounds=(RectangleEvidence $rect);providerPid=$current.ProcessId;className=$current.ClassName;observed=$current.Name.Trim()}
                        continue
                    }
                    # For a document/editor text provider, prove the exact
                    # TextRange is visible, not merely present in its backing text.
                    $pattern=$null
                    if ($element.TryGetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern,[ref]$pattern)) {
                        $range=([System.Windows.Automation.TextPattern]$pattern).DocumentRange.FindText($Marker,$false,$false)
                        if ($null -eq $range -or $range.GetText(-1) -cne $Marker) { continue }
                        $rects=$range.GetBoundingRectangles()
                        foreach ($found in $rects) {
                            # .NET TextPatternRange returns individual Rect instances.
                            if (Intersects $found $windowRect) {
                                $match=[ordered]@{method='UIA TextPattern visible exact range';controlType=$kind;bounds=(RectangleEvidence $found);providerPid=$current.ProcessId;className=$current.ClassName;observed=$Marker}
                                break
                            }
                        }
                    }
                } catch {
                    # Stale UIA elements are common while the WebView loads. A
                    # failed read never creates affirmative evidence.
                    $lastError=$_.Exception.Message
                }
            }
            $lastTypes=@($counts.GetEnumerator() | Sort-Object Key | ForEach-Object { [ordered]@{type=$_.Key;count=$_.Value} })
            if ($guide) {
                # Close the actual, semantically identified first-launch dialog.
                # This is a normal read-only smoke fixture interaction.
                if (-not $guideInvoked) {
                    $buttonPattern=$null
                    if ($guide.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$buttonPattern)) {
                        ([System.Windows.Automation.InvokePattern]$buttonPattern).Invoke()
                        $guideInvoked=$true
                    } else {
                        $lastError='Getting-started dialog is visible but does not expose InvokePattern.'
                    }
                }
                $match=$null
            }
            if ($match) {
                if ($previousPid -eq $p.Id) { $consecutive++ } else { $previousPid=$p.Id; $consecutive=1 }
                $observedMarker=$match
                $observedWin=$lastWindow
                if ($consecutive -ge 2) {
                    Write-Report $ProbeReport ([ordered]@{
                        result='PASS'; window=$observedWin; proof=$observedMarker; uiaDescendants=$lastCount; uiaTypes=$lastTypes
                        guideDismissedByInvoke=$guideInvoked; scope='UIA-visible accessible Markdown body only; not a screenshot or pixel/layout assertion.'
                    })
                    exit 0
                }
            } else {
                $consecutive=0;$previousPid=0
            }
        } catch {
            $lastError=$_.Exception.Message
            $consecutive=0;$previousPid=0
        }
        Start-Sleep -Milliseconds 600
    }
    Write-Report $ProbeReport ([ordered]@{
        result='FAIL'; reason='No exact visible UI Automation Markdown body evidence before deadline.'
        window=$lastWindow; uiaDescendants=$lastCount; uiaTypes=$lastTypes; lastError=$lastError; guideDismissedByInvoke=$guideInvoked
        partialMarkerObservation=$observedMarker
    })
    exit 1
}

# Parent controller. Probe modes above never launch apps or change settings.
Assert-True (@(Get-Process -Name 'Moyang Reader Next','moyang-reader' -ErrorAction SilentlyContinue).Count -eq 0) 'Reader already running; refusing to inspect a non-fixture window.'
$root=Join-Path ([IO.Path]::GetTempPath()) ('reader-native-uia-'+[Guid]::NewGuid().ToString('n'))
$package=Join-Path $root 'program'
$documentPath=Join-Path $root 'sample.md'
$reportPath=Join-Path $root 'uia-report.json'
New-Item -ItemType Directory -Path $package -Force | Out-Null
$app=$null
$probe=$null
$version=$null
try {
    if ($PSCmdlet.ParameterSetName -eq 'Old') {
        $oldHash='ad239019edb3265f9bccd3d9fedd82ea4a74fc523e4ba83bce2b8bb9a2445172'
        Assert-True ((Sha $OldZip) -ceq $oldHash) 'Unexpected or corrupt official 0.18.1 ZIP.'
        Expand-Archive -LiteralPath $OldZip -DestinationPath $package
    } else {
        Copy-Item -Path (Join-Path $ReleaseDirectory '*') -Destination $package -Recurse -Force
    }
    $manifest=Get-Content -LiteralPath (Join-Path $package 'SHA256.json') -Raw | ConvertFrom-Json
    $version=$manifest.version
    if ($PSCmdlet.ParameterSetName -eq 'Old') { Assert-True ($version -ceq '0.18.1') 'Wrong old version.' }
    $exe=Join-Path $package 'Moyang Reader Next.exe'
    $appManifest=@($manifest.files | Where-Object { $_.name -ceq 'Moyang Reader Next.exe' })
    Assert-True ($appManifest.Count -eq 1) 'Missing or ambiguous executable manifest entry.'
    Assert-True ((Sha $exe) -ceq $appManifest[0].sha256 -and (Get-Item -LiteralPath $exe).Length -eq $appManifest[0].bytes) 'Executable checksum or size mismatch.'
    foreach ($file in $manifest.files) {
        Assert-True ((-not [IO.Path]::IsPathRooted($file.name)) -and ($file.name -notmatch '(^|[\\/])\.\.([\\/]|$)') -and ($file.name -notmatch ':')) 'Unsafe manifest path.'
        $path=Join-Path $package $file.name
        Assert-True ((Sha $path) -ceq $file.sha256 -and (Get-Item -LiteralPath $path).Length -eq $file.bytes) 'Package manifest mismatch.'
    }
    $env:MOYANG_DATA_DIR=Join-Path $root 'data'
    $env:MOYANG_AI_DATA_DIR=Join-Path $root 'ai'
    $env:WEBVIEW2_USER_DATA_FOLDER=Join-Path $root 'webview'
    $env:CODEX_HOME=Join-Path $root 'codex'
    $env:CLAUDE_CONFIG_DIR=Join-Path $root 'claude'
    Remove-Item Env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS -ErrorAction SilentlyContinue
    foreach ($dir in @($env:MOYANG_DATA_DIR,$env:MOYANG_AI_DATA_DIR,$env:WEBVIEW2_USER_DATA_FOLDER,$env:CODEX_HOME,$env:CLAUDE_CONFIG_DIR)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $snapshot=@{format='moyang-reader-app-settings';version=1;savedAt=1720000000000;theme='light';locale='en-US';preferences=@{startupUpdateCheck=$false;autoDownloadUpdates=$false;allowRemoteResources=$false}}
    [IO.File]::WriteAllText((Join-Path $env:MOYANG_DATA_DIR 'settings.json'),($snapshot|ConvertTo-Json -Depth 8),$utf8)
    # Unique, non-heading prose. Marker never occurs in the filename, path,
    # command-line app arguments, title, settings, or saved workspace metadata.
    $markerText='VisibleBodyProof'+[Guid]::NewGuid().ToString('n')
    [IO.File]::WriteAllText($documentPath,("# Viewport sample`n`n"+$markerText+"`n"),$utf8)
    $documentHash=Sha $documentPath
    $app=Start-Process -FilePath $exe -WorkingDirectory $package -ArgumentList ('"'+$documentPath+'"') -PassThru
    # .NET Framework UIAutomationClient is supplied by Windows and loadable in
    # Windows PowerShell even when the outer runner uses PowerShell 7.
    $winPS=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $arguments=@('-NoProfile','-NonInteractive','-MTA','-File',('"'+$PSCommandPath+'"'),'-ProbePid',([string]$app.Id),'-ExpectedExe',('"'+$exe+'"'),'-Marker',$markerText,'-ProbeReport',('"'+$reportPath+'"'),'-TimeoutSeconds',([string]$TimeoutSeconds))
    $probe=Start-Process -FilePath $winPS -ArgumentList $arguments -NoNewWindow -PassThru
    if (-not $probe.WaitForExit(($TimeoutSeconds+25)*1000)) {
        $probe.Kill()
        $probe.WaitForExit()
        throw 'UIA provider probe hung or exceeded the bounded observation time.'
    }
    Assert-True (Test-Path -LiteralPath $reportPath -PathType Leaf) ("UIA probe returned no report (exit $($probe.ExitCode)).")
    $report=Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $report | Add-Member -NotePropertyName version -NotePropertyValue $version
    $report | Add-Member -NotePropertyName executableSha256 -NotePropertyValue (Sha $exe)
    $report | Add-Member -NotePropertyName markdownSha256 -NotePropertyValue (Sha $documentPath)
    $report | ConvertTo-Json -Depth 10
    Assert-True ((Sha $documentPath) -ceq $documentHash) 'Synthetic Markdown bytes changed.'
    Assert-True ($probe.ExitCode -eq 0 -and $report.result -ceq 'PASS' -and $report.proof.observed -ceq $markerText) 'No verified UIA-visible Markdown rendering evidence.'
} catch {
    [ordered]@{result='FAIL';version=$version;reason=$_.Exception.Message;note='Do not infer a render success from an HWND, native process or file persistence alone.'}|ConvertTo-Json
    throw
} finally {
    if ($probe -and -not $probe.HasExited) { $probe.Kill();$probe.WaitForExit(5000)|Out-Null }
    if ($app -and -not $app.HasExited) {
        $null=$app.CloseMainWindow()
        if (-not $app.WaitForExit(5000)) {
            $app.Kill();$app.WaitForExit(5000)|Out-Null
            Write-Warning 'The synthetic fixture needed forced process cleanup; this does not prove graceful shutdown.'
        }
    }
    Write-Host "Isolated synthetic UIA fixture: $root"
}

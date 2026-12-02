param([Parameter(Mandatory)][string]$BundleDir)
$ErrorActionPreference = 'Stop'

$installers = @(Get-ChildItem -LiteralPath $BundleDir -Filter '*-setup.exe' -File)
if ($installers.Count -ne 1) { throw "Expected one NSIS installer in $BundleDir" }

# NSIS requires /D to be the last argument and its path to be unquoted.
$installDir = Join-Path $env:RUNNER_TEMP ("Gojo 安装 " + [guid]::NewGuid())
$setup = Start-Process -FilePath $installers[0].FullName -ArgumentList "/S /D=$installDir" -PassThru -Wait
if ($setup.ExitCode -ne 0) { throw "Installer exited with $($setup.ExitCode)" }

$app = Join-Path $installDir 'gojo-desktop.exe'
if (-not (Test-Path -LiteralPath $app -PathType Leaf)) { throw "Missing installed application at $app" }
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$nameProperty = [System.Windows.Automation.AutomationElement]::NameProperty
$descendants = [System.Windows.Automation.TreeScope]::Descendants
$pool = [System.Windows.Automation.PropertyCondition]::new($nameProperty, '公共空间')
$register = [System.Windows.Automation.PropertyCondition]::new($nameProperty, '登记本地仓库')
$browse = [System.Windows.Automation.PropertyCondition]::new($nameProperty, '选择文件夹…')
$process = Start-Process -FilePath $app -PassThru
try {
    $deadline = [DateTime]::UtcNow.AddSeconds(60)
    $openedPool = $false
    $openedForm = $false
    do {
        $process.Refresh()
        if ($process.HasExited) { throw "Gojo exited before opening a window" }
        if ($process.MainWindowHandle -ne 0) {
            $window = [System.Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
            if ($openedForm) {
                if ($window.FindFirst($descendants, $browse)) { return }
            } elseif (-not $openedPool) {
                $button = $window.FindFirst($descendants, $pool)
                if ($button -and $button.Current.IsEnabled) {
                    $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                    $openedPool = $true
                }
            } else {
                $button = $window.FindFirst($descendants, $register)
                if ($button -and $button.Current.IsEnabled) {
                    $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                    $openedForm = $true
                }
            }
        }
        Start-Sleep -Milliseconds 250
    } while ([DateTime]::UtcNow -lt $deadline)
    throw 'The installed app did not open the register repository form'
} finally {
    if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
}

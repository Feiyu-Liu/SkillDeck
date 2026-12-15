# Windows PowerShell provides the desktop UI Automation assemblies.
$ErrorActionPreference = 'Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted') { throw 'Hosted runner required.' }
$setup = Get-Item 'dist\installers\skilldeck-0.0.1.1-windows-x64-setup.exe'
if ($setup.VersionInfo.FileDescription -notlike 'SkillDeck Lifecycle Test*') { throw 'Wrong installer identity.' }
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
Add-Type -Name Wizard -Namespace Lifecycle -MemberDefinition @'
[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr window, int message, int wParam, int lParam);
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);
'@
$loader = Start-Process $setup.FullName -ArgumentList '/SP-' -PassThru
try {
  Start-Sleep -Seconds 4
  $wizard = Get-Process | Where-Object MainWindowTitle -like 'Setup - SkillDeck Lifecycle Test*' | Select-Object -First 1
  if (!$wizard) { throw 'Test wizard window unavailable.' }
  $window = [System.Windows.Automation.AutomationElement]::FromHandle($wizard.MainWindowHandle)
  $scope = [System.Windows.Automation.TreeScope]::Descendants
  $name = [System.Windows.Automation.AutomationElement]::NameProperty
  $next = [System.Windows.Automation.PropertyCondition]::new($name, 'Next')
  $tasks = [System.Windows.Automation.PropertyCondition]::new($name, 'Select Additional Tasks')
  # Only advance past directory and Start Menu selection. Never click Install.
  foreach ($page in 1,2) {
    if ($window.FindFirst($scope, $tasks)) { break }
    $button = $window.FindFirst($scope, $next)
    if (!$button) { throw 'Next button unavailable.' }
    [Lifecycle.Wizard]::SendMessage($button.Current.NativeWindowHandle, 0x00F5, 0, 0) | Out-Null
  }
  $bounds = $window.Current.BoundingRectangle
  $image = [System.Drawing.Bitmap]::new([int]$bounds.Width, [int]$bounds.Height)
  $graphics = [System.Drawing.Graphics]::FromImage($image)
  $dc = $graphics.GetHdc()
  try {
    if (![Lifecycle.Wizard]::PrintWindow($wizard.MainWindowHandle, $dc, 2)) { throw 'Cannot capture wizard.' }
  } finally {
    $graphics.ReleaseHdc($dc)
    $graphics.Dispose()
  }
  $image.Save("$PWD\dist\lifecycle\tasks.png", [System.Drawing.Imaging.ImageFormat]::Png)
  $image.Dispose()
} finally {
  if (!$loader.HasExited) { taskkill.exe /PID $loader.Id /T /F | Out-Null }
}

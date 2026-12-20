<# :
@echo off
:: =====================================================================
::  IT Helper by Techvers v5.0 - single file edition
::  This file is a batch launcher with the PowerShell GUI inside it.
::  Double-click it. It asks for Administrator rights.
:: =====================================================================
set "ITH_SELF=%~f0"
set "ITH_RUN=. ([scriptblock]::Create([IO.File]::ReadAllText($env:ITH_SELF, [Text.Encoding]::UTF8)))"
if /i "%~1"=="/selftest" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -Command "%ITH_RUN% -SelfTest"
    exit /b
)
net session >nul 2>&1 || (
    powershell.exe -NoProfile -Command "Start-Process -FilePath $env:ITH_SELF -Verb RunAs"
    exit /b
)
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -Command "%ITH_RUN%"
exit /b
#>
<#
    IT Helper by Techvers v5.0 - GUI Edition
    PowerShell + WPF. Start it with ITHelper.bat (asks for Administrator rights).
    -SelfTest builds every page without showing the window or running any tool.
#>
param(
    [switch]$SelfTest
)

$AppVersion = '5.0'

# ==========================================================
#  RUN AS ADMINISTRATOR
# ==========================================================
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
$IsAdmin   = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $IsAdmin -and -not $SelfTest) {
    # ITH_SELF is set when the tool runs from the single ITHelper.bat file
    $self = $(if ($env:ITH_SELF) { $env:ITH_SELF } else { $PSCommandPath })
    try {
        if ($self -match '\.(bat|cmd)$') {
            Start-Process -FilePath $self -Verb RunAs
        } else {
            Start-Process powershell.exe -Verb RunAs -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden',
                '-File', "`"$self`"")
        }
    } catch { }
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# ==========================================================
#  PATHS AND SETTINGS
# ==========================================================
$Desk    = [Environment]::GetFolderPath('Desktop')
$Docs    = [Environment]::GetFolderPath('MyDocuments')
$LogPath = Join-Path $Desk 'IT_Helper_Log.txt'

$SettingsDir  = Join-Path $env:APPDATA 'ITHelper'
$SettingsFile = Join-Path $SettingsDir 'settings.json'

$script:Lang = 'en'
try {
    if (Test-Path $SettingsFile) {
        $saved = Get-Content $SettingsFile -Raw | ConvertFrom-Json
        if ($saved.Lang -in 'en', 'ar') { $script:Lang = $saved.Lang }
    } elseif ((Get-UICulture).TwoLetterISOLanguageName -eq 'ar') {
        $script:Lang = 'ar'
    }
} catch { }

function Save-Settings {
    try {
        New-Item -ItemType Directory -Force -Path $SettingsDir | Out-Null
        @{ Lang = $script:Lang } | ConvertTo-Json | Set-Content -Path $SettingsFile -Encoding UTF8
    } catch { }
}

# ==========================================================
#  LANGUAGE HELPERS
# ==========================================================
function T([string]$En, [string]$Ar) { if ($script:Lang -eq 'ar') { $Ar } else { $En } }

function Get-Flow {
    if ($script:Lang -eq 'ar') { [System.Windows.FlowDirection]::RightToLeft }
    else { [System.Windows.FlowDirection]::LeftToRight }
}

# Makes Arabic search forgiving (alef forms, taa marbuta, alef maqsura)
function ConvertTo-SearchText([string]$s) {
    if (-not $s) { return '' }
    $s = $s.ToLowerInvariant()
    $s = $s -replace '[أإآ]', 'ا' -replace 'ة', 'ه' -replace 'ى', 'ي'
    $s
}

# ==========================================================
#  BACKGROUND TASK CODE (runs in its own runspace)
#  Everything a tool needs inside the background must be here.
# ==========================================================
$script:Prelude = @'
$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

function Say([string]$En, [string]$Ar)  { if ($Lang -eq 'ar') { $Ar } else { $En } }
function OK([string]$En, [string]$Ar)   { '[OK] ' + (Say $En $Ar) }
function ERR([string]$En, [string]$Ar)  { '[ERROR] ' + (Say $En $Ar) }
function WARN([string]$En, [string]$Ar) { '[WARN] ' + (Say $En $Ar) }

function Write-Log([string]$Message) {
    try {
        Add-Content -LiteralPath $LogPath -Encoding UTF8 -Value ('[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message)
    } catch { }
}

function ConvertFrom-Secure([Security.SecureString]$Secure) {
    if (-not $Secure -or $Secure.Length -eq 0) { return '' }
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}

# Runs a console program and returns clean lines.
# Handles progress bars (\r), UTF-16 output (sfc) and never waits for keyboard input.
function Invoke-Native {
    param([string]$File, [string[]]$Arguments = @(), [string]$InputText = $null)
    & {
        if ($InputText) { $InputText | & $File @Arguments 2>&1 }
        else            { @() | & $File @Arguments 2>&1 }
    } | ForEach-Object {
        $t = ([string]$_) -replace "`0", ''
        $seg = @($t -split "`r" | Where-Object { $_.Trim() -ne '' })
        if ($seg.Count) { $seg[-1] } else { '' }
    }
}

# Fast parallel ping of base+start .. base+end, with MAC and host name
function Invoke-SubnetScan([string]$Base, [int]$Start, [int]$End) {
    $list = foreach ($i in $Start..$End) {
        $ip = "$Base$i"
        [pscustomobject]@{ IP = $ip; Task = (New-Object System.Net.NetworkInformation.Ping).SendPingAsync($ip, 800) }
    }
    try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($list | ForEach-Object { $_.Task })) } catch { }
    $up = @($list | Where-Object { $_.Task.Status -eq 'RanToCompletion' -and $_.Task.Result.Status -eq 'Success' })

    $macs = @{}
    Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $macs[$_.IPAddress] = $_.LinkLayerAddress }

    $dns = @{}
    foreach ($u in $up) { $dns[$u.IP] = [System.Net.Dns]::GetHostEntryAsync($u.IP) }
    if ($dns.Count) {
        try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($dns.Values), 3000) } catch { }
    }

    $rows = foreach ($u in $up) {
        $name = ''
        $t = $dns[$u.IP]
        if ($t -and $t.Status -eq 'RanToCompletion') { $name = $t.Result.HostName }
        [pscustomobject]@{ IP = $u.IP; 'Time(ms)' = $u.Task.Result.RoundtripTime; MAC = $macs[$u.IP]; Name = $name }
    }
    if ($rows) { $rows | Sort-Object { [version]$_.IP } | Format-Table -AutoSize }
    OK ("{0} device(s) online out of {1}." -f $up.Count, ($End - $Start + 1)) ("{0} جهاز متصل من أصل {1}." -f $up.Count, ($End - $Start + 1))
}

# Installs one package with winget. Sets $script:WingetOk.
function Install-WingetPackage([string]$Id, [string]$Name) {
    $script:WingetOk = $false
    ''
    '--- ' + (Say "Installing $Name" "تثبيت $Name") + ' ---'
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        ERR 'winget is not available. Install "App Installer" from the Microsoft Store.' 'برنامج winget غير موجود. ثبّت "App Installer" من متجر مايكروسوفت.'
        return
    }
    $oldEnc = $null
    try { $oldEnc = [Console]::OutputEncoding; [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
    try {
        Invoke-Native 'winget' @('install', '--id', $Id, '-e', '--silent', '--accept-package-agreements', '--accept-source-agreements') |
            Where-Object { $_ -match '[A-Za-z0-9؀-ۿ]' -and $_ -notmatch '[█▒]|\d+%|(KB|MB|GB) / ' }
    } finally {
        if ($oldEnc) { try { [Console]::OutputEncoding = $oldEnc } catch { } }
    }
    $rc = $LASTEXITCODE
    switch ($rc) {
        0            { $script:WingetOk = $true; OK "$Name installed." "تم تثبيت $Name."; Write-Log "$Name installed" }
        -1978335189  { $script:WingetOk = $true; OK "$Name is already installed and up to date." "$Name مثبّت مسبقًا وبآخر إصدار." }
        -1978335135  { $script:WingetOk = $true; OK "$Name is already installed." "$Name مثبّت مسبقًا." }
        -1978335212  { ERR "$Name was not found in winget." "لم يُعثر على $Name في winget." }
        default      { ERR "$Name failed (winget code $rc)." "فشل تثبيت $Name (رمز winget: $rc)." }
    }
}
'@

# Wrapper that runs a tool and streams every line to the output panel
$script:TaskWrapper = @'
try {
    & $__sb @TaskArgs *>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) {
            if ($_.FullyQualifiedErrorId -like 'NativeCommandError*') { [string]$_.Exception.Message }
            else { '[ERROR] ' + $_.Exception.Message }
        } else { $_ }
    } | Out-String -Stream -Width 220 | ForEach-Object { $Q.Enqueue([string]$_) }
} catch {
    $Q.Enqueue('[ERROR] ' + $_.Exception.Message)
}
'@

$script:Queue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
$script:Jobs  = New-Object System.Collections.ArrayList
$script:Busy  = $null
$script:CurrentAction = $null

function New-TaskShell {
    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $iss.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.Open()
    $vars = @{ Q = $script:Queue; Lang = $script:Lang; LogPath = $LogPath; Desk = $Desk; Docs = $Docs }
    foreach ($k in $vars.Keys) { $rs.SessionStateProxy.SetVariable($k, $vars[$k]) }
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $ps
}

# Runs a tool in the background; its output appears in the output panel
function Start-Task {
    param([scriptblock]$Script, [object[]]$ArgumentList = @(), [string]$Title)
    if ($script:Busy) {
        Show-Info (T 'Another tool is still running. Wait for it to finish, or press Stop.' 'هناك أداة أخرى قيد التنفيذ. انتظر حتى تنتهي أو اضغط إيقاف.')
        return
    }
    if (-not $Title -and $script:CurrentAction) { $Title = T $script:CurrentAction.En $script:CurrentAction.Ar }
    $ps = New-TaskShell
    $code = $script:Prelude + "`n`$__sb = {`n" + $Script.ToString() + "`n}`n" + $script:TaskWrapper
    [void]$ps.AddScript($code)
    $ps.Runspace.SessionStateProxy.SetVariable('TaskArgs', $ArgumentList)
    Add-OutLine ''
    Add-OutLine ('>> ' + $Title + '   [' + (Get-Date -Format 'HH:mm:ss') + ']')
    $job = [pscustomobject]@{ PS = $ps; Handle = $ps.BeginInvoke(); Title = $Title; Kind = 'task'; OnComplete = $null; Started = Get-Date }
    [void]$script:Jobs.Add($job)
    $script:Busy = $job
    Set-BusyUI $true $Title
}

# Runs a script in the background and passes its result to OnComplete (on the UI thread)
function Start-DataTask([scriptblock]$Script, [scriptblock]$OnComplete) {
    $ps = New-TaskShell
    [void]$ps.AddScript($script:Prelude + "`n" + $Script.ToString())
    $job = [pscustomobject]@{ PS = $ps; Handle = $ps.BeginInvoke(); Title = ''; Kind = 'data'; OnComplete = $OnComplete; Started = Get-Date }
    [void]$script:Jobs.Add($job)
}

function Stop-CurrentTask {
    if ($script:Busy) {
        Add-OutLine ('[WARN] ' + (T 'Stopping... (a program that is already running, like sfc, may continue in the background)' 'جارٍ الإيقاف... (البرنامج الذي بدأ مثل sfc قد يكمل في الخلفية)'))
        try { [void]$script:Busy.PS.BeginStop($null, $null) } catch { }
    }
}

# ==========================================================
#  STYLES (shared by the main window and dialogs)
# ==========================================================
$StylesXaml = @'
<SolidColorBrush x:Key="Accent" Color="#1769E0"/>
<SolidColorBrush x:Key="Card" Color="#FFFFFF"/>
<SolidColorBrush x:Key="CardHover" Color="#E6F0FC"/>
<SolidColorBrush x:Key="Line" Color="#D5E2F3"/>
<SolidColorBrush x:Key="Muted" Color="#5B6B85"/>

<Style x:Key="CardBtn" TargetType="Button">
  <Setter Property="Foreground" Value="#0E2240"/>
  <Setter Property="Background" Value="{StaticResource Card}"/>
  <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
  <Setter Property="Width" Value="232"/>
  <Setter Property="MinHeight" Value="62"/>
  <Setter Property="Margin" Value="0,0,12,12"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="10" Padding="14,10">
          <ContentPresenter VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="Tag" Value="danger">
            <Setter TargetName="bd" Property="BorderBrush" Value="#F5C2C2"/>
          </Trigger>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="bd" Property="Background" Value="{StaticResource CardHover}"/>
            <Setter TargetName="bd" Property="BorderBrush" Value="{StaticResource Accent}"/>
          </Trigger>
          <MultiTrigger>
            <MultiTrigger.Conditions>
              <Condition Property="IsMouseOver" Value="True"/>
              <Condition Property="Tag" Value="danger"/>
            </MultiTrigger.Conditions>
            <Setter TargetName="bd" Property="BorderBrush" Value="#DC2626"/>
          </MultiTrigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="bd" Property="Opacity" Value="0.8"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>

<Style x:Key="FlatBtn" TargetType="Button">
  <Setter Property="Foreground" Value="#0E2240"/>
  <Setter Property="Background" Value="#E6F0FC"/>
  <Setter Property="Padding" Value="16,8"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.85"/></Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.7"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="bd" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
<Style x:Key="AccentBtn" TargetType="Button" BasedOn="{StaticResource FlatBtn}">
  <Setter Property="Background" Value="#1769E0"/>
  <Setter Property="Foreground" Value="#FFFFFF"/>
  <Setter Property="FontWeight" Value="SemiBold"/>
</Style>
<Style x:Key="SmallBtn" TargetType="Button" BasedOn="{StaticResource FlatBtn}">
  <Setter Property="Padding" Value="10,4"/>
  <Setter Property="FontSize" Value="12"/>
</Style>
<Style x:Key="DangerSmallBtn" TargetType="Button" BasedOn="{StaticResource SmallBtn}">
  <Setter Property="Background" Value="#DC2626"/>
  <Setter Property="Foreground" Value="#FFFFFF"/>
</Style>

<Style x:Key="NavBtn" TargetType="RadioButton">
  <Setter Property="Foreground" Value="#C9D6EA"/>
  <Setter Property="Margin" Value="10,2"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="RadioButton">
        <Border x:Name="bd" Background="Transparent" CornerRadius="8" Padding="12,9">
          <ContentPresenter/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#17305A"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="bd" Property="Background" Value="#1769E0"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>

<Style TargetType="TextBox">
  <Setter Property="Background" Value="#FFFFFF"/>
  <Setter Property="Foreground" Value="#0E2240"/>
  <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
  <Setter Property="CaretBrush" Value="#0E2240"/>
  <Setter Property="Padding" Value="8,6"/>
</Style>
<Style TargetType="PasswordBox">
  <Setter Property="Background" Value="#FFFFFF"/>
  <Setter Property="Foreground" Value="#0E2240"/>
  <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
  <Setter Property="CaretBrush" Value="#0E2240"/>
  <Setter Property="Padding" Value="8,6"/>
</Style>
<Style TargetType="CheckBox">
  <Setter Property="Foreground" Value="#0E2240"/>
  <Setter Property="Margin" Value="0,5"/>
</Style>
<Style TargetType="ListBox">
  <Setter Property="Background" Value="#FFFFFF"/>
  <Setter Property="Foreground" Value="#0E2240"/>
  <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
</Style>
'@

$NS = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'

function New-StyleDictionary {
    [System.Windows.Markup.XamlReader]::Parse("<ResourceDictionary $NS>$StylesXaml</ResourceDictionary>")
}

$script:BrushCache = @{}
function Br([string]$Hex) {
    if (-not $script:BrushCache.ContainsKey($Hex)) {
        $b = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($Hex))
        $b.Freeze()
        $script:BrushCache[$Hex] = $b
    }
    $script:BrushCache[$Hex]
}

# ==========================================================
#  MAIN WINDOW
# ==========================================================
$MainXaml = @"
<Window $NS Title="IT Helper by Techvers v$AppVersion" Width="1220" Height="800" MinWidth="980" MinHeight="640"
        WindowStartupLocation="CenterScreen" Background="#F4F8FD" Foreground="#0E2240"
        FontFamily="Segoe UI" FontSize="13" UseLayoutRounding="True">
  <Window.Resources>$StylesXaml</Window.Resources>
  <Grid>
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="245"/>
      <ColumnDefinition Width="*"/>
    </Grid.ColumnDefinitions>

    <Border Grid.Column="0" Background="#0E2240" BorderBrush="#0E2240" BorderThickness="0,0,1,0">
      <DockPanel>
        <StackPanel DockPanel.Dock="Top" Margin="22,22,20,18">
          <StackPanel Orientation="Horizontal">
            <Image x:Name="LogoImg" Width="44" Height="44" Margin="0,0,12,0" VerticalAlignment="Center"/>
            <StackPanel VerticalAlignment="Center">
              <TextBlock Text="IT Helper" FontSize="22" FontWeight="Bold" Foreground="#FFFFFF"/>
              <TextBlock Text="by Techvers  ·  v$AppVersion" FontSize="12" Foreground="#FF8A1F" Margin="1,1,0,0"/>
            </StackPanel>
          </StackPanel>
        </StackPanel>
        <StackPanel DockPanel.Dock="Bottom" Margin="14,10,14,16">
          <Button x:Name="LangBtn" Style="{StaticResource FlatBtn}" HorizontalAlignment="Stretch"/>
          <TextBlock x:Name="AdminTxt" Margin="4,10,4,0" FontSize="11" TextWrapping="Wrap"/>
        </StackPanel>
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="NavPanel" Margin="0,4"/>
        </ScrollViewer>
      </DockPanel>
    </Border>

    <Grid Grid.Column="1">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*" MinHeight="150"/>
        <RowDefinition Height="6"/>
        <RowDefinition Height="240" MinHeight="90"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <Grid Grid.Row="0" Margin="28,20,28,12">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="300"/>
        </Grid.ColumnDefinitions>
        <StackPanel Margin="0,0,16,0">
          <TextBlock x:Name="PageTitle" FontSize="22" FontWeight="SemiBold"/>
          <TextBlock x:Name="PageSub" Foreground="#5B6B85" Margin="0,3,0,0" TextWrapping="Wrap"/>
        </StackPanel>
        <Grid Grid.Column="1" VerticalAlignment="Center">
          <TextBox x:Name="SearchBox" Height="36" VerticalContentAlignment="Center" Padding="10,0"/>
          <TextBlock x:Name="SearchHint" IsHitTestVisible="False" Margin="13,0" VerticalAlignment="Center" Foreground="#8494AD"/>
        </Grid>
      </Grid>

      <ScrollViewer Grid.Row="1" x:Name="ContentScroll" VerticalScrollBarVisibility="Auto" Padding="28,4,16,12">
        <StackPanel x:Name="ContentPanel"/>
      </ScrollViewer>

      <GridSplitter Grid.Row="2" HorizontalAlignment="Stretch" VerticalAlignment="Stretch" Background="#D5E2F3" ResizeDirection="Rows"/>

      <Border Grid.Row="3" Background="#0E2240">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="16,8,12,6">
            <TextBlock x:Name="OutTitle" FontWeight="SemiBold" VerticalAlignment="Center" Foreground="#9FB3D1"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
              <Button x:Name="CopyBtn" Style="{StaticResource SmallBtn}"/>
              <Button x:Name="SaveBtn" Style="{StaticResource SmallBtn}" Margin="6,0,0,0"/>
              <Button x:Name="ClearBtn" Style="{StaticResource SmallBtn}" Margin="6,0,0,0"/>
            </StackPanel>
          </DockPanel>
          <RichTextBox x:Name="OutBox" IsReadOnly="True" Background="#0E2240" Foreground="#DCE6F5" BorderThickness="0"
                       FontFamily="Consolas, Segoe UI" FontSize="12.5" Padding="12,0,12,8" FlowDirection="LeftToRight"
                       VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
        </DockPanel>
      </Border>

      <Border Grid.Row="4" Background="#FFFFFF" BorderBrush="#D5E2F3" BorderThickness="0,1,0,0" Padding="16,6">
        <DockPanel>
          <Button x:Name="StopBtn" DockPanel.Dock="Right" Style="{StaticResource DangerSmallBtn}" Visibility="Collapsed"/>
          <ProgressBar x:Name="BusyBar" DockPanel.Dock="Right" Width="140" Height="4" IsIndeterminate="True" Margin="12,0"
                       Visibility="Collapsed" Foreground="#FF8A1F" Background="#E6F0FC" BorderThickness="0"/>
          <TextBlock x:Name="StatusTxt" VerticalAlignment="Center" Foreground="#5B6B85"/>
        </DockPanel>
      </Border>
    </Grid>
  </Grid>
</Window>
"@

# ==========================================================
#  OUTPUT PANEL
# ==========================================================
function Add-OutLine([string]$Text) {
    $p = New-Object System.Windows.Documents.Paragraph
    $p.Margin = '0'
    $r = New-Object System.Windows.Documents.Run ($Text)
    $color = '#DCE6F5'
    if     ($Text -match '^\s*\[(OK|ONLINE|ADDED)\]')       { $color = '#4ADE80' }
    elseif ($Text -match '^\s*\[(ERROR|FAIL)')              { $color = '#F87171' }
    elseif ($Text -match '^\s*\[(WARN|EXISTS)')             { $color = '#FBBF24' }
    elseif ($Text -match '^>> ')                            { $color = '#FF8A1F'; $r.FontWeight = 'SemiBold' }
    elseif ($Text -match '^--- ')                           { $color = '#93C5FD' }
    $r.Foreground = Br $color
    [void]$p.Inlines.Add($r)
    $script:OutDoc.Blocks.Add($p)
    while ($script:OutDoc.Blocks.Count -gt 5000) { [void]$script:OutDoc.Blocks.Remove($script:OutDoc.Blocks.FirstBlock) }
}

function Get-OutputText {
    (New-Object System.Windows.Documents.TextRange($script:OutDoc.ContentStart, $script:OutDoc.ContentEnd)).Text
}

function Read-Queue([int]$Max = 400) {
    $line = $null
    $n = 0
    while ($n -lt $Max -and $script:Queue.TryDequeue([ref]$line)) { Add-OutLine ([string]$line); $n++ }
    if ($n) { $OutBox.ScrollToEnd() }
}

function Set-BusyUI([bool]$On, [string]$Title) {
    if ($On) {
        $BusyBar.Visibility = 'Visible'; $StopBtn.Visibility = 'Visible'
        $StatusTxt.Text = (T 'Running: ' 'قيد التنفيذ: ') + $Title
    } else {
        $BusyBar.Visibility = 'Collapsed'; $StopBtn.Visibility = 'Collapsed'
        $StatusTxt.Text = T 'Ready' 'جاهز'
    }
}

function Update-Jobs {
    Read-Queue
    foreach ($j in @($script:Jobs)) {
        if (-not $j.Handle.IsCompleted) { continue }
        $res = $null
        $stopped = $false
        try { $res = $j.PS.EndInvoke($j.Handle) }
        catch {
            if ($_.Exception.InnerException -is [System.Management.Automation.PipelineStoppedException] -or
                $_.Exception -is [System.Management.Automation.PipelineStoppedException] -or
                $_.Exception.Message -match 'stopped') { $stopped = $true }
            elseif ($j.Kind -eq 'task') { $script:Queue.Enqueue('[ERROR] ' + $_.Exception.Message) }
        }
        if ($j.Kind -eq 'data' -and $j.OnComplete) {
            try { & $j.OnComplete $res } catch { }
        }
        try { $j.PS.Runspace.Dispose(); $j.PS.Dispose() } catch { }
        $script:Jobs.Remove($j)
        if ($script:Busy -eq $j) {
            Read-Queue 100000
            $secs = [int]((Get-Date) - $j.Started).TotalSeconds
            if ($stopped) { Add-OutLine ('[WARN] ' + (T 'Stopped.' 'تم الإيقاف.')) }
            Add-OutLine ('   ' + (T "Finished in $secs s" "انتهى خلال $secs ثانية"))
            $OutBox.ScrollToEnd()
            $script:Busy = $null
            Set-BusyUI $false ''
        }
    }
}

# ==========================================================
#  LOGO (IT.Helper.ico, base64): window/taskbar icon and sidebar logo
# ==========================================================
$LogoIcoB64 = @'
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
BklEQVQDAHEMscAKQQi6AAAAAElFTkSuQmCC
'@

function Get-LogoFrames {
    if (-not $script:LogoFrames) {
        try {
            $ms = New-Object System.IO.MemoryStream (,[Convert]::FromBase64String(($LogoIcoB64 -replace '\s', '')))
            $dec = New-Object System.Windows.Media.Imaging.IconBitmapDecoder ($ms, [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
            $script:LogoFrames = @($dec.Frames | Sort-Object PixelWidth)
        } catch { $script:LogoFrames = @() }
    }
    $script:LogoFrames
}
function Get-LogoIcon { $f = Get-LogoFrames; if ($f.Count) { $f[0] } }
function Get-LogoImage([int]$MinSize = 128) {
    $f = Get-LogoFrames
    foreach ($x in $f) { if ($x.PixelWidth -ge $MinSize) { return $x } }
    if ($f.Count) { $f[-1] }
}

# ==========================================================
#  DIALOGS
# ==========================================================
function New-Dialog([string]$Title, [double]$Width = 460) {
    $d = New-Object System.Windows.Window
    $d.Title = $Title
    $d.Width = $Width
    $d.SizeToContent = 'Height'
    $d.ResizeMode = 'NoResize'
    $d.ShowInTaskbar = $false
    $d.Background = Br '#F4F8FD'
    $d.Foreground = Br '#0E2240'
    $d.FontFamily = 'Segoe UI'
    $d.FontSize = 13
    $d.FlowDirection = Get-Flow
    $d.Resources = New-StyleDictionary
    $ico = Get-LogoIcon
    if ($ico) { $d.Icon = $ico }
    if ($script:Window -and $script:Window.IsVisible) { $d.Owner = $script:Window; $d.WindowStartupLocation = 'CenterOwner' }
    else { $d.WindowStartupLocation = 'CenterScreen' }
    $d
}

function New-DialogButtons($Dialog, [string]$OkText) {
    $row = New-Object System.Windows.Controls.StackPanel
    $row.Orientation = 'Horizontal'
    $row.HorizontalAlignment = 'Right'
    $row.Margin = '0,18,0,0'
    $ok = New-Object System.Windows.Controls.Button
    $ok.Content = $(if ($OkText) { $OkText } else { T 'OK' 'موافق' })
    $ok.Style = $Dialog.FindResource('AccentBtn')
    $ok.IsDefault = $true
    $ok.MinWidth = 90
    $ok.Add_Click({ param($s, $e) [System.Windows.Window]::GetWindow($s).DialogResult = $true })
    $cancel = New-Object System.Windows.Controls.Button
    $cancel.Content = T 'Cancel' 'إلغاء'
    $cancel.Style = $Dialog.FindResource('FlatBtn')
    $cancel.IsCancel = $true
    $cancel.MinWidth = 90
    $cancel.Margin = '8,0,0,0'
    [void]$row.Children.Add($ok)
    [void]$row.Children.Add($cancel)
    $row
}

function New-Text([string]$Text, [string]$Color = '#0E2240', [double]$Size = 13, [string]$Margin = '0') {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $Text
    $t.Foreground = Br $Color
    $t.FontSize = $Size
    $t.Margin = $Margin
    $t.TextWrapping = 'Wrap'
    $t
}

# Fields: @{ Key; Label; Default; Type = text|password|check; Ltr = $true }
function Show-Form {
    param([string]$Title, [array]$Fields, [string]$Note, [string]$OkText)
    $d = New-Dialog $Title
    $root = New-Object System.Windows.Controls.StackPanel
    $root.Margin = '22,18,22,18'
    if ($Note) { [void]$root.Children.Add((New-Text $Note '#5B6B85' 12.5 '0,0,0,6')) }
    $controls = [ordered]@{}
    $first = $null
    foreach ($f in $Fields) {
        $type = 'text'
        if ($f.Type) { $type = $f.Type }
        if ($type -eq 'check') {
            $c = New-Object System.Windows.Controls.CheckBox
            $c.Content = $f.Label
            $c.IsChecked = [bool]$f.Default
        } else {
            [void]$root.Children.Add((New-Text $f.Label '#33476A' 12.5 '0,10,0,4'))
            if ($type -eq 'password') {
                $c = New-Object System.Windows.Controls.PasswordBox
            } else {
                $c = New-Object System.Windows.Controls.TextBox
                $c.Text = [string]$f.Default
                if ($f.Ltr) { $c.FlowDirection = 'LeftToRight' }
            }
            if (-not $first) { $first = $c }
        }
        $controls[$f.Key] = @{ Control = $c; Type = $type }
        [void]$root.Children.Add($c)
    }
    [void]$root.Children.Add((New-DialogButtons $d $OkText))
    $d.Content = $root
    if ($first) {
        $d.Tag = $first
        $d.Add_ContentRendered({ param($s, $e) $s.Tag.Focus() | Out-Null; if ($s.Tag -is [System.Windows.Controls.TextBox]) { $s.Tag.CaretIndex = $s.Tag.Text.Length } })
    }
    if (-not $d.ShowDialog()) { return $null }
    $result = @{}
    foreach ($k in $controls.Keys) {
        $c = $controls[$k]
        switch ($c.Type) {
            'password' { $result[$k] = $c.Control.SecurePassword }
            'check'    { $result[$k] = [bool]$c.Control.IsChecked }
            default    { $result[$k] = $c.Control.Text.Trim() }
        }
    }
    $result
}

# Pick one item from a list (with a filter box). -AllowType returns typed text if nothing is selected.
function Show-Pick {
    param([string]$Title, [string]$Prompt, [string[]]$Items, [switch]$AllowType)
    $Items = @($Items | Where-Object { $_ })
    if (-not $Items.Count -and -not $AllowType) {
        Show-Info (T 'There is nothing to choose from.' 'لا توجد عناصر للاختيار.')
        return $null
    }
    $d = New-Dialog $Title 480
    $root = New-Object System.Windows.Controls.StackPanel
    $root.Margin = '22,18,22,18'
    if ($Prompt) { [void]$root.Children.Add((New-Text $Prompt '#33476A' 12.5 '0,0,0,8')) }
    $box = New-Object System.Windows.Controls.TextBox
    [void]$root.Children.Add($box)
    $hint = $(if ($AllowType) { T 'Type to filter, or type a name that is not in the list.' 'اكتب للتصفية، أو اكتب اسمًا غير موجود في القائمة.' } else { T 'Type to filter the list.' 'اكتب لتصفية القائمة.' })
    [void]$root.Children.Add((New-Text $hint '#8494AD' 11.5 '0,4,0,8'))
    $lb = New-Object System.Windows.Controls.ListBox
    $lb.Height = 260
    $lb.ItemsSource = $Items
    [void]$root.Children.Add($lb)
    [void]$root.Children.Add((New-DialogButtons $d))
    $d.Content = $root

    $box.Tag = @{ List = $lb; Items = $Items }
    $box.Add_TextChanged({
        param($s, $e)
        $q = $s.Text
        $all = $s.Tag.Items
        if ($q) { $s.Tag.List.ItemsSource = @($all | Where-Object { $_.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0 }) }
        else    { $s.Tag.List.ItemsSource = $all }
    })
    $lb.Add_MouseDoubleClick({ param($s, $e) if ($s.SelectedItem) { [System.Windows.Window]::GetWindow($s).DialogResult = $true } })
    $d.Tag = $box
    $d.Add_ContentRendered({ param($s, $e) $s.Tag.Focus() | Out-Null })

    if (-not $d.ShowDialog()) { return $null }
    if ($lb.SelectedItem) { return [string]$lb.SelectedItem }
    $visible = @($lb.ItemsSource)
    if ($visible.Count -eq 1 -and $box.Text) { return [string]$visible[0] }
    if ($AllowType -and $box.Text.Trim()) { return $box.Text.Trim() }
    return $null
}

function Get-MsgOptions {
    if ($script:Lang -eq 'ar') { [System.Windows.MessageBoxOptions]::RtlReading -bor [System.Windows.MessageBoxOptions]::RightAlign }
    else { [System.Windows.MessageBoxOptions]::None }
}

function Show-Confirm([string]$Message, [switch]$Danger) {
    $icon = $(if ($Danger) { 'Warning' } else { 'Question' })
    $def  = $(if ($Danger) { 'No' } else { 'Yes' })
    $r = [System.Windows.MessageBox]::Show($script:Window, $Message, (T 'Confirm' 'تأكيد'), 'YesNo', $icon, $def, (Get-MsgOptions))
    $r -eq 'Yes'
}

function Show-Info([string]$Message, [switch]$IsError) {
    $icon = $(if ($IsError) { 'Error' } else { 'Information' })
    [void][System.Windows.MessageBox]::Show($script:Window, $Message, 'IT Helper by Techvers', 'OK', $icon, 'OK', (Get-MsgOptions))
}

function Select-File([string]$Title, [string]$Filter) {
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Title = $Title
    $d.Filter = $Filter
    if ($d.ShowDialog($script:Window)) { $d.FileName } else { $null }
}

# Two password boxes; returns SecureString, or $null if cancelled / not matching
function Read-NewPassword([string]$Title, [string]$Note, [switch]$AllowEmpty) {
    $r = Show-Form -Title $Title -Note $Note -Fields @(
        @{ Key = 'p1'; Label = (T 'New password' 'كلمة السر الجديدة'); Type = 'password' },
        @{ Key = 'p2'; Label = (T 'Confirm password' 'تأكيد كلمة السر'); Type = 'password' })
    if (-not $r) { return $null }
    $a = ConvertFrom-SecureUI $r.p1
    $b = ConvertFrom-SecureUI $r.p2
    if ($a -ne $b) { Show-Info (T 'The two passwords do not match.' 'كلمتا السر غير متطابقتين.') -IsError; return $null }
    if (-not $a -and -not $AllowEmpty) { Show-Info (T 'The password cannot be empty.' 'لا يمكن أن تكون كلمة السر فارغة.') -IsError; return $null }
    $r.p1
}

function ConvertFrom-SecureUI([Security.SecureString]$Secure) {
    if (-not $Secure -or $Secure.Length -eq 0) { return '' }
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}

# ==========================================================
#  SMALL HELPERS FOR PICK LISTS (run on the UI thread)
# ==========================================================
function Get-PrinterNames { @(Get-Printer -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { $_.Name }) }
function Get-UserNames    { @(Get-LocalUser -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { $_.Name }) }
function Get-AdminNames {
    try { @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop | ForEach-Object { $_.Name }) }
    catch { @() }
}
function Get-CurrentUserName { $env:USERNAME }

function Get-DriveChoices([switch]$IncludeSystem) {
    @(Get-Volume -ErrorAction SilentlyContinue | Where-Object {
        $_.DriveLetter -and $_.Size -gt 0 -and ($IncludeSystem -or ("$($_.DriveLetter):" -ne $env:SystemDrive))
    } | Sort-Object DriveLetter | ForEach-Object {
        $label = $(if ($_.FileSystemLabel) { $_.FileSystemLabel } else { $_.DriveType })
        '{0}:  {1}  ({2:N1} GB {3})' -f $_.DriveLetter, $label, ($_.SizeRemaining / 1GB), (T 'free' 'متاح')
    })
}

function Test-IpRange([string]$A, [string]$B) {
    $re = '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$'
    if ($A -notmatch $re) { return $null }
    $m1 = @([int]$Matches[1], [int]$Matches[2], [int]$Matches[3], [int]$Matches[4])
    if ($B -notmatch $re) { return $null }
    $m2 = @([int]$Matches[1], [int]$Matches[2], [int]$Matches[3], [int]$Matches[4])
    foreach ($o in ($m1 + $m2)) { if ($o -gt 255) { return $null } }
    if ($m1[0] -ne $m2[0] -or $m1[1] -ne $m2[1] -or $m1[2] -ne $m2[2]) { return $null }
    if ($m1[3] -lt 1 -or $m2[3] -gt 254 -or $m1[3] -gt $m2[3]) { return $null }
    @{ Base = ('{0}.{1}.{2}.' -f $m1[0], $m1[1], $m1[2]); Start = $m1[3]; End = $m2[3] }
}

function Show-RangeError {
    Show-Info (T 'Invalid IP range. Both addresses must be in the same subnet, for example 192.168.1.1 to 192.168.1.254.' 'نطاق غير صحيح. يجب أن يكون العنوانان في نفس الشبكة، مثل 192.168.1.1 إلى 192.168.1.254.') -IsError
}

function Open-Tool([string]$File, [string]$Arguments) {
    try {
        if ($Arguments) { Start-Process -FilePath $File -ArgumentList $Arguments -ErrorAction Stop }
        else { Start-Process -FilePath $File -ErrorAction Stop }
        Add-OutLine ('[OK] ' + (T "Opened: $File" "تم فتح: $File"))
    } catch {
        Add-OutLine ('[ERROR] ' + $_.Exception.Message)
    }
}

# ==========================================================
#  TOOLS
#  Run blocks run on the UI thread (dialogs), then call Start-Task.
#  Start-Task scripts run in the background: use Say / OK / ERR / WARN there, not T.
# ==========================================================
function New-Action {
    param([string]$Id, [string]$En, [string]$Ar, [scriptblock]$Run, [switch]$Danger)
    [pscustomobject]@{ Id = $Id; En = $En; Ar = $Ar; Run = $Run; Danger = [bool]$Danger; Category = $null }
}

$BatteryRun = {
    Start-Task -Script {
        if (-not (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)) {
            WARN 'This PC has no battery.' 'هذا الجهاز لا يحتوي على بطارية.'
            return
        }
        $f = Join-Path $Desk 'Battery_Report.html'
        Invoke-Native powercfg @('/batteryreport', '/output', $f) | Out-Null
        if (-not (Test-Path $f)) { ERR 'The report was not created.' 'لم يتم إنشاء التقرير.'; return }
        Start-Process $f
        Write-Log 'Battery report generated'
        OK "Battery report saved to Desktop: $f" "تم حفظ تقرير البطارية على سطح المكتب: $f"
    }
}

# ---------------- 1. PRINTERS ----------------
$PrinterActions = @(
    (New-Action 'p.fix' 'Full Printer Fix' 'إصلاح الطابعات الكامل' {
        Start-Task -Script {
            Say 'Stopping the Print Spooler...' 'جارٍ إيقاف خدمة الطباعة...'
            Stop-Service Spooler -Force -ErrorAction Stop
            $f = @(Get-ChildItem "$env:SystemRoot\System32\spool\PRINTERS" -File -ErrorAction SilentlyContinue)
            $f | Remove-Item -Force -ErrorAction SilentlyContinue
            Say "Removed $($f.Count) stuck print job file(s)." "تم حذف $($f.Count) ملف طباعة عالق."
            Start-Service Spooler -ErrorAction Stop
            Say 'Print Spooler started.' 'تم تشغيل خدمة الطباعة.'
            Start-Process control -ArgumentList 'printers'
            Write-Log 'Full Printer Fix completed'
            OK 'Full Printer Fix completed.' 'اكتمل إصلاح الطابعات.'
        }
    }),
    (New-Action 'p.queue' 'Clear Print Queue' 'مسح طابور الطباعة' {
        Start-Task -Script {
            Stop-Service Spooler -Force -ErrorAction Stop
            $f = @(Get-ChildItem "$env:SystemRoot\System32\spool\PRINTERS" -File -ErrorAction SilentlyContinue)
            $f | Remove-Item -Force -ErrorAction SilentlyContinue
            Start-Service Spooler -ErrorAction Stop
            Write-Log 'Print queue cleared'
            OK "Print queue cleared ($($f.Count) file(s) removed)." "تم مسح طابور الطباعة (حُذف $($f.Count) ملف)."
        }
    }),
    (New-Action 'p.restart' 'Restart Print Spooler' 'إعادة تشغيل خدمة الطباعة' {
        Start-Task -Script {
            Restart-Service Spooler -Force -ErrorAction Stop
            Write-Log 'Spooler restarted'
            OK 'Print Spooler restarted.' 'تمت إعادة تشغيل خدمة الطباعة.'
        }
    }),
    (New-Action 'p.ports' 'Add Printer Ports (IP Range)' 'إضافة منافذ طابعات (نطاق IP)' {
        $r = Show-Form -Title (T 'Add Printer Ports' 'إضافة منافذ طابعات') `
            -Note (T 'Creates a Standard TCP/IP port (RAW 9100) named IP_x.x.x.x for every address in the range.' 'ينشئ منفذ TCP/IP قياسي (RAW 9100) باسم IP_x.x.x.x لكل عنوان في النطاق.') `
            -Fields @(
                @{ Key = 'a'; Label = (T 'Start IP' 'عنوان البداية'); Default = '192.168.1.'; Ltr = $true },
                @{ Key = 'b'; Label = (T 'End IP' 'عنوان النهاية'); Default = '192.168.1.'; Ltr = $true })
        if (-not $r) { return }
        $g = Test-IpRange $r.a $r.b
        if (-not $g) { Show-RangeError; return }
        Start-Task -ArgumentList @($g.Base, $g.Start, $g.End) -Script {
            param($base, $s, $e)
            foreach ($i in $s..$e) {
                $ip = "$base$i"; $n = "IP_$ip"
                if (Get-PrinterPort -Name $n -ErrorAction SilentlyContinue) { "[EXISTS] $ip" }
                else {
                    try { Add-PrinterPort -Name $n -PrinterHostAddress $ip -PortNumber 9100 -ErrorAction Stop; "[ADDED]  $ip" }
                    catch { "[FAIL]   $ip - $($_.Exception.Message)" }
                }
            }
            Write-Log "Printer ports added: $base$s to $base$e"
            OK 'Done.' 'تم.'
        }
    }),
    (New-Action 'p.delete' 'Force Delete Stuck Printer' 'حذف طابعة عالقة بالقوة' {
        $n = Show-Pick -Title (T 'Force Delete Printer' 'حذف طابعة بالقوة') -Prompt (T 'Choose the printer to delete:' 'اختر الطابعة التي تريد حذفها:') -Items (Get-PrinterNames)
        if (-not $n) { return }
        if (-not (Show-Confirm (T "Delete the printer `"$n`"?" "هل تريد حذف الطابعة `"$n`"؟") -Danger)) { return }
        Start-Task -ArgumentList @($n) -Script {
            param($n)
            $p = Get-Printer -ErrorAction Stop | Where-Object { $_.Name -eq $n }
            if (-not $p) { ERR 'Printer not found.' 'الطابعة غير موجودة.'; return }
            try { $p | Remove-Printer -ErrorAction Stop }
            catch {
                WARN 'Normal delete failed. Restarting the spooler, clearing the queue and trying again...' 'فشل الحذف العادي. جارٍ إعادة تشغيل خدمة الطباعة ومسح الطابور ثم المحاولة مرة أخرى...'
                Stop-Service Spooler -Force -ErrorAction SilentlyContinue
                Remove-Item "$env:SystemRoot\System32\spool\PRINTERS\*" -Force -ErrorAction SilentlyContinue
                Start-Service Spooler -ErrorAction Stop
                Start-Sleep -Seconds 2
                Get-Printer | Where-Object { $_.Name -eq $n } | Remove-Printer -ErrorAction Stop
            }
            Write-Log "Printer deleted: $n"
            OK "Printer `"$n`" deleted." "تم حذف الطابعة `"$n`"."
        }
    } -Danger),
    (New-Action 'p.backup' 'Backup All Printers' 'نسخ احتياطي لكل الطابعات' {
        Start-Task -Script {
            $f = Join-Path $Desk ('Printers_Backup_{0}_{1}.printerExport' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd_HHmm'))
            Say 'Backing up printers, drivers and ports. This can take a few minutes...' 'جارٍ نسخ الطابعات والتعريفات والمنافذ. قد يستغرق ذلك بضع دقائق...'
            Invoke-Native "$env:windir\System32\spool\tools\PrintBrm.exe" @('-b', '-f', $f)
            if ($LASTEXITCODE -ne 0) { ERR "PrintBrm failed (code $LASTEXITCODE)." "فشل PrintBrm (رمز $LASTEXITCODE)."; return }
            Write-Log "Printers backup saved: $f"
            OK "Backup saved: $f" "تم حفظ النسخة: $f"
        }
    }),
    (New-Action 'p.restore' 'Restore Printers Backup' 'استعادة نسخة الطابعات' {
        $f = Select-File (T 'Choose a printers backup' 'اختر نسخة الطابعات') 'Printer backup (*.printerExport)|*.printerExport|All files (*.*)|*.*'
        if (-not $f) { return }
        if (-not (Show-Confirm (T 'Restore printers from this file? Existing printers with the same name will be replaced.' 'هل تريد استعادة الطابعات من هذا الملف؟ الطابعات التي تحمل نفس الاسم سيتم استبدالها.'))) { return }
        Start-Task -ArgumentList @($f) -Script {
            param($f)
            Say 'Restoring printers. This can take a few minutes...' 'جارٍ استعادة الطابعات. قد يستغرق ذلك بضع دقائق...'
            Invoke-Native "$env:windir\System32\spool\tools\PrintBrm.exe" @('-r', '-f', $f, '-o', 'force')
            if ($LASTEXITCODE -ne 0) { ERR "Restore failed (code $LASTEXITCODE)." "فشلت الاستعادة (رمز $LASTEXITCODE)."; return }
            Write-Log "Printers restored from: $f"
            OK 'Restore finished.' 'اكتملت الاستعادة.'
        }
    }),
    (New-Action 'p.open' 'Open Printers Folder' 'فتح مجلد الطابعات' { Open-Tool 'control' 'printers' }),
    (New-Action 'p.list' 'List Installed Printers' 'عرض الطابعات المثبتة' {
        Start-Task -Script {
            Get-Printer | Sort-Object Name | Format-Table Name, DriverName, PortName, PrinterStatus, Shared -AutoSize
            $d = Get-CimInstance Win32_Printer | Where-Object { $_.Default }
            if ($d) { Say "Default printer: $($d.Name)" "الطابعة الافتراضية: $($d.Name)" }
        }
    }),
    (New-Action 'p.default' 'Set Default Printer' 'تعيين الطابعة الافتراضية' {
        $n = Show-Pick -Title (T 'Default Printer' 'الطابعة الافتراضية') -Prompt (T 'Choose the default printer:' 'اختر الطابعة الافتراضية:') -Items (Get-PrinterNames)
        if (-not $n) { return }
        Start-Task -ArgumentList @($n) -Script {
            param($n)
            $p = Get-CimInstance Win32_Printer | Where-Object { $_.Name -eq $n }
            if (-not $p) { ERR 'Printer not found.' 'الطابعة غير موجودة.'; return }
            $r = Invoke-CimMethod -InputObject $p -MethodName SetDefaultPrinter
            if ($r.ReturnValue -ne 0) { ERR "Could not set the default printer (code $($r.ReturnValue))." "تعذر تعيين الطابعة الافتراضية (رمز $($r.ReturnValue))."; return }
            Write-Log "Default printer set: $n"
            OK "Default printer set to `"$n`"." "تم تعيين `"$n`" كطابعة افتراضية."
            $legacy = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Windows' -Name LegacyDefaultPrinterMode -ErrorAction SilentlyContinue).LegacyDefaultPrinterMode
            if ($legacy -ne 1) {
                WARN 'Windows is set to manage the default printer and may change it back. Turn off "Let Windows manage my default printer" in Settings > Printers.' 'ويندوز مضبوط لإدارة الطابعة الافتراضية وقد يغيّرها. أوقف خيار "السماح لـ Windows بإدارة الطابعة الافتراضية" من الإعدادات > الطابعات.'
            }
        }
    }),
    (New-Action 'p.test' 'Print Test Page' 'طباعة صفحة اختبار' {
        $n = Show-Pick -Title (T 'Test Page' 'صفحة اختبار') -Prompt (T 'Choose the printer:' 'اختر الطابعة:') -Items (Get-PrinterNames)
        if (-not $n) { return }
        Start-Task -ArgumentList @($n) -Script {
            param($n)
            $p = Get-CimInstance Win32_Printer | Where-Object { $_.Name -eq $n }
            if (-not $p) { ERR 'Printer not found.' 'الطابعة غير موجودة.'; return }
            $r = Invoke-CimMethod -InputObject $p -MethodName PrintTestPage
            if ($r.ReturnValue -ne 0) { ERR "The test page failed (code $($r.ReturnValue))." "فشلت طباعة صفحة الاختبار (رمز $($r.ReturnValue))."; return }
            Write-Log "Test page sent to: $n"
            OK "Windows test page sent to `"$n`"." "تم إرسال صفحة اختبار ويندوز إلى `"$n`"."
        }
    }),
    (New-Action 'p.export' 'Export Printer List to TXT' 'تصدير قائمة الطابعات إلى TXT' {
        Start-Task -Script {
            $f = Join-Path $Desk 'Printers_List.txt'
            Get-Printer | Sort-Object Name | Format-Table Name, DriverName, PortName, PrinterStatus, Shared -AutoSize | Out-File -FilePath $f -Width 300 -Encoding UTF8
            Write-Log 'Printer list exported'
            OK "Saved: $f" "تم الحفظ: $f"
        }
    })
)

# ---------------- 2. NETWORK ----------------
$NetworkActions = @(
    (New-Action 'n.ipconfig' 'Show IP Configuration' 'عرض إعدادات IP' {
        Start-Task -Script { Invoke-Native ipconfig @('/all') }
    }),
    (New-Action 'n.ping' 'Ping Range (fast scan)' 'فحص نطاق بالـ Ping (سريع)' {
        $r = Show-Form -Title (T 'Ping Range' 'فحص نطاق') -Fields @(
            @{ Key = 'a'; Label = (T 'Start IP' 'عنوان البداية'); Default = '192.168.1.1'; Ltr = $true },
            @{ Key = 'b'; Label = (T 'End IP' 'عنوان النهاية'); Default = '192.168.1.254'; Ltr = $true })
        if (-not $r) { return }
        $g = Test-IpRange $r.a $r.b
        if (-not $g) { Show-RangeError; return }
        Start-Task -ArgumentList @($g.Base, $g.Start, $g.End) -Script {
            param($b, $s, $e)
            Say "Scanning $b$s - $b$e ..." "جارٍ فحص $b$s - $b$e ..."
            Invoke-SubnetScan $b $s $e
            Write-Log "Ping scan: $b$s to $b$e"
        }
    }),
    (New-Action 'n.discover' 'Auto Discovery (this network)' 'اكتشاف الأجهزة في هذه الشبكة' {
        Start-Task -Script {
            $c = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
            if (-not $c) { ERR 'No active network connection found.' 'لا يوجد اتصال شبكة نشط.'; return }
            $ip = $c.IPv4Address[0].IPAddress
            $base = $ip -replace '\d+$', ''
            Say "This PC: $ip   Gateway: $($c.IPv4DefaultGateway[0].NextHop)" "هذا الجهاز: $ip   البوابة: $($c.IPv4DefaultGateway[0].NextHop)"
            Say "Scanning $($base)1 - $($base)254 ..." "جارٍ فحص $($base)1 - $($base)254 ..."
            Invoke-SubnetScan $base 1 254
            Write-Log "Auto discovery: $($base)x"
        }
    }),
    (New-Action 'n.flushdns' 'Flush DNS Cache' 'مسح ذاكرة DNS' {
        Start-Task -Script {
            Invoke-Native ipconfig @('/flushdns')
            Write-Log 'DNS flushed'
        }
    }),
    (New-Action 'n.reset' 'Full Network Reset' 'إعادة ضبط الشبكة بالكامل' {
        $msg = T 'This drops the network connection for a moment and resets Winsock and TCP/IP. If you are connected to this PC remotely (AnyDesk / RDP), you will be disconnected. Continue?' 'هذا يقطع الشبكة للحظات ويعيد ضبط Winsock و TCP/IP. إذا كنت متصلًا بهذا الجهاز عن بُعد (AnyDesk / RDP) سينقطع الاتصال. هل تريد المتابعة؟'
        if (-not (Show-Confirm $msg -Danger)) { return }
        Start-Task -Script {
            foreach ($step in @(@('ipconfig', '/release'), @('ipconfig', '/flushdns'), @('ipconfig', '/renew'), @('netsh', 'winsock', 'reset'), @('netsh', 'int', 'ip', 'reset'))) {
                '--- ' + ($step -join ' ') + ' ---'
                Invoke-Native $step[0] @($step | Select-Object -Skip 1)
            }
            Write-Log 'Full network reset'
            OK 'Network reset complete.' 'اكتملت إعادة ضبط الشبكة.'
            WARN 'Restart the PC to finish the reset.' 'أعد تشغيل الجهاز لإكمال إعادة الضبط.'
        }
    } -Danger),
    (New-Action 'n.wifi' 'Show Saved WiFi Passwords' 'عرض كلمات سر WiFi المحفوظة' {
        Start-Task -Script {
            $tmp = Join-Path $env:TEMP ('ithelper_wifi_' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tmp -Force | Out-Null
            try {
                Invoke-Native netsh @('wlan', 'export', 'profile', 'key=clear', "folder=$tmp") | Out-Null
                $files = @(Get-ChildItem $tmp -Filter *.xml -ErrorAction SilentlyContinue)
                if (-not $files) { WARN 'No saved WiFi networks found (or no WiFi adapter).' 'لا توجد شبكات WiFi محفوظة (أو لا يوجد كرت WiFi).'; return }
                $files | ForEach-Object {
                    [xml]$x = Get-Content $_.FullName -Raw -Encoding UTF8
                    $k = $x.WLANProfile.MSM.security.sharedKey.keyMaterial
                    if (-not $k) { $k = Say '(no password / enterprise)' '(بدون كلمة سر / شبكة مؤسسة)' }
                    [pscustomobject]@{ WiFi = $x.WLANProfile.name; Password = $k }
                } | Sort-Object WiFi | Format-Table -AutoSize
            } finally {
                # The exported files hold the passwords in plain text
                Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }),
    (New-Action 'n.trace' 'Trace Route' 'تتبع المسار (Trace Route)' {
        $r = Show-Form -Title (T 'Trace Route' 'تتبع المسار') -Fields @(@{ Key = 't'; Label = (T 'IP or domain' 'عنوان IP أو اسم موقع'); Default = '8.8.8.8'; Ltr = $true })
        if (-not $r -or -not $r.t) { return }
        Start-Task -ArgumentList @($r.t) -Script { param($t) Invoke-Native tracert @('-d', '-w', '1000', $t) }
    }),
    (New-Action 'n.dns' 'DNS Lookup' 'استعلام DNS' {
        $r = Show-Form -Title (T 'DNS Lookup' 'استعلام DNS') -Fields @(@{ Key = 't'; Label = (T 'Domain or IP' 'اسم الموقع أو IP'); Default = 'google.com'; Ltr = $true })
        if (-not $r -or -not $r.t) { return }
        Start-Task -ArgumentList @($r.t) -Script { param($t) Invoke-Native nslookup @($t) }
    }),
    (New-Action 'n.ports' 'Open (Listening) Ports' 'المنافذ المفتوحة' {
        Start-Task -Script {
            $procs = @{}
            Get-Process | ForEach-Object { $procs[$_.Id] = $_.ProcessName }
            Get-NetTCPConnection -State Listen | Sort-Object LocalPort -Unique |
                Select-Object LocalAddress, LocalPort, OwningProcess, @{ n = 'Process'; e = { $procs[[int]$_.OwningProcess] } } |
                Format-Table -AutoSize
            $est = @(Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue).Count
            Say "Established connections: $est" "الاتصالات القائمة: $est"
        }
    }),
    (New-Action 'n.map' 'Map Network Drive' 'ربط قرص شبكة' {
        $used = @(Get-PSDrive -PSProvider FileSystem | ForEach-Object { $_.Name })
        $free = @([char[]](90..68) | Where-Object { $used -notcontains [string]$_ })
        $def = $(if ($free) { [string]$free[0] } else { 'Z' })
        $r = Show-Form -Title (T 'Map Network Drive' 'ربط قرص شبكة') -Fields @(
            @{ Key = 'l'; Label = (T 'Drive letter' 'حرف القرص'); Default = $def; Ltr = $true },
            @{ Key = 'p'; Label = (T 'Network path (\\Server\Share)' 'مسار الشبكة (\\Server\Share)'); Default = '\\'; Ltr = $true },
            @{ Key = 'u'; Label = (T 'Username (optional)' 'اسم المستخدم (اختياري)'); Ltr = $true },
            @{ Key = 'pw'; Label = (T 'Password (optional)' 'كلمة السر (اختياري)'); Type = 'password' },
            @{ Key = 'keep'; Label = (T 'Reconnect at sign-in' 'إعادة الاتصال عند تسجيل الدخول'); Type = 'check'; Default = $true })
        if (-not $r) { return }
        $l = $r.l.TrimEnd(':').ToUpper()
        if ($l -notmatch '^[A-Z]$') { Show-Info (T 'Enter one drive letter, like Z.' 'اكتب حرفًا واحدًا للقرص، مثل Z.') -IsError; return }
        if ($r.p -notmatch '^\\\\[^\\]+\\.+') { Show-Info (T 'The path must look like \\Server\Share.' 'يجب أن يكون المسار بالشكل \\Server\Share.') -IsError; return }
        Start-Task -ArgumentList @($l, $r.p, $r.u, $r.pw, $r.keep) -Script {
            param($l, $p, $u, $pw, $keep)
            $a = @('use', "$($l):", $p)
            if ($u) { $a += (ConvertFrom-Secure $pw); $a += "/user:$u" }
            $a += $(if ($keep) { '/persistent:yes' } else { '/persistent:no' })
            Invoke-Native net $a
            if ($LASTEXITCODE -ne 0) { ERR 'Could not map the drive.' 'تعذر ربط القرص.'; return }
            Write-Log "Network drive mapped: $($l): -> $p"
            OK "Drive $($l): mapped to $p" "تم ربط القرص $($l): بـ $p"
            WARN 'Drives mapped from an Administrator window may not show in normal File Explorer. If it is missing, map it again from File Explorer.' 'الأقراص المربوطة من نافذة المسؤول قد لا تظهر في مستكشف الملفات العادي. إذا لم يظهر، اربطه مرة أخرى من مستكشف الملفات.'
        }
    }),
    (New-Action 'n.unmap' 'Disconnect Network Drive' 'فصل قرص شبكة' {
        $items = @(Get-PSDrive -PSProvider FileSystem | Where-Object { $_.DisplayRoot -like '\\*' } | ForEach-Object { '{0}:  {1}' -f $_.Name, $_.DisplayRoot })
        $sel = Show-Pick -Title (T 'Disconnect Network Drive' 'فصل قرص شبكة') -Prompt (T 'Choose the drive, or type its letter:' 'اختر القرص أو اكتب حرفه:') -Items $items -AllowType
        if (-not $sel) { return }
        $l = $sel.Substring(0, 1).ToUpper()
        Start-Task -ArgumentList @($l) -Script {
            param($l)
            Invoke-Native net @('use', "$($l):", '/delete', '/y')
            if ($LASTEXITCODE -ne 0) { ERR 'Could not disconnect the drive.' 'تعذر فصل القرص.'; return }
            Write-Log "Network drive disconnected: $($l):"
            OK "Drive $($l): disconnected." "تم فصل القرص $($l):"
        }
    }),
    (New-Action 'n.export' 'Export Network Info to TXT' 'تصدير معلومات الشبكة إلى TXT' {
        Start-Task -Script {
            $f = Join-Path $Desk 'Network_Info.txt'
            & {
                "IT Helper by Techvers - Network Report - $env:COMPUTERNAME"
                "Generated: $(Get-Date)"
                ''; '=== IP CONFIG ==='; Invoke-Native ipconfig @('/all')
                ''; '=== ARP TABLE ==='; Invoke-Native arp @('-a')
                ''; '=== ACTIVE CONNECTIONS ==='; Invoke-Native netstat @('-ano')
            } | Out-File -FilePath $f -Encoding UTF8 -Width 300
            Write-Log 'Network info exported'
            OK "Saved: $f" "تم الحفظ: $f"
        }
    })
)

# ---------------- 3. SYSTEM ----------------
$SystemActions = @(
    (New-Action 's.info' 'PC Quick Info' 'معلومات سريعة عن الجهاز' {
        Start-Task -Script {
            $os = Get-CimInstance Win32_OperatingSystem
            $cs = Get-CimInstance Win32_ComputerSystem
            [pscustomobject][ordered]@{
                Computer = $env:COMPUTERNAME
                User     = "$env:USERDOMAIN\$env:USERNAME"
                Windows  = "$($os.Caption) ($($os.Version))"
                Model    = "$($cs.Manufacturer) $($cs.Model)"
                Serial   = (Get-CimInstance Win32_BIOS).SerialNumber
                CPU      = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
                'RAM(GB)' = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
                LastBoot = $os.LastBootUpTime
            } | Format-List
            Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -ne '127.0.0.1' } | Format-Table InterfaceAlias, IPAddress, PrefixLength -AutoSize
            Get-NetAdapter -Physical | Format-Table Name, InterfaceDescription, MacAddress, Status, LinkSpeed -AutoSize
        }
    }),
    (New-Action 's.sfc' 'Run SFC Scan' 'فحص ملفات النظام (SFC)' {
        Start-Task -Script {
            Say 'SFC usually takes 10 to 30 minutes...' 'فحص SFC يستغرق عادة من 10 إلى 30 دقيقة...'
            Invoke-Native sfc @('/scannow')
            Write-Log "SFC scan finished (code $LASTEXITCODE)"
        }
    }),
    (New-Action 's.dism' 'Run DISM Repair' 'إصلاح الويندوز (DISM)' {
        Start-Task -Script {
            Say 'DISM can take 10 to 30 minutes and needs internet...' 'قد يستغرق DISM من 10 إلى 30 دقيقة ويحتاج إنترنت...'
            Invoke-Native DISM @('/Online', '/Cleanup-Image', '/RestoreHealth')
            if ($LASTEXITCODE -ne 0) { ERR "DISM reported a problem (code $LASTEXITCODE)." "أبلغ DISM عن مشكلة (رمز $LASTEXITCODE)."; return }
            Write-Log 'DISM repair completed'
            OK 'DISM repair completed.' 'اكتمل إصلاح DISM.'
        }
    }),
    (New-Action 's.clean' 'Clean Temp Files' 'تنظيف الملفات المؤقتة' {
        $rb = Show-Confirm (T 'Also empty the Recycle Bin? Files in it will be deleted permanently.' 'هل تريد إفراغ سلة المحذوفات أيضًا؟ الملفات فيها ستُحذف نهائيًا.')
        Start-Task -ArgumentList @($rb) -Script {
            param($rb)
            $folders = @($env:TEMP, "$env:SystemRoot\Temp") | Select-Object -Unique
            $freed = 0
            foreach ($f in $folders) {
                if (-not (Test-Path $f)) { continue }
                $before = (Get-ChildItem $f -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                Get-ChildItem $f -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                $after = (Get-ChildItem $f -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                $freed += [math]::Max(0, $before - $after)
                Say "Cleaned: $f" "تم التنظيف: $f"
            }
            if ($rb) {
                Clear-RecycleBin -Force -ErrorAction SilentlyContinue
                Say 'Recycle Bin emptied.' 'تم إفراغ سلة المحذوفات.'
            }
            $mb = [math]::Round($freed / 1MB, 1)
            Write-Log "Temp files cleaned ($mb MB)"
            OK "Freed about $mb MB. Files in use were skipped." "تم توفير حوالي $mb ميجابايت. الملفات المستخدمة حاليًا تم تخطيها."
        }
    }),
    (New-Action 's.wucache' 'Reset Windows Update Cache' 'إعادة ضبط ملفات تحديث ويندوز' {
        if (-not (Show-Confirm (T 'Stop Windows Update, delete its downloaded files, then start it again? Use this when updates are stuck.' 'إيقاف خدمة التحديث وحذف ملفاتها المحمّلة ثم تشغيلها مرة أخرى؟ استعملها عندما تتعلق التحديثات.'))) { return }
        Start-Task -Script {
            Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue
            Remove-Item "$env:SystemRoot\SoftwareDistribution\Download\*" -Recurse -Force -ErrorAction SilentlyContinue
            Start-Service bits, wuauserv -ErrorAction SilentlyContinue
            Write-Log 'Windows Update cache reset'
            OK 'Windows Update cache cleared. Check for updates again.' 'تم مسح ملفات التحديث. ابحث عن التحديثات مرة أخرى.'
        }
    }),
    (New-Action 's.chkdsk' 'Disk Check (CHKDSK)' 'فحص القرص (CHKDSK)' {
        $sel = Show-Pick -Title (T 'Disk Check' 'فحص القرص') -Prompt (T 'Choose the drive to check and repair:' 'اختر القرص الذي تريد فحصه وإصلاحه:') -Items (Get-DriveChoices -IncludeSystem)
        if (-not $sel) { return }
        $d = $sel.Substring(0, 1) + ':'
        $msg = T "Run CHKDSK /F /R on $d ? The system drive is checked at the next restart. Other drives are locked during the check, which can take hours." "تشغيل CHKDSK /F /R على $d ؟ قرص النظام يُفحص عند إعادة التشغيل القادمة. الأقراص الأخرى تُقفل أثناء الفحص، وقد يستغرق ساعات."
        if (-not (Show-Confirm $msg -Danger)) { return }
        Start-Task -ArgumentList @($d) -Script {
            param($d)
            Invoke-Native chkdsk.exe @($d, '/f', '/r') -InputText 'Y'
            Write-Log "CHKDSK run on $d"
        }
    } -Danger),
    (New-Action 's.space' 'Check Disk Space' 'المساحة على الأقراص' {
        Start-Task -Script {
            Get-Volume | Where-Object { $_.DriveLetter -and $_.Size -gt 0 } | Sort-Object DriveLetter |
                Format-Table @{ n = 'Drive'; e = { "$($_.DriveLetter):" } }, FileSystemLabel, FileSystem,
                    @{ n = 'Size(GB)'; e = { [math]::Round($_.Size / 1GB, 1) } },
                    @{ n = 'Free(GB)'; e = { [math]::Round($_.SizeRemaining / 1GB, 1) } },
                    @{ n = 'Free%'; e = { [math]::Round($_.SizeRemaining / $_.Size * 100) } }, HealthStatus -AutoSize
        }
    }),
    (New-Action 's.battery' 'Battery Report (Laptops)' 'تقرير البطارية (لابتوب)' $BatteryRun),
    (New-Action 's.gpupdate' 'Group Policy Update' 'تحديث سياسات المجموعة (gpupdate)' {
        Start-Task -Script { Invoke-Native gpupdate @('/force'); Write-Log 'gpupdate /force' }
    }),
    (New-Action 's.time' 'Sync Windows Time' 'مزامنة الوقت' {
        Start-Task -Script {
            if ((Get-Service w32time).Status -ne 'Running') { Start-Service w32time -ErrorAction Stop }
            Invoke-Native w32tm @('/resync', '/force')
            Say "Current time: $(Get-Date)" "الوقت الحالي: $(Get-Date)"
            Write-Log 'Time sync'
        }
    }),
    (New-Action 's.explorer' 'Restart File Explorer' 'إعادة تشغيل مستكشف الملفات' {
        Start-Task -Script {
            Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
            $i = 0
            while ($i -lt 10 -and -not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Sleep -Milliseconds 500; $i++ }
            if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
            Write-Log 'Explorer restarted'
            OK 'File Explorer restarted.' 'تمت إعادة تشغيل مستكشف الملفات.'
        }
    }),
    (New-Action 's.update' 'Windows Update' 'تحديثات ويندوز' { Open-Tool 'ms-settings:windowsupdate' }),
    (New-Action 's.startup' 'Startup Programs' 'برامج بدء التشغيل' { Open-Tool 'taskmgr.exe' '/0 /startup' }),
    (New-Action 's.services' 'Services Manager' 'إدارة الخدمات' { Open-Tool 'services.msc' }),
    (New-Action 's.events' 'Event Viewer' 'عارض الأحداث' { Open-Tool 'eventvwr.msc' })
)

# ---------------- 4. USER ACCOUNTS ----------------
# Administrators = S-1-5-32-544, Users = S-1-5-32-545, built-in Administrator = *-500
# (SIDs work on every Windows language)
$UserActions = @(
    (New-Action 'u.list' 'List All Users' 'عرض كل المستخدمين' {
        Start-Task -Script {
            Get-LocalUser | Sort-Object Name | Format-Table Name, Enabled, FullName, LastLogon, PasswordLastSet -AutoSize
            Say '--- Administrators group ---' '--- مجموعة المسؤولين ---'
            try { Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop | Format-Table Name, ObjectClass, PrincipalSource -AutoSize }
            catch { Invoke-Native net @('localgroup', (Get-LocalGroup -SID 'S-1-5-32-544').Name) }
        }
    }),
    (New-Action 'u.create' 'Create New User' 'إنشاء مستخدم جديد' {
        $r = Show-Form -Title (T 'Create New User' 'إنشاء مستخدم جديد') -Fields @(
            @{ Key = 'n'; Label = (T 'Username' 'اسم المستخدم') },
            @{ Key = 'f'; Label = (T 'Full name (optional)' 'الاسم الكامل (اختياري)') },
            @{ Key = 'p1'; Label = (T 'Password' 'كلمة السر'); Type = 'password' },
            @{ Key = 'p2'; Label = (T 'Confirm password' 'تأكيد كلمة السر'); Type = 'password' },
            @{ Key = 'admin'; Label = (T 'Make this user an Administrator' 'اجعل هذا المستخدم مسؤولًا (Administrator)'); Type = 'check' })
        if (-not $r) { return }
        if (-not $r.n) { Show-Info (T 'Enter a username.' 'اكتب اسم المستخدم.') -IsError; return }
        if ((ConvertFrom-SecureUI $r.p1) -ne (ConvertFrom-SecureUI $r.p2)) { Show-Info (T 'The two passwords do not match.' 'كلمتا السر غير متطابقتين.') -IsError; return }
        Start-Task -ArgumentList @($r.n, $r.f, $r.p1, $r.admin) -Script {
            param($n, $full, $pw, $admin)
            $p = @{ Name = $n; ErrorAction = 'Stop' }
            if ($full) { $p.FullName = $full }
            if ($pw.Length -gt 0) { $p.Password = $pw } else { $p.NoPassword = $true }
            New-LocalUser @p | Out-Null
            Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $n -ErrorAction SilentlyContinue
            if ($admin) { Add-LocalGroupMember -SID 'S-1-5-32-544' -Member $n -ErrorAction Stop }
            Write-Log "User created: $n (admin: $admin)"
            OK "User `"$n`" created." "تم إنشاء المستخدم `"$n`"."
        }
    }),
    (New-Action 'u.delete' 'Delete User' 'حذف مستخدم' {
        $n = Show-Pick -Title (T 'Delete User' 'حذف مستخدم') -Prompt (T 'Choose the user to delete:' 'اختر المستخدم الذي تريد حذفه:') -Items (Get-UserNames)
        if (-not $n) { return }
        if ($n -eq (Get-CurrentUserName)) { Show-Info (T 'You cannot delete the account you are signed in with.' 'لا يمكنك حذف الحساب الذي تستخدمه الآن.') -IsError; return }
        if (-not (Show-Confirm (T "Delete the user `"$n`" permanently? The profile folder in C:\Users stays and can be deleted by hand." "حذف المستخدم `"$n`" نهائيًا؟ مجلده في C:\Users يبقى ويمكن حذفه يدويًا.") -Danger)) { return }
        Start-Task -ArgumentList @($n) -Script {
            param($n)
            $u = Get-LocalUser -Name $n -ErrorAction Stop
            if ($u.SID.Value -like '*-500') { ERR 'The built-in Administrator cannot be deleted. Disable it instead.' 'لا يمكن حذف حساب Administrator المدمج. عطّله بدلًا من ذلك.'; return }
            Remove-LocalUser -InputObject $u -ErrorAction Stop
            Write-Log "User deleted: $n"
            OK "User `"$n`" deleted." "تم حذف المستخدم `"$n`"."
        }
    } -Danger),
    (New-Action 'u.pass' 'Change a User Password' 'تغيير كلمة سر مستخدم' {
        $n = Show-Pick -Title (T 'Change Password' 'تغيير كلمة السر') -Prompt (T 'Choose the user:' 'اختر المستخدم:') -Items (Get-UserNames)
        if (-not $n) { return }
        $pw = Read-NewPassword (T "Password for $n" "كلمة سر $n") (T 'Leave both empty to remove the password.' 'اترك الحقلين فارغين لإزالة كلمة السر.') -AllowEmpty
        if ($null -eq $pw) { return }
        Start-Task -ArgumentList @($n, $pw) -Script {
            param($n, $pw)
            Set-LocalUser -Name $n -Password $pw -ErrorAction Stop
            Write-Log "Password changed for: $n"
            OK "Password changed for `"$n`"." "تم تغيير كلمة سر `"$n`"."
        }
    }),
    (New-Action 'u.adminon' 'Enable Hidden Administrator' 'تفعيل حساب Administrator المخفي' {
        Start-Task -Script {
            $a = Get-LocalUser | Where-Object { $_.SID.Value -like '*-500' }
            Enable-LocalUser -InputObject $a -ErrorAction Stop
            Write-Log 'Built-in Administrator enabled'
            OK "Account `"$($a.Name)`" enabled." "تم تفعيل الحساب `"$($a.Name)`"."
            WARN 'Give it a password with "Change a User Password". It may have none.' 'ضع له كلمة سر من "تغيير كلمة سر مستخدم"، فقد يكون بدون كلمة سر.'
        }
    }),
    (New-Action 'u.adminoff' 'Disable Hidden Administrator' 'تعطيل حساب Administrator المخفي' {
        Start-Task -Script {
            if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -like '*-500') {
                ERR 'You are signed in with this account. Sign in with another admin account first.' 'أنت تستخدم هذا الحساب الآن. سجّل الدخول بحساب مسؤول آخر أولًا.'; return
            }
            $a = Get-LocalUser | Where-Object { $_.SID.Value -like '*-500' }
            Disable-LocalUser -InputObject $a -ErrorAction Stop
            Write-Log 'Built-in Administrator disabled'
            OK "Account `"$($a.Name)`" disabled." "تم تعطيل الحساب `"$($a.Name)`"."
        }
    }),
    (New-Action 'u.addadmin' 'Add User to Administrators' 'إضافة مستخدم للمسؤولين' {
        $n = Show-Pick -Title (T 'Add to Administrators' 'إضافة للمسؤولين') -Prompt (T 'Choose the user, or type DOMAIN\user:' 'اختر المستخدم أو اكتب DOMAIN\user:') -Items (Get-UserNames) -AllowType
        if (-not $n) { return }
        Start-Task -ArgumentList @($n) -Script {
            param($n)
            Add-LocalGroupMember -SID 'S-1-5-32-544' -Member $n -ErrorAction Stop
            Write-Log "Added to Administrators: $n"
            OK "`"$n`" added to Administrators." "تمت إضافة `"$n`" إلى المسؤولين."
        }
    }),
    (New-Action 'u.remadmin' 'Remove User from Administrators' 'إزالة مستخدم من المسؤولين' {
        $n = Show-Pick -Title (T 'Remove from Administrators' 'إزالة من المسؤولين') -Prompt (T 'Choose the member to remove:' 'اختر العضو الذي تريد إزالته:') -Items (Get-AdminNames) -AllowType
        if (-not $n) { return }
        $self = ($n -split '\\')[-1] -eq (Get-CurrentUserName)
        $msg = $(if ($self) { T "`"$n`" is the account you are using. You will lose admin rights after you sign out. Continue?" "`"$n`" هو الحساب الذي تستخدمه. ستفقد صلاحيات المسؤول بعد تسجيل الخروج. هل تريد المتابعة؟" } else { T "Remove `"$n`" from Administrators?" "إزالة `"$n`" من المسؤولين؟" })
        if (-not (Show-Confirm $msg -Danger)) { return }
        Start-Task -ArgumentList @($n) -Script {
            param($n)
            Remove-LocalGroupMember -SID 'S-1-5-32-544' -Member $n -ErrorAction Stop
            Write-Log "Removed from Administrators: $n"
            OK "`"$n`" removed from Administrators." "تمت إزالة `"$n`" من المسؤولين."
        }
    } -Danger),
    (New-Action 'u.disable' 'Disable (Lock) Account' 'تعطيل (قفل) حساب' {
        $n = Show-Pick -Title (T 'Disable Account' 'تعطيل حساب') -Prompt (T 'Choose the user:' 'اختر المستخدم:') -Items (@(Get-LocalUser | Where-Object Enabled | Sort-Object Name | ForEach-Object { $_.Name }))
        if (-not $n) { return }
        if ($n -eq (Get-CurrentUserName)) { Show-Info (T 'You cannot disable the account you are signed in with.' 'لا يمكنك تعطيل الحساب الذي تستخدمه الآن.') -IsError; return }
        Start-Task -ArgumentList @($n) -Script {
            param($n)
            Disable-LocalUser -Name $n -ErrorAction Stop
            Write-Log "User disabled: $n"
            OK "Account `"$n`" disabled." "تم تعطيل الحساب `"$n`"."
        }
    }),
    (New-Action 'u.enable' 'Enable (Unlock) Account' 'تفعيل (فتح) حساب' {
        $n = Show-Pick -Title (T 'Enable Account' 'تفعيل حساب') -Prompt (T 'Choose the user:' 'اختر المستخدم:') -Items (Get-UserNames)
        if (-not $n) { return }
        Start-Task -ArgumentList @($n) -Script {
            param($n)
            Enable-LocalUser -Name $n -ErrorAction Stop
            # Also clear a lockout caused by too many wrong passwords
            Get-CimInstance Win32_UserAccount -Filter 'LocalAccount=True' -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq $n -and $_.Lockout } |
                Set-CimInstance -Property @{ Lockout = $false } -ErrorAction SilentlyContinue
            Write-Log "User enabled: $n"
            OK "Account `"$n`" enabled." "تم تفعيل الحساب `"$n`"."
        }
    }),
    (New-Action 'u.netplwiz' 'User Accounts Window' 'نافذة حسابات المستخدمين' { Open-Tool 'netplwiz.exe' })
)

# ---------------- 5. SOFTWARE ----------------
$SoftwareList = @(
    @{ Id = 'Google.Chrome'; Name = 'Google Chrome' },
    @{ Id = 'Mozilla.Firefox'; Name = 'Mozilla Firefox' },
    @{ Id = 'RARLab.WinRAR'; Name = 'WinRAR' },
    @{ Id = '7zip.7zip'; Name = '7-Zip' },
    @{ Id = 'AnyDeskSoftwareGmbH.AnyDesk'; Name = 'AnyDesk' },
    @{ Id = 'RustDesk.RustDesk'; Name = 'RustDesk' },
    @{ Id = 'Zoom.Zoom'; Name = 'Zoom' },
    @{ Id = 'Microsoft.Teams'; Name = 'Microsoft Teams' },
    @{ Id = 'VideoLAN.VLC'; Name = 'VLC Media Player' },
    @{ Id = 'Notepad++.Notepad++'; Name = 'Notepad++' },
    @{ Id = 'Adobe.Acrobat.Reader.64-bit'; Name = 'Adobe Acrobat Reader' },
    @{ Id = 'Oracle.JavaRuntimeEnvironment'; Name = 'Java Runtime (JRE)' },
    @{ Id = 'Microsoft.VCRedist.2015+.x64'; Name = 'Visual C++ 2015-2022 x64' },
    @{ Id = 'Microsoft.VCRedist.2015+.x86'; Name = 'Visual C++ 2015-2022 x86' },
    @{ Id = 'Microsoft.DotNet.DesktopRuntime.8'; Name = '.NET Desktop Runtime 8' },
    @{ Id = 'CrystalDewWorld.CrystalDiskInfo'; Name = 'CrystalDiskInfo' }
)

$SoftwareActions = @(
    (New-Action 'sw.upgrades' 'Show Available Updates' 'عرض التحديثات المتاحة للبرامج' {
        Start-Task -Script {
            if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { ERR 'winget is not available.' 'برنامج winget غير موجود.'; return }
            try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
            Invoke-Native winget @('upgrade', '--accept-source-agreements') | Where-Object { $_ -notmatch '[█▒]|^\s*[-\\|/]\s*$' }
        }
    }),
    (New-Action 'sw.upgradeall' 'Update All Programs' 'تحديث كل البرامج' {
        if (-not (Show-Confirm (T 'Update every program that winget can update? This can take a while and some programs may close.' 'تحديث كل البرامج التي يستطيع winget تحديثها؟ قد يستغرق ذلك وقتًا وقد تُغلق بعض البرامج.'))) { return }
        Start-Task -Script {
            if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { ERR 'winget is not available.' 'برنامج winget غير موجود.'; return }
            try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
            Invoke-Native winget @('upgrade', '--all', '--silent', '--accept-package-agreements', '--accept-source-agreements') |
                Where-Object { $_ -match '[A-Za-z0-9\u0600-\u06FF]' -and $_ -notmatch '[█▒]|\d+%|(KB|MB|GB) / ' }
            Write-Log 'winget upgrade --all'
            OK 'Finished. Scroll up for details.' 'انتهى. راجع التفاصيل في الأعلى.'
        }
    })
)

# Custom part of the Software page: checklist + install button
$SoftwarePage = {
    $panel = New-Object System.Windows.Controls.Border
    $panel.Background = Br '#FFFFFF'
    $panel.BorderBrush = Br '#D5E2F3'
    $panel.BorderThickness = '1'
    $panel.CornerRadius = '10'
    $panel.Padding = '18,14'
    $panel.Margin = '0,0,12,18'
    $sp = New-Object System.Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Text (T 'Choose the programs to install (needs internet, uses winget):' 'اختر البرامج التي تريد تثبيتها (يحتاج إنترنت، يستعمل winget):') '#33476A' 13 '0,0,0,10'))
    $wrap = New-Object System.Windows.Controls.WrapPanel
    $script:SoftwareChecks = @()
    foreach ($app in $SoftwareList) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Content = $app.Name
        $cb.Tag = $app
        $sh = $script:SoftwareHelp[$app.Id]
        if ($sh) { Set-Tip $cb $app.Name (T $sh[0] $sh[1]) }
        $cb.Width = 230
        $cb.Foreground = Br '#0E2240'
        $cb.Margin = '0,4'
        [void]$wrap.Children.Add($cb)
        $script:SoftwareChecks += $cb
    }
    [void]$sp.Children.Add($wrap)

    $row = New-Object System.Windows.Controls.StackPanel
    $row.Orientation = 'Horizontal'
    $row.Margin = '0,14,0,0'
    $install = New-Object System.Windows.Controls.Button
    $install.Content = T 'Install selected' 'تثبيت المحدد'
    $install.Style = $script:Window.FindResource('AccentBtn')
    $install.Add_Click({ Invoke-Safe { Install-SelectedSoftware } })
    $all = New-Object System.Windows.Controls.Button
    $all.Content = T 'Select all' 'تحديد الكل'
    $all.Style = $script:Window.FindResource('FlatBtn')
    $all.Margin = '8,0,0,0'
    $all.Add_Click({ foreach ($c in $script:SoftwareChecks) { $c.IsChecked = $true } })
    $none = New-Object System.Windows.Controls.Button
    $none.Content = T 'Clear' 'إلغاء التحديد'
    $none.Style = $script:Window.FindResource('FlatBtn')
    $none.Margin = '8,0,0,0'
    $none.Add_Click({ foreach ($c in $script:SoftwareChecks) { $c.IsChecked = $false } })
    [void]$row.Children.Add($install); [void]$row.Children.Add($all); [void]$row.Children.Add($none)
    [void]$sp.Children.Add($row)
    $panel.Child = $sp
    [void]$script:ContentPanel.Children.Add($panel)
}

function Install-SelectedSoftware {
    $picked = @($script:SoftwareChecks | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag })
    if (-not $picked) { Show-Info (T 'Select at least one program.' 'حدد برنامجًا واحدًا على الأقل.'); return }
    $script:CurrentAction = [pscustomobject]@{ En = "Install $($picked.Count) program(s)"; Ar = "تثبيت $($picked.Count) برنامج" }
    Start-Task -ArgumentList @(, $picked) -Script {
        param($apps)
        $failed = @()
        foreach ($a in $apps) {
            Install-WingetPackage $a.Id $a.Name
            if (-not $script:WingetOk) { $failed += $a.Name }
        }
        ''
        if ($failed) { WARN ("Failed: " + ($failed -join ', ')) ("فشل: " + ($failed -join '، ')) }
        else { OK 'All selected programs are installed.' 'تم تثبيت كل البرامج المحددة.' }
    }
}

# ---------------- 6. SECURITY ----------------
$SecurityActions = @(
    (New-Action 'sec.status' 'Windows Defender Status' 'حالة Windows Defender' {
        Start-Task -Script {
            Get-MpComputerStatus -ErrorAction Stop | Format-List AMServiceEnabled, AntivirusEnabled, RealTimeProtectionEnabled,
                AntivirusSignatureVersion, AntivirusSignatureLastUpdated, QuickScanEndTime, FullScanEndTime
            $t = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Sort-Object InitialDetectionTime -Descending | Select-Object -First 10)
            if ($t) {
                Say '--- Recent threats ---' '--- آخر التهديدات ---'
                $t | Format-Table InitialDetectionTime, ThreatID, ActionSuccess, @{ n = 'File'; e = { $_.Resources -join '; ' } } -AutoSize
            } else { OK 'No threats detected recently.' 'لا توجد تهديدات مكتشفة مؤخرًا.' }
        }
    }),
    (New-Action 'sec.quick' 'Defender Quick Scan' 'فحص سريع بـ Defender' {
        Start-Task -Script {
            $start = Get-Date
            Say 'Quick scan running. It usually takes a few minutes...' 'الفحص السريع يعمل. يستغرق عادة بضع دقائق...'
            Start-MpScan -ScanType QuickScan -ErrorAction Stop
            $t = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $start })
            Write-Log 'Defender quick scan'
            if ($t) { WARN "$($t.Count) threat(s) found. Open Windows Security for details." "تم العثور على $($t.Count) تهديد. افتح أمن Windows للتفاصيل." }
            else { OK 'Quick scan finished. No threats found.' 'انتهى الفحص السريع. لا توجد تهديدات.' }
        }
    }),
    (New-Action 'sec.full' 'Defender Full Scan' 'فحص كامل بـ Defender' {
        Start-Task -Script {
            Start-Process "$env:ProgramFiles\Windows Defender\MpCmdRun.exe" -ArgumentList '-Scan -ScanType 2' -WindowStyle Minimized -ErrorAction Stop
            Write-Log 'Defender full scan started'
            OK 'Full scan started in its own window. It can take hours.' 'بدأ الفحص الكامل في نافذة منفصلة. قد يستغرق ساعات.'
        }
    }),
    (New-Action 'sec.update' 'Update Defender' 'تحديث Defender' {
        Start-Task -Script {
            Update-MpSignature -ErrorAction Stop
            $s = Get-MpComputerStatus
            Write-Log 'Defender signatures updated'
            OK "Updated. Signature version: $($s.AntivirusSignatureVersion)" "تم التحديث. إصدار التعريفات: $($s.AntivirusSignatureVersion)"
        }
    }),
    (New-Action 'sec.fw' 'Firewall Status' 'حالة الجدار الناري' {
        Start-Task -Script { Get-NetFirewallProfile | Format-Table Name, Enabled, DefaultInboundAction, DefaultOutboundAction -AutoSize }
    }),
    (New-Action 'sec.fwon' 'Enable Firewall (All Profiles)' 'تشغيل الجدار الناري (كل الملفات)' {
        Start-Task -Script {
            Set-NetFirewallProfile -All -Enabled True -ErrorAction Stop
            Write-Log 'Firewall enabled'
            OK 'Firewall enabled on all profiles.' 'تم تشغيل الجدار الناري على كل الملفات.'
        }
    }),
    (New-Action 'sec.fwoff' 'Disable Firewall (All Profiles)' 'إيقاف الجدار الناري (كل الملفات)' {
        if (-not (Show-Confirm (T 'Turn OFF the firewall on all profiles? The PC will be less protected until you turn it back on.' 'إيقاف الجدار الناري على كل الملفات؟ سيكون الجهاز أقل حماية حتى تعيد تشغيله.') -Danger)) { return }
        Start-Task -Script {
            Set-NetFirewallProfile -All -Enabled False -ErrorAction Stop
            Write-Log 'Firewall disabled'
            OK 'Firewall disabled on all profiles.' 'تم إيقاف الجدار الناري على كل الملفات.'
            WARN 'Remember to turn it back on.' 'لا تنسَ إعادة تشغيله.'
        }
    } -Danger),
    (New-Action 'sec.rules' 'List Enabled Firewall Rules' 'عرض قواعد الجدار الناري المفعّلة' {
        Start-Task -Script {
            Get-NetFirewallRule -Enabled True | Sort-Object DisplayName | Format-Table DisplayName, Direction, Action, Profile -AutoSize
        }
    }),
    (New-Action 'sec.block' 'Block a Program' 'حظر برنامج في الجدار الناري' {
        $f = Select-File (T 'Choose the program to block' 'اختر البرنامج الذي تريد حظره') 'Programs (*.exe)|*.exe'
        if (-not $f) { return }
        Start-Task -ArgumentList @($f) -Script {
            param($f)
            $n = Split-Path $f -Leaf
            Get-NetFirewallRule -DisplayName "BLOCK_$n", "BLOCK_$($n)_IN" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
            New-NetFirewallRule -DisplayName "BLOCK_$n" -Direction Outbound -Program $f -Action Block -ErrorAction Stop | Out-Null
            New-NetFirewallRule -DisplayName "BLOCK_$($n)_IN" -Direction Inbound -Program $f -Action Block -ErrorAction Stop | Out-Null
            Write-Log "Firewall blocked: $f"
            OK "$n is blocked (in and out)." "تم حظر $n (دخول وخروج)."
        }
    }),
    (New-Action 'sec.unblock' 'Unblock a Program' 'إلغاء حظر برنامج' {
        $items = @(Get-NetFirewallRule -DisplayName 'BLOCK_*' -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -notlike '*_IN' } | ForEach-Object { $_.DisplayName.Substring(6) } | Sort-Object -Unique)
        $n = Show-Pick -Title (T 'Unblock a Program' 'إلغاء حظر برنامج') -Prompt (T 'Programs blocked by this tool:' 'البرامج المحظورة بهذه الأداة:') -Items $items
        if (-not $n) { return }
        Start-Task -ArgumentList @($n) -Script {
            param($n)
            $r = @(Get-NetFirewallRule -DisplayName "BLOCK_$n", "BLOCK_$($n)_IN" -ErrorAction SilentlyContinue)
            if (-not $r) { ERR "No block rule found for $n." "لا توجد قاعدة حظر لـ $n."; return }
            $r | Remove-NetFirewallRule -ErrorAction Stop
            Write-Log "Firewall unblocked: $n"
            OK "$n unblocked." "تم إلغاء حظر $n."
        }
    })
)

# ---------------- 7. REMOTE ----------------
$RemoteActions = @(
    (New-Action 'r.status' 'Remote Desktop Status' 'حالة سطح المكتب البعيد' {
        Start-Task -Script {
            $ts = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
            $tcp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
            [pscustomobject][ordered]@{
                'RDP enabled' = ($ts.fDenyTSConnections -eq 0)
                'Port'        = $tcp.PortNumber
                'NLA required' = ($tcp.UserAuthentication -eq 1)
                'Firewall rules on' = @(Get-NetFirewallRule -Group '@FirewallAPI.dll,-28752' -ErrorAction SilentlyContinue | Where-Object Enabled -eq 'True').Count
            } | Format-List
            if ((Get-CimInstance Win32_OperatingSystem).Caption -match 'Home') {
                WARN 'This is a Home edition. It cannot accept Remote Desktop connections.' 'هذه نسخة Home، ولا تستقبل اتصالات سطح المكتب البعيد.'
            }
        }
    }),
    (New-Action 'r.enable' 'Enable Remote Desktop' 'تفعيل سطح المكتب البعيد' {
        Start-Task -Script {
            Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0 -ErrorAction Stop
            Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752' -ErrorAction SilentlyContinue
            Write-Log 'RDP enabled'
            OK 'Remote Desktop enabled.' 'تم تفعيل سطح المكتب البعيد.'
            if ((Get-CimInstance Win32_OperatingSystem).Caption -match 'Home') {
                WARN 'This is a Home edition. It cannot accept Remote Desktop connections.' 'هذه نسخة Home، ولا تستقبل اتصالات سطح المكتب البعيد.'
            }
        }
    }),
    (New-Action 'r.disable' 'Disable Remote Desktop' 'تعطيل سطح المكتب البعيد' {
        $msg = T 'Disable Remote Desktop?' 'تعطيل سطح المكتب البعيد؟'
        if ($env:SESSIONNAME -like 'RDP-*') { $msg = T 'You are connected through Remote Desktop right now. Disabling it may disconnect you. Continue?' 'أنت متصل الآن عبر سطح المكتب البعيد، وتعطيله قد يقطع اتصالك. هل تريد المتابعة؟' }
        if (-not (Show-Confirm $msg -Danger)) { return }
        Start-Task -Script {
            Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 1 -ErrorAction Stop
            Disable-NetFirewallRule -Group '@FirewallAPI.dll,-28752' -ErrorAction SilentlyContinue
            Write-Log 'RDP disabled'
            OK 'Remote Desktop disabled.' 'تم تعطيل سطح المكتب البعيد.'
        }
    } -Danger),
    (New-Action 'r.mstsc' 'Connect with Remote Desktop' 'الاتصال بسطح مكتب بعيد' {
        $r = Show-Form -Title (T 'Remote Desktop' 'سطح المكتب البعيد') -Fields @(@{ Key = 'h'; Label = (T 'PC name or IP (leave empty to just open the app)' 'اسم الجهاز أو IP (اتركه فارغًا لفتح البرنامج فقط)'); Ltr = $true })
        if (-not $r) { return }
        if ($r.h) { Open-Tool 'mstsc.exe' "/v:$($r.h)" } else { Open-Tool 'mstsc.exe' }
    }),
    (New-Action 'r.rule' 'Add RDP Firewall Rule' 'إضافة قاعدة RDP للجدار الناري' {
        Start-Task -Script {
            $port = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp').PortNumber
            $name = "RDP Port $port"
            if (Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue) { OK "The rule `"$name`" already exists." "القاعدة `"$name`" موجودة مسبقًا."; return }
            New-NetFirewallRule -DisplayName $name -Direction Inbound -Protocol TCP -LocalPort $port -Action Allow -ErrorAction Stop | Out-Null
            Write-Log "RDP firewall rule added (port $port)"
            OK "Rule `"$name`" added." "تمت إضافة القاعدة `"$name`"."
        }
    }),
    (New-Action 'r.sessions' 'Active Sessions' 'الجلسات النشطة' {
        Start-Task -Script { Invoke-Native query @('session') }
    }),
    (New-Action 'r.msra' 'Windows Remote Assistance' 'المساعدة عن بُعد (Remote Assistance)' { Open-Tool 'msra.exe' })
)

# ---------------- 8. BACKUP ----------------
$BackupActions = @(
    (New-Action 'b.backup' 'Backup User Folders to USB / Drive' 'نسخ مجلدات المستخدم إلى فلاشة / قرص' {
        $sel = Show-Pick -Title (T 'Backup Destination' 'مكان النسخة') -Prompt (T 'Choose the USB or drive to save the backup on:' 'اختر الفلاشة أو القرص الذي تُحفظ عليه النسخة:') -Items (Get-DriveChoices)
        if (-not $sel) { return }
        $drive = $sel.Substring(0, 1) + ':'
        $r = Show-Form -Title (T 'What to back up' 'ماذا تريد أن تنسخ') -OkText (T 'Start backup' 'ابدأ النسخ') -Fields @(
            @{ Key = 'desk'; Label = (T 'Desktop' 'سطح المكتب'); Type = 'check'; Default = $true },
            @{ Key = 'docs'; Label = (T 'Documents' 'المستندات'); Type = 'check'; Default = $true },
            @{ Key = 'down'; Label = (T 'Downloads' 'التنزيلات'); Type = 'check' },
            @{ Key = 'pics'; Label = (T 'Pictures' 'الصور'); Type = 'check' })
        if (-not $r) { return }
        $src = [ordered]@{}
        if ($r.desk) { $src['Desktop'] = $Desk }
        if ($r.docs) { $src['Documents'] = $Docs }
        if ($r.down) { try { $src['Downloads'] = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path } catch { } }
        if ($r.pics) { $src['Pictures'] = [Environment]::GetFolderPath('MyPictures') }
        if (-not $src.Count) { return }
        Start-Task -ArgumentList @($drive, $src) -Script {
            param($drive, $src)
            $root = Join-Path "$drive\" ('Backup_{0}_{1}_{2}' -f $env:COMPUTERNAME, $env:USERNAME, (Get-Date -Format 'yyyyMMdd_HHmm'))
            $bad = $false
            foreach ($k in $src.Keys) {
                '--- ' + $k + ' ---'
                Invoke-Native robocopy @($src[$k], (Join-Path $root $k), '/E', '/R:1', '/W:1', '/XJ', '/MT:8', '/NP', '/NFL', '/NDL')
                if ($LASTEXITCODE -ge 8) { $bad = $true; ERR "Some files in $k were not copied." "بعض ملفات $k لم تُنسخ." }
            }
            Write-Log "Backup to $root"
            if ($bad) { WARN "Backup finished with errors: $root" "انتهى النسخ مع أخطاء: $root" }
            else { OK "Backup saved to $root" "تم حفظ النسخة في $root" }
        }
    }),
    (New-Action 'b.rp' 'Create System Restore Point' 'إنشاء نقطة استعادة' {
        Start-Task -Script {
            $before = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count
            Checkpoint-Computer -Description 'IT Helper Restore Point' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
            $after = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count
            if ($after -gt $before) { Write-Log 'Restore point created'; OK 'Restore point created.' 'تم إنشاء نقطة الاستعادة.' }
            else { WARN 'Windows skipped it: by default only one restore point is allowed every 24 hours.' 'تخطّاها ويندوز: يُسمح افتراضيًا بنقطة استعادة واحدة كل 24 ساعة.' }
        }
    }),
    (New-Action 'b.rplist' 'List Restore Points' 'عرض نقاط الاستعادة' {
        Start-Task -Script {
            $rp = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue)
            if (-not $rp) { WARN 'No restore points found. System Protection may be off.' 'لا توجد نقاط استعادة. قد تكون حماية النظام متوقفة.'; return }
            $rp | Format-Table SequenceNumber, Description, @{ n = 'Created'; e = { [Management.ManagementDateTimeConverter]::ToDateTime($_.CreationTime) } } -AutoSize
        }
    }),
    (New-Action 'b.rstrui' 'Open System Restore' 'فتح استعادة النظام' { Open-Tool 'rstrui.exe' })
)

# ---------------- 9. HARDWARE ----------------
$HardwareActions = @(
    (New-Action 'h.info' 'Full Hardware Info' 'معلومات العتاد الكاملة' {
        Start-Task -Script {
            '--- CPU ---'
            Get-CimInstance Win32_Processor | Format-List Name, NumberOfCores, NumberOfLogicalProcessors, MaxClockSpeed
            '--- RAM ---'
            Get-CimInstance Win32_PhysicalMemory | Format-Table BankLabel, Manufacturer, @{ n = 'Size(GB)'; e = { $_.Capacity / 1GB } }, Speed, PartNumber -AutoSize
            '--- Disks ---'
            Get-PhysicalDisk | Format-Table FriendlyName, MediaType, BusType, @{ n = 'Size(GB)'; e = { [math]::Round($_.Size / 1GB) } }, HealthStatus -AutoSize
            '--- GPU ---'
            Get-CimInstance Win32_VideoController | Format-Table Name, DriverVersion, VideoModeDescription -AutoSize
            '--- Motherboard / BIOS ---'
            Get-CimInstance Win32_BaseBoard | Format-List Manufacturer, Product, SerialNumber
            Get-CimInstance Win32_BIOS | Format-List Manufacturer, SMBIOSBIOSVersion, ReleaseDate
        }
    }),
    (New-Action 'h.problems' 'Devices with Problems (Drivers)' 'أجهزة فيها مشاكل (تعريفات)' {
        Start-Task -Script {
            $d = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' })
            if (-not $d) { OK 'All devices are working. No driver problems found.' 'كل الأجهزة تعمل. لا توجد مشاكل تعريفات.'; return }
            $d | Sort-Object Class | Format-Table Class, FriendlyName, Status, @{ n = 'Problem'; e = { $_.Problem } } -AutoSize
            WARN "$($d.Count) device(s) need attention. Open Device Manager to update their drivers." "$($d.Count) جهاز يحتاج انتباه. افتح إدارة الأجهزة لتحديث تعريفاتها."
        }
    }),
    (New-Action 'h.disk' 'Hard Disk Health' 'صحة القرص الصلب' {
        Start-Task -Script {
            Get-PhysicalDisk | Format-Table FriendlyName, MediaType, HealthStatus, OperationalStatus -AutoSize
            '--- Reliability counters ---'
            Get-PhysicalDisk | ForEach-Object {
                $c = $_ | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
                [pscustomobject]@{ Disk = $_.FriendlyName; 'Temp(C)' = $c.Temperature; 'Wear%' = $c.Wear; PowerOnHours = $c.PowerOnHours; ReadErrors = $c.ReadErrorsTotal; WriteErrors = $c.WriteErrorsTotal }
            } | Format-Table -AutoSize
            '--- SMART failure prediction (True = the disk is failing) ---'
            Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction SilentlyContinue | Format-Table InstanceName, PredictFailure -AutoSize
            Say 'For full SMART details, install CrystalDiskInfo from the Software page.' 'لتفاصيل SMART الكاملة، ثبّت CrystalDiskInfo من صفحة البرامج.'
        }
    }),
    (New-Action 'h.ram' 'Memory (RAM) Diagnostic' 'فحص الذاكرة (RAM)' { Open-Tool 'mdsched.exe' }),
    (New-Action 'h.battery' 'Battery Report (Laptops)' 'تقرير البطارية (لابتوب)' $BatteryRun),
    (New-Action 'h.devmgr' 'Device Manager' 'إدارة الأجهزة' { Open-Tool 'devmgmt.msc' })
)

# ---------------- 10. REPORTS ----------------
$ReportActions = @(
    (New-Action 'rep.html' 'Full Helpdesk Report (HTML)' 'تقرير دعم فني كامل (HTML)' {
        Start-Task -Script {
            Say 'Collecting information. This takes about a minute...' 'جارٍ جمع المعلومات. يستغرق ذلك حوالي دقيقة...'
            $pc = $env:COMPUTERNAME
            $f = Join-Path $Desk ('Helpdesk_Report_{0}_{1}.html' -f $pc, (Get-Date -Format 'yyyyMMdd_HHmm'))
            $os = Get-CimInstance Win32_OperatingSystem
            $cs = Get-CimInstance Win32_ComputerSystem
            $up = (Get-Date) - $os.LastBootUpTime
            $s = [ordered]@{}
            $s['Summary'] = [pscustomobject][ordered]@{
                Computer = $pc; User = "$env:USERDOMAIN\$env:USERNAME"
                Windows = "$($os.Caption) ($($os.Version))"
                Model = "$($cs.Manufacturer) $($cs.Model)"; Serial = (Get-CimInstance Win32_BIOS).SerialNumber
                CPU = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
                'RAM (GB)' = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
                Uptime = '{0}d {1}h {2}m' -f $up.Days, $up.Hours, $up.Minutes
                Domain = $(if ($cs.PartOfDomain) { $cs.Domain } else { "Workgroup: $($cs.Workgroup)" })
            } | ConvertTo-Html -As List -Fragment
            $s['Disks'] = Get-Volume | Where-Object { $_.DriveLetter -and $_.Size -gt 0 } | Sort-Object DriveLetter |
                Select-Object DriveLetter, FileSystemLabel, FileSystem, @{ n = 'Size (GB)'; e = { [math]::Round($_.Size / 1GB, 1) } }, @{ n = 'Free (GB)'; e = { [math]::Round($_.SizeRemaining / 1GB, 1) } }, HealthStatus |
                ConvertTo-Html -Fragment
            $s['Physical disks'] = Get-PhysicalDisk | Select-Object FriendlyName, MediaType, BusType, @{ n = 'Size (GB)'; e = { [math]::Round($_.Size / 1GB) } }, HealthStatus | ConvertTo-Html -Fragment
            $s['Network'] = Get-NetIPConfiguration | ForEach-Object {
                [pscustomobject]@{
                    Adapter = $_.InterfaceAlias
                    IPv4 = ($_.IPv4Address.IPAddress -join ', ')
                    Gateway = ($_.IPv4DefaultGateway.NextHop -join ', ')
                    DNS = (($_.DNSServer | Where-Object AddressFamily -eq 2).ServerAddresses -join ', ')
                }
            } | ConvertTo-Html -Fragment
            $s['Printers'] = Get-Printer -ErrorAction SilentlyContinue | Select-Object Name, DriverName, PortName, PrinterStatus | ConvertTo-Html -Fragment
            $s['Devices with problems'] = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' } | Select-Object Class, FriendlyName, Status | ConvertTo-Html -Fragment
            try {
                $s['Windows Defender'] = Get-MpComputerStatus -ErrorAction Stop | Select-Object AntivirusEnabled, RealTimeProtectionEnabled, AntivirusSignatureLastUpdated, QuickScanEndTime | ConvertTo-Html -As List -Fragment
            } catch { }
            $keys = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
            $s['Installed programs'] = Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName } |
                Select-Object DisplayName, DisplayVersion, Publisher | Sort-Object DisplayName -Unique | ConvertTo-Html -Fragment
            $css = '<style>body{font-family:Segoe UI,Arial,sans-serif;margin:28px;color:#1f2937}h1{color:#0E2240;margin-bottom:2px}h2{color:#1769E0;border-bottom:2px solid #FF8A1F;padding-bottom:4px;margin-top:30px}table{border-collapse:collapse;font-size:13px}th,td{border:1px solid #d1d5db;padding:5px 10px;text-align:left;vertical-align:top}th{background:#f3f4f6}</style>'
            $body = @("<h1>Helpdesk Report - $pc</h1><p>Generated: $(Get-Date) by IT Helper by Techvers</p>")
            foreach ($k in $s.Keys) { $body += "<h2>$k</h2>"; $body += ($s[$k] -join "`n") }
            ConvertTo-Html -Head $css -Title "Helpdesk Report - $pc" -Body ($body -join "`n") | Out-File -FilePath $f -Encoding UTF8
            Start-Process $f
            Write-Log "Helpdesk report: $f"
            OK "Report saved to Desktop and opened: $f" "تم حفظ التقرير على سطح المكتب وفتحه: $f"
        }
    }),
    (New-Action 'rep.sysinfo' 'Export System Info to TXT' 'تصدير معلومات النظام إلى TXT' {
        Start-Task -Script {
            $f = Join-Path $Desk 'System_Report.txt'
            & { "IT Helper by Techvers - System Report - $(Get-Date)"; ''; Invoke-Native systeminfo } | Out-File -FilePath $f -Encoding UTF8
            Write-Log 'System report exported'
            OK "Saved: $f" "تم الحفظ: $f"
        }
    }),
    (New-Action 'rep.programs' 'Export Installed Programs' 'تصدير البرامج المثبتة' {
        Start-Task -Script {
            $f = Join-Path $Desk 'Installed_Programs.txt'
            $keys = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
            $list = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName } | Select-Object DisplayName, DisplayVersion, Publisher | Sort-Object DisplayName -Unique)
            $list | Format-Table -AutoSize | Out-File -FilePath $f -Width 300 -Encoding UTF8
            Write-Log 'Installed programs exported'
            OK "$($list.Count) programs saved to $f" "تم حفظ $($list.Count) برنامج في $f"
        }
    }),
    (New-Action 'rep.services' 'Export Running Services' 'تصدير الخدمات العاملة' {
        Start-Task -Script {
            $f = Join-Path $Desk 'Running_Services.txt'
            Get-Service | Where-Object { $_.Status -eq 'Running' } | Sort-Object DisplayName | Format-Table Name, DisplayName, StartType -AutoSize | Out-File -FilePath $f -Width 300 -Encoding UTF8
            Write-Log 'Running services exported'
            OK "Saved: $f" "تم الحفظ: $f"
        }
    }),
    (New-Action 'rep.processes' 'Export Running Processes' 'تصدير العمليات الجارية' {
        Start-Task -Script {
            $f = Join-Path $Desk 'Running_Processes.txt'
            Get-Process | Sort-Object WorkingSet64 -Descending | Format-Table Name, Id, @{ n = 'CPU(s)'; e = { [math]::Round($_.CPU, 1) } }, @{ n = 'RAM(MB)'; e = { [math]::Round($_.WorkingSet64 / 1MB, 1) } } -AutoSize | Out-File -FilePath $f -Width 300 -Encoding UTF8
            Write-Log 'Running processes exported'
            OK "Saved: $f" "تم الحفظ: $f"
        }
    }),
    (New-Action 'rep.viewlog' 'View Activity Log' 'عرض سجل العمليات' {
        Start-Task -Script {
            if (-not (Test-Path $LogPath)) { WARN 'The log is empty.' 'السجل فارغ.'; return }
            Say "Last 60 lines of $LogPath" "آخر 60 سطرًا من $LogPath"
            Get-Content $LogPath -Tail 60
        }
    }),
    (New-Action 'rep.openlog' 'Open Log in Notepad' 'فتح السجل في Notepad' {
        if (-not (Test-Path $LogPath)) { Show-Info (T 'The log is empty.' 'السجل فارغ.'); return }
        Open-Tool 'notepad.exe' "`"$LogPath`""
    }),
    (New-Action 'rep.clearlog' 'Clear Activity Log' 'مسح سجل العمليات' {
        if (-not (Show-Confirm (T 'Clear the activity log?' 'مسح سجل العمليات؟') -Danger)) { return }
        Start-Task -Script {
            Set-Content -LiteralPath $LogPath -Value 'IT Helper by Techvers - Activity Log' -Encoding UTF8
            OK 'Log cleared.' 'تم مسح السجل.'
        }
    } -Danger)
)

# ---------------- HELP TEXT (shown when the mouse is over a tool) ----------------
# Id = @('English', 'Arabic')
$script:ActionHelp = @{
    # Printers
    'p.fix'     = @('Stops the printing service, deletes the stuck print jobs, starts it again and opens the printers folder. Try this first when nothing prints.', 'يوقف خدمة الطباعة، ويحذف أوامر الطباعة العالقة، ثم يشغّلها من جديد ويفتح مجلد الطابعات. جرّبها أولًا عندما لا تطبع أي طابعة.')
    'p.queue'   = @('Deletes every document waiting to print. Use it when one stuck document blocks everything after it.', 'يحذف كل المستندات المنتظرة للطباعة. استعملها عندما يعلق مستند ويوقف كل ما بعده.')
    'p.restart' = @('Restarts the Windows printing service without deleting anything. Good for small printing glitches.', 'يعيد تشغيل خدمة الطباعة في ويندوز دون حذف أي شيء. مفيدة للمشاكل البسيطة في الطباعة.')
    'p.ports'   = @('Creates network printer ports for a range of IP addresses in one go, so you can add network printers quickly.', 'ينشئ منافذ طابعات شبكة لمجموعة عناوين IP دفعة واحدة، حتى تضيف طابعات الشبكة بسرعة.')
    'p.delete'  = @('Removes a printer that will not delete normally. If the first try fails, it clears the print queue and tries again.', 'يحذف طابعة لا تُحذف بالطريقة العادية. إذا فشلت المحاولة الأولى يمسح طابور الطباعة ويحاول مرة أخرى.')
    'p.backup'  = @('Saves all printers with their drivers and ports into one file on the Desktop. Useful before formatting or moving to a new PC.', 'يحفظ كل الطابعات مع تعريفاتها ومنافذها في ملف واحد على سطح المكتب. مفيد قبل الفورمات أو الانتقال لجهاز جديد.')
    'p.restore' = @('Brings printers back from a backup file made with "Backup All Printers".', 'يرجع الطابعات من ملف نسخة احتياطية صنعته بأداة "نسخ احتياطي لكل الطابعات".')
    'p.open'    = @('Opens the Windows window that lists the printers.', 'يفتح نافذة ويندوز التي تعرض الطابعات.')
    'p.list'    = @('Shows every installed printer with its driver, port and status, and tells you which one is the default.', 'يعرض كل الطابعات المثبتة مع التعريف والمنفذ والحالة، ويخبرك أي واحدة هي الافتراضية.')
    'p.default' = @('Makes the printer you choose the one that every program prints to by default.', 'يجعل الطابعة التي تختارها هي التي تطبع عليها كل البرامج تلقائيًا.')
    'p.test'    = @('Prints the official Windows test page on the printer you choose, to check that it works.', 'يطبع صفحة اختبار ويندوز الرسمية على الطابعة التي تختارها، للتأكد أنها تعمل.')
    'p.export'  = @('Saves the list of printers to a text file on the Desktop.', 'يحفظ قائمة الطابعات في ملف نصي على سطح المكتب.')
    # Network
    'n.ipconfig' = @('Shows the full network settings of this PC: IP address, gateway, DNS and MAC address.', 'يعرض إعدادات الشبكة الكاملة لهذا الجهاز: عنوان IP والبوابة و DNS وعنوان MAC.')
    'n.ping'     = @('Checks which addresses in a range answer, all at the same time, and shows the MAC and name of each device that replies.', 'يفحص أي العناوين في النطاق ترد، كلها في نفس الوقت، ويعرض الـ MAC والاسم لكل جهاز يرد.')
    'n.discover' = @('Finds every device on the same network as this PC (printers, PCs, cameras...) without typing any address.', 'يجد كل الأجهزة على نفس شبكة هذا الجهاز (طابعات، حاسبات، كاميرات...) دون أن تكتب أي عنوان.')
    'n.flushdns' = @('Clears the saved list of website addresses. Helps when a site does not open or opens the old version.', 'يمسح قائمة عناوين المواقع المحفوظة. يفيد عندما لا يفتح موقع أو يفتح بنسخته القديمة.')
    'n.reset'    = @('Resets the network settings of Windows to fix stubborn internet problems. The connection drops for a moment, and a restart is needed after.', 'يعيد ضبط إعدادات الشبكة في ويندوز لإصلاح مشاكل الإنترنت الصعبة. ينقطع الاتصال للحظات، وتحتاج إعادة تشغيل بعدها.')
    'n.wifi'     = @('Shows the names and passwords of the WiFi networks this PC has connected to before.', 'يعرض أسماء وكلمات سر شبكات WiFi التي اتصل بها هذا الجهاز من قبل.')
    'n.trace'    = @('Shows each step the connection passes through to reach a site or IP. Helps find where the connection stops.', 'يعرض كل محطة يمر بها الاتصال حتى يصل لموقع أو IP. يساعد في معرفة أين ينقطع الاتصال.')
    'n.dns'      = @('Looks up the IP address of a website name, or the name of an IP.', 'يبحث عن عنوان IP لاسم موقع، أو عن الاسم لعنوان IP.')
    'n.ports'    = @('Shows which ports are open on this PC and which program opened each one.', 'يعرض المنافذ المفتوحة على هذا الجهاز وأي برنامج فتح كل منفذ.')
    'n.map'      = @('Connects a shared network folder as a drive letter (like Z:), so it shows up as a disk.', 'يربط مجلدًا مشتركًا على الشبكة بحرف قرص (مثل Z:) حتى يظهر كأنه قرص.')
    'n.unmap'    = @('Disconnects a network drive that was connected before.', 'يفصل قرص شبكة كان مربوطًا من قبل.')
    'n.export'   = @('Saves the network settings, the device list (ARP) and the open connections to a text file on the Desktop.', 'يحفظ إعدادات الشبكة وقائمة الأجهزة (ARP) والاتصالات المفتوحة في ملف نصي على سطح المكتب.')
    # System
    's.info'     = @('Shows the main details of this PC: Windows version, model, serial number, processor, memory and network cards.', 'يعرض أهم معلومات الجهاز: نسخة ويندوز والطراز والرقم التسلسلي والمعالج والذاكرة وكروت الشبكة.')
    's.sfc'      = @('Checks the Windows system files and repairs any damaged ones. Takes 10 to 30 minutes.', 'يفحص ملفات نظام ويندوز ويصلح التالف منها. يستغرق من 10 إلى 30 دقيقة.')
    's.dism'     = @('Repairs the Windows image using files from Microsoft. Use it when SFC cannot fix the problem. Needs internet.', 'يصلح نسخة ويندوز بملفات من مايكروسوفت. استعمله عندما لا يستطيع SFC إصلاح المشكلة. يحتاج إنترنت.')
    's.clean'    = @('Deletes temporary files to free space, and can empty the Recycle Bin if you agree.', 'يحذف الملفات المؤقتة لتوفير مساحة، ويمكنه إفراغ سلة المحذوفات إذا وافقت.')
    's.wucache'  = @('Deletes the downloaded Windows Update files and starts the service again. Use it when updates are stuck or keep failing.', 'يحذف ملفات تحديث ويندوز المحمّلة ويشغّل الخدمة من جديد. استعملها عندما تتعلق التحديثات أو تفشل باستمرار.')
    's.chkdsk'   = @('Checks a drive for errors and bad sectors and repairs them. For the system drive it runs at the next restart.', 'يفحص القرص من الأخطاء والقطاعات التالفة ويصلحها. على قرص النظام يعمل عند إعادة التشغيل القادمة.')
    's.space'    = @('Shows the size and free space of every drive.', 'يعرض الحجم والمساحة المتاحة لكل قرص.')
    's.battery'  = @('Creates a detailed report about the laptop battery health and how fast it wears out, then opens it.', 'ينشئ تقريرًا مفصلًا عن صحة بطارية اللابتوب ومدى استهلاكها، ثم يفتحه.')
    's.gpupdate' = @('Applies the latest company (domain) policies to this PC right away, without waiting.', 'يطبّق آخر سياسات الشركة (الدومين) على هذا الجهاز فورًا دون انتظار.')
    's.time'     = @('Corrects the PC clock from the internet time server. A wrong clock can break websites and sign-ins.', 'يصحح ساعة الجهاز من خادم الوقت على الإنترنت. الساعة الخاطئة قد تعطل المواقع وتسجيل الدخول.')
    's.explorer' = @('Restarts the taskbar, Start menu and file windows. Fixes a frozen taskbar or desktop.', 'يعيد تشغيل شريط المهام وقائمة ابدأ ونوافذ الملفات. يصلح تجمد شريط المهام أو سطح المكتب.')
    's.update'   = @('Opens the Windows Update page in Settings.', 'يفتح صفحة تحديثات ويندوز في الإعدادات.')
    's.startup'  = @('Opens the list of programs that start with Windows, so you can turn off the ones that slow it down.', 'يفتح قائمة البرامج التي تبدأ مع ويندوز، حتى توقف التي تبطئه.')
    's.services' = @('Opens the Windows services list, where you can start, stop or change any service.', 'يفتح قائمة خدمات ويندوز، حيث تستطيع تشغيل أو إيقاف أو تعديل أي خدمة.')
    's.events'   = @('Opens the Event Viewer, where Windows records its errors and warnings.', 'يفتح عارض الأحداث، حيث يسجّل ويندوز أخطاءه وتحذيراته.')
    # Users
    'u.list'      = @('Shows every user account on this PC, whether it is enabled, its last sign-in, and who is an administrator.', 'يعرض كل حسابات المستخدمين على الجهاز، وهل الحساب مفعّل، وآخر دخول، ومن هم المسؤولون.')
    'u.create'    = @('Creates a new local user with a password, and can make it an administrator.', 'ينشئ مستخدمًا محليًا جديدًا بكلمة سر، ويمكن جعله مسؤولًا.')
    'u.delete'    = @('Deletes a user account. Its files in C:\Users stay and can be deleted by hand.', 'يحذف حساب مستخدم. ملفاته في C:\Users تبقى ويمكن حذفها يدويًا.')
    'u.pass'      = @('Sets a new password for any local user, without needing the old one.', 'يضع كلمة سر جديدة لأي مستخدم محلي، دون الحاجة لكلمة السر القديمة.')
    'u.adminon'   = @('Turns on the hidden built-in Administrator account. Useful when you are locked out of other admin accounts.', 'يفعّل حساب Administrator المدمج المخفي. مفيد عندما لا تستطيع الدخول بحسابات المسؤول الأخرى.')
    'u.adminoff'  = @('Turns the hidden built-in Administrator account off again. Recommended when you no longer need it.', 'يعطّل حساب Administrator المدمج المخفي مرة أخرى. يُنصح به عندما لا تحتاجه.')
    'u.addadmin'  = @('Gives a user full administrator rights on this PC.', 'يعطي المستخدم صلاحيات المسؤول الكاملة على هذا الجهاز.')
    'u.remadmin'  = @('Takes administrator rights away from a user. They stay a normal user.', 'يسحب صلاحيات المسؤول من مستخدم، ويبقى مستخدمًا عاديًا.')
    'u.disable'   = @('Stops an account from signing in, without deleting it or its files.', 'يمنع الحساب من تسجيل الدخول، دون حذفه أو حذف ملفاته.')
    'u.enable'    = @('Lets a disabled or locked account sign in again.', 'يسمح لحساب معطّل أو مقفول بتسجيل الدخول مرة أخرى.')
    'u.netplwiz'  = @('Opens the classic User Accounts window (also used to set up automatic sign-in).', 'يفتح نافذة حسابات المستخدمين الكلاسيكية (تُستعمل أيضًا لضبط الدخول التلقائي).')
    # Software
    'sw.upgrades'   = @('Lists the installed programs that have a newer version available.', 'يعرض البرامج المثبتة التي لها إصدار أحدث متاح.')
    'sw.upgradeall' = @('Updates every program that has a newer version, quietly, one after another.', 'يحدّث كل البرامج التي لها إصدار أحدث، بصمت، واحدًا بعد الآخر.')
    # Security
    'sec.status'  = @('Shows whether the antivirus and real-time protection are on, when it was last updated, and any recent threats.', 'يعرض هل مكافح الفيروسات والحماية الفورية يعملان، ومتى آخر تحديث، وأي تهديدات حديثة.')
    'sec.quick'   = @('Scans the places where viruses usually hide. Takes a few minutes.', 'يفحص الأماكن التي تختبئ فيها الفيروسات عادة. يستغرق بضع دقائق.')
    'sec.full'    = @('Scans every file on the PC. It runs in its own window and can take hours.', 'يفحص كل ملف على الجهاز. يعمل في نافذة منفصلة وقد يستغرق ساعات.')
    'sec.update'  = @('Downloads the newest virus definitions for Windows Defender.', 'يحمّل أحدث تعريفات الفيروسات لـ Windows Defender.')
    'sec.fw'      = @('Shows whether the firewall is on for each network type (domain, private, public).', 'يعرض هل الجدار الناري يعمل لكل نوع شبكة (دومين، خاصة، عامة).')
    'sec.fwon'    = @('Turns the Windows firewall on for all network types.', 'يشغّل جدار ويندوز الناري لكل أنواع الشبكات.')
    'sec.fwoff'   = @('Turns the firewall off for all network types. Only for testing, and turn it back on after.', 'يوقف الجدار الناري لكل أنواع الشبكات. فقط للتجربة، وأعد تشغيله بعدها.')
    'sec.rules'   = @('Lists the firewall rules that are turned on.', 'يعرض قواعد الجدار الناري المفعّلة.')
    'sec.block'   = @('Stops a program from using the internet or the network, in both directions.', 'يمنع برنامجًا من استعمال الإنترنت أو الشبكة، دخولًا وخروجًا.')
    'sec.unblock' = @('Lets a program that you blocked with this tool use the network again.', 'يسمح لبرنامج حظرته بهذه الأداة باستعمال الشبكة مرة أخرى.')
    # Remote
    'r.status'   = @('Shows whether Remote Desktop is on, which port it uses, and whether the firewall allows it.', 'يعرض هل سطح المكتب البعيد مفعّل، وأي منفذ يستعمل، وهل الجدار الناري يسمح به.')
    'r.enable'   = @('Allows other PCs to connect to this one with Remote Desktop (RDP), and opens the firewall for it.', 'يسمح للأجهزة الأخرى بالاتصال بهذا الجهاز عبر سطح المكتب البعيد (RDP)، ويفتح له الجدار الناري.')
    'r.disable'  = @('Stops other PCs from connecting to this one with Remote Desktop.', 'يمنع الأجهزة الأخرى من الاتصال بهذا الجهاز عبر سطح المكتب البعيد.')
    'r.mstsc'    = @('Opens Remote Desktop to connect to another PC by its name or IP.', 'يفتح سطح المكتب البعيد للاتصال بجهاز آخر باسمه أو بعنوان IP.')
    'r.rule'     = @('Adds a firewall rule that lets Remote Desktop connections in, using the current RDP port.', 'يضيف قاعدة في الجدار الناري تسمح باتصالات سطح المكتب البعيد، على منفذ RDP الحالي.')
    'r.sessions' = @('Shows who is signed in to this PC right now, locally or remotely.', 'يعرض من مسجّل الدخول على هذا الجهاز الآن، محليًا أو عن بُعد.')
    'r.msra'     = @('Opens Windows Remote Assistance, to help someone or get help by sharing the screen.', 'يفتح المساعدة عن بُعد في ويندوز، لتساعد شخصًا أو يساعدك بمشاركة الشاشة.')
    # Backup
    'b.backup'  = @('Copies the Desktop, Documents, Downloads or Pictures to a USB or another drive, in a folder named after this PC and the date.', 'ينسخ سطح المكتب أو المستندات أو التنزيلات أو الصور إلى فلاشة أو قرص آخر، في مجلد باسم الجهاز والتاريخ.')
    'b.rp'      = @('Saves a restore point, so you can return Windows to how it is now if something breaks later.', 'يحفظ نقطة استعادة، حتى ترجع ويندوز لحالته الآن إذا خرب شيء لاحقًا.')
    'b.rplist'  = @('Shows the saved restore points and their dates.', 'يعرض نقاط الاستعادة المحفوظة وتواريخها.')
    'b.rstrui'  = @('Opens System Restore, to take Windows back to an earlier restore point.', 'يفتح استعادة النظام، لإرجاع ويندوز إلى نقطة استعادة سابقة.')
    # Hardware
    'h.info'     = @('Shows the details of the processor, memory sticks, disks, graphics card, motherboard and BIOS.', 'يعرض تفاصيل المعالج وقطع الذاكرة والأقراص وكرت الشاشة واللوحة الأم والـ BIOS.')
    'h.problems' = @('Lists the devices that are not working or have a missing driver.', 'يعرض الأجهزة التي لا تعمل أو التي تعريفها ناقص.')
    'h.disk'     = @('Shows the health of each disk: temperature, wear, power-on hours, errors, and whether it is about to fail.', 'يعرض صحة كل قرص: الحرارة والاهتراء وساعات التشغيل والأخطاء، وهل هو على وشك التلف.')
    'h.ram'      = @('Opens the Windows memory test. It runs after a restart and checks the RAM for faults.', 'يفتح فحص الذاكرة في ويندوز. يعمل بعد إعادة التشغيل ويفحص الرام من الأعطال.')
    'h.battery'  = @('Creates a detailed report about the laptop battery health and how fast it wears out, then opens it.', 'ينشئ تقريرًا مفصلًا عن صحة بطارية اللابتوب ومدى استهلاكها، ثم يفتحه.')
    'h.devmgr'   = @('Opens Device Manager, where you can update, disable or remove drivers.', 'يفتح إدارة الأجهزة، حيث تستطيع تحديث التعريفات أو تعطيلها أو حذفها.')
    # Reports
    'rep.html'      = @('Makes one web page on the Desktop with everything about this PC: hardware, disks, network, printers, programs and problems.', 'يصنع صفحة واحدة على سطح المكتب فيها كل شيء عن الجهاز: العتاد والأقراص والشبكة والطابعات والبرامج والمشاكل.')
    'rep.sysinfo'   = @('Saves the full Windows system information to a text file on the Desktop.', 'يحفظ معلومات النظام الكاملة في ملف نصي على سطح المكتب.')
    'rep.programs'  = @('Saves the list of installed programs with their versions to a text file on the Desktop.', 'يحفظ قائمة البرامج المثبتة مع إصداراتها في ملف نصي على سطح المكتب.')
    'rep.services'  = @('Saves the list of running services to a text file on the Desktop.', 'يحفظ قائمة الخدمات العاملة في ملف نصي على سطح المكتب.')
    'rep.processes' = @('Saves the list of running programs and how much memory each uses to a text file on the Desktop.', 'يحفظ قائمة البرامج الجارية وكم ذاكرة يستعمل كل واحد في ملف نصي على سطح المكتب.')
    'rep.viewlog'   = @('Shows the last things this tool did, with the date and time of each.', 'يعرض آخر الأعمال التي قامت بها هذه الأداة، مع تاريخ ووقت كل منها.')
    'rep.openlog'   = @('Opens the full activity log of this tool in Notepad.', 'يفتح سجل العمليات الكامل لهذه الأداة في Notepad.')
    'rep.clearlog'  = @('Deletes everything in the activity log of this tool.', 'يحذف كل ما في سجل العمليات لهذه الأداة.')
}

# Short descriptions for the Software checklist
$script:SoftwareHelp = @{
    'Google.Chrome'                     = @('Google web browser.', 'متصفح الإنترنت من جوجل.')
    'Mozilla.Firefox'                   = @('Firefox web browser.', 'متصفح الإنترنت فايرفوكس.')
    'RARLab.WinRAR'                     = @('Opens and makes RAR and ZIP files.', 'يفتح ويصنع ملفات RAR و ZIP.')
    '7zip.7zip'                         = @('Free program to open and make ZIP, 7z and RAR files.', 'برنامج مجاني لفتح وصنع ملفات ZIP و 7z و RAR.')
    'AnyDeskSoftwareGmbH.AnyDesk'       = @('Remote control of another PC over the internet.', 'للتحكم بجهاز آخر عن بُعد عبر الإنترنت.')
    'RustDesk.RustDesk'                 = @('Free remote control program, like AnyDesk.', 'برنامج مجاني للتحكم عن بُعد، مثل AnyDesk.')
    'Zoom.Zoom'                         = @('Video meetings.', 'اجتماعات الفيديو.')
    'Microsoft.Teams'                   = @('Microsoft chat and video meetings.', 'محادثات واجتماعات فيديو من مايكروسوفت.')
    'VideoLAN.VLC'                      = @('Plays almost any video or audio file.', 'يشغّل تقريبًا أي ملف فيديو أو صوت.')
    'Notepad++.Notepad++'               = @('A better Notepad for text and code.', 'محرر نصوص أفضل من Notepad للنصوص والأكواد.')
    'Adobe.Acrobat.Reader.64-bit'       = @('Opens and prints PDF files.', 'يفتح ويطبع ملفات PDF.')
    'Oracle.JavaRuntimeEnvironment'     = @('Needed by programs written in Java.', 'تحتاجه البرامج المكتوبة بلغة Java.')
    'Microsoft.VCRedist.2015+.x64'      = @('Files many programs and games need to run (64-bit).', 'ملفات تحتاجها برامج وألعاب كثيرة لتعمل (64-bit).')
    'Microsoft.VCRedist.2015+.x86'      = @('Files many programs and games need to run (32-bit).', 'ملفات تحتاجها برامج وألعاب كثيرة لتعمل (32-bit).')
    'Microsoft.DotNet.DesktopRuntime.8' = @('Needed by newer Windows programs built with .NET.', 'تحتاجه برامج ويندوز الحديثة المبنية بـ .NET.')
    'CrystalDewWorld.CrystalDiskInfo'   = @('Shows the full health (SMART) of hard disks and SSDs.', 'يعرض الصحة الكاملة (SMART) للأقراص الصلبة و SSD.')
}

# ---------------- CATEGORIES ----------------
function New-Category($Id, $En, $Ar, $Glyph, $SubEn, $SubAr, $Actions, $Custom) {
    $c = [pscustomobject]@{ Id = $Id; En = $En; Ar = $Ar; Glyph = [string][char]$Glyph; SubEn = $SubEn; SubAr = $SubAr; Actions = @($Actions); Custom = $Custom }
    foreach ($a in $c.Actions) { $a.Category = $c }
    $c
}

$script:Categories = @(
    (New-Category 'printers' 'Printers' 'الطابعات' 0xE749 'Fix the spooler, manage printers, ports and backups.' 'إصلاح خدمة الطباعة وإدارة الطابعات والمنافذ والنسخ الاحتياطي.' $PrinterActions $null),
    (New-Category 'network' 'Network' 'الشبكة' 0xE701 'Scan the network, reset it, WiFi passwords and shared drives.' 'فحص الشبكة وإعادة ضبطها وكلمات سر WiFi والأقراص المشتركة.' $NetworkActions $null),
    (New-Category 'system' 'System' 'النظام' 0xE770 'Repair Windows, clean up and open system tools.' 'إصلاح الويندوز والتنظيف وفتح أدوات النظام.' $SystemActions $null),
    (New-Category 'users' 'User Accounts' 'حسابات المستخدمين' 0xE716 'Create, delete, lock and manage local accounts.' 'إنشاء وحذف وقفل وإدارة الحسابات المحلية.' $UserActions $null),
    (New-Category 'software' 'Software' 'البرامج' 0xE896 'Install and update programs with winget.' 'تثبيت وتحديث البرامج عبر winget.' $SoftwareActions $SoftwarePage),
    (New-Category 'security' 'Security' 'الحماية' 0xEA18 'Windows Defender and the firewall.' 'Windows Defender والجدار الناري.' $SecurityActions $null),
    (New-Category 'remote' 'Remote' 'الاتصال عن بُعد' 0xE703 'Remote Desktop and remote assistance.' 'سطح المكتب البعيد والمساعدة عن بُعد.' $RemoteActions $null),
    (New-Category 'backup' 'Backup' 'النسخ الاحتياطي' 0xE74E 'Back up user files and manage restore points.' 'نسخ ملفات المستخدم وإدارة نقاط الاستعادة.' $BackupActions $null),
    (New-Category 'hardware' 'Hardware' 'العتاد' 0xE7F4 'Hardware details, disk health and drivers.' 'تفاصيل العتاد وصحة الأقراص والتعريفات.' $HardwareActions $null),
    (New-Category 'reports' 'Reports & Logs' 'التقارير والسجلات' 0xE8A5 'Reports for the PC and the activity log.' 'تقارير الجهاز وسجل العمليات.' $ReportActions $null)
)

$script:CatById = @{}
$script:AllActions = @()
$script:ActionById = @{}
foreach ($c in $script:Categories) {
    $script:CatById[$c.Id] = $c
    foreach ($a in $c.Actions) { $script:AllActions += $a; $script:ActionById[$a.Id] = $a }
}
$QuickActionIds = @('p.fix', 'n.flushdns', 's.clean', 'n.ipconfig', 's.explorer', 'rep.html')

# ==========================================================
#  PAGES
# ==========================================================
function Invoke-Safe([scriptblock]$Code) {
    try { & $Code } catch { Add-OutLine ('[ERROR] ' + $_.Exception.Message) }
}

function Invoke-Action($Action) {
    $script:CurrentAction = $Action
    try { & $Action.Run } catch { Add-OutLine ('[ERROR] ' + $_.Exception.Message) }
}

function New-ActionCard($Action, [bool]$ShowCategory) {
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $script:Window.FindResource('CardBtn')
    if ($Action.Danger) { $b.Tag = 'danger' }
    $b.DataContext = $Action
    $dp = New-Object System.Windows.Controls.DockPanel
    $ic = New-Object System.Windows.Controls.TextBlock
    $ic.Text = $Action.Category.Glyph
    $ic.FontFamily = 'Segoe MDL2 Assets'
    $ic.FontSize = 18
    $ic.Foreground = $(if ($Action.Danger) { Br '#DC2626' } else { Br '#1769E0' })
    $ic.VerticalAlignment = 'Center'
    $ic.Margin = '0,0,12,0'
    [System.Windows.Controls.DockPanel]::SetDock($ic, 'Left')
    [void]$dp.Children.Add($ic)
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.VerticalAlignment = 'Center'
    $t = New-Text (T $Action.En $Action.Ar) '#0E2240' 13.5
    $t.FontWeight = 'Medium'
    [void]$sp.Children.Add($t)
    if ($ShowCategory) { [void]$sp.Children.Add((New-Text (T $Action.Category.En $Action.Category.Ar) '#5B6B85' 11 '0,2,0,0')) }
    [void]$dp.Children.Add($sp)
    $b.Content = $dp
    $b.Add_Click({ param($s, $e) Invoke-Action $s.DataContext })
    $h = $script:ActionHelp[$Action.Id]
    if ($h) { Set-Tip $b (T $Action.En $Action.Ar) (T $h[0] $h[1]) -Danger:$Action.Danger }
    $b
}

# Dark pop-up box with a title and a simple explanation, shown when the mouse is over an element
function New-Tip([string]$Title, [string]$Body, [switch]$Danger) {
    $tt = New-Object System.Windows.Controls.ToolTip
    $tt.Background = Br '#FFFFFF'
    $tt.Foreground = Br '#0E2240'
    $tt.BorderBrush = $(if ($Danger) { Br '#DC2626' } else { Br '#1769E0' })
    $tt.BorderThickness = '1'
    $tt.Padding = '12,9'
    $tt.FlowDirection = Get-Flow
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.MaxWidth = 330
    if ($Title) {
        $t = New-Text $Title '#0E2240' 13 '0,0,0,4'
        $t.FontWeight = 'SemiBold'
        [void]$sp.Children.Add($t)
    }
    [void]$sp.Children.Add((New-Text $Body '#33476A' 12.5))
    if ($Danger) {
        [void]$sp.Children.Add((New-Text (T 'Careful: this one asks you to confirm first, because it can be hard to undo.' 'انتبه: هذه الأداة تطلب تأكيدًا أولًا، لأن التراجع عنها قد يكون صعبًا.') '#DC2626' 12 '0,7,0,0'))
    }
    $tt.Content = $sp
    $tt
}

function Set-Tip($Element, [string]$Title, [string]$Body, [switch]$Danger) {
    $Element.ToolTip = New-Tip $Title $Body -Danger:$Danger
    [System.Windows.Controls.ToolTipService]::SetInitialShowDelay($Element, 400)
    [System.Windows.Controls.ToolTipService]::SetShowDuration($Element, 60000)
    [System.Windows.Controls.ToolTipService]::SetPlacement($Element, 'Bottom')
}

function New-SectionTitle([string]$Text) {
    $t = New-Text $Text '#33476A' 14 '0,6,0,12'
    $t.FontWeight = 'SemiBold'
    $t
}

function Show-Home {
    $PageTitle.Text = T 'Dashboard' 'لوحة المعلومات'
    $PageSub.Text = T 'An overview of this PC. Pick a section on the left, or search for a tool.' 'نظرة عامة على هذا الجهاز. اختر قسمًا من القائمة أو ابحث عن أداة.'

    $head = New-Object System.Windows.Controls.DockPanel
    $head.Margin = '0,0,12,0'
    $refresh = New-Object System.Windows.Controls.Button
    $refresh.Content = T 'Refresh' 'تحديث'
    $refresh.Style = $script:Window.FindResource('SmallBtn')
    $refresh.VerticalAlignment = 'Center'
    $refresh.Add_Click({ $script:HomeData = $null; Show-Page 'home' })
    Set-Tip $refresh '' (T 'Read the PC information again.' 'يقرأ معلومات الجهاز من جديد.')
    [System.Windows.Controls.DockPanel]::SetDock($refresh, 'Right')
    [void]$head.Children.Add($refresh)
    [void]$head.Children.Add((New-SectionTitle (T 'This PC' 'هذا الجهاز')))
    [void]$ContentPanel.Children.Add($head)

    $wrap = New-Object System.Windows.Controls.WrapPanel
    $wrap.Margin = '0,0,0,14'
    $d = $script:HomeData
    if (-not $d) {
        [void]$wrap.Children.Add((New-Text (T 'Loading PC information...' 'جارٍ تحميل معلومات الجهاز...') '#5B6B85' 13 '0,0,0,12'))
        if (-not $script:HomeLoading) {
            $script:HomeLoading = $true
            Start-DataTask $script:HomeScript {
                param($r)
                $script:HomeLoading = $false
                $script:HomeData = @($r)[0]
                if ($script:CurrentPage -eq 'home' -and -not $SearchBox.Text) { Show-Page 'home' }
            }
        }
    } else {
        $ramTxt  = T ('{0:N1} GB  ({1}% in use)' -f $d.RamGB, $d.RamUsed) ('{0:N1} جيجابايت  ({1}% مستخدم)' -f $d.RamGB, $d.RamUsed)
        $diskTxt = T ('{0:N0} GB free of {1:N0} GB' -f $d.DiskFree, $d.DiskTotal) ('{0:N0} جيجابايت متاح من {1:N0}' -f $d.DiskFree, $d.DiskTotal)
        $upTxt   = T ('{0} d  {1} h  {2} m' -f $d.UpD, $d.UpH, $d.UpM) ('{0} يوم  {1} ساعة  {2} دقيقة' -f $d.UpD, $d.UpH, $d.UpM)
        $domTxt  = $(if ($d.PartOfDomain) { (T 'Domain: ' 'دومين: ') + $d.Domain } else { (T 'Workgroup: ' 'مجموعة عمل: ') + $d.Domain })
        $diskColor = $(if ($d.DiskTotal -gt 0 -and ($d.DiskFree / $d.DiskTotal) -lt 0.1) { '#D97706' } else { '#0E2240' })
        $ramColor  = $(if ($d.RamUsed -ge 90) { '#D97706' } else { '#0E2240' })
        $cards = @(
            @((T 'Computer name' 'اسم الجهاز'), $d.Computer, '#0E2240'),
            @((T 'User' 'المستخدم'), $d.User, '#0E2240'),
            @((T 'Windows' 'ويندوز'), $d.OS, '#0E2240'),
            @((T 'Model' 'الطراز'), $d.Model, '#0E2240'),
            @((T 'Serial number' 'الرقم التسلسلي'), $d.Serial, '#0E2240'),
            @((T 'Processor' 'المعالج'), $d.CPU, '#0E2240'),
            @((T 'Memory' 'الذاكرة'), $ramTxt, $ramColor),
            @((T 'System drive' 'قرص النظام'), $diskTxt, $diskColor),
            @((T 'IP address' 'عنوان IP'), $d.IP, '#0E2240'),
            @((T 'Gateway' 'البوابة'), $d.Gateway, '#0E2240'),
            @((T 'Uptime' 'مدة التشغيل'), $upTxt, '#0E2240'),
            @((T 'Network' 'الشبكة'), $domTxt, '#0E2240')
        )
        foreach ($c in $cards) { [void]$wrap.Children.Add((New-InfoCard $c[0] $c[1] $c[2])) }
    }
    [void]$ContentPanel.Children.Add($wrap)

    [void]$ContentPanel.Children.Add((New-SectionTitle (T 'Quick actions' 'إجراءات سريعة')))
    $qa = New-Object System.Windows.Controls.WrapPanel
    foreach ($id in $QuickActionIds) { if ($script:ActionById[$id]) { [void]$qa.Children.Add((New-ActionCard $script:ActionById[$id] $true)) } }
    [void]$ContentPanel.Children.Add($qa)
}

function New-InfoCard([string]$Label, [string]$Value, [string]$Color) {
    $b = New-Object System.Windows.Controls.Border
    $b.Width = 268
    $b.Margin = '0,0,12,12'
    $b.Padding = '14,10'
    $b.Background = Br '#FFFFFF'
    $b.BorderBrush = Br '#D5E2F3'
    $b.BorderThickness = '1'
    $b.CornerRadius = '10'
    $sp = New-Object System.Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Text $Label '#5B6B85' 11.5))
    $v = New-Object System.Windows.Controls.TextBox
    $v.Text = $(if ($Value) { $Value } else { '-' })
    $v.IsReadOnly = $true
    $v.BorderThickness = '0'
    $v.Background = [System.Windows.Media.Brushes]::Transparent
    $v.Foreground = Br $Color
    $v.FontSize = 14
    $v.FontWeight = 'SemiBold'
    $v.Padding = '0,3,0,0'
    $v.TextWrapping = 'Wrap'
    [void]$sp.Children.Add($v)
    $b.Child = $sp
    $b
}

function Show-Search {
    $q = $SearchBox.Text.Trim()
    $PageTitle.Text = T 'Search results' 'نتائج البحث'
    $PageSub.Text = '"' + $q + '"'
    $nq = ConvertTo-SearchText $q
    $hits = @($script:AllActions | Where-Object {
        (ConvertTo-SearchText $_.En).Contains($nq) -or (ConvertTo-SearchText $_.Ar).Contains($nq) -or
        (ConvertTo-SearchText $_.Category.En).Contains($nq) -or (ConvertTo-SearchText $_.Category.Ar).Contains($nq)
    })
    if (-not $hits) {
        [void]$ContentPanel.Children.Add((New-Text (T 'No tools match your search.' 'لا توجد أدوات تطابق بحثك.') '#5B6B85' 14))
        return
    }
    $wrap = New-Object System.Windows.Controls.WrapPanel
    foreach ($a in $hits) { [void]$wrap.Children.Add((New-ActionCard $a $true)) }
    [void]$ContentPanel.Children.Add($wrap)
}

function Show-Page([string]$Id) {
    $script:CurrentPage = $Id
    $ContentPanel.Children.Clear()
    $ContentScroll.ScrollToTop()
    if ($Id -eq 'home')   { Show-Home; return }
    if ($Id -eq 'search') { Show-Search; return }
    $cat = $script:CatById[$Id]
    $PageTitle.Text = T $cat.En $cat.Ar
    $PageSub.Text = T $cat.SubEn $cat.SubAr
    if ($cat.Custom) { & $cat.Custom }
    $wrap = New-Object System.Windows.Controls.WrapPanel
    foreach ($a in $cat.Actions) { [void]$wrap.Children.Add((New-ActionCard $a $false)) }
    [void]$ContentPanel.Children.Add($wrap)
}

function Open-Section([string]$Id) {
    $script:LastPage = $Id
    if ($SearchBox.Text) { $SearchBox.Text = '' }   # TextChanged shows LastPage
    else { Show-Page $Id }
    Update-NavSelection
}

function Update-NavSelection {
    foreach ($rb in $NavPanel.Children) { $rb.IsChecked = ($rb.DataContext -eq $script:LastPage) }
}

function New-NavItem([string]$Id, [string]$Glyph, [string]$Text) {
    $rb = New-Object System.Windows.Controls.RadioButton
    $rb.Style = $script:Window.FindResource('NavBtn')
    $rb.GroupName = 'nav'
    $rb.DataContext = $Id
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = 'Horizontal'
    $ic = New-Object System.Windows.Controls.TextBlock
    $ic.Text = $Glyph
    $ic.FontFamily = 'Segoe MDL2 Assets'
    $ic.FontSize = 15
    $ic.Width = 28
    $ic.VerticalAlignment = 'Center'
    $tx = New-Object System.Windows.Controls.TextBlock
    $tx.Text = $Text
    $tx.FontSize = 13.5
    $tx.VerticalAlignment = 'Center'
    [void]$sp.Children.Add($ic)
    [void]$sp.Children.Add($tx)
    $rb.Content = $sp
    $rb.Add_Click({ param($s, $e) Invoke-Safe { Open-Section $s.DataContext } })
    $rb
}

function Build-Nav {
    $NavPanel.Children.Clear()
    $homeItem = New-NavItem 'home' ([string][char]0xE80F) (T 'Dashboard' 'لوحة المعلومات')
    Set-Tip $homeItem (T 'Dashboard' 'لوحة المعلومات') (T 'Main information about this PC, plus the most used tools.' 'أهم معلومات هذا الجهاز، مع الأدوات الأكثر استعمالًا.')
    [System.Windows.Controls.ToolTipService]::SetPlacement($homeItem, 'Right')
    [void]$NavPanel.Children.Add($homeItem)
    foreach ($c in $script:Categories) {
        $item = New-NavItem $c.Id $c.Glyph (T $c.En $c.Ar)
        Set-Tip $item (T $c.En $c.Ar) (T $c.SubEn $c.SubAr)
        [System.Windows.Controls.ToolTipService]::SetPlacement($item, 'Right')
        [void]$NavPanel.Children.Add($item)
    }
    Update-NavSelection
}

function Set-Language([string]$L) {
    $script:Lang = $L
    $Window.FlowDirection = Get-Flow
    $OutBox.FlowDirection = 'LeftToRight'
    $LangBtn.Content = $(if ($L -eq 'ar') { 'English' } else { 'العربية' })
    $AdminTxt.Text = $(if ($IsAdmin) { '● ' + (T 'Running as Administrator' 'يعمل بصلاحيات المسؤول') } else { '● ' + (T 'Not running as Administrator' 'لا يعمل بصلاحيات المسؤول') })
    $AdminTxt.Foreground = $(if ($IsAdmin) { Br '#4ADE80' } else { Br '#FFB020' })
    $SearchHint.Text = T 'Search tools...' 'ابحث عن أداة...'
    $OutTitle.Text = T 'OUTPUT' 'المخرجات'
    $CopyBtn.Content = T 'Copy' 'نسخ'
    $SaveBtn.Content = T 'Save' 'حفظ'
    $ClearBtn.Content = T 'Clear' 'مسح'
    $StopBtn.Content = T 'Stop' 'إيقاف'
    Set-Tip $CopyBtn '' (T 'Copy everything in the output panel, to paste it in a message or a ticket.' 'ينسخ كل ما في لوحة المخرجات، لتلصقه في رسالة أو تذكرة.')
    Set-Tip $SaveBtn '' (T 'Save the output panel to a text file.' 'يحفظ لوحة المخرجات في ملف نصي.')
    Set-Tip $ClearBtn '' (T 'Empty the output panel.' 'يفرّغ لوحة المخرجات.')
    Set-Tip $StopBtn '' (T 'Stop the tool that is running now.' 'يوقف الأداة التي تعمل الآن.')
    Set-Tip $LangBtn '' (T 'Switch the language of the program to Arabic.' 'يحوّل لغة البرنامج إلى الإنجليزية.')
    if ($script:Busy) { Set-BusyUI $true $script:Busy.Title } else { Set-BusyUI $false '' }
    Build-Nav
    Show-Page $script:CurrentPage
}

# Collects the dashboard data in the background
$script:HomeScript = {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $sys = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'"
    $ip = Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
    $up = (Get-Date) - $os.LastBootUpTime
    [pscustomobject]@{
        Computer = $env:COMPUTERNAME
        User = "$env:USERDOMAIN\$env:USERNAME"
        OS = "$($os.Caption)  ($($os.Version))"
        Model = "$($cs.Manufacturer) $($cs.Model)"
        Serial = (Get-CimInstance Win32_BIOS).SerialNumber
        CPU = ((Get-CimInstance Win32_Processor | Select-Object -First 1).Name -replace '\s+', ' ').Trim()
        RamGB = $cs.TotalPhysicalMemory / 1GB
        RamUsed = [math]::Round((1 - ($os.FreePhysicalMemory * 1KB) / $cs.TotalPhysicalMemory) * 100)
        DiskFree = $sys.FreeSpace / 1GB
        DiskTotal = $sys.Size / 1GB
        IP = $(if ($ip) { $ip.IPv4Address[0].IPAddress } else { '-' })
        Gateway = $(if ($ip) { $ip.IPv4DefaultGateway[0].NextHop } else { '-' })
        UpD = $up.Days; UpH = $up.Hours; UpM = $up.Minutes
        PartOfDomain = $cs.PartOfDomain
        Domain = $(if ($cs.PartOfDomain) { $cs.Domain } else { $cs.Workgroup })
    }
}

# ==========================================================
#  START
# ==========================================================
try {
    $script:Window = [System.Windows.Markup.XamlReader]::Parse($MainXaml)
    $Window = $script:Window
    $ico = Get-LogoIcon
    if ($ico) { $Window.Icon = $ico }
    $logo = Get-LogoImage 128
    if ($logo) { $Window.FindName('LogoImg').Source = $logo }
    foreach ($name in 'NavPanel', 'LangBtn', 'AdminTxt', 'PageTitle', 'PageSub', 'SearchBox', 'SearchHint', 'ContentScroll', 'ContentPanel',
                      'OutTitle', 'CopyBtn', 'SaveBtn', 'ClearBtn', 'OutBox', 'StopBtn', 'BusyBar', 'StatusTxt') {
        Set-Variable -Name $name -Value $Window.FindName($name) -Scope Script
    }

    $script:OutDoc = New-Object System.Windows.Documents.FlowDocument
    $script:OutDoc.PagePadding = '0'
    $script:OutDoc.PageWidth = 2400
    $script:OutDoc.FontFamily = 'Consolas, Segoe UI'
    $OutBox.Document = $script:OutDoc

    $script:CurrentPage = 'home'
    $script:LastPage = 'home'
    $script:HomeData = $null
    $script:HomeLoading = $false

    # ---- events ----
    $LangBtn.Add_Click({ Invoke-Safe { Set-Language $(if ($script:Lang -eq 'ar') { 'en' } else { 'ar' }); Save-Settings } })
    $SearchBox.Add_TextChanged({
        Invoke-Safe {
            $SearchHint.Visibility = $(if ($SearchBox.Text) { 'Collapsed' } else { 'Visible' })
            if ($SearchBox.Text.Trim()) { Show-Page 'search' } else { Show-Page $script:LastPage }
        }
    })
    $CopyBtn.Add_Click({ Invoke-Safe { $t = Get-OutputText; if ($t.Trim()) { [System.Windows.Clipboard]::SetText($t) } } })
    $SaveBtn.Add_Click({
        Invoke-Safe {
            $d = New-Object Microsoft.Win32.SaveFileDialog
            $d.Filter = 'Text file (*.txt)|*.txt'
            $d.InitialDirectory = $Desk
            $d.FileName = 'IT_Helper_Output_{0}.txt' -f (Get-Date -Format 'yyyyMMdd_HHmm')
            if ($d.ShowDialog($Window)) { Set-Content -LiteralPath $d.FileName -Value (Get-OutputText) -Encoding UTF8; Add-OutLine ('[OK] ' + (T 'Saved: ' 'تم الحفظ: ') + $d.FileName) }
        }
    })
    $ClearBtn.Add_Click({ $script:OutDoc.Blocks.Clear() })
    $StopBtn.Add_Click({ Invoke-Safe { Stop-CurrentTask } })
    $Window.Add_Closing({ foreach ($j in @($script:Jobs)) { try { [void]$j.PS.BeginStop($null, $null) } catch { } } })
    $Window.Dispatcher.Add_UnhandledException({ param($s, $e) $e.Handled = $true; try { Add-OutLine ('[ERROR] ' + $e.Exception.Message) } catch { } })

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(120)
    $timer.Add_Tick({ Invoke-Safe { Update-Jobs } })

    Set-Language $script:Lang
    Add-OutLine (T "IT Helper by Techvers v$AppVersion - ready." "IT Helper by Techvers v$AppVersion - جاهز.")
    if (-not $IsAdmin) { Add-OutLine ('[WARN] ' + (T 'Not running as Administrator. Most tools will fail. Start it with ITHelper.bat.' 'لا يعمل بصلاحيات المسؤول، ومعظم الأدوات ستفشل. شغّله من ITHelper.bat.')) }

    if ($SelfTest) {
        # Build every page in both languages, check data collection, then quit. Runs no tool.
        $script:HomeData = & $script:HomeScript
        foreach ($L in 'en', 'ar') {
            Set-Language $L
            foreach ($p in @('home') + @($script:Categories | ForEach-Object { $_.Id })) { Show-Page $p }
            $SearchBox.Text = 'printer'; $SearchBox.Text = 'طابعة'; $SearchBox.Text = 'zzzz'; $SearchBox.Text = ''
        }
        [void][scriptblock]::Create($script:Prelude)
        $noHelp = @($script:AllActions | Where-Object { -not $script:ActionHelp[$_.Id] } | ForEach-Object { $_.Id })
        if ($noHelp) { throw "Tools without help text: $($noHelp -join ', ')" }
        $noAppHelp = @($SoftwareList | Where-Object { -not $script:SoftwareHelp[$_.Id] } | ForEach-Object { $_.Id })
        if ($noAppHelp) { throw "Programs without help text: $($noAppHelp -join ', ')" }
        $tips = @($script:AllActions | ForEach-Object { New-ActionCard $_ $false } | Where-Object { $_.ToolTip -is [System.Windows.Controls.ToolTip] }).Count
        "Tooltips: $tips of $($script:AllActions.Count) tools"
        "SELFTEST OK: $($script:Categories.Count) sections, $($script:AllActions.Count) tools"
        "Home: $($script:HomeData.Computer) | $($script:HomeData.OS) | IP $($script:HomeData.IP)"
        exit 0
    }

    $timer.Start()
    [void]$Window.ShowDialog()
    $timer.Stop()
} catch {
    $msg = "IT Helper by Techvers could not start:`n`n$($_.Exception.Message)`n`n$($_.InvocationInfo.PositionMessage)"
    if ($SelfTest) { Write-Output "SELFTEST FAILED: $msg"; exit 1 }
    [void][System.Windows.MessageBox]::Show($msg, 'IT Helper by Techvers', 'OK', 'Error')
    exit 1
}

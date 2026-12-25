param([switch]$Validate, [switch]$SelfTest, [string]$TestStatePath)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing, System.Net.Http
trap {
    try { [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'widget-error.log'), ($_ | Out-String), (New-Object Text.UTF8Encoding($false))) } catch { }
    if (-not $Validate -and -not $SelfTest) { [void][Windows.MessageBox]::Show('悬浮窗启动遇到错误，请查看同目录 widget-error.log。','codex-usage-monitor') }
    exit 1
}
$script:Root = $PSScriptRoot
$script:SettingsPath = Join-Path $script:Root 'settings.json'
$script:StatePath = Join-Path $script:Root 'state.json'
$script:ShowFlag = Join-Path $script:Root 'show.flag'
$identityAssembly=Join-Path $script:Root 'codex-usage-monitor.exe'
if (Test-Path -LiteralPath $identityAssembly) {
    [void][Reflection.Assembly]::LoadFrom($identityAssembly)
} else {
    Add-Type -Path (Join-Path $script:Root 'DesktopIdentity.cs')
}
$script:DesktopName=[WidgetDesktopIdentity]::GetName()
$script:Config = @{ period='today'; interval=5; opacity=0.96; topmost=$true; compact=$false; left=$null; top=$null; codexExe=''; collectionDirectories=$null; collectionHomes=$null; antigravityEnabled=$true; antigravityInterval=600; agyExe=''; antigravityProxy=''; activeTab='all' }
if (Test-Path -LiteralPath $script:SettingsPath) {
    try {
        $saved = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($property in $saved.PSObject.Properties) { if ($script:Config.ContainsKey($property.Name)) { $script:Config[$property.Name] = $property.Value } }
    } catch { }
}
$script:Config.opacity = [Math]::Max(0.6, [Math]::Min(1.0, [double]$script:Config.opacity))
if (@('today','week','month','30days') -notcontains $script:Config.period) { $script:Config.period='today' }
if (@(5,15,30) -notcontains [int]$script:Config.interval) { $script:Config.interval=5 }
$script:Config.antigravityEnabled = [bool]$script:Config.antigravityEnabled
if (@(0,300,600,900,1800) -notcontains [int]$script:Config.antigravityInterval) { $script:Config.antigravityInterval=600 }
if (@('all','codex','antigravity') -notcontains [string]$script:Config.activeTab) { $script:Config.activeTab='all' }
$script:Labels = @{today='今日'; week='近 7 天'; month='本月'; '30days'='近 30 天'}

[xml]$layout = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
 Title="codex-usage-monitor" Width="370" Height="562" MinWidth="370" MinHeight="130" WindowStyle="None"
 AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize" ShowInTaskbar="False"
 FontFamily="Segoe UI, Microsoft YaHei UI" Foreground="#F3F6F7" Topmost="True" WindowStartupLocation="Manual">
 <Window.Resources>
  <Style TargetType="Button">
   <Setter Property="Foreground" Value="#AAB5BA"/><Setter Property="Background" Value="Transparent"/>
   <Setter Property="BorderThickness" Value="0"/><Setter Property="Padding" Value="7,4"/>
   <Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="13"/>
   <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
    <Border x:Name="ButtonBorder" Background="{TemplateBinding Background}" CornerRadius="5" Padding="{TemplateBinding Padding}">
     <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border><ControlTemplate.Triggers>
     <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ButtonBorder" Property="Background" Value="#293438"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
    </ControlTemplate.Triggers>
   </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType="TextBlock"><Setter Property="TextOptions.TextFormattingMode" Value="Display"/></Style>
 </Window.Resources>
 <Border Margin="10" CornerRadius="17" Background="#151C20" BorderBrush="#344248" BorderThickness="1">
  <Border.Effect><DropShadowEffect Color="#000000" BlurRadius="14" ShadowDepth="3" Opacity="0.35"/></Border.Effect>
  <Grid Margin="18,13,18,12">
   <Grid.RowDefinitions><RowDefinition Height="32"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="25"/></Grid.RowDefinitions>
   <Grid x:Name="DragArea" Background="Transparent" Cursor="SizeAll">
    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
     <Ellipse x:Name="StatusDot" Fill="#5EE5BB" Width="6" Height="6" Margin="0,0,8,0"/>
     <TextBlock Text="USAGE" FontSize="12" FontWeight="Bold" Foreground="#E6F4EE" VerticalAlignment="Center"/>
     <TextBlock Text=" / MONITOR" FontSize="10" Foreground="#748990" VerticalAlignment="Center" Margin="4,1,0,0"/>
    </StackPanel>
    <Button x:Name="MenuButton" Grid.Column="1" Content="···" ToolTip="设置 / 时间范围 / 模型价格" AutomationProperties.Name="设置菜单"/>
    <Button x:Name="HideButton" Grid.Column="2" Content="—" ToolTip="收起到系统托盘" AutomationProperties.Name="收起到托盘"/>
    <Button x:Name="CloseButton" Grid.Column="3" Content="×" ToolTip="收起到托盘（右键托盘可退出）" AutomationProperties.Name="收起到托盘"/>
   </Grid>
   <Border x:Name="TabBar" Grid.Row="1" Background="#1D262B" CornerRadius="8" Padding="2" Margin="0,6,0,2">
    <Grid>
     <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
     <Button x:Name="TabAgButton" Content="Antigravity" FontSize="11" Padding="6,4" Foreground="#8FA3AD" Background="Transparent"/>
     <Button x:Name="TabCodexButton" Grid.Column="1" Content="Codex" FontSize="11" Padding="6,4" Foreground="#8FA3AD" Background="Transparent"/>
     <Button x:Name="TabAllButton" Grid.Column="2" Content="全部" FontSize="11" Padding="6,4" Foreground="#68E3BC" Background="#2D4148" FontWeight="SemiBold"/>
    </Grid>
   </Border>
   <Grid Grid.Row="2">
    <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel x:Name="FullView" Margin="0,12,0,0">
     <DockPanel Margin="0,0,0,6">
      <TextBlock x:Name="RangeLabel" Text="今日" FontSize="12" Foreground="#91A5AE" DockPanel.Dock="Left"/>
      <TextBlock x:Name="SourceLabel" Text="Codex + Antigravity" FontSize="10" Foreground="#667D87" HorizontalAlignment="Right"/>
     </DockPanel>
     <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <StackPanel><TextBlock x:Name="TokenValue" Text="—" FontSize="34" FontWeight="SemiBold"/>
       <TextBlock Text="TOKENS" FontSize="10" Foreground="#7D949E" Margin="1,1,0,0"/></StackPanel>
      <StackPanel Grid.Column="1" HorizontalAlignment="Right" VerticalAlignment="Center">
       <TextBlock x:Name="CostValue" Text="—" FontSize="25" FontWeight="SemiBold" Foreground="#68E3BC" HorizontalAlignment="Right"/>
       <TextBlock Text="API 等价 · USD" FontSize="10" Foreground="#7D949E" HorizontalAlignment="Right" Margin="0,4,0,0"/>
      </StackPanel>
     </Grid>
     <Border Height="1" Background="#2B383E" Margin="0,15,0,12"/>
     <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
      <StackPanel><TextBlock Text="未缓存输入" FontSize="10" Foreground="#7D949E"/><TextBlock x:Name="InputValue" Text="—" FontSize="14" Margin="0,4,0,0"/></StackPanel>
      <StackPanel Grid.Column="1"><TextBlock Text="缓存输入" FontSize="10" Foreground="#7D949E"/><TextBlock x:Name="CacheValue" Text="—" FontSize="14" Margin="0,4,0,0"/></StackPanel>
      <StackPanel Grid.Column="2"><TextBlock Text="输出" FontSize="10" Foreground="#7D949E"/><TextBlock x:Name="OutputValue" Text="—" FontSize="14" Margin="0,4,0,0"/></StackPanel>
     </Grid>
     <TextBlock x:Name="ModelLine" Text="正在连接本地统计服务…" FontSize="10" Foreground="#8FA3AD" TextTrimming="CharacterEllipsis" Margin="0,13,0,0"/>
     <TextBlock x:Name="CoverageLine" Text="费用为估算，非订阅扣款" FontSize="10" Foreground="#C5AD78" TextTrimming="CharacterEllipsis" Margin="0,5,0,0"/>
    </StackPanel>
    <Grid x:Name="CompactView" Visibility="Collapsed" VerticalAlignment="Center">
     <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
     <TextBlock x:Name="CompactTokens" Text="— tokens" FontSize="23" FontWeight="SemiBold" VerticalAlignment="Center"/>
     <TextBlock x:Name="CompactCost" Grid.Column="1" Text="—" Foreground="#68E3BC" FontSize="23" FontWeight="SemiBold" VerticalAlignment="Center"/>
    </Grid>
    <StackPanel x:Name="CodexQuotaSection" Grid.Row="1" Margin="0,8,0,8">
     <Border Height="1" Background="#2B383E" Margin="0,0,0,10"/>
     <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <TextBlock x:Name="FiveHourValue" Text="5 小时 · 等待数据" FontSize="11" Foreground="#E1E9EB"/>
      <TextBlock x:Name="FiveHourReset" Grid.Column="1" Text="" FontSize="10" Foreground="#7D949E"/>
     </Grid>
     <ProgressBar x:Name="FiveHourBar" Height="4" Minimum="0" Maximum="100" Value="0" Foreground="#68E3BC" Background="#29383E" BorderThickness="0" Margin="0,6,0,10"/>
     <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <TextBlock x:Name="SevenDayValue" Text="7 天 · 等待数据" FontSize="11" Foreground="#E1E9EB"/>
      <TextBlock x:Name="SevenDayReset" Grid.Column="1" Text="" FontSize="10" Foreground="#7D949E"/>
     </Grid>
     <ProgressBar x:Name="SevenDayBar" Height="4" Minimum="0" Maximum="100" Value="0" Foreground="#68E3BC" Background="#29383E" BorderThickness="0" Margin="0,6,0,9"/>
     <TextBlock x:Name="QuotaStatus" Text="额度 · 正在读取" FontSize="9" Foreground="#91A5AE" TextTrimming="CharacterEllipsis"/>
    </StackPanel>
    <StackPanel x:Name="AgSection" Grid.Row="2" Margin="0,2,0,0">
     <Border Height="1" Background="#2B383E" Margin="0,0,0,8"/>
     <Grid Margin="0,0,0,6">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <TextBlock Text="ANTIGRAVITY" FontSize="10" FontWeight="Bold" Foreground="#D5E8E3"/>
      <TextBlock x:Name="AgStatus" Grid.Column="1" Text="等待查询" FontSize="9" Foreground="#91A5AE" TextTrimming="CharacterEllipsis"/>
     </Grid>
     <StackPanel x:Name="AgGroup0Panel" Margin="0,0,0,6">
      <Grid>
       <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
       <TextBlock x:Name="AgGroup0Title" Text="等待额度数据…" FontSize="10.5" Foreground="#E1E9EB" TextTrimming="CharacterEllipsis"/>
       <TextBlock x:Name="AgGroup0Reset" Grid.Column="1" Text="" FontSize="9.5" Foreground="#7D949E" Margin="6,0,0,0"/>
      </Grid>
      <ProgressBar x:Name="AgGroup0Bar" Height="3" Minimum="0" Maximum="100" Value="0" Foreground="#68E3BC" Background="#29383E" BorderThickness="0" Margin="0,4,0,0"/>
     </StackPanel>
     <StackPanel x:Name="AgGroup1Panel" Visibility="Collapsed" Margin="0,0,0,2">
      <Grid>
       <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
       <TextBlock x:Name="AgGroup1Title" Text="" FontSize="10.5" Foreground="#E1E9EB" TextTrimming="CharacterEllipsis"/>
       <TextBlock x:Name="AgGroup1Reset" Grid.Column="1" Text="" FontSize="9.5" Foreground="#7D949E" Margin="6,0,0,0"/>
      </Grid>
      <ProgressBar x:Name="AgGroup1Bar" Height="3" Minimum="0" Maximum="100" Value="0" Foreground="#68E3BC" Background="#29383E" BorderThickness="0" Margin="0,4,0,0"/>
     </StackPanel>
     <TextBlock x:Name="AgSummary" Text="" Visibility="Collapsed" FontSize="9.5" Foreground="#91A5AE" TextWrapping="Wrap" MaxHeight="34" Margin="0,2,0,4"/>
     <Button x:Name="AgInstallButton" Content="下载安装 Antigravity CLI ↗" Visibility="Collapsed" HorizontalAlignment="Left" FontSize="10" Padding="0,2,6,2" Margin="0,0,0,2" Foreground="#79EAC5" ToolTip="便携包不内置 agy.exe；点击打开官方下载页或复制/执行安装命令"/>
    </StackPanel>
   </Grid>
   <DockPanel Grid.Row="3" VerticalAlignment="Bottom">
    <Button x:Name="DetailButton" Content="完整面板 ↗" FontSize="10" Padding="0,2,4,0" DockPanel.Dock="Right" Foreground="#80BAA9" HorizontalAlignment="Right"/>
    <TextBlock x:Name="StatusLine" Text="正在连接 · 5 秒刷新" FontSize="10" Foreground="#728992" VerticalAlignment="Bottom" TextTrimming="CharacterEllipsis"/>
   </DockPanel>
  </Grid>
 </Border>
</Window>
'@
$reader = New-Object System.Xml.XmlNodeReader $layout
$script:Window = [Windows.Markup.XamlReader]::Load($reader)
$script:AppIcon=if(Test-Path -LiteralPath $identityAssembly) { [Drawing.Icon]::ExtractAssociatedIcon($identityAssembly) } else { [Drawing.SystemIcons]::Information.Clone() }
$script:Window.Icon=[Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($script:AppIcon.Handle,[Windows.Int32Rect]::Empty,[Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
$script:UI = @{}
foreach ($name in @('DragArea','StatusDot','MenuButton','HideButton','CloseButton','TabBar','TabAllButton','TabCodexButton','TabAgButton','SourceLabel','FullView','CompactView','RangeLabel','TokenValue','CostValue','InputValue','CacheValue','OutputValue','ModelLine','CoverageLine','CompactTokens','CompactCost','DetailButton','StatusLine','CodexQuotaSection','FiveHourValue','FiveHourReset','FiveHourBar','SevenDayValue','SevenDayReset','SevenDayBar','QuotaStatus','AgSection','AgStatus','AgGroup0Panel','AgGroup0Title','AgGroup0Reset','AgGroup0Bar','AgGroup1Panel','AgGroup1Title','AgGroup1Reset','AgGroup1Bar','AgSummary','AgInstallButton')) {
    $script:UI[$name] = $script:Window.FindName($name)
}
if ($Validate) { Write-Output 'WPF XAML valid; controls loaded.'; exit 0 }

if (-not $SelfTest) {
    $createdNew = $false
    # Windows named mutexes span desktops in one session. Keep sandbox tests
    # from suppressing the user's interactive desktop instance.
    $pathHash=[WidgetDesktopIdentity]::MutexSuffix($PSScriptRoot,$script:DesktopName)
    $script:ShowFlag=Join-Path $script:Root ('show.'+$pathHash+'.flag')
    $script:Mutex = New-Object System.Threading.Mutex($true, ('Local\CodexUsageFloatingWidget_'+$pathHash), [ref]$createdNew)
    if (-not $createdNew) {
        [IO.File]::WriteAllText($script:ShowFlag,'show')
        $script:Mutex.Dispose(); exit 0
    }
    [IO.File]::WriteAllText((Join-Path $script:Root 'widget-error.log'),'')
}
$script:Worker = $null
$script:AllowExit = $false
$script:LastState = $null
$script:LastRaw = ''
$script:LastStatusText = ''
$script:Window.Topmost = [bool]$script:Config.topmost
$script:Window.Opacity = [double]$script:Config.opacity
$script:Window.Left = [System.Windows.SystemParameters]::WorkArea.Right - $script:Window.Width - 20
$script:Window.Top = [System.Windows.SystemParameters]::WorkArea.Top + 70
if ($null -ne $script:Config.left -and $null -ne $script:Config.top) {
    $left=[double]$script:Config.left; $top=[double]$script:Config.top
    $virtualLeft=[System.Windows.SystemParameters]::VirtualScreenLeft
    $virtualTop=[System.Windows.SystemParameters]::VirtualScreenTop
    $virtualRight=$virtualLeft+[System.Windows.SystemParameters]::VirtualScreenWidth
    $virtualBottom=$virtualTop+[System.Windows.SystemParameters]::VirtualScreenHeight
    $script:Window.Left = [Math]::Max($virtualLeft,[Math]::Min($left,$virtualRight-370))
    $script:Window.Top = [Math]::Max($virtualTop,[Math]::Min($top,$virtualBottom-130))
}

function Save-Settings {
    $script:Config.left=$script:Window.Left; $script:Config.top=$script:Window.Top
    $text = $script:Config | ConvertTo-Json
    [IO.File]::WriteAllText($script:SettingsPath + '.tmp', $text, (New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath ($script:SettingsPath + '.tmp') -Destination $script:SettingsPath -Force
}
function Request-Refresh {
    [IO.File]::WriteAllText((Join-Path $script:Root 'refresh.flag'), '')
}
function Format-Tokens($n) {
    $n=[double]$n
    if ($n -ge 1000000000) { return ($n/1000000000).ToString('0.00')+'B' }
    if ($n -ge 1000000) { return ($n/1000000).ToString('0.00')+'M' }
    if ($n -ge 1000) { return ($n/1000).ToString('0.0')+'K' }
    return $n.ToString('N0')
}
function Open-Dashboard([string]$fragment="") {
    try {
        $url = [Uri][string]$script:LastState.baseUrl
        if ($url.Scheme -ne 'http' -or -not $url.IsLoopback -or $url.UserInfo) { throw '仅允许本机 HTTP 服务' }
        Start-Process ($url.AbsoluteUri+$fragment)
    } catch { [Windows.MessageBox]::Show($_.Exception.Message,'无法打开面板') | Out-Null }
}
function Show-Widget {
    $script:Window.WindowState='Normal'
    $script:Window.Show()
    $script:Window.Activate() | Out-Null
}
function Hide-ToTray {
    try { Save-Settings } catch { }
    $script:Window.Hide()
}
function Exit-Widget {
    $script:AllowExit = $true
    $script:Window.Close()
}
function Update-TabVisuals {
    $map=@{all=$script:UI.TabAllButton; codex=$script:UI.TabCodexButton; antigravity=$script:UI.TabAgButton}
    foreach ($key in $map.Keys) {
        $btn=$map[$key]
        if ([string]$script:Config.activeTab -eq $key) {
            $btn.Background='#2D4148'; $btn.Foreground='#68E3BC'; $btn.FontWeight='SemiBold'
        } else {
            $btn.Background='Transparent'; $btn.Foreground='#8FA3AD'; $btn.FontWeight='Normal'
        }
    }
}
function Apply-View {
    Update-TabVisuals
    $tab=[string]$script:Config.activeTab
    if ($script:Config.compact) {
        $script:UI.TabBar.Visibility='Collapsed'
        $script:UI.FullView.Visibility='Collapsed'; $script:UI.CompactView.Visibility='Visible'
        if ($tab -eq 'antigravity') {
            $script:UI.CodexQuotaSection.Visibility='Collapsed'; $script:UI.AgSection.Visibility='Visible'
        } else {
            $script:UI.CodexQuotaSection.Visibility='Visible'; $script:UI.AgSection.Visibility='Collapsed'
        }
        $script:Window.Height=270
    } else {
        $script:UI.TabBar.Visibility='Visible'
        $script:UI.FullView.Visibility='Visible'; $script:UI.CompactView.Visibility='Collapsed'
        if ($tab -eq 'codex') {
            $script:UI.CodexQuotaSection.Visibility='Visible'; $script:UI.AgSection.Visibility='Collapsed'; $script:Window.Height=464
        } elseif ($tab -eq 'antigravity') {
            $script:UI.CodexQuotaSection.Visibility='Collapsed'; $script:UI.AgSection.Visibility='Visible'; $script:Window.Height=456
        } elseif ($script:Config.antigravityEnabled) {
            $script:UI.CodexQuotaSection.Visibility='Visible'; $script:UI.AgSection.Visibility='Visible'; $script:Window.Height=562
        } else {
            $script:UI.CodexQuotaSection.Visibility='Visible'; $script:UI.AgSection.Visibility='Collapsed'; $script:Window.Height=464
        }
    }
    $script:UI.RangeLabel.Text = $script:Labels[$script:Config.period]
}
function Get-StatisticsFilterKey {
    if ($null -eq $script:Config.collectionHomes) { return '*' }
    return (@($script:Config.collectionHomes | ForEach-Object { ([IO.Path]::GetFullPath([string]$_)).TrimEnd('\').ToLowerInvariant() } | Sort-Object -Unique) -join '|')
}
function Paint-State {
    $s=$script:LastState
    Paint-Quota $s.quota
    Paint-AntigravityQuota $s.antigravityQuota
    if (-not $s) { return }
    $tab=[string]$script:Config.activeTab
    $view=if ($s.PSObject.Properties['views'] -and $null -ne $s.views -and $s.views.PSObject.Properties[$tab]) { $s.views.$tab } else { $s }
    $script:UI.SourceLabel.Text=switch ($tab) {
        'codex' { 'Codex 本地记录' }
        'antigravity' { 'Antigravity 本地记录' }
        default { 'Codex + Antigravity' }
    }
    $script:UI.RangeLabel.Text=if ($tab -eq 'antigravity') {
        $script:Labels[$script:Config.period]+' · Antigravity'
    } else {
        $script:Labels[$script:Config.period]+$(if ($null -ne $script:Config.collectionHomes) { ' · '+@($script:Config.collectionHomes).Count+'个目录' } else { ' · 全部目录' })
    }
    $samePeriod = $s.period -eq $script:Config.period -and ($tab -eq 'antigravity' -or (Get-StatisticsFilterKey) -eq $(if ($s.PSObject.Properties['filterKey']) { [string]$s.filterKey } else { '*' }))
    if ($null -ne $view.total -and $samePeriod) {
        $script:UI.TokenValue.Text=Format-Tokens $view.total
        $money='$'+([double]$view.usd).ToString('0.0000',[Globalization.CultureInfo]::InvariantCulture)
        $script:UI.CostValue.Text=$money
        $script:UI.InputValue.Text=Format-Tokens $view.uncached
        $script:UI.CacheValue.Text=Format-Tokens $view.cached
        $script:UI.OutputValue.Text=Format-Tokens $view.output
        $script:UI.CompactTokens.Text=(Format-Tokens $view.total)+' tokens'
        $script:UI.CompactCost.Text=$money
        $scopeHint=switch ($tab) { 'codex' {'（仅 Codex 所选目录）'} 'antigravity' {'（仅 Antigravity 本地会话）'} default {'（Codex + Antigravity）'} }
        $script:UI.TokenValue.ToolTip=([double]$view.total).ToString('N0')+' tokens'+$scopeHint
        $script:UI.ModelLine.Text=(@($view.models | Select-Object -First 2 | ForEach-Object {$_.name}) -join '  ·  ')
        $script:UI.ModelLine.ToolTip=(@($view.models | ForEach-Object { $_.name+'  '+(Format-Tokens $_.tokens)+' tokens / $'+([double]$_.usd).ToString('0.4') }) -join "`n")
        $coverage='价格覆盖率未知'
        if ($null -ne $view.coverage) { $coverage='已计价 '+([double]$view.coverage*100).ToString('0.0')+'%' }
        $viewWarnings=@($view.warnings | Where-Object { $_ })
        $script:UI.CoverageLine.Text=$coverage+' · '+ $(if ($viewWarnings.Count) { $viewWarnings -join ' / ' } else { '非订阅扣款' })
        $script:UI.CoverageLine.ToolTip='价格表日期：'+$view.pricingDate+"`n费用为标准 API 等价估算；不使用订阅 Fast credits 倍率。`n"+($viewWarnings -join "`n")
        $script:UI.CostValue.ToolTip=$script:UI.CoverageLine.ToolTip
        $script:UI.CompactCost.ToolTip=$script:UI.CoverageLine.Text+"`n"+$script:UI.CoverageLine.ToolTip
        if ($null -ne $view.coverage -and [double]$view.coverage -eq 0 -and [double]$view.total -gt 0) {
            $script:UI.CostValue.Text='未计价'; $script:UI.CompactCost.Text='未计价'
        }
    } elseif (-not $samePeriod) {
        $script:UI.TokenValue.Text='…'; $script:UI.CostValue.Text='…'
        $script:UI.CompactTokens.Text='正在切换…'; $script:UI.CompactCost.Text='…'
        foreach ($key in @('InputValue','CacheValue','OutputValue')) { $script:UI[$key].Text='—' }
        $script:UI.ModelLine.Text=''; $script:UI.CoverageLine.Text='正在读取所选时间和目录'
    }
    $fresh=$false
    if ($s.updatedAt) {
        $age=([DateTime]::UtcNow - [DateTime]::Parse($s.updatedAt).ToUniversalTime()).TotalSeconds
        $fresh=$age -lt [Math]::Max(20,([int]$script:Config.interval*3))
    }
    if ($s.ok -and $fresh -and $samePeriod) {
        $script:UI.StatusDot.Fill='#5EE5BB'
        $time=[TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::Parse($s.updatedAt).ToUniversalTime(),'China Standard Time').ToString('HH:mm:ss')
        $script:UI.StatusLine.Text=$script:Labels[$s.period]+' · '+$time+' · '+$script:Config.interval+'秒'
        $script:UI.StatusLine.ToolTip='北京时间；统计随本地日志写入更新。' + "`n最近记录：" + $view.lastEvent
    } else {
        $script:UI.StatusDot.Fill='#D8AD69'
        $script:UI.StatusLine.Text='等待数据 · 保留上次记录'
        $script:UI.StatusLine.ToolTip= $(if ($s.error) { $s.error } elseif (-not $samePeriod) { '正在切换时间范围' } else { '采集器未更新，请检查本地日志和 Node.js' })
    }
    if ($s.ok -and $view.warnings) {
        $script:UI.StatusDot.Fill='#D8AD69'
        $script:UI.StatusLine.ToolTip+="`n"+($view.warnings -join "`n")
    }
}

function Paint-Quota($quota) {
    $stamp=$null
    if ($quota.observedAt) { try { $stamp=[DateTime]::Parse($quota.observedAt).ToUniversalTime() } catch {} }
    $age=0
    if ($stamp) { $age=([DateTime]::UtcNow-$stamp).TotalSeconds }
    foreach ($pair in @(@{key='fiveHour';prefix='FiveHour';label='5 小时'},@{key='sevenDay';prefix='SevenDay';label='7 天'})) {
        $value=$quota.($pair.key)
        $text=$script:UI[($pair.prefix+'Value')]
        $reset=$script:UI[($pair.prefix+'Reset')]
        $bar=$script:UI[($pair.prefix+'Bar')]
        $bar.Value=0; $bar.Foreground='#60747D'
        $text.Text=$pair.label+' · 未提供'; $reset.Text=''
        $text.ToolTip='账号未返回该时长的额度；不会将其他额度窗口或 token 数量换算成此项。'
        $reset.ToolTip=$null
        if (-not $value -or $null -eq $value.usedPercent) { continue }
        $percent=[Math]::Max(0,[Math]::Min(100,[double]$value.usedPercent))
        $expired=$false
        if ($value.resetsAt) {
            $resetTime=([DateTime]'1970-01-01T00:00:00Z').ToUniversalTime().AddSeconds([double]$value.resetsAt)
            $remaining=$resetTime-[DateTime]::UtcNow
            $expired=$remaining.TotalSeconds -le 0
            $reset.ToolTip='北京时间 '+[TimeZoneInfo]::ConvertTimeBySystemTimeZoneId($resetTime,'China Standard Time').ToString('MM-dd HH:mm:ss')
            if ($expired) { $reset.Text='等待更新' }
            elseif ($remaining.TotalDays -ge 1) { $reset.Text=([Math]::Floor($remaining.TotalDays)).ToString()+'天'+$remaining.Hours+'小时后重置' }
            elseif ($remaining.TotalHours -ge 1) { $reset.Text=([Math]::Floor($remaining.TotalHours)).ToString()+'小时'+$remaining.Minutes+'分后重置' }
            else { $reset.Text=([Math]::Max(1,[Math]::Ceiling($remaining.TotalMinutes))).ToString()+'分钟后重置' }
        } else { $reset.Text='重置时间未知' }
        if ($expired) {
            $text.Text=$pair.label+' · 快照已过期'
            $text.ToolTip='上次已用 '+$percent.ToString('0.#')+'%；已过重置时间，等待新数据。'
            continue
        }
        $text.Text=$pair.label+' · 已用 '+$percent.ToString('0.#')+'%'
        $text.ToolTip='已用 '+$percent.ToString('0.#')+'%，剩余 '+(100-$percent).ToString('0.#')+'%。'
        $bar.Value=$percent
        $bar.Foreground= $(if ($percent -ge 95) { '#F18484' } elseif ($percent -ge 80) { '#E8BF76' } else { '#68E3BC' })
    }
    if ($stamp) {
        $source= $(if ($quota.source -eq 'local') { '本地快照' } elseif ($quota.error -or $age -gt 180) { '上次查询' } else { '实时查询' })
        $time=[TimeZoneInfo]::ConvertTimeBySystemTimeZoneId($stamp,'China Standard Time').ToString('MM-dd HH:mm')
        $script:UI.QuotaStatus.Text='额度 · '+$source+' '+$time
        if ($age -gt 300) { $script:UI.QuotaStatus.Text+='（旧）' }
        $script:UI.QuotaStatus.ToolTip='额度独立于上方 token 的日期范围。实时查询间隔约 60 秒；本地快照随正常聊天记录更新。'
    } else {
        $script:UI.QuotaStatus.Text='额度 · 暂无可用数据'
        $script:UI.QuotaStatus.ToolTip='请正常登录 Codex。可在 settings.json 设置 codexExe 为 Codex CLI 完整路径。'
    }
    if ($quota.error) { $script:UI.QuotaStatus.ToolTip+="`n"+$quota.error; $script:UI.QuotaStatus.Foreground='#C5AD78' }
    else { $script:UI.QuotaStatus.Foreground='#91A5AE' }
}

function Format-RemainingCountdown([double]$resetsAt) {
    $resetTime=([DateTime]'1970-01-01T00:00:00Z').ToUniversalTime().AddSeconds($resetsAt)
    $remaining=$resetTime-[DateTime]::UtcNow
    if ($remaining.TotalSeconds -le 0) { return @{ expired=$true; text='待更新'; time=$resetTime } }
    if ($remaining.TotalDays -ge 1) { $text=([Math]::Floor($remaining.TotalDays)).ToString()+'天'+$remaining.Hours+'h后' }
    elseif ($remaining.TotalHours -ge 1) { $text=([Math]::Floor($remaining.TotalHours)).ToString()+'h'+$remaining.Minutes+'m后' }
    else { $text=([Math]::Max(1,[Math]::Ceiling($remaining.TotalMinutes))).ToString()+'m后' }
    return @{ expired=$false; text=$text; time=$resetTime }
}

function Paint-AntigravityQuota($ag) {
    if (-not $script:Config.antigravityEnabled) {
        if ([string]$script:Config.activeTab -eq 'antigravity') {
            $script:UI.AgGroup0Panel.Visibility='Collapsed'; $script:UI.AgGroup1Panel.Visibility='Collapsed'
            $script:UI.AgStatus.Text='已关闭'
            $script:UI.AgStatus.Foreground='#91A5AE'
            $script:UI.AgSummary.Text='已在菜单中关闭 Antigravity 额度采集，可勾选开启'
            $script:UI.AgSummary.Visibility='Visible'
        }
        return
    }
    $panels=@(@{panel=$script:UI.AgGroup0Panel;title=$script:UI.AgGroup0Title;reset=$script:UI.AgGroup0Reset;bar=$script:UI.AgGroup0Bar},
              @{panel=$script:UI.AgGroup1Panel;title=$script:UI.AgGroup1Title;reset=$script:UI.AgGroup1Reset;bar=$script:UI.AgGroup1Bar})
    foreach ($slot in $panels) {
        $slot.panel.Visibility='Collapsed'
        $slot.bar.Value=0; $slot.bar.Foreground='#60747D'
        $slot.title.ToolTip=$null; $slot.reset.ToolTip=$null
    }
    $script:UI.AgSummary.Visibility='Collapsed'
    $script:UI.AgSummary.Text=''
    $script:UI.AgInstallButton.Visibility='Collapsed'
    $script:UI.AgStatus.Foreground='#91A5AE'
    $script:UI.AgStatus.ToolTip='通过已登录的 Antigravity CLI（agy usage --json）低频查询，独立于上方 token 日期范围。'

    if ($null -eq $ag -or $ag.source -eq 'disabled') {
        $script:UI.AgStatus.Text='正在查询'
        $script:UI.AgSummary.Text='正在获取 Antigravity 额度…'
        $script:UI.AgSummary.Visibility='Visible'
        return
    }
    if ($ag.source -eq 'manual' -and @($ag.groups).Count -eq 0) {
        $script:UI.AgStatus.Text='手动模式'
        $script:UI.AgSummary.Text='点击「··· → 立即刷新」获取 Antigravity 额度'
        $script:UI.AgSummary.Visibility='Visible'
        return
    }

    $groups=@($ag.groups | Where-Object { $null -ne $_ })
    if ($groups.Count -gt 0) {
        $count=[Math]::Min(2,$groups.Count)
        for ($i=0; $i -lt $count; $i++) {
            $g=$groups[$i]; $slot=$panels[$i]
            $slot.panel.Visibility='Visible'
            $label=if ($g.shortName) { [string]$g.shortName } else { [string]$g.name }
            $parts=@($label)
            $tips=@([string]$g.name)
            if ($g.description) { $tips+=[string]$g.description }
            $maxUsed=0.0
            $earliest=$null
            $anyActiveWindow=$false
            $anyExpired=$false
            $allFullNoReset=$true

            foreach ($wp in @(@{key='fiveHour';short='5h';long='5 小时'},@{key='weekly';short='周';long='周窗口'})) {
                $b=$g.($wp.key)
                if (-not $b -or $null -eq $b.remainingPercent) { continue }
                $rem=[Math]::Max(0.0,[Math]::Min(100.0,[double]$b.remainingPercent))
                $used=[Math]::Max(0.0,[Math]::Min(100.0,$(if ($null -ne $b.usedPercent) { [double]$b.usedPercent } else { 100.0-$rem })))
                $expired=$false
                $resetInfo=$null
                if ($b.resetsAt -and [double]$b.resetsAt -gt 0) {
                    $allFullNoReset=$false
                    $resetInfo=Format-RemainingCountdown ([double]$b.resetsAt)
                    $expired=$resetInfo.expired
                    $bjTime=[TimeZoneInfo]::ConvertTimeBySystemTimeZoneId($resetInfo.time,'China Standard Time').ToString('MM-dd HH:mm')
                    $tips+=($wp.long+'：剩余 '+$rem.ToString('0.#')+'% / 已用 '+$used.ToString('0.#')+'%（北京时间 '+$bjTime+$(if ($expired) {'，已过期'} else {''})+'）')
                    if (-not $expired) {
                        if ($null -eq $earliest -or [double]$b.resetsAt -lt $earliest.at) {
                            $earliest=@{at=[double]$b.resetsAt; text=$resetInfo.text; tip=('北京时间 '+$bjTime)}
                        }
                    }
                } else {
                    $tips+=($wp.long+'：剩余 '+$rem.ToString('0.#')+'% / 已用 '+$used.ToString('0.#')+'%'+$(if ($rem -ge 100) {'（满额）'} else {'（重置时间未知）'}))
                    if ($rem -lt 100) { $allFullNoReset=$false }
                }

                if ($expired) {
                    $anyExpired=$true
                    $parts+=($wp.short+'待更新')
                } else {
                    $anyActiveWindow=$true
                    $parts+=($wp.short+'余'+$rem.ToString('0.#')+'%')
                    if ($used -gt $maxUsed) { $maxUsed=$used }
                }
            }

            $slot.title.Text=$parts -join ' · '
            $slot.title.ToolTip=$tips -join "`n"
            if ($null -ne $earliest) {
                $slot.reset.Text=$earliest.text
                $slot.reset.ToolTip=$earliest.tip
            } elseif ($anyExpired -and -not $anyActiveWindow) {
                $slot.reset.Text='等待更新'
            } elseif ($allFullNoReset) {
                $slot.reset.Text='满额'
            } else {
                $slot.reset.Text=''
            }

            if ($anyActiveWindow) {
                $slot.bar.Value=$maxUsed
                $slot.bar.Foreground=$(if ($maxUsed -ge 95) { '#F18484' } elseif ($maxUsed -ge 80) { '#E8BF76' } else { '#68E3BC' })
            }
        }
    } else {
        $missingAgy = ($ag.errorCode -eq 'AGY_NOT_FOUND' -or ([string]$ag.error -match '找不到 Antigravity CLI'))
        if ($missingAgy) {
            $script:UI.AgSummary.Text='未检测到 Antigravity CLI（本地 Token 统计仍可用）'
            $script:UI.AgSummary.ToolTip=[string]$ag.error
            $script:UI.AgSummary.Visibility='Visible'
            $script:UI.AgInstallButton.Visibility='Visible'
        } else {
            $fallback=if ($ag.error) { [string]$ag.error } elseif ($ag.summaryText) { [string]$ag.summaryText } else { '暂无可用额度数据' }
            $script:UI.AgSummary.Text=$fallback
            $script:UI.AgSummary.ToolTip=$fallback
            $script:UI.AgSummary.Visibility='Visible'
        }
    }

    $stamp=$null
    if ($ag.observedAt) { try { $stamp=[DateTime]::Parse($ag.observedAt).ToUniversalTime() } catch {} }
    if ($stamp) {
        $age=([DateTime]::UtcNow-$stamp).TotalSeconds
        $time=[TimeZoneInfo]::ConvertTimeBySystemTimeZoneId($stamp,'China Standard Time').ToString('MM-dd HH:mm')
        $intervalSec=[int]$script:Config.antigravityInterval
        $stale=($intervalSec -gt 0 -and $age -gt ($intervalSec * 2 + 120))
        $src=if ($ag.error -or $stale) { '上次' } else { '实时' }
        $script:UI.AgStatus.Text=$src+' '+$time+$(if ($stale) {'（旧）'} else {''})
    } else {
        $script:UI.AgStatus.Text='未连接'
    }
    if ($ag.error) {
        $script:UI.AgStatus.ToolTip+="`n"+[string]$ag.error
        $script:UI.AgStatus.Foreground='#C5AD78'
    }
}

function Resolve-CollectionHome([string]$path) {
    if (-not $path.Trim()) { throw '请选择 Codex 记录目录。' }
    $folder=Get-Item -LiteralPath $path.Trim() -ErrorAction Stop
    if (-not $folder.PSIsContainer -or -not (
        (Test-Path -LiteralPath (Join-Path $folder.FullName 'sessions') -PathType Container) -or
        (Test-Path -LiteralPath (Join-Path $folder.FullName 'archived_sessions') -PathType Container))) {
        throw '请选择包含 sessions 或 archived_sessions 的 Codex Home 目录，不是项目目录或 sessions 子目录。'
    }
    return $folder.FullName.TrimEnd('\')
}
function Add-CollectionRow([string]$path,[bool]$enabled) {
    foreach ($row in $script:CollectionList.Items) {
        if ([string]::Equals([string]$row.Tag,$path,[StringComparison]::OrdinalIgnoreCase)) { $row.Content.IsChecked=$enabled; $script:CollectionList.SelectedItem=$row; return }
    }
    $row=New-Object Windows.Controls.ListBoxItem; $row.Tag=$path
    $check=New-Object Windows.Controls.CheckBox; $check.Content=$path; $check.IsChecked=$enabled; $check.Margin='5,7,5,7'
    $row.Content=$check; [void]$script:CollectionList.Items.Add($row)
    $check.Add_PreviewMouseLeftButtonDown({ param($sender,$eventArgs)
        $script:CollectionList.SelectedItem=[Windows.Controls.ItemsControl]::ContainerFromElement($script:CollectionList,$sender)
    })
    $script:CollectionList.SelectedItem=$row
}
function Show-CollectionSettings {
    $defaultHome=if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
    $dialog=New-Object Windows.Window
    $dialog.ShowInTaskbar=$false
    $dialog.Title='统计目录筛选'; $dialog.Width=680; $dialog.Height=550; $dialog.ResizeMode='NoResize'
    $dialog.WindowStartupLocation='CenterOwner'; $dialog.Owner=$script:Window
    $dialog.Background='#192328'; $dialog.Foreground='#F3F6F7'; $dialog.FontFamily='Microsoft YaHei UI'
    $panel=New-Object Windows.Controls.StackPanel; $panel.Margin='20'; $dialog.Content=$panel
    $hint=New-Object Windows.Controls.TextBlock
    $hint.Text='列表中的目录都会持续采集。勾选只筛选悬浮窗的 token、费用和模型；全部取消显示 0，不停止采集。删除只移除采集配置，不删除日志或历史统计。修改后点击“保存并应用”。'
    $hint.TextWrapping='Wrap'; $hint.Margin='0,0,0,10'; [void]$panel.Children.Add($hint)
    $list=New-Object Windows.Controls.ListBox; $list.Height=165; $list.HorizontalContentAlignment='Stretch'
    $list.SetValue([Windows.Controls.ScrollViewer]::HorizontalScrollBarVisibilityProperty,[Windows.Controls.ScrollBarVisibility]::Auto)
    [void]$panel.Children.Add($list)
    $script:CollectionList=$list
    $known=@($defaultHome)
    if ($null -ne $script:Config.collectionDirectories) { $known=@($script:Config.collectionDirectories) }
    $enabled=$known
    if ($null -ne $script:Config.collectionHomes) { $enabled=@($script:Config.collectionHomes) }
    foreach ($path in $known) { Add-CollectionRow $path ($enabled -contains $path) }
    $remove=New-Object Windows.Controls.Button; $remove.Content='删除所选目录'; $remove.Padding='6'; $remove.Margin='0,8,0,8'; [void]$panel.Children.Add($remove)
    $remove.Add_Click({
        if ($null -eq $script:CollectionList.SelectedItem) { $script:CollectionMessage.Text='先点击需要删除的目录行，再点击删除。'; return }
        $script:CollectionList.Items.Remove($script:CollectionList.SelectedItem)
        $script:CollectionMessage.Text='已从列表移除；点击“保存并应用”后生效，原始日志和历史统计保留。'
    })
    $field=New-Object Windows.Controls.TextBox; $field.Padding='6'; $field.Margin='0,0,0,8'; [void]$panel.Children.Add($field)
    $buttons=New-Object Windows.Controls.StackPanel; $buttons.Orientation='Horizontal'; [void]$panel.Children.Add($buttons)
    $browse=New-Object Windows.Controls.Button; $browse.Content='选择文件夹…'; $browse.Padding='8'; [void]$buttons.Children.Add($browse)
    $add=New-Object Windows.Controls.Button; $add.Content='添加到列表'; $add.Padding='8'; $add.Margin='10,0,0,0'; [void]$buttons.Children.Add($add)
    $message=New-Object Windows.Controls.TextBox; $message.IsReadOnly=$true; $message.TextWrapping='Wrap'; $message.Height=65; $message.VerticalScrollBarVisibility='Auto'; $message.Margin='0,10,0,10'; [void]$panel.Children.Add($message)
    $save=New-Object Windows.Controls.Button; $save.Content='保存并应用'; $save.Padding='8'; [void]$panel.Children.Add($save)
    $script:CollectionField=$field; $script:CollectionMessage=$message
    $script:CollectionAdd=$add; $script:CollectionBrowse=$browse; $script:CollectionDialog=$dialog; $script:CollectionSave=$save
    $browse.Add_Click({
        $picker=New-Object System.Windows.Forms.FolderBrowserDialog
        $picker.Description='选择包含 sessions 的 Codex Home 目录'; $picker.ShowNewFolderButton=$false
        $owner=New-Object System.Windows.Forms.NativeWindow
        $owner.AssignHandle((New-Object Windows.Interop.WindowInteropHelper($script:CollectionDialog)).Handle)
        try { if ($picker.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK) { $script:CollectionField.Text=$picker.SelectedPath } }
        finally { $owner.ReleaseHandle(); $picker.Dispose() }
    })
    $add.Add_Click({
        try {
            $path=Resolve-CollectionHome $script:CollectionField.Text
            Add-CollectionRow $path $true
            $script:CollectionMessage.Text='已加入列表，点击“保存并应用”后生效。'
        } catch { $script:CollectionMessage.Text=$_.Exception.Message }
    })
    $save.Add_Click({
        try {
            $all=@($script:CollectionList.Items | ForEach-Object { [string]$_.Tag })
            $selected=@($script:CollectionList.Items | Where-Object { $_.Content.IsChecked } | ForEach-Object { [string]$_.Tag })
            $script:Config.collectionDirectories=$all; $script:Config.collectionHomes=$selected
            Save-Settings; Paint-State
            Request-Refresh
            $script:CollectionDialog.Close()
        } catch { $script:CollectionMessage.Text=$_.Exception.Message }
    })
    [void]$dialog.ShowDialog()
}

function Add-MenuItem($parent,$header,$action,$value,$checked=$false) {
    $item=New-Object Windows.Controls.MenuItem
    $item.Header=$header; $item.Tag=@{action=$action;value=$value}
    if ($checked) { $item.IsCheckable=$true; $item.IsChecked=$true }
    if ($action) {
        $item.Add_Click({ param($sender,$eventArgs)
            $tag=$sender.Tag
            switch ($tag.action) {
                'period' { $script:Config.period=$tag.value; Apply-View; Save-Settings; Paint-State; Request-Refresh }
                'interval' { $script:Config.interval=[int]$tag.value; Save-Settings; Request-Refresh }
                'opacity' { $script:Config.opacity=[double]$tag.value; $script:Window.Opacity=$script:Config.opacity; Save-Settings }
                'topmost' { $script:Config.topmost=-not $script:Config.topmost; $script:Window.Topmost=$script:Config.topmost; Save-Settings }
                'agEnabled' { $script:Config.antigravityEnabled=-not $script:Config.antigravityEnabled; Apply-View; Save-Settings; Paint-State; Request-Refresh }
                'compact' { $script:Config.compact=-not $script:Config.compact; Apply-View; Save-Settings }
                'refresh' { Request-Refresh }
                'web' { Open-Dashboard }
                'pricing' { Open-Dashboard '#prices' }
                'collectionHomes' { Show-CollectionSettings }
                'displaySettings' { Show-DisplaySettings }
                'quit' { Exit-Widget }
            }
            $eventArgs.Handled=$true
        })
    }
    [void]$parent.Items.Add($item)
    return $item
}
function New-WidgetMenu {
    $menu=New-Object Windows.Controls.ContextMenu
    # Use a single popup: left-opening cascading menus can lose their mouse
    # capture beside this transparent, topmost window on multi-monitor setups.
    foreach ($p in @('today','week','month','30days')) { [void](Add-MenuItem $menu $script:Labels[$p] 'period' $p ($script:Config.period -eq $p)) }
    [void]$menu.Items.Add((New-Object Windows.Controls.Separator))
    [void](Add-MenuItem $menu '精简模式' 'compact' '' ([bool]$script:Config.compact))
    [void](Add-MenuItem $menu '始终置顶' 'topmost' '' ([bool]$script:Config.topmost))
    [void](Add-MenuItem $menu 'Antigravity 额度' 'agEnabled' '' ([bool]$script:Config.antigravityEnabled))
    [void](Add-MenuItem $menu '透明度与刷新设置…' 'displaySettings' '')
    [void]$menu.Items.Add((New-Object Windows.Controls.Separator))
    [void](Add-MenuItem $menu '立即刷新' 'refresh' '')
    [void](Add-MenuItem $menu '完整网页面板' 'web' '')
    [void](Add-MenuItem $menu '模型价格(网页)' 'pricing' '')
    [void](Add-MenuItem $menu '目录采集与统计筛选…' 'collectionHomes' '')
    [void](Add-MenuItem $menu '退出' 'quit' '')
    return $menu
}
function Show-Menu {
    if ($script:OpenMenu -and $script:OpenMenu.IsOpen) { $script:OpenMenu.IsOpen=$false; return }
    $menu=New-WidgetMenu
    $menu.PlacementTarget=$script:UI.MenuButton
    $menu.Placement=[Windows.Controls.Primitives.PlacementMode]::Bottom
    $menu.MaxHeight=[Math]::Max(160,[System.Windows.SystemParameters]::WorkArea.Height-30)
    $script:DragStart=$null; $script:OpenMenu=$menu; $menu.IsOpen=$true
}

function Show-AgyInstallGuide {
    $installUrl='https://antigravity.google/docs/install?tab=cli'
    $proxy=([string]$script:Config.antigravityProxy).Trim()
    $cmd=if ($proxy) {
        $normalized=if ($proxy.Contains('://')) { $proxy } else { 'http://'+$proxy }
        "[Net.WebRequest]::DefaultWebProxy=New-Object Net.WebProxy('$normalized'); `$PSDefaultParameterValues['Invoke-RestMethod:Proxy']='$normalized'; `$PSDefaultParameterValues['Invoke-WebRequest:Proxy']='$normalized'; irm https://antigravity.google/cli/install.ps1 | iex"
    } else {
        'irm https://antigravity.google/cli/install.ps1 | iex'
    }
    $dialog=New-Object Windows.Window
    $dialog.ShowInTaskbar=$false
    $dialog.Title='下载安装 Antigravity CLI'
    $dialog.Width=540; $dialog.Height=300; $dialog.ResizeMode='NoResize'
    $dialog.WindowStartupLocation='CenterOwner'; $dialog.Owner=$script:Window
    $dialog.Background='#192328'; $dialog.Foreground='#F3F6F7'; $dialog.FontFamily='Microsoft YaHei UI'
    $panel=New-Object Windows.Controls.StackPanel; $panel.Margin='20'; $dialog.Content=$panel
    $info=New-Object Windows.Controls.TextBlock
    $info.Text='便携包不内置 agy.exe。未安装仍可正常统计本地 Antigravity Token 与估算费用；安装并登录 agy 后即可采集实时 5 小时 / 周额度。'
    $info.TextWrapping='Wrap'; $info.Margin='0,0,0,10'; [void]$panel.Children.Add($info)
    $label=New-Object Windows.Controls.TextBlock; $label.Text='官方 PowerShell 安装命令：'; $label.Foreground='#91A5AE'; $label.Margin='0,0,0,4'; [void]$panel.Children.Add($label)
    $box=New-Object Windows.Controls.TextBox; $box.Text=$cmd; $box.IsReadOnly=$true; $box.TextWrapping='Wrap'; $box.Height=62; $box.Padding='6'; $box.Background='#121A1D'; $box.Foreground='#E1E9EB'; $box.VerticalScrollBarVisibility='Auto'; [void]$panel.Children.Add($box)
    $hint=New-Object Windows.Controls.TextBlock; $hint.Text='安装完成后如未自动登录，请在终端运行 agy login。'; $hint.Foreground='#8FA3AD'; $hint.FontSize=11; $hint.Margin='0,8,0,12'; [void]$panel.Children.Add($hint)
    $row=New-Object Windows.Controls.StackPanel; $row.Orientation='Horizontal'; [void]$panel.Children.Add($row)
    $openBtn=New-Object Windows.Controls.Button; $openBtn.Content='打开官方下载页 ↗'; $openBtn.Padding='10,6'; [void]$row.Children.Add($openBtn)
    $copyBtn=New-Object Windows.Controls.Button; $copyBtn.Content='复制安装命令'; $copyBtn.Padding='10,6'; $copyBtn.Margin='8,0,0,0'; [void]$row.Children.Add($copyBtn)
    $runBtn=New-Object Windows.Controls.Button; $runBtn.Content='打开终端执行安装'; $runBtn.Padding='10,6'; $runBtn.Margin='8,0,0,0'; [void]$row.Children.Add($runBtn)
    $status=New-Object Windows.Controls.TextBlock; $status.Text=''; $status.Foreground='#68E3BC'; $status.FontSize=11; $status.Margin='0,10,0,0'; [void]$panel.Children.Add($status)
    $script:AgyGuideState=@{url=$installUrl;cmd=$cmd;status=$status;dialog=$dialog}
    $openBtn.Add_Click({
        try { Start-Process $script:AgyGuideState.url; $script:AgyGuideState.status.Text='已在浏览器打开官方下载页。' }
        catch { $script:AgyGuideState.status.Text=$_.Exception.Message }
    })
    $copyBtn.Add_Click({
        try { [Windows.Clipboard]::SetText($script:AgyGuideState.cmd); $script:AgyGuideState.status.Text='已复制安装命令到剪贴板。' }
        catch { $script:AgyGuideState.status.Text=$_.Exception.Message }
    })
    $runBtn.Add_Click({
        try {
            $scriptCmd=$script:AgyGuideState.cmd+"; Write-Host ''; Write-Host '安装完成后可运行 agy login 检查登录状态，然后回到悬浮窗点击「立即刷新」。' -ForegroundColor Cyan"
            Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoExit','-ExecutionPolicy','Bypass','-Command',$scriptCmd) | Out-Null
            $script:AgyGuideState.status.Text='已打开 PowerShell 窗口执行安装。'
        } catch { $script:AgyGuideState.status.Text=$_.Exception.Message }
    })
    [void]$dialog.ShowDialog()
}

function Show-DisplaySettings {
    $dialog=New-Object Windows.Window
    $dialog.ShowInTaskbar=$false
    $dialog.Title='透明度与刷新'; $dialog.Width=330; $dialog.Height=410
    $dialog.ResizeMode='NoResize'; $dialog.WindowStartupLocation='CenterOwner'; $dialog.Owner=$script:Window
    $dialog.Background='#192328'; $dialog.Foreground='#F3F6F7'; $dialog.FontFamily='Microsoft YaHei UI'
    $panel=New-Object Windows.Controls.StackPanel; $panel.Margin='20'; $dialog.Content=$panel
    foreach ($caption in @('不透明度','自动刷新间隔','Antigravity 刷新')) {
        $label=New-Object Windows.Controls.TextBlock; $label.Text=$caption; $label.Margin='0,0,0,6'; [void]$panel.Children.Add($label)
        $field=New-Object Windows.Controls.ComboBox; $field.Margin='0,0,0,12'; $field.Padding='5'
        if ($caption -eq '不透明度') {
            foreach ($op in @(1.0,0.96,0.85,0.70)) {
                $option=New-Object Windows.Controls.ComboBoxItem; $option.Content=($op*100).ToString('0')+'%'; $option.Tag=$op
                [void]$field.Items.Add($option); if ($script:Config.opacity -eq $op) { $field.SelectedItem=$option }
            }
            if ($field.SelectedIndex -lt 0) { $field.SelectedIndex=0 }
            $script:OpacityField=$field
        } elseif ($caption -eq '自动刷新间隔') {
            foreach ($seconds in @(5,15,30)) {
                $option=New-Object Windows.Controls.ComboBoxItem; $option.Content=$seconds.ToString()+' 秒'; $option.Tag=$seconds
                [void]$field.Items.Add($option); if ($script:Config.interval -eq $seconds) { $field.SelectedItem=$option }
            }
            if ($field.SelectedIndex -lt 0) { $field.SelectedIndex=0 }
            $script:IntervalField=$field
        } else {
            foreach ($pair in @(@{label='仅手动刷新';value=0},@{label='5 分钟';value=300},@{label='10 分钟';value=600},@{label='15 分钟';value=900},@{label='30 分钟';value=1800})) {
                $option=New-Object Windows.Controls.ComboBoxItem; $option.Content=$pair.label; $option.Tag=$pair.value
                [void]$field.Items.Add($option); if ([int]$script:Config.antigravityInterval -eq $pair.value) { $field.SelectedItem=$option }
            }
            if ($field.SelectedIndex -lt 0) { $field.SelectedIndex=2 }
            $script:AgIntervalField=$field
        }
        [void]$panel.Children.Add($field)
    }
    $proxyLabel=New-Object Windows.Controls.TextBlock; $proxyLabel.Text='Antigravity 代理（选填，如 http://127.0.0.1:11223）'; $proxyLabel.Margin='0,0,0,6'; $proxyLabel.TextWrapping='Wrap'; [void]$panel.Children.Add($proxyLabel)
    $proxyField=New-Object Windows.Controls.TextBox; $proxyField.Margin='0,0,0,12'; $proxyField.Padding='5'; $proxyField.Text=[string]$script:Config.antigravityProxy; [void]$panel.Children.Add($proxyField)
    $script:AgProxyField=$proxyField
    $save=New-Object Windows.Controls.Button; $save.Content='保存'; $save.Padding='8'; [void]$panel.Children.Add($save)
    $script:DisplayDialog=$dialog
    $save.Add_Click({
        $script:Config.opacity=[double]$script:OpacityField.SelectedItem.Tag
        $script:Config.interval=[int]$script:IntervalField.SelectedItem.Tag
        $script:Config.antigravityInterval=[int]$script:AgIntervalField.SelectedItem.Tag
        $script:Config.antigravityProxy=$script:AgProxyField.Text.Trim()
        $script:Window.Opacity=$script:Config.opacity
        Save-Settings; Request-Refresh; $script:DisplayDialog.Close()
    })
    [void]$dialog.ShowDialog()
}

function Test-WindowDragSource($source) {
    while ($null -ne $source) {
        if ($source -is [Windows.Controls.Primitives.ButtonBase] -or
            $source -is [Windows.Controls.MenuItem] -or $source -is [Windows.Controls.ContextMenu] -or
            $source -is [Windows.Controls.Primitives.TextBoxBase] -or
            $source -is [Windows.Controls.Primitives.Selector] -or
            $source -is [Windows.Controls.Primitives.ScrollBar]) { return $false }
        if ($source -eq $script:Window) { return $true }
        $parent=$null
        if ($source -is [Windows.Media.Visual] -or $source -is [Windows.Media.Media3D.Visual3D]) {
            $parent=[Windows.Media.VisualTreeHelper]::GetParent($source)
        }
        if ($null -eq $parent) { $parent=[Windows.LogicalTreeHelper]::GetParent($source) }
        $source=$parent
    }
    return $false
}

if ($SelfTest) {
    if ($TestStatePath) { $script:StatePath=$TestStatePath }
    if (-not (Test-Path -LiteralPath $script:StatePath)) { throw 'Run node collector.js --once before SelfTest.' }
    $script:LastState=Get-Content -LiteralPath $script:StatePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $script:Config.period=$script:LastState.period
    $script:Config.compact=$false
    $script:Config.activeTab='all'
    $script:Config.antigravityEnabled=$true
    Apply-View; Paint-State
    if ($script:UI.TokenValue.Text -eq '—') { throw 'Live token values were not rendered.' }
    function Export-Preview($file) {
        $size=New-Object Windows.Size($script:Window.Width,$script:Window.Height)
        $surface=$script:Window.Content
        $surface.Measure($size)
        $surface.Arrange((New-Object Windows.Rect(0,0,$size.Width,$size.Height)))
        $surface.UpdateLayout()
        $bitmap=New-Object Windows.Media.Imaging.RenderTargetBitmap([int]$size.Width,[int]$size.Height,96,96,[Windows.Media.PixelFormats]::Pbgra32)
        $bitmap.Render($surface)
        $encoder=New-Object Windows.Media.Imaging.PngBitmapEncoder
        $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
        $stream=[IO.File]::Create((Join-Path $script:Root $file))
        try { $encoder.Save($stream) } finally { $stream.Dispose() }
    }
    Export-Preview 'preview.png'
    $testMenu=New-WidgetMenu
    if (@($testMenu.Items | Where-Object { $_ -is [Windows.Controls.MenuItem] -and $_.Tag.action -eq 'collectionHomes' }).Count -ne 1) { throw 'Collection directory settings must be accessible from the menu.' }
    $timeItems=@($testMenu.Items | Where-Object { $_ -is [Windows.Controls.MenuItem] -and $_.Tag.action -eq 'period' })
    if ($timeItems.Count -ne 4 -or @($testMenu.Items | Where-Object { $_ -is [Windows.Controls.MenuItem] -and $_.HasItems }).Count -ne 0) { throw 'Menu must expose all time ranges without left/right cascading popups.' }
    if (-not (Test-WindowDragSource $script:UI.TokenValue) -or -not (Test-WindowDragSource $script:UI.CoverageLine)) { throw 'Body and footer must allow window dragging.' }
    foreach ($buttonName in @('MenuButton','HideButton','CloseButton','DetailButton','TabAllButton','TabCodexButton','TabAgButton','AgInstallButton')) {
        $button=$script:UI[$buttonName]; [void]$button.ApplyTemplate()
        $buttonSurface=$button.Template.FindName('ButtonBorder',$button)
        if ((Test-WindowDragSource $button) -or (Test-WindowDragSource $buttonSurface)) { throw 'Interactive buttons must not start window dragging.' }
    }
    $originalFilter=$script:Config.collectionHomes
    $originalFilterKey=if ($script:LastState.PSObject.Properties['filterKey']) { $script:LastState.filterKey } else { '*' }
    $script:Config.collectionHomes=@('C:\filter-test')
    $script:LastState | Add-Member -NotePropertyName filterKey -NotePropertyValue 'c:\other-home' -Force
    Paint-State
    if ($script:UI.TokenValue.Text -ne '…' -or $script:UI.CostValue.Text -ne '…' -or $script:UI.ModelLine.Text) { throw 'Switching directory filters must hide all previous totals and models.' }
    $script:Config.collectionHomes=$originalFilter; $script:LastState.filterKey=$originalFilterKey; Paint-State
    $originalTokens=$script:UI.TokenValue.Text
    $script:LastState.ok=$false
    $script:LastState | Add-Member -NotePropertyName error -NotePropertyValue 'Test: service unavailable' -Force
    Paint-State
    if ($script:UI.TokenValue.Text -ne $originalTokens -or $script:UI.StatusLine.Text -notmatch '保留') { throw 'Offline state lost the previous successful data.' }
    $script:LastState.ok=$true
    $script:Config.compact=$true; Apply-View; Paint-State
    if ($script:UI.CompactView.Visibility -ne 'Visible' -or $script:Window.Height -ne 270) { throw 'Compact view failed.' }
    Export-Preview 'preview-compact.png'
    $script:Config.period='week'; Paint-State
    if ($script:UI.CompactTokens.Text -ne '正在切换…') { throw 'Old range values leaked into the new period.' }
    $resetFuture=([DateTime]::UtcNow.AddHours(2)-([DateTime]'1970-01-01T00:00:00Z').ToUniversalTime()).TotalSeconds
    $testQuota=[pscustomobject]@{source='local';observedAt=[DateTime]::UtcNow.ToString('o');fiveHour=[pscustomobject]@{usedPercent=7;resetsAt=$resetFuture};sevenDay=[pscustomobject]@{usedPercent=6;resetsAt=$resetFuture+86400}}
    Paint-Quota $testQuota
    if ($script:UI.FiveHourValue.Text -notmatch '7%' -or $script:UI.SevenDayValue.Text -notmatch '6%' -or $script:UI.FiveHourBar.Value -ne 7) { throw 'Quota windows were not rendered correctly.' }
    $testQuota.fiveHour=$null; Paint-Quota $testQuota
    if ($script:UI.FiveHourValue.Text -notmatch '未提供') { throw 'Missing quota appeared as zero usage.' }
    $testQuota.sevenDay.resetsAt=1; Paint-Quota $testQuota
    if ($script:UI.SevenDayValue.Text -notmatch '过期') { throw 'Expired quota snapshot was displayed as current.' }
    $testAg=[pscustomobject]@{
        enabled=$true; source='live'; observedAt=[DateTime]::UtcNow.ToString('o')
        groups=@(
            [pscustomobject]@{
                name='Gemini Models'; shortName='Gemini'; description='Gemini Neon, Carbon'
                fiveHour=[pscustomobject]@{remainingPercent=90.1;usedPercent=9.9;resetsAt=$resetFuture}
                weekly=[pscustomobject]@{remainingPercent=89.6;usedPercent=10.4;resetsAt=$resetFuture+86400}
            },
            [pscustomobject]@{
                name='Claude and GPT models'; shortName='Claude/GPT'; description='Claude Opus 5.5'
                fiveHour=[pscustomobject]@{remainingPercent=100;usedPercent=0;resetsAt=$null}
                weekly=[pscustomobject]@{remainingPercent=100;usedPercent=0;resetsAt=$null}
            }
        )
    }
    $script:Config.compact=$false; $script:Config.activeTab='all'; $script:Config.antigravityEnabled=$true; Apply-View
    if ($script:UI.AgSection.Visibility -ne 'Visible' -or $script:Window.Height -ne 562) { throw 'Antigravity section did not expand widget height.' }
    Paint-AntigravityQuota $testAg
    if ($script:UI.AgGroup0Title.Text -notmatch 'Gemini' -or $script:UI.AgGroup0Title.Text -notmatch '90\.1%' -or $script:UI.AgGroup1Reset.Text -ne '满额' -or $script:UI.AgInstallButton.Visibility -ne 'Collapsed') { throw 'Antigravity groups were not rendered correctly.' }
    $testAgMissing=[pscustomobject]@{enabled=$true;source='unavailable';observedAt=$null;groups=@();error='找不到 Antigravity CLI';errorCode='AGY_NOT_FOUND'}
    Paint-AntigravityQuota $testAgMissing
    if ($script:UI.AgInstallButton.Visibility -ne 'Visible') { throw 'Missing agy CLI must expose download button.' }
    $testAgError=[pscustomobject]@{enabled=$true;source='live';observedAt=[DateTime]::UtcNow.ToString('o');groups=$testAg.groups;error='测试网络超时'}
    Paint-AntigravityQuota $testAgError
    if ($script:UI.AgGroup0Panel.Visibility -ne 'Visible' -or $script:UI.AgStatus.Text -notmatch '上次') { throw 'Antigravity error did not preserve previous groups.' }
    $testAgExpired=[pscustomobject]@{
        enabled=$true; source='live'; observedAt=[DateTime]::UtcNow.ToString('o')
        groups=@([pscustomobject]@{name='Gemini Models';shortName='Gemini';fiveHour=[pscustomobject]@{remainingPercent=50;usedPercent=50;resetsAt=1};weekly=$null})
    }
    Paint-AntigravityQuota $testAgExpired
    if ($script:UI.AgGroup0Title.Text -notmatch '待更新') { throw 'Expired Antigravity bucket was not marked stale.' }
    $script:Config.activeTab='codex'; Apply-View
    if ($script:UI.CodexQuotaSection.Visibility -ne 'Visible' -or $script:UI.AgSection.Visibility -ne 'Collapsed' -or $script:Window.Height -ne 464) { throw 'Codex tab layout failed.' }
    $script:Config.activeTab='antigravity'; Apply-View; Paint-State
    if ($script:UI.CodexQuotaSection.Visibility -ne 'Collapsed' -or $script:UI.AgSection.Visibility -ne 'Visible' -or $script:Window.Height -ne 456) { throw 'Antigravity tab layout failed.' }
    Export-Preview 'preview-ag.png'
    $script:Config.activeTab='all'; $script:Config.antigravityEnabled=$false; Apply-View
    if ($script:UI.AgSection.Visibility -ne 'Collapsed' -or $script:Window.Height -ne 464) { throw 'Disabling Antigravity section did not restore height.' }
    if ([Windows.Controls.Grid]::GetColumn($script:UI.TabAgButton) -ne 0 -or
        [Windows.Controls.Grid]::GetColumn($script:UI.TabCodexButton) -ne 1 -or
        [Windows.Controls.Grid]::GetColumn($script:UI.TabAllButton) -ne 2) { throw 'Tab order must be Antigravity, Codex, 全部.' }
    if ($script:AllowExit -ne $false) { throw 'AllowExit must default to false so close hides to tray.' }
    Write-Output ('WPF data, tabs, quota, antigravity quota, flat menu, body dragging and button exclusion checks passed. Tokens: '+$originalTokens)
    exit 0
}

$script:UI.MenuButton.Add_Click({ Show-Menu })
$script:UI.TabAllButton.Add_Click({ $script:Config.activeTab='all'; Apply-View; Save-Settings; Paint-State })
$script:UI.TabCodexButton.Add_Click({ $script:Config.activeTab='codex'; Apply-View; Save-Settings; Paint-State })
$script:UI.TabAgButton.Add_Click({ $script:Config.activeTab='antigravity'; Apply-View; Save-Settings; Paint-State })
$script:Window.Add_MouseRightButtonUp({ param($sender,$eventArgs) Show-Menu; $eventArgs.Handled=$true })
$script:UI.DetailButton.Add_Click({ Open-Dashboard })
$script:UI.AgInstallButton.Add_Click({ Show-AgyInstallGuide })
$script:UI.CloseButton.Add_Click({ Hide-ToTray })
$script:UI.HideButton.Add_Click({ Hide-ToTray })
$script:Window.Add_Closing({ param($sender,$eventArgs)
    if (-not $script:AllowExit) {
        $eventArgs.Cancel = $true
        Hide-ToTray
    }
})
$script:DragStart=$null
$script:Window.Add_PreviewMouseLeftButtonDown({ param($sender,$eventArgs)
    $script:DragStart=$null
    if (($script:OpenMenu -and $script:OpenMenu.IsOpen) -or -not (Test-WindowDragSource $eventArgs.OriginalSource)) { return }
    if ($eventArgs.ClickCount -eq 2 -and $script:UI.DragArea.IsMouseOver) {
        $script:Config.compact=-not $script:Config.compact; Apply-View; Save-Settings; $eventArgs.Handled=$true
    } else { $script:DragStart=$eventArgs.GetPosition($script:Window) }
})
$script:Window.Add_PreviewMouseMove({ param($sender,$eventArgs)
    if ($null -eq $script:DragStart) { return }
    if ([Windows.Input.Mouse]::LeftButton -ne [Windows.Input.MouseButtonState]::Pressed) { $script:DragStart=$null; return }
    $position=$eventArgs.GetPosition($script:Window)
    if ([Math]::Abs($position.X-$script:DragStart.X) -lt [System.Windows.SystemParameters]::MinimumHorizontalDragDistance -and
        [Math]::Abs($position.Y-$script:DragStart.Y) -lt [System.Windows.SystemParameters]::MinimumVerticalDragDistance) { return }
    $script:DragStart=$null
    try { $script:Window.DragMove(); Save-Settings; $eventArgs.Handled=$true } catch {}
})
$script:Window.Add_PreviewMouseLeftButtonUp({ $script:DragStart=$null })
$script:Window.Add_Deactivated({ $script:DragStart=$null })
$script:Tray=New-Object System.Windows.Forms.NotifyIcon
$script:Tray.Icon=$script:AppIcon
$script:Tray.Text='codex-usage-monitor'; $script:Tray.Visible=$true
$script:Tray.Add_DoubleClick({ Show-Widget })
$script:Tray.Add_MouseClick({ param($sender,$eventArgs) if ($eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Show-Widget } })
$trayMenu=New-Object System.Windows.Forms.ContextMenuStrip
$showItem=$trayMenu.Items.Add('显示悬浮窗'); $showItem.Add_Click({ Show-Widget })
$webItem=$trayMenu.Items.Add('完整面板'); $webItem.Add_Click({ Open-Dashboard })
$quitItem=$trayMenu.Items.Add('退出'); $quitItem.Add_Click({ Exit-Widget })
$script:Tray.ContextMenuStrip=$trayMenu

Apply-View
Save-Settings
try {
    $node=Join-Path $script:Root 'runtime\node.exe'
    if (-not (Test-Path -LiteralPath $node)) { $node=(Get-Command node.exe -ErrorAction Stop).Source }
    # .NET avoids the Windows PowerShell Start-Process PATH/Path duplicate-key bug.
    $workerInfo=New-Object Diagnostics.ProcessStartInfo
    $workerInfo.FileName=$node
    $workerInfo.Arguments='"'+(Join-Path $script:Root 'collector.js')+'" --parent-pid '+$PID
    $workerInfo.WorkingDirectory=$script:Root
    $workerInfo.UseShellExecute=$false
    $workerInfo.CreateNoWindow=$true
    $script:Worker=[Diagnostics.Process]::Start($workerInfo)
} catch {
    [IO.File]::WriteAllText((Join-Path $script:Root 'widget-error.log'), ($_ | Out-String), (New-Object Text.UTF8Encoding($false)))
    [void][Windows.MessageBox]::Show('启动采集器失败，请完整解压包含 runtime 文件夹的运行包，或安装 Node.js 24 或以上版本。'+"`n"+$_.Exception.Message,'codex-usage-monitor')
    $script:Tray.Dispose(); $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose(); exit 1
}
$script:Timer=New-Object Windows.Threading.DispatcherTimer
$script:Timer.Interval=[TimeSpan]::FromMilliseconds(500)
$script:Timer.Add_Tick({
    try {
        if (Test-Path -LiteralPath $script:ShowFlag) {
            [IO.File]::Delete($script:ShowFlag)
            Show-Widget
        }
        if (Test-Path -LiteralPath $script:StatePath) {
            $raw=[IO.File]::ReadAllText($script:StatePath)
            if ($raw -ne $script:LastRaw) { $script:LastState=$raw | ConvertFrom-Json; $script:LastRaw=$raw }
        }
        Paint-State
        if ($script:Worker.HasExited) {
            $script:UI.StatusDot.Fill='#D8AD69'; $script:UI.StatusLine.Text='采集器停止 · 请重启悬浮窗'
            $script:UI.StatusLine.ToolTip='检查 collector-error.log；需要 Node.js 24 或以上版本。'
        }
        $diagnostic=@{pid=$PID;desktop=$script:DesktopName;visible=$script:Window.IsVisible;loaded=$script:Window.IsLoaded;left=$script:Window.Left;top=$script:Window.Top;width=$script:Window.ActualWidth;height=$script:Window.ActualHeight;updatedAt=[DateTime]::UtcNow.ToString('o');workerPid=$script:Worker.Id;workerExited=$script:Worker.HasExited}
        [IO.File]::WriteAllText((Join-Path $script:Root 'ui-status.json'),($diagnostic | ConvertTo-Json))
    } catch { $script:UI.StatusLine.ToolTip=$_.Exception.Message }
})
$script:Window.Add_Closed({
    $script:Timer.Stop()
    try { Save-Settings } catch { }
    if ($script:Worker -and -not $script:Worker.HasExited) { Stop-Process -Id $script:Worker.Id -ErrorAction SilentlyContinue }
    $script:Tray.Visible=$false; $script:Tray.Dispose(); $script:AppIcon.Dispose()
    $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose()
})
$script:Timer.Start()
$script:Application=New-Object Windows.Application
$script:Application.ShutdownMode='OnExplicitShutdown'
$script:Window.Add_Closed({ $script:Application.Shutdown() })
[void]$script:Application.Run($script:Window)

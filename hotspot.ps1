# Share the PPPoE dial-up ("宽带连接") to phones through Windows Mobile Hotspot.
#
# Why this is needed: Settings cannot pick a dial-up connection, and starting the
# hotspot rebuilds Internet Connection Sharing (ICS), which hangs up the dial-up
# (reason 631). Windows redials, but the hotspot then shares a dead session, so
# phones show "no internet". This script starts the hotspot, waits for the redial,
# then re-binds ICS to the live dial-up, turns on forwarding and lowers the MTU.
#
#   powershell -File hotspot.ps1        start (needs admin; the .bat elevates)
#   powershell -File hotspot.ps1 off    stop
param([string]$Mode = 'on')

$ErrorActionPreference = 'Stop'
# The .bat runs this file as UTF-8 text through $env:HOTSPOT_PS1 (so a chat app
# stripping the BOM or a quote in the folder path cannot break it); then
# $PSScriptRoot is empty and the folder comes from that variable.
$Here = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $env:HOTSPOT_PS1 }
$Log = Join-Path $Here 'hotspot.log'
function Say($text) { $line = (Get-Date -Format 'HH:mm:ss') + '  ' + $text; Write-Host $line; Add-Content -Path $Log -Value $line -Encoding UTF8 }

Add-Type -AssemblyName System.Runtime.WindowsRuntime
[void][Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
[void][Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
function Await($op) {
    $t = $asTask.MakeGenericMethod([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]).Invoke($null, @($op))
    $t.Wait(60000) | Out-Null; $t.Result
}
function AwaitAction($action) {
    $m = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' } | Select-Object -First 1
    [void]$m.Invoke($null, @($action)).Wait(30000)
}

function Get-DialEntry {
    # The live dial-up knows its own name; otherwise read the first broadband entry
    # from the all-users or the per-user phonebook (entries may be renamed).
    $p = Get-PppProfile
    if ($p) { return $p.ProfileName }
    foreach ($pbk in "$env:ProgramData\Microsoft\Network\Connections\Pbk\rasphone.pbk",
                     "$env:APPDATA\Microsoft\Network\Connections\Pbk\rasphone.pbk") {
        if (-not (Test-Path $pbk)) { continue }
        $section = $null
        foreach ($line in Get-Content $pbk -Encoding UTF8) {
            if ($line -match '^\[(.+)\]$') { $section = $Matches[1] }
            elseif ($line -eq 'Type=5' -and $section) { return $section }   # 5 = broadband (PPPoE)
        }
    }
    '宽带连接'
}
function Get-PppProfile {
    foreach ($p in [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles()) {
        if ($p.NetworkAdapter -and $p.NetworkAdapter.IanaInterfaceType -eq 23) { return $p }
    }
    $null
}
function Wait-Dialed([string]$entry, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if (Get-PppProfile) { return $true }
        if ($i -eq 8) { Say "宽带没有自动重拨，正在拨号：$entry"; rasdial $entry | Out-Null }
        Start-Sleep -Seconds 1
    }
    [bool](Get-PppProfile)
}
function Get-HotspotAdapter {
    Get-NetAdapter -IncludeHidden | Where-Object {
        $_.InterfaceDescription -like 'Microsoft Wi-Fi Direct Virtual Adapter*' -and $_.Status -eq 'Up' } | Select-Object -First 1
}
function Get-TunAdapter {
    # Clash / Mihomo TUN adapter. When it is up, every forwarded packet is routed into
    # it anyway, so it has to be the shared (public) side; see Set-Sharing below.
    Get-NetAdapter -IncludeHidden | Where-Object {
        $_.Status -eq 'Up' -and ($_.InterfaceDescription -match 'Meta Tunnel|Mihomo|Clash|Wintun|sing-tun' -or $_.Name -match '^(Mihomo|Meta|Clash)') } |
        Select-Object -First 1
}
function Set-Sharing([string]$publicName, [string]$privateName, [bool]$publicIsTun) {
    # Match by name first, then by kind (PPPoE = media type 6, or the TUN adapter; the
    # Wi-Fi Direct adapter for the hotspot), so renamed or localised connections are found.
    $share = New-Object -ComObject HNetCfg.HNetShare
    $all = foreach ($c in $share.EnumEveryConnection) {
        $props = $share.NetConnectionProps($c)
        [pscustomobject]@{ Name = $props.Name; Device = $props.DeviceName; Media = $props.MediaType; Status = $props.Status
                           Cfg = $share.INetSharingConfigurationForINetConnection($c) }
    }
    $all = @($all | Where-Object { $_.Name })
    if ($all.Count -eq 0) { throw '读不到网络连接列表：请右键 双击_开热点.bat，选「以管理员身份运行」。' }
    $public = $all | Where-Object { $_.Name -eq $publicName } | Select-Object -First 1
    if (-not $public -and $publicIsTun) { $public = $all | Where-Object { $_.Device -match 'Meta Tunnel|Mihomo|Clash|Wintun|sing-tun' } | Select-Object -First 1 }
    if (-not $public -and -not $publicIsTun) { $public = $all | Where-Object { $_.Media -eq 6 } | Sort-Object { $_.Status -ne 2 } | Select-Object -First 1 }
    $private = $all | Where-Object { $_.Name -eq $privateName } | Select-Object -First 1
    if (-not $private) { $private = $all | Where-Object { $_.Device -like 'Microsoft Wi-Fi Direct Virtual Adapter*' -and $_.Status -eq 2 } | Select-Object -First 1 }
    if (-not $public -or -not $private) {
        Say '找不到要共享的连接。本机的连接有：'
        $all | ForEach-Object { Say ("  " + $_.Name + " | " + $_.Device + " | 类型 " + $_.Media + " | 状态 " + $_.Status) }
        throw '共享没有绑上。把这个窗口截图，到 GitHub 提 issue。'
    }
    if ($public.Cfg.SharingEnabled -and $public.Cfg.SharingConnectionType -eq 0 -and
        $private.Cfg.SharingEnabled -and $private.Cfg.SharingConnectionType -eq 1) {
        Say ("共享本来就是：" + $public.Name + " → " + $private.Name); return $false
    }
    # Enable the new public side first: it replaces the old one by itself, and if it
    # fails the old sharing is still there, so the phones keep a connection.
    $public.Cfg.EnableSharing(0)    # 0 = public (the internet side)
    foreach ($x in $all) {
        if ($x.Name -ne $public.Name -and $x.Name -ne $private.Name -and $x.Cfg.SharingEnabled) { $x.Cfg.DisableSharing() }
    }
    if (-not ($private.Cfg.SharingEnabled -and $private.Cfg.SharingConnectionType -eq 1)) {
        if ($private.Cfg.SharingEnabled) { $private.Cfg.DisableSharing() }
        $private.Cfg.EnableSharing(1)   # 1 = private (the hotspot side)
    }
    Say ("共享已绑定：" + $public.Name + " → " + $private.Name)
    $true
}

# Child run of this script in 32-bit PowerShell: EnableSharing on WireGuard-type adapters
# (the Mihomo TUN is one) can fail with 0x80040201 from 64-bit callers only.
if ($Mode -eq 'share') {
    try { [void](Set-Sharing $env:HS_PUBLIC $env:HS_PRIVATE ($env:HS_TUN -eq '1')); exit 0 }
    catch { Say ('32 位方式也没成功：' + $_.Exception.Message); exit 1 }
}

$entry = Get-DialEntry

if ($Mode -eq 'off') {
    $p = Get-PppProfile
    if ($p) {
        $m = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($p)
        if ($m.TetheringOperationalState -ne 'Off') { [void]$m.StopTetheringAsync() }
    }
    Start-Sleep -Seconds 3
    Say '热点已关闭。'
    exit 0
}

function Disable-WifiPowerSaving {
    # Lower latency: a Wi-Fi driver in power-saving mode dozes between packets. Only the
    # MediaTek keyword is known here; other drivers are left alone. Resets the adapter.
    $wlan = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.NdisPhysicalMedium -eq 9 } | Select-Object -First 1
    if (-not $wlan) { return }
    $p = Get-NetAdapterAdvancedProperty -Name $wlan.Name -RegistryKeyword LowPowerEnable -ErrorAction SilentlyContinue
    if ($p -and "$($p.RegistryValue)" -ne '0') {
        Set-NetAdapterAdvancedProperty -Name $wlan.Name -RegistryKeyword LowPowerEnable -RegistryValue 0
        Say '已关掉无线网卡省电（降低延迟，以后不用再关）'
        Start-Sleep -Seconds 6
    }
}
function Set-Band([object]$m, [string]$band) {
    # Returns $true when the band was changed. 5 GHz: lower latency, far less crowded
    # than 2.4 GHz in a dorm. Takes effect the next time the hotspot starts.
    $cfg = $m.GetCurrentAccessPointConfiguration()
    if ("$($cfg.Band)" -eq $band) { return $false }
    if ($band -ne 'Auto') { try { if (-not $cfg.IsBandSupported($band)) { return $false } } catch { return $false } }
    $cfg.Band = $band
    AwaitAction ($m.ConfigureAccessPointAsync($cfg))
    $true
}
function Start-Hotspot {
    # Start the hotspot on the dial-up profile. That usually hangs up the dial-up once;
    # wait for the redial, and if the hotspot dropped with the old session, start it again.
    $m = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile((Get-PppProfile))
    $newBand = Set-Band $m 'FiveGigahertz'
    if ($newBand) {
        Say '热点改用 5GHz 频段（延迟更低、干扰更少）'
        if ($m.TetheringOperationalState -eq 'On') {
            [void](Await ($m.StopTetheringAsync())); Start-Sleep -Seconds 3; [void](Wait-Dialed $entry 40)
            $m = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile((Get-PppProfile))
        }
    }
    if ($m.TetheringOperationalState -ne 'On') {
        $r = Await ($m.StartTetheringAsync())
        Say ('启动热点：' + $r.Status + ' ' + $r.AdditionalErrorMessage)
        if ("$($r.Status)" -ne 'Success' -and $newBand) {
            Say '5GHz 开不起来，换回自动频段'
            [void](Set-Band $m 'Auto')
            $r = Await ($m.StartTetheringAsync())
            Say ('启动热点：' + $r.Status + ' ' + $r.AdditionalErrorMessage)
        }
        Start-Sleep -Seconds 6
    }
    if (-not (Wait-Dialed $entry 40)) { Say '宽带重拨失败，请手动拨号后再运行一次。'; exit 1 }
    $m = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile((Get-PppProfile))
    if ($m.TetheringOperationalState -ne 'On') {
        $r = Await ($m.StartTetheringAsync())
        Say ('重新启动热点：' + $r.Status + ' ' + $r.AdditionalErrorMessage)
        Start-Sleep -Seconds 6
        [void](Wait-Dialed $entry 40)
    }
    try { $m.DisableNoConnectionsTimeout() } catch {}   # keep it on while no phone is connected
}
function Bind-Upstream($upstream, $hotspotName, [bool]$isTun) {
    # Returns $true once sharing is bound. Tries, in order: this process; a 32-bit
    # PowerShell; restarting the sharing service (and the hotspot with it).
    try { if (Set-Sharing $upstream $hotspotName $isTun) { Say '（宽带可能再断一下，等它重拨）'; Start-Sleep -Seconds 5; [void](Wait-Dialed $entry 40) }; return $true }
    catch { Say ('绑定共享出错：' + $_.Exception.Message) }

    $ps32 = "$env:WINDIR\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
    if (Test-Path $ps32) {
        Say '换 32 位方式再试一次…'
        if (-not $env:HOTSPOT_PS1) { $env:HOTSPOT_PS1 = Join-Path $Here 'hotspot.ps1' }
        $env:HS_PUBLIC = $upstream; $env:HS_PRIVATE = $hotspotName; $env:HS_TUN = if ($isTun) { '1' } else { '0' }
        & $ps32 -NoProfile -ExecutionPolicy Bypass -Command '& ([scriptblock]::Create([IO.File]::ReadAllText($env:HOTSPOT_PS1, [Text.Encoding]::UTF8))) share' | Out-Host
        if ($LASTEXITCODE -eq 0) { Start-Sleep -Seconds 5; [void](Wait-Dialed $entry 40); return $true }
    }

    Say '重启「Internet 连接共享」服务后再试一次（热点会重开）…'
    try { Restart-Service SharedAccess -Force -ErrorAction Stop } catch { Say ('重启服务失败：' + $_.Exception.Message) }
    Start-Sleep -Seconds 5
    [void](Wait-Dialed $entry 40)
    Start-Hotspot
    $h = Get-HotspotAdapter
    if (-not $h) { return $false }
    try { [void](Set-Sharing $upstream $h.Name $isTun); Start-Sleep -Seconds 5; [void](Wait-Dialed $entry 40); return $true }
    catch { Say ('还是不行：' + $_.Exception.Message); return $false }
}

Say '==== 开热点 ===='
if (-not (Wait-Dialed $entry 30)) { Say "宽带没连上，请先手动拨号（$entry）再运行。"; exit 1 }

# 1-3. Hotspot on (Wi-Fi power saving off, 5 GHz), dial-up back.
Disable-WifiPowerSaving
Start-Hotspot

# 4. Bind sharing to the hotspot adapter. Upstream is the live dial-up, or, when the
#    Clash/Mihomo TUN is on, the TUN adapter: Windows cannot route by source, so the
#    phones' packets end up in the TUN either way, and with the dial-up as the shared
#    side its forwarding sends Mihomo's own direct connections back into the TUN
#    (mihomo #3186), which takes the PC offline. A rule in Clash sends the phones DIRECT.
$hotspot = Get-HotspotAdapter
if (-not $hotspot) { Say '没找到热点的虚拟网卡，热点没起来。把这个窗口截图，到 GitHub 提 issue。'; exit 1 }
$tun = Get-TunAdapter
$viaTun = $false
$hasGateway = Get-NetIPAddress -InterfaceIndex $hotspot.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -eq '192.168.137.1' }
if ($tun) {
    Say "检测到梯子的 TUN 网卡「$($tun.Name)」，让手机走它（规则里手机是直连）。"
    $viaTun = Bind-Upstream $tun.Name $hotspot.Name $true
    $hotspot = Get-HotspotAdapter
    if (-not $viaTun -and $hotspot) {
        Say '自动绑不到 TUN 网卡，先退回走宽带，保证手机能上网。'
        [void](Bind-Upstream $entry $hotspot.Name $false)
        Say '——需要你手动做一次（做过一次后，下次脚本一般就能自己绑上）——'
        Say "  1. 在刚弹出的「网络连接」窗口里，右键「$($tun.Name)」→ 属性 → 共享"
        Say '  2. 勾上「允许其他网络用户通过此计算机的 Internet 连接来连接」'
        Say "  3. 「家庭网络连接」选「$($hotspot.Name)」→ 确定"
        Say '  4. 再双击一次 双击_开热点.bat'
        Start-Process ncpa.cpl
    }
} elseif (-not $hasGateway) {
    [void](Bind-Upstream $entry $hotspot.Name $false)
}
if (-not $hotspot) { Say '热点没起来。把这个窗口截图，到 GitHub 提 issue。'; exit 1 }

# 5. Forwarding on the dial-up only when it is the shared side (with TUN it is what
#    breaks the PC), and a smaller MTU so pages do not stall behind PPPoE.
$fwd = if ($viaTun) { 'Disabled' } else { 'Enabled' }
try { Set-NetIPInterface -InterfaceAlias $entry -AddressFamily IPv4 -Forwarding $fwd -ErrorAction Stop } catch { Say ('设置宽带转发失败：' + $_.Exception.Message) }
netsh interface ipv4 set subinterface "$($hotspot.Name)" mtu=1400 store=active | Out-Null

# 6. Report.
$m = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile((Get-PppProfile))
$gw = (Get-NetIPAddress -InterfaceIndex $hotspot.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).IPAddress -join ','
$cfg = $m.GetCurrentAccessPointConfiguration()
Say ("热点：" + $m.TetheringOperationalState + "   名称：" + $cfg.Ssid + "   网关：" + $gw)
if ($m.TetheringOperationalState -eq 'On' -and $gw -match '192\.168\.137\.1') {
    Say '好了。手机连上这个 Wi-Fi 即可。'
    if ($viaTun) { Say '注意：之后在梯子里开关 TUN，要再双击一次开热点，手机才会跟着恢复。' }
} else {
    Say '没有完全成功。把这个窗口截图，到 GitHub 提 issue。'
}

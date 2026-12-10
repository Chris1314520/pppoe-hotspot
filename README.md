# pppoe-hotspot

**把 Windows 电脑的宽带拨号（PPPoE）校园网，用自带的「移动热点」分享给手机。** 不用路由器，也不用装别的软件：双击一个 `.bat` 就行。

Share a Windows PPPoE (dial-up broadband) connection over the built-in Mobile Hotspot, which Settings refuses to do, and keep it working alongside a Clash / Mihomo TUN.

## 解决什么问题

很多学校宿舍的网是电脑上「宽带连接」拨号上网的。这时打开 Windows 的移动热点会遇到：

1. **设置里根本开不了**：提示没有以太网 / WLAN / 蜂窝连接，拨号连接选不到。
2. **用别的办法开了，手机却显示「无互联网连接」**：Windows 开热点时会重建网络共享（ICS），顺手把拨号挂断（事件日志 RasClient 20226，原因码 631）。系统马上自动重拨，但热点还绑在已经断掉的旧连接上。
3. **电脑开着 Clash / Mihomo 的 TUN（虚拟网卡）模式时，一开热点电脑和手机一起断网。**

## 怎么用

1. 下载本仓库（右上角 Code → Download ZIP），解压到任意文件夹。
2. 先拨号连上网，再双击 **`开热点.bat`**，弹出管理员提示点「是」。
3. 等窗口显示「好了」，手机连上电脑的热点即可。热点名称和密码在「设置 → 网络和 Internet → 移动热点」里看。
4. 不用了双击 **`关热点.bat`**。

中间宽带断开一两秒是正常的，脚本会等它重拨完成。哪一步失败，窗口会说明原因；把截图发到 issue 里。

## 它做了什么

- 用 WinRT 的 `NetworkOperatorTetheringManager.CreateFromConnectionProfile` 直接从拨号连接开热点，绕开设置页的限制。
- 等拨号挂断再重拨完，如果热点跟着旧连接一起掉了，就在新连接上再开一次。
- 用 `HNetCfg.HNetShare` 把网络共享重新绑到「当前的拨号连接 → 热点网卡」。按名称找，找不到再按类型找，改过名或英文系统也能用。
- 打开拨号连接上的转发，把热点网卡的 MTU 设成 1400，避免 PPPoE 下网页加载卡住。
- 降低延迟：关闭无线网卡驱动的省电（目前只认联发科驱动的 `LowPowerEnable`），热点优先用 5GHz，开不起来会退回自动频段。

## 和 Clash / Mihomo TUN 一起用

Windows 只按目的地址选路，**没法让「从手机来的流量」绕开 TUN**。所以热点开着时，手机流量一定会先进 TUN。直接用拨号连接做共享时，转发会让 Mihomo 自己发出的直连又绕回 TUN，结果电脑和手机一起断网（见 [MetaCubeX/mihomo#3186](https://github.com/MetaCubeX/mihomo/issues/3186)）。

社区验证过的做法（[clash-verge-rev/clash-verge-rev#7739](https://github.com/clash-verge-rev/clash-verge-rev/issues/7739)、[#6628](https://github.com/clash-verge-rev/clash-verge-rev/issues/6628)）是把 **TUN 网卡** 共享给热点。脚本检测到 TUN 网卡（Meta Tunnel / Mihomo / Clash / Wintun / sing-tun）就会自动这样做，并关掉拨号连接上的转发：

- 用脚本绑定 TUN 网卡时，Windows 常报 `0x80040201`。这是 WireGuard 类虚拟网卡的老问题，在「网络连接」里手动勾选就没事。脚本会依次试三种办法：64 位方式、32 位 PowerShell、重启共享服务。全部失败时，先退回走宽带保证手机能上网，再打开「网络连接」窗口，告诉你要手动勾哪一项。
- 想让手机流量**直连、不走代理**，在 Clash 规则最前面加 [`clash-rules.yaml`](clash-rules.yaml) 里那条。手机的流量进 TUN 时，源地址已经被 ICS 改成了 TUN 网卡的地址，按手机网段写的规则匹配不到，只能按「没有本机进程」来认。
- 建议关掉 TUN 的「严格路由」（strict-route）。
- 在 Clash 里开关 TUN 之后，要再双击一次 `开热点.bat`。

实测，手机经过 Mihomo 直连，比完全不经过只多约 2ms。

## 小工具

- `tools/phone_traffic.py`：只读，通过 Mihomo 的控制管道列出手机（没有本机进程）的连接，以及每条连接走的规则和出口。适用于 Clash Verge Rev。
- `tools/tun_latency.py <拨号IP>`：分别测一次经过 TUN、一次绕开 TUN 的 UDP 往返时间，看 Mihomo 多花了多少。

## 注意

- 需要 Windows 10/11 和支持移动热点的无线网卡。
- 学校可能不允许共享网络，请先确认所在网络的规定。
- 第一次运行会关闭无线网卡驱动的省电，这个设置会一直保留。想恢复，在设备管理器 → 无线网卡 → 高级里改回去。

## 作者

- Chris（[@Chris1314520](https://github.com/Chris1314520)）：需求、实测
- Claude（Anthropic 的 AI 模型）：排查、编写

MIT License

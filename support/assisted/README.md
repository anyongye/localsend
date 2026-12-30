# 服务器辅助发现 · Server-assisted discovery

本分支基于 LocalSend 1.19.2（0ec50e5），是社区修改版。公开的 Windows 便携包与 Android ARM64 包均不含预设服务器、配对码或签名私钥。应用名为 LocalSend。Android 沿用先前私密版的包名后缀和签名，和官方版可以同时安装。请退出其他实例，以免接收端口冲突。

## 使用

在「设置 → 网络」打开「服务器辅助发现」，点下方设置项填写服务器 HTTPS 地址和配对码。先点击「测试连接」检查服务器，再点「保存」。在已配对设备打开「显示配对二维码」，用 Android 的「扫描配对二维码」导入。核对服务器、网络规则及模式后保存。只扫描可信设备上的二维码，二维码含长期密钥。二维码分享的是已保存的配置。

| 主开关 | 禁用传统网络发现 | 规则匹配时 |
| --- | --- | --- |
| 关 | 任意 | 保留原版发现和额外扫描范围 |
| 开 | 开 | 仅服务器辅助发现，服务器故障时不会回退到网段扫描 |
| 开 | 关 | 混合，按证书指纹合并列表 |

新安装默认关闭主开关。若网络限制主动探测，建议先断开该网络，完成设置后再连接。旧私密版若保留原设置会自动沿用原配对及保护范围，首次升级仍需要配置服务器，可直接扫码。Windows 升级应在备份后保留自己的 settings.json，不要公开该文件。

- 每行一条规则，支持 IPv4、192.168.0.0/16、192.168.*.*、192.168.1.1-192.168.2.254 或 ssid:Home。留空匹配所有网络。IP 规则检查本机全部已启用的网络接口，虚拟网卡也可能匹配。Wi-Fi 名称依赖系统权限，无法读取时独占模式暂停传统发现。规则不匹配时恢复传统发现。切换网络后客户端会重新检查本机接口，检测有短暂延迟。
- 「额外扫描范围」沿用原有设置，最多连续 16 个第三段。请只在获准的网络使用。辅助独占生效时暂停，配置会保留。手动 IP 和收藏入口仍可用。
- 可在配置中隐藏某台设备，或撤销隐藏。分组名称仅作本机显示。每个服务实例支持一个共享配对组，最多十台在线设备。隐藏或清除本机配对不会撤销其他人的访问权。需要撤销已泄漏的配对码时，请更换服务端 room 并重新配对。
- 发现服务只交换地址、端口、时间、证书指纹和签名，最多保留在线记录至连接过期。服务端可以看见设备的公网来源及上述元数据。客户端检查签名与时效，用证书指纹固定的 HTTPS 注册和传输文件。请启用加密和本地网络权限。普通 LocalSend 接收功能仍可收到其他人的请求，应核对发送者。
- 支持 RFC 1918 私有 IPv4 与 100.64.0.0/10 共享地址。只在网络允许直连时传输，无文件中继。显示直连失败时，检查本地网络权限、程序防火墙规则和网络隔离。断线后退避重连，必要时检查最近 24 小时保存的签名记录。

## 自建服务

1. 在私有空目录用 Python 3 运行本目录的 create_room.py。pair.txt 是客户端配对码，保持私密。仅将 room 文件传到服务器。不要把以上文件提交到 Git。
2. 使用 Debian 12 和 Python 3.11。将 discovery.py、两个 service 文件、install.sh、Caddyfile 及 room 放到同一私有目录。在 Caddyfile 中将 discovery.example.org 换成你的域名，配置 DNS 和 TCP 443。这里使用 TLS-ALPN 验证，不需要开放 8787。
3. 用已验证的 Caddy 二进制文件填入 vendor/usr/bin/caddy，将 Python websockets 10.4 包放到 vendor/usr/lib/python3/dist-packages/websockets。测试命令为 `PYTHONPATH=vendor/usr/lib/python3/dist-packages python3 -m unittest -v`。部署前检查安装脚本、端口、服务名与已有服务是否冲突，首次部署运行 `sudo sh ./install.sh`。
4. 通过域名访问 /health 应返回 ok。服务目录为 /opt/localsend-discovery，配置为 /etc/localsend-discovery/room。后续仅更新目录代码可运行 `sudo sh ./upgrade.sh "$PWD/discovery.py"`。更新会备份旧文件，重启 ls-pair 并检查本地健康端点。独立维护 Caddy、Python 依赖及系统更新。
5. 客户端用 WSS /v1/pair，携带版本头 X-LocalSend-Directory 为 2 时获得在线列表。原单设备响应仍可用。服务支持用 PAIR_NETWORKS 环境变量进一步收窄允许登记的地址范围。

## 构建

使用仓库固定的 Flutter 版本，执行 `flutter pub get` 和 `flutter test`。Windows 运行 `flutter build windows --release`，便携包放置内容为 {} 的 settings.json。Android 使用独立签名配置和 `ORG_GRADLE_PROJECT_assisted=true` 环境变量，再运行 `flutter build apk --target-platform android-arm64 --release`。检查 APK 的 lib/arm64-v8a 目录包含 librust_lib_localsend_app.so、libapp.so 和 libflutter.so。

### Android 发布前检查

1. 在 app 目录执行 `flutter pub get --enforce-lockfile`，确认正常退出。若 Windows 的插件链接步骤报错，处理后重新运行。直接运行 Gradle 可能遗漏 Flutter 的 Android 插件注册步骤。
2. 在仓库根目录对最终签名包运行 `python support/assisted/verify_apk.py path/to/app-release.apk`。脚本检查 DEX 内的注册入口、SharedPreferences 通道及 ARM64 运行库。另用 Android SDK 的 apksigner 验证签名。
3. 在真实设备上分别验证全新安装和保留设置的覆盖升级。打开应用、进入设置并重新启动，检查服务器开关、配对和保存的网络规则。

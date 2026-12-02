# 兆能 M2 定制 OpenWRT-CI 编译指南

> 目标设备：兆能 ZN-M2（IPQ6000 / qualcommax-ipq60xx），内存已硬改 512 MB，无 USB，不用 WiFi。
> 目标固件：主路由 PPPoE 拨号 + HomeProxy + ZeroTier + Lucky + UPnP，Argon 默认主题，精简掉无线/USB/存储相关包。
> 分析对象：[VIKINGYFY/OpenWRT-CI][repo]（2026-12-02 版本），源码来自 [VIKINGYFY/immortalwrt][src] 的 `owrt` 分支（ImmortalWrt 25.12 系，内核 6.18）。

---

## 一、结论速览：你的需求分别落在哪里

| 需求 | 仓库现状 | 需要做的修改 |
| --- | --- | --- |
| 兆能 M2 / IPQ60XX | `Config/IPQ60XX-WIFI-NO.txt` 里已有 `CONFIG_TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_zn_m2=y` | 把设备列表精简到只留 `zn_m2`，避免一次编出 20 个机型 |
| 不用 WiFi | 已有 `IPQ60XX-WIFI-NO` 配置：禁掉 ath11k 驱动/固件，并让 `Settings.sh` 把 DTS 换成 `ipq6018-nowifi.dtsi` 释放 Q6 内存 | **不用改**，选对配置即可 |
| 无 USB 口 | `Config/GENERAL.txt` 默认塞了大量 USB / NVMe / Samba / 磁盘工具 | 在 `Config/PRIVATE.txt` 里覆盖为 `=n` |
| 主路由拨号 | `DEFAULT_PACKAGES.router` 已含 `ppp`、`ppp-mod-pppoe`；`luci-light` 已含 `luci-proto-ppp`、防火墙、DHCP | 基本不用改，配置里显式锁一次更稳 |
| HomeProxy | `GENERAL.txt` 已开 `luci-app-homeproxy`，`Packages.sh` 已引入 `VIKINGYFY/packages` 的 homeproxy + sing-box | **不用改** |
| UPnP | `GENERAL.txt` 已开 `luci-app-upnp`，配套 `miniupnpd` 也在自定义源里 | **不用改** |
| ZeroTier | ImmortalWrt 官方 feeds 里有 `zerotier` + `luci-app-zerotier`，但仓库没选 | 配置里加两行 |
| Lucky | 仓库和官方 feeds 都**没有**，需要额外引入源码 | 改 `Packages.sh` 加源 + 配置里加两行 |
| Argon 默认主题 | `Packages.sh` 已克隆 `sbwml/luci-theme-argon`，但 workflow 里默认主题写的是 `vantage` | 把 `WRT_THEME` 改成 `argon` |
| 512 MB 内存 | 固件侧无需改，由 U-Boot 传参 + CDT 决定 | 刷机侧必须刷 512M 的 CDT，见第六节 |

**一共要动 5 个文件**（1 个新增），另外 1 处可选。改好的成品在 `OpenWRT-CI-M2/` 目录，目录结构就是仓库的相对路径，可以直接覆盖。

---

## 二、这个仓库是怎么工作的

理解调用链，才知道该改哪一层[^1]：

```
.github/workflows/QCA-ALL.yml      ← 入口：定义编译哪些平台、主题、IP、主机名
        │  uses: WRT-CORE.yml
        ▼
.github/workflows/WRT-CORE.yml     ← 核心：拉源码 → feeds → 自定义包 → 拼 .config → 编译 → 发 Release
        │
        ├─ Scripts/Packages.sh     ← 从 GitHub 克隆第三方插件/主题到 ./package/
        ├─ Scripts/Handles.sh      ← 对克隆下来的源码打补丁（主题配色等）
        ├─ Config/<WRT_CONFIG>.txt ← 平台 + 设备 + WiFi 开关
        ├─ Config/GENERAL.txt      ← 所有平台共用的软件包清单
        ├─ Scripts/Settings.sh     ← 改默认主题/IP/主机名/SSID，追加 PRIVATE.txt 和手动 PACKAGE
        └─ make defconfig && make clean && make download && make
```

几个关键点：

1. **配置合并顺序**（`WRT-CORE.yml` 第 189–193 行、第 40–43 行 `Settings.sh`）：
   `Config/<配置>.txt` → `Config/GENERAL.txt` → `Scripts/Settings.sh` 追加的几行 → `Config/PRIVATE.txt` → workflow 手动输入的 `PACKAGE` → `make defconfig`。
   **后写的覆盖先写的**，所以 `PRIVATE.txt` 是作者预留的私有扩展点，用它覆盖 `GENERAL.txt` 里的 `=y` 为 `=n` 最干净，不用去改公共文件[^2]。

2. **主题怎么生效**：`Settings.sh` 第 8 行把 `feeds/luci/collections/` 下所有 Makefile 里的 `luci-theme-bootstrap` 替换成 `luci-theme-$WRT_THEME`。已核对 `immortalwrt/luci` 的 `collections/luci-light/Makefile`，里面确实是 `+luci-theme-bootstrap`，所以把 `WRT_THEME` 改成 `argon` 就能让 LuCI 默认依赖 Argon[^3]。同时脚本还会写 `CONFIG_PACKAGE_luci-theme-argon=y`。

3. **WIFI-NO 怎么生效**：`WRT-CORE.yml` 从配置名末尾提取 `WIFI-NO`，`Settings.sh` 第 47–52 行据此把 `target/linux/qualcommax/dts/` 里的 `ipq6018.dtsi` 改成 `ipq6018-nowifi.dtsi`。已确认自用源码里存在 `target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-nowifi.dtsi`[^4]。这一步会**释放原本给 WiFi 协处理器保留的内存**，对 512M 机器尤其划算。

4. **调试开关**：workflow 的 `TEST` 输入设为 `true` 时，只生成 `.config` 并发布成 Release（不编译），`Package Firmware` 步骤会把 `.config` 复制成 `Config-<配置>-<源码>-<分支>-<时间>.txt` 上传。**这是验证插件有没有被真正选中的最快方法，务必先跑一次**[^1]。

5. **自动编译**：`Auto-Clean.yml` 每天定时跑，其它 workflow 通过 `workflow_run` 联动触发。一个 fork 每天编十几个配置会迅速吃光 Actions 免费额度，建议停掉自动触发，只保留手动。

---

## 三、逐项修改说明

### 修改 1 — `.github/workflows/QCA-ALL.yml`

- `matrix.CONFIG` 从 4 个平台缩成 `[IPQ60XX-WIFI-NO]` 一个；
- `WRT_THEME: vantage` → `argon`（**本需求最关键的一处**）；
- `WRT_NAME: OWRT` → `M2`；
- `WRT_IP` 保留 `192.168.10.1`：主路由拨号时避免和光猫常用的 `192.168.1.1` 撞网段，想改就改这里；
- 删掉 `workflow_run` 联动段，只保留 `workflow_dispatch` 手动触发。

对应成品：`OpenWRT-CI-M2/.github/workflows/QCA-ALL.yml`。

> `WRT_SSID` / `WRT_WORD` 保留原值即可，WIFI-NO 固件里没有无线驱动，这两项不产生实际作用。

### 修改 2 — `.github/workflows/Auto-Clean.yml`

把 `schedule` 段注释掉，只保留 `workflow_dispatch`。这样所有 `workflow_run` 都不会被自动触发，想编译就手动运行 `QCA-ALL`。顺带一提，这个 workflow 会清空旧 Release 和运行记录，停掉它也能保住你编译出来的固件[^5]。

### 修改 3 — `Config/IPQ60XX-WIFI-NO.txt`

只保留 `zn_m2`（可再留 `cmiot_ax18` 作备用，两者硬件通用）。`CONFIG_TARGET_MULTI_PROFILE=y` 会为列表里每个设备各生成一套镜像，20 个设备意味着 20 套产物、更长的编译时间和更容易刷错文件[^6]。WiFi 驱动/固件的 `=n` 行原样保留。

### 修改 4 — `Config/PRIVATE.txt`（新增，核心）

分三节：

**(a) 需求插件**

```ini
CONFIG_PACKAGE_zerotier=y
CONFIG_PACKAGE_luci-app-zerotier=y
CONFIG_PACKAGE_lucky=y
CONFIG_PACKAGE_luci-app-lucky=y
CONFIG_PACKAGE_rpcd-mod-file=y
```

包名已核实：`zerotier` 在 `immortalwrt/packages/net/zerotier`，`luci-app-zerotier` 在 `immortalwrt/luci/applications/luci-app-zerotier`，其 `LUCI_DEPENDS:=+zerotier`[^7]。`lucky` / `luci-app-lucky` 来自 [gdy666/luci-app-lucky][lucky]，主程序是 Go 二进制，`lucky_3.5.0_Linux_arm64.tar.gz` 在 release 里存在，IPQ60XX 是 `aarch64` 正好对应 `arm64`[^8]。

`rpcd-mod-file` 是 `luci-app-lucky` 的 `LUCI_DEPENDS` 之一，由源码 `package/system/rpcd/Makefile` 的 `BuildPlugin,file` 生成；其余 Lua 依赖（`lua`、`libubus-lua`、`libuci-lua`、`luci-lib-nixio`、`luci-lib-jsonc`、`luci-lib-ip`）在 25.12 的 LuCI feed 里都还在，且 `GENERAL.txt` 已经开了 `luci-lua-runtime` / `luci-compat`，kconfig 会自动选中，无需手写[^3][^8]。

**(b) 主题与拨号锁定**

```ini
CONFIG_PACKAGE_luci-theme-argon=y
CONFIG_PACKAGE_luci-app-argon-config=y
CONFIG_PACKAGE_luci-theme-bootstrap=n
CONFIG_PACKAGE_luci-theme-vantage=n
CONFIG_PACKAGE_ppp=y
CONFIG_PACKAGE_ppp-mod-pppoe=y
CONFIG_PACKAGE_luci-proto-ppp=y
```

`luci-app-argon-config` 是 Argon 的配置插件，[sbwml/luci-theme-argon][argon] 的 `openwrt-25.12` 分支里确实带这个目录[^9]。

> 小瑕疵：`Settings.sh` 会模板化地写一行 `CONFIG_PACKAGE_luci-app-argon=y`，这个包并不存在。Kconfig 会忽略未知符号并给出一条 warning，**不影响编译**，原仓库用 `vantage` 时同样如此，不用管。

**(c) 可选精简（无 USB / 无存储 / 无 WiFi）**

把 `GENERAL.txt` 里的 USB、NVMe、磁盘分区、Samba、磁盘管理、WOL、集客 AC、NATMap 等全部覆盖成 `=n`，并额外关掉 target 默认包里两个 USB 驱动 `kmod-usb-dwc3-qcom`、`kmod-usb-serial-qualcomm`。网络相关的 `kmod-nft-*`、`kmod-tun`、`kmod-wireguard`、`fullconenat-sonic` 等**全部保留**——HomeProxy 和 ZeroTier 要用。无线侧的 `wpad-openssl`、`kmod-nss-wifi-drv` 会随 `ath11k=n` 一并失效，**故意不动它们**，以免牵连 LuCI 的依赖链。

> 这一节是可选的。万一正式编译时报依赖冲突，**把 PRIVATE.txt 里「第三节」整段删掉**即可，固件功能不受影响，只是体积大一点。

### 修改 5 — `Scripts/Packages.sh`（加 Lucky 源）

在 `UPDATE_PACKAGE` 调用之后、`#引入私有扩展脚本` 之前插入：

```bash
# 兆能 M2 定制：Lucky（gdy666/luci-app-lucky）
rm -rf ./package/lucky ./package/luci-app-lucky ./package/lucky-src
git clone --depth=1 --single-branch --branch main \
	https://github.com/gdy666/luci-app-lucky.git ./package/lucky-src
mv -f ./package/lucky-src/lucky ./package/lucky
mv -f ./package/lucky-src/luci-app-lucky ./package/luci-app-lucky
rm -rf ./package/lucky-src
```

**为什么不用现成的 `UPDATE_PACKAGE ... "pkg"`**：该函数在 `pkg` 模式下会把仓库里名字含关键字的目录 `cp` 到 `./package/`，而这个仓库名恰好叫 `luci-app-lucky`，与它内部的 `luci-app-lucky/` 包目录同名，复制时会嵌套、随后又被 `rm -rf $REPO_PATH` 删掉，结果只剩主程序 `lucky`、没有 LuCI 界面[^10]。另外 OpenWrt 扫描包时只查 `package/<名字>/Makefile`（两层），把源码仓库整个丢进 `./package/` 会让包扫不到，所以必须把两个目录**平铺**到 `./package/` 下。

### 修改 6（可选）— `Scripts/Handles.sh`

`Handles.sh` 第 31 行会把 Argon 默认壁纸从 `none` 改成 `bing`（在线壁纸）。主路由常驻弱电箱、且开机时外网可能还没拨通，建议改回离线：

```bash
FIX "theme-argon" "$ARGON_FILE" sed -i "s/primary '.*'/primary '#31a1a1'/g; s/'0.2'/'0.5'/g; s/'bing'/'none'/g; s/'600'/'normal'/g" "$ARGON_FILE"
```

不改也能用，只是登录页会等壁纸超时。

---

## 四、操作流程

1. **Fork** [VIKINGYFY/OpenWRT-CI][repo] 到自己账号，`git clone` 到本地。
2. 把 `OpenWRT-CI-M2/` 里的文件按相同路径覆盖到 fork 仓库（或直接运行 `apply.sh <仓库目录>`）。
3. `git add -A && git commit -m "M2 定制" && git push`。
4. **先验证配置**：GitHub → Actions → `QCA-ALL` → Run workflow → `TEST` 勾 `true`。约几分钟跑完，打开生成的 Release，下载 `Config-IPQ60XX-WIFI-NO-VIKINGYFY-owrt-*.txt`。
5. 检查下面这些行（详见下一节清单）。全部符合后再跑一次 `TEST=false` 正式编译。
6. 首次全量编译约 1.5–3 小时，之后有 ccache 缓存会快很多；GitHub Actions 单 job 上限 6 小时，免费账号每月 2000 分钟，别反复跑。
7. 编译完成后在 Release 里找文件名含 **`zn_m2`** 的镜像（见第六节）。

---

## 五、配置验证清单

在 `TEST=true` 产出的 `.config` 里 grep，应该看到：

```
CONFIG_TARGET_qualcommax=y
CONFIG_TARGET_qualcommax_ipq60xx=y
CONFIG_TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_zn_m2=y
CONFIG_PACKAGE_luci-app-homeproxy=y
CONFIG_PACKAGE_sing-box=y
CONFIG_PACKAGE_luci-app-upnp=y
CONFIG_PACKAGE_miniupnpd=y
CONFIG_PACKAGE_zerotier=y
CONFIG_PACKAGE_luci-app-zerotier=y
CONFIG_PACKAGE_lucky=y
CONFIG_PACKAGE_luci-app-lucky=y
CONFIG_PACKAGE_luci-theme-argon=y
CONFIG_PACKAGE_luci-app-argon-config=y
CONFIG_PACKAGE_ppp-mod-pppoe=y
```

并且**不应该**出现：

```
CONFIG_PACKAGE_kmod-ath11k=y
CONFIG_PACKAGE_luci-theme-vantage=y
CONFIG_PACKAGE_luci-theme-bootstrap=y
```

> 如果 `luci-app-lucky` / `luci-app-zerotier` 变成了 `# CONFIG_PACKAGE_xxx is not set`，说明依赖没满足：`make defconfig` 把它关掉了。重点检查 `rpcd-mod-file`、`luci-lua-runtime` 是否被选中，以及 `Packages.sh` 里 Lucky 的两个包目录是否真的平铺到了 `./package/`。可以看 Actions 日志里 `Custom Packages` 那一步的输出。

---

## 六、刷机与 512M 内存的注意事项

- **CDT 必须匹配 512M**：硬改内存后要刷 `cdt-AX18_AX18_512M.bin` 到 CDT 分区（`mtd10`/`mtd11`），否则内核仍只认 256 MB，插件一多就会卡死[^11]。这一步在过渡固件里完成，与本次编译无关，但必须确认已经做过。
- **用合并分区的 U-Boot**：教程里 `uboot-cmiot-ax18-mod.bin` 把主备分区合并成约 96 MB，普通版只有约 50 MB。加了 Lucky、HomeProxy、ZeroTier 之后固件会明显变大，**建议用合并分区版 U-Boot**，否则可能装不下[^11]。
- **选对文件**：`zn_m2` 用 `Device/nand-common` + `UbiFit`，产物是 `*-zn_m2-squashfs-nand-factory.ubi`（U-Boot 里刷）和 `*-zn_m2-squashfs-sysupgrade.bin`（系统内升级）[^4]。Release 里还有别的文件和一份 `.config`，别选错；WRT-CORE 会重命名产物，认准 `zn_m2` 字样。
- **首次登录**：默认地址 `192.168.10.1`（本方案保留），默认无密码，进去第一件事是设置 root 密码，再到「网络 → 接口 → WAN」把协议改成 PPPoE 填账号密码。
- **UPnP / ZeroTier / Lucky / HomeProxy** 都在「服务」菜单里；ZeroTier 需要 `kmod-tun`，`GENERAL.txt` 已开；UPnP 依赖 `miniupnpd`，自定义源已提供。

---

## 七、常见坑

| 现象 | 原因 / 处理 |
| --- | --- |
| 编译到一半失败，提示找不到某个 `luci-lib-*` | Lucky 的 Lua 依赖没被选中。在 PRIVATE.txt 补 `CONFIG_PACKAGE_luci-lua-runtime=y`、`CONFIG_PACKAGE_rpcd-mod-file=y`，或临时去掉 Lucky |
| `make download` 卡在 lucky 的 tar.gz | `lucky/Makefile` 从 GitHub Release 下载二进制，GitHub Actions 网络通常没问题；本地编译需保证能访问 github.com |
| Actions 跑太久 / 额度耗尽 | 停掉 `Auto-Clean` 定时；只编一个配置一个设备；先用 `TEST=true` 验证再正式编译 |
| Release 里找不到固件 | 看 `Package Firmware` 日志；或 `WRT_TEST` 被误传成 `true`（那样只发 `.config`） |
| 刷进去没有 WiFi（预期内） | WIFI-NO 就是这么设计的，不是故障 |
| 固件太大刷不进 | 换合并分区 U-Boot；或把 PRIVATE.txt 第三节的裁剪做完 |
| 想加回某个插件 | 直接在 Actions 的 `PACKAGE` 输入框填 `CONFIG_PACKAGE_xxx=y`（多行用 `\n` 分隔），`WRT-CORE.yml` 会 `echo -e` 追加到 `.config` |

---

## 附：交付文件清单

| 文件 | 作用 |
| --- | --- |
| `README-M2.md` | 本文档 |
| `OpenWRT-CI-M2/.github/workflows/QCA-ALL.yml` | 只编 IPQ60XX-WIFI-NO，默认主题 Argon，手动触发 |
| `OpenWRT-CI-M2/.github/workflows/Auto-Clean.yml` | 关掉每日自动编译 |
| `OpenWRT-CI-M2/Config/IPQ60XX-WIFI-NO.txt` | 设备列表只留 `zn_m2`（+ 可选 `cmiot_ax18`） |
| `OpenWRT-CI-M2/Config/PRIVATE.txt` | 新增 ZeroTier / Lucky / Argon / PPPoE，精简 USB 与存储包 |
| `OpenWRT-CI-M2/Scripts/Packages.sh` | 增加 Lucky 源码引入 |
| `OpenWRT-CI-M2/apply.sh` | 一键把上述文件覆盖到 fork 仓库 |

[^1]: [WRT-CORE.yml（编译核心）](https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/.github/workflows/WRT-CORE.yml)
[^2]: [Scripts/Settings.sh（PRIVATE.txt 追加逻辑）](https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/Scripts/Settings.sh)
[^3]: [immortalwrt/luci · collections/luci-light/Makefile](https://github.com/immortalwrt/luci/blob/master/collections/luci-light/Makefile)
[^4]: [VIKINGYFY/immortalwrt · owrt 分支](https://github.com/VIKINGYFY/immortalwrt/tree/owrt)
[^5]: [Auto-Clean.yml](https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/.github/workflows/Auto-Clean.yml)
[^6]: [Config/IPQ60XX-WIFI-NO.txt](https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/Config/IPQ60XX-WIFI-NO.txt)
[^7]: [immortalwrt/packages · net/zerotier](https://github.com/immortalwrt/packages/tree/master/net/zerotier) 与 [immortalwrt/luci · luci-app-zerotier](https://github.com/immortalwrt/luci/tree/master/applications/luci-app-zerotier)
[^8]: [gdy666/luci-app-lucky](https://github.com/gdy666/luci-app-lucky)（含 `lucky` 与 `luci-app-lucky` 两个 Makefile）
[^9]: [sbwml/luci-theme-argon · openwrt-25.12](https://github.com/sbwml/luci-theme-argon/tree/openwrt-25.12)
[^10]: [Scripts/Packages.sh（UPDATE_PACKAGE 实现）](https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/Scripts/Packages.sh)
[^11]: [恩山论坛：兆能 M2 / AX-18 刷机与硬改内存教程](https://www.right.com.cn/forum/thread-8295985-1-1.html)

[repo]: https://github.com/VIKINGYFY/OpenWRT-CI
[src]: https://github.com/VIKINGYFY/immortalwrt/tree/owrt
[lucky]: https://github.com/gdy666/luci-app-lucky
[argon]: https://github.com/sbwml/luci-theme-argon/tree/openwrt-25.12

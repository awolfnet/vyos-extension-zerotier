# vyos-extension-zerotier

把 ZeroTier 集成进 VyOS 的命令体系：

- 操作模式：`show zerotier ...`、`show interfaces zerotier ...`
- 配置模式：`set interfaces zerotier ztN ...`、`set service zerotier ...`

配置保存在 VyOS 的 config.boot 里，和其他接口一样 commit / save / 开机加载。

在 **VyOS 1.5-stream-2025-Q2（circinus）+ zerotier-one 1.16.1** 上测试通过。

---

## 目录

- [前提](#前提)
- [安装与卸载](#安装与卸载)
- [命令参考](#命令参考)
- [设计决策](#设计决策)
- [实现说明](#实现说明)
- [踩过的坑](#踩过的坑)
- [测试记录](#测试记录)
- [已知限制与待办](#已知限制与待办)
- [仓库结构](#仓库结构)

---

## 前提

- 目标机已经安装 zerotier-one，并且存在 `/usr/sbin/zerotier-cli`。开发用的实验机是通过 ZeroTier 官方 Debian 源（`http://download.zerotier.com/debian/bullseye`）安装的 `zerotier-one` 包。
- 用 apt 装进 VyOS 镜像的软件包，**升级镜像后会丢失**，需要重新安装 zerotier-one。zerotier-one 的身份文件和网络数据在 `/var/lib/zerotier-one`，同样不在 `/config` 下，升级前请自行备份 `identity.secret` 和 `identity.public`。

## 安装与卸载

### 安装

```
git clone https://github.com/awolfnet/vyos-extension-zerotier.git
sudo ./vyos-extension-zerotier/setup.sh
```

或者把仓库打包拷到目标机上，再执行 `setup.sh`。安装后重新登录一次（或在当前会话执行 `_vyatta_op_init`），新命令才会生效。`setup.sh` 可以重复执行。

`setup.sh` 做了这些事：

1. 把 `zerotier/` 下的脚本复制到 `/config/user-data/zerotier/`
2. 在 `/config/scripts/vyos-preconfig-bootup.script` 里登记 `install.sh`，开机时、加载 config.boot 之前自动执行
3. 立即执行一次 `install.sh`

### 卸载

先删掉配置并保存，否则下次开机会因为不认识 zerotier 节点而加载配置失败：

```
configure
delete interfaces zerotier
delete service zerotier
commit
save
exit
sudo ./vyos-extension-zerotier/uninstall.sh
```

如果 config.boot 里还有 zerotier 配置，`uninstall.sh` 会拒绝执行。卸载不会动 zerotier-one 本身，也不会动手动 join 的网络。

---

## 命令参考

### 操作模式

| 命令 | 说明 |
|---|---|
| `show zerotier version` | 显示版本号（`zerotier-cli -v`） |
| `show zerotier info` | 从 `zerotier-cli -j info` 中摘取字段显示：`address`、`online`、`allowTcpFallbackRelay`、`bind`、`listeningOn`、`primaryPort`、`secondaryPort`、`surfaceAddresses` |
| `show zerotier peers` | `zerotier-cli peers` 原样输出 |
| `show zerotier networks` | `zerotier-cli listnetworks` 原样输出 |
| `show interfaces zerotier` | 所有 ztN 接口摘要 |
| `show interfaces zerotier ztN` | 单个接口详情（地址、描述、收发统计） |

`show interfaces`、`show interfaces counters`、`show interfaces detail` 里也会列出 ztN。

`show zerotier info` 示例：

```
Node ID:             a1b2c3d4e5
Online:              Yes
TCP fallback relay:  Disabled
Bind addresses:      192.0.2.10
Listening on:        192.0.2.10/9993
                     192.0.2.10/41240
                     192.0.2.10/26838
Primary port:        9993
Secondary port:      26838
Surface addresses:   203.0.113.10/9993
                     203.0.113.10/41240
                     203.0.113.10/26838
```

| 显示名 | JSON 字段 | 说明 |
|---|---|---|
| Node ID | `address` | 节点地址 |
| Online | `online` | Yes / No |
| TCP fallback relay | `config.settings.allowTcpFallbackRelay` | Enabled / Disabled |
| Bind addresses | `config.settings.bind` | 只有在 local.conf 里配置了才有；未配置显示 `All` |
| Listening on | `config.settings.listeningOn` | |
| Primary port | `config.settings.primaryPort` | 0 显示为 `0 (random)` |
| Secondary port | `config.settings.secondaryPort` | 同上 |
| Surface addresses | `config.settings.surfaceAddresses` | 外部看到的地址/端口 |

### 配置模式

```
set interfaces zerotier ztN                                  # 新建接口，名字必须是 ztN
set interfaces zerotier ztN network-id <16位十六进制>        # 要加入的网络
set interfaces zerotier ztN address <x.x.x.x/x>              # IPv4 地址和前缀，可多条
set interfaces zerotier ztN description <text>               # 描述
set interfaces zerotier ztN disable                          # leave 网络并停用接口，配置保留
set interfaces zerotier ztN ip adjust-mss clamp-mss-to-pmtu  # 自动按 PMTU 设置 MSS
set interfaces zerotier ztN ip adjust-mss <536-65535>        # 指定 MSS
set interfaces zerotier ztN mtu <1280-10000>                 # MTU
set interfaces zerotier ztN allow-managed                    # 总是接受控制器分配的地址和托管路由（见下）
set interfaces zerotier ztN allow-global                     # 允许托管地址/路由覆盖公网地址段（默认关）
set interfaces zerotier ztN allow-default                    # 允许控制器下发默认路由，全部流量走 ZeroTier（默认关）
set interfaces zerotier ztN allow-dns                        # 接受控制器下发的 DNS 设置（默认关）

set service zerotier port primary <0-65535>                  # 主端口，0 表示随机，默认 9993
set service zerotier port secondary <0-65535>                # 副端口，0 表示随机，默认由节点地址计算
set service zerotier port tertiary <0-65535>                 # 第三端口，0 表示随机，默认随机
set service zerotier disable-secondary-port                  # 不使用副端口（allowSecondaryPort=false）
set service zerotier disable-port-mapping                    # 关闭 UPnP/NAT-PMP 端口映射
set service zerotier disable-tcp-fallback-relay              # 关闭 TCP 中继（默认开启）
set service zerotier disable-metrics                         # 不输出 metrics.prom（enableMetrics=false）
set service zerotier bind <ip>                               # 绑定本地 IP，可多条
set service zerotier exclude-interface-prefix <text>         # 不使用这些前缀的本地接口，可多条（interfacePrefixBlacklist）
set service zerotier physical <cidr> exclude                 # 不走这个物理网段（blacklist）
set service zerotier physical <cidr> trusted-path-id <1-4294967295>  # 可信路径，跳过加密认证，两端必须一致
set service zerotier physical <cidr> mtu <1400-10000>        # 这条物理路径的 UDP MTU
set service zerotier peer <节点ID> endpoint <ip/port>        # 联系这个节点的备用地址，可多条（virtual.try）
set service zerotier peer <节点ID> exclude-network <cidr>    # 对这个节点不使用的物理网段，可多条（virtual.blacklist）
```

示例：

```
configure
set interfaces zerotier zt0 network-id 0123456789abcdef
set interfaces zerotier zt0 description example
set interfaces zerotier zt0 ip adjust-mss clamp-mss-to-pmtu
set interfaces zerotier zt0 mtu 2800
commit
save
```

`service zerotier` 示例：

```
configure
set service zerotier port primary 9993
set service zerotier port tertiary 0
set service zerotier disable-port-mapping
set service zerotier exclude-interface-prefix docker
set service zerotier physical 192.168.56.0/24 exclude
set service zerotier physical 10.0.0.0/24 trusted-path-id 1001
set service zerotier peer a1b2c3d4e5 endpoint 203.0.113.10/9993
commit
```

生成的 `/var/lib/zerotier-one/local.conf`：

```json
{
    "settings": {
        "primaryPort": 9993,
        "tertiaryPort": 0,
        "portMappingEnabled": false,
        "interfacePrefixBlacklist": ["docker"]
    },
    "physical": {
        "192.168.56.0/24": {"blacklist": true},
        "10.0.0.0/24": {"trustedPathId": 1001}
    },
    "virtual": {
        "a1b2c3d4e5": {"try": ["203.0.113.10/9993"]}
    }
}
```

#### VyOS 命令与 local.conf 的对照

| VyOS 命令 | local.conf | 没配时（ZeroTier 默认） |
|---|---|---|
| `port primary` | `settings.primaryPort` | 9993 |
| `port secondary` | `settings.secondaryPort` | 由节点地址计算 |
| `port tertiary` | `settings.tertiaryPort` | 随机 |
| `disable-secondary-port` | `settings.allowSecondaryPort: false` | true |
| `disable-port-mapping` | `settings.portMappingEnabled: false` | true |
| `disable-tcp-fallback-relay` | `settings.allowTcpFallbackRelay: false` | true |
| `disable-metrics` | `settings.enableMetrics: false` | true（1.16 实测会写 `metrics.prom`） |
| `bind` | `settings.bind[]` | 所有地址 |
| `exclude-interface-prefix` | `settings.interfacePrefixBlacklist[]` | 空 |
| `physical <cidr> exclude` | `physical.<cidr>.blacklist: true` | — |
| `physical <cidr> trusted-path-id` | `physical.<cidr>.trustedPathId` | — |
| `physical <cidr> mtu` | `physical.<cidr>.mtu` | — |
| `peer <id> endpoint` | `virtual.<id>.try[]` | — |
| `peer <id> exclude-network` | `virtual.<id>.blacklist[]` | — |
| （不提供） | `settings.allowManagementFrom` | 总是删掉，只允许 127.0.0.1 |

---

## 设计决策

最初的命令设计由仓库作者给出，评审后做了以下调整，记录在这里，方便以后修改时知道每条规则的来由。

| # | 问题 | 结论 |
|---|---|---|
| 1 | `bind` 字段在哪 | 在 `config.settings.bind`，只有配置了才出现；未配置时显示 `All` |
| 2 | info 字段层级 | `address`、`online` 在顶层，其余在 `config.settings` |
| 3 | 早期临时做的 `zerotier join/leave` 等命令 | 删除，只保留本设计里的命令 |
| 4 | `set interfaces zerotier zt0 <network>` 无法和子节点共存 | 改为 `network-id <16位十六进制>`；一个接口只对应一个 network，同一个 network-id 不能配在两个接口上 |
| 5 | 静态 `address` 和控制器分配的地址冲突 | 配了 `address`，就对该网络设置 `allowManaged=0`，只用静态地址；没配就用控制器分配的地址。配置 `allow-managed` 可强制开启，静态地址和托管地址同时存在 |
| 6 | MTU 范围 | 1280-10000：ZeroTier 上限是 10000，IPv6 至少需要 1280 |
| 7 | `disable` 的含义 | 先 leave 网络，再 down 接口；配置保留在 VyOS 里，删掉 `disable` 再 commit 就重新 join |
| 8 | 接口名怎么来 | 由 zerotier-one 的 `devicemap` 文件（`<nwid>=<ifname>`）决定，commit 脚本负责维护 |
| 9 | 全局设置放哪 | `service zerotier`，符合 VyOS 惯例，不放在顶层 `zerotier` |
| 10 | 开关类选项的写法 | 不带值的节点：`disable-tcp-fallback-relay`，默认开启中继 |
| 11 | secondary-port 默认值 | 没有固定默认值，由节点地址计算得出，每台机器都不一样 |
| 12 | 改端口 / bind 的影响 | 需要重启 zerotier-one，所有 ZeroTier 连接会短暂中断 |
| 13 | 何时安装模板 | 必须在加载 config.boot 之前，所以放在 preconfig 开机脚本里，不能放 postconfig |
| 14 | commit 时 leave 哪些网络 | 只 leave 由 VyOS 配置管理过的网络（记录在 state.json 里），手动 join 的网络不动 |
| 15 | allowManaged / allowGlobal / allowDefault / allowDNS 怎么配 | 和 `disable` 一样用不带值的节点：`allow-managed`、`allow-global`、`allow-default`、`allow-dns`，配了就是 1，没配就是 0。allowManaged 的默认值是 1，所以没配 `allow-managed` 时按第 5 条处理：没有静态地址就是 1，有静态地址就是 0 |
| 16 | 端口写法 | 改成 `port primary|secondary|tertiary`。旧的 `primary-port`/`secondary-port` 在开机时由 install.sh 自动迁移，原文件备份为 `config.boot.pre-zerotier-port` |
| 17 | local.conf 其他设置 | 加入 tertiary 端口、disable-secondary-port、disable-port-mapping、disable-metrics、exclude-interface-prefix、physical、peer。默认开的项用 `disable-xxx`；blacklist→exclude、try→endpoint、virtual→peer |
| 18 | 接管范围 | 配了 `service zerotier` 后，上述所有 settings 键以及整个 `physical`、`virtual` 段都由 VyOS 管理；没配的键删除（恢复默认），其他键不动 |
| 19 | 软件自动更新 | 不做相关命令。实测 Linux 版 zerotier-one 根本不读 `softwareUpdate`（没有自动更新功能），所以不需要写入；升级只会来自软件包 |
| 20 | management-allow-from | 不做，全部由 VyOS 管理。local.conf 里出现 `allowManagementFrom` 会被删掉（开机和每次 commit），管理 API 只允许 127.0.0.1 |

---

## 实现说明

### 文件

| 文件 | 作用 |
|---|---|
| `setup.sh` | 一键安装：复制脚本到 `/config/user-data/zerotier/`、登记 preconfig、执行 install.sh |
| `uninstall.sh` | 卸载并还原所有系统文件 |
| `zerotier/install.sh` | 每次开机执行，生成模板并注册到 VyOS，缺什么补什么 |
| `zerotier/zerotier-conf.py` | commit 脚本，把 VyOS 配置同步到 zerotier-one |
| `zerotier/zerotier-op.py` | `show zerotier info` 的格式化输出 |

### install.sh 改动的系统位置

这些位置都在 VyOS 镜像里，升级镜像后会被覆盖，所以每次开机都要检查、缺了就补：

1. **操作命令模板**：`/opt/vyatta/share/vyatta-op/templates/show/zerotier/`，以及 `show/interfaces/zerotier/`（从 `show/interfaces/dummy` 复制后替换名字）
2. **配置命令模板**：`/opt/vyatta/share/vyatta-cfg/templates/interfaces/zerotier/`（priority 460）和 `service/zerotier/`（priority 450）。node.def 的格式参照 VyOS 自带的 dummy / ethernet 模板，校验器用的是 `${vyos_validators_dir}` 下的 `numeric`、`ipv4-host`、`ip-address`、`ip-prefix`，以及 `validate-value --regex`。`service/zerotier/` 每次都先 `rm -rf` 再生成，这样旧版本里删掉的节点（比如 `primary-port`）不会残留
3. **XML 引用缓存**：写入 `vyos/xml_ref/pkg_cache/zerotier_cache.py`，再执行 VyOS 自带的 `update_cache.py` 重新生成 `cache.py`（原文件备份为 `cache.py.orig`），最后重启 vyos-configd
4. **接口类型**：新增 `vyos/ifconfig/zerotier.py`（`ZeroTierIf`，前缀 `zt`，section `zerotier`），并在 `vyos/ifconfig/__init__.py` 末尾加一行 import
5. **旧写法迁移**：`config.boot` 里如果有 `service zerotier primary-port/secondary-port`，用 `vyos.configtree.ConfigTree` 改成 `port primary/secondary`，原文件备份为 `config.boot.pre-zerotier-port`。因为 install.sh 在 preconfig 里执行，这一步发生在 VyOS 加载配置之前，旧配置不会丢
6. **清理 allowManagementFrom**：local.conf 里如果有这个键就删掉，并 `try-restart` zerotier-one

`setup.sh` 执行完 install.sh 后会再运行一次 `zerotier-conf.py`，因为 install.sh 可能重启了 zerotier-one，需要把当前配置（接口描述、MTU 等）重新应用上去。

### commit 脚本（zerotier-conf.py）

`service zerotier` 和 `interfaces zerotier` 的 `end:` 钩子都调用同一个脚本。脚本每次都按完整配置做一次对账，所以一次 commit 里执行多次也没关系。流程：

1. 读取配置并校验：network-id 必填、不能重复；三个端口不能重复（0 除外）；`physical`/`peer` 下面不能是空的
2. **service**：
   - 无论有没有配 `service zerotier`，都删掉 `settings.allowManagementFrom`
   - 配过 `service zerotier`（现在有，或 state.json 记录以前有）时，先删掉所有由 VyOS 管理的 settings 键（见 `MANAGED_SETTINGS`）和整个 `physical`、`virtual` 段，再按当前配置写回；没配的键就等于 ZeroTier 默认值
   - 从来没配过 `service zerotier`，除 allowManagementFrom 外不动 local.conf
   - `settings` 里其他未列出的键保持原样
   - 内容变了就重启 zerotier-one，等它恢复响应后再继续处理接口
3. **devicemap**：删掉以前由 VyOS 管理的条目，写入当前配置的 `<nwid>=<ztN>`
4. **interfaces**：
   - 以前管理过、现在配置里没有的网络 → leave
   - `disable` → leave
   - 已加入但接口名不对 → leave 后重新 join，让 devicemap 生效
   - 未加入 → join
   - `zerotier-cli set <nwid> allowManaged/allowGlobal/allowDefault/allowDNS=0|1`
   - 等接口出现（最多 15 秒），然后用 `vyos.ifconfig.Interface` 设置 description、mtu（没配就用网络下发的 MTU）、adjust-mss（nft `raw VYOS_TCP_MSS` 链）、增删静态地址、admin up
5. 状态写入 `/config/user-data/zerotier/state.json`，记录管理过哪些网络、加过哪些静态地址

---

## 踩过的坑

- **commit 卡死**：VyOS 1.5 的 vyos-configd 会在 XML 引用缓存（`vyos/xml_ref/cache.py`）里查找每个配置节点。只加 node.def 模板而不注册缓存，configd 会报 `ValueError: non-existent node data` 然后崩溃，vyshim 一直等它，commit 永远不返回。解决办法是用 VyOS 自带的 `pkg_cache` + `update_cache.py` 扩展机制注册新节点。
- **`show interfaces` 不显示 ztN**：`vyos.ifconfig.Section` 只列出已注册接口类型的接口，按前缀匹配。注册 `ZeroTierIf`（前缀 `zt`）后就能显示了。
- **开机丢配置**：配置模板如果在 postconfig 里才装，加载 config.boot 时就不认识 `interfaces zerotier`，这部分配置会被丢掉。必须放在 preconfig 里。
- **新的顶层操作命令不生效**：VyOS 在登录时为每个顶层命令建立 alias。新增的顶层命令要重新登录，或执行 `_vyatta_op_init` 才会生效。`show` 下的子命令不受影响。
- **devicemap 只在 join 时生效**：网络已经加入的情况下改 devicemap 不会重命名接口，必须 leave 再 join。
- **没有 fe80:: 链路本地地址**：VyOS 给所有接口设置 `addr_gen_mode=1`，内核不会自动生成 link-local，而是由 VyOS 的接口代码自己添加 EUI-64 的 fe80::/64 地址。commit 脚本同样调用 `add_ipv6_eui64_address('fe80::/64')` 来补上。
- **leave 后接口直接消失**：zerotier-one 会删除 tap 设备，脚本要能处理接口不存在的情况。
- **local.conf 键名要以二进制为准**：官方文档列出的键不一定都适用于 Linux 版。用 Python 在 `/usr/sbin/zerotier-one` 里搜字符串检查，1.16 里有 `tertiaryPort`、`allowSecondaryPort`、`portMappingEnabled`、`interfacePrefixBlacklist`、`enableMetrics`、`forceTcpRelay`、`tcpFallbackRelay`、`trustedPathId`、`try`、`blacklist` 等，但**没有 `softwareUpdate`**，也就是 Linux 版没有自动更新，写这个键没有意义。VyOS 没有 `strings` 命令。
- **enableMetrics 默认是开的**：1.16 默认就会写 `/var/lib/zerotier-one/metrics.prom`，所以命令做成 `disable-metrics`。
- **改 local.conf 后的中断**：任何 `service zerotier` 改动都会重启 zerotier-one，节点要十几秒才重新 Online，期间 ZeroTier 流量中断；接口和地址由 commit 脚本重新应用。
- **改命令名会丢旧配置**：VyOS 加载 config.boot 时遇到不认识的节点会直接丢掉。所以改名必须在 preconfig 阶段迁移 config.boot。`ConfigTree.to_string()` 会保留文件末尾的版本信息。
- **VirtualBox 控制台输入**：`VBoxManage controlvm ... keyboardputstring` 打不出双引号，往虚拟机里传文件要用 base64。（只和开发过程有关）

---

## 测试记录

环境：VirtualBox 虚拟机，VyOS 1.5-stream-2025-Q2，zerotier-one 1.16.1，ZeroTier Central 托管的网络。全部是在真机上手动做的功能测试。

| 项目 | 结果 |
|---|---|
| `show zerotier version / info / peers / networks` | 通过 |
| `show interfaces`、`show interfaces counters`、`show interfaces zerotier [zt0]` 显示 zt0 | 通过 |
| network-id 加入网络，接口名为 zt0（原来是 eth65002） | 通过 |
| zt0 有 EUI-64 的 fe80::/64 链路本地地址 | 通过 |
| address：设置后 allowManaged=0、静态地址生效；删除后恢复控制器分配的地址 | 通过 |
| description、mtu 2800 | 通过 |
| adjust-mss：clamp-mss-to-pmtu，以及数值 1360 | 通过 |
| allow-managed / allow-global / allow-dns / allow-default：设置后 listnetworks 里对应标志变为 true，删除后恢复；allow-managed 加静态地址时两种地址并存 | 通过 |
| disable 后 leave，删除 disable 后重新 join 并恢复全部设置 | 通过 |
| 删除整个 `interfaces zerotier` 后 leave，devicemap 条目被清除 | 通过 |
| 换接口名（同一次 commit 里 delete zt0、set zt1） | 通过 |
| `service zerotier`：bind、primary-port、secondary-port、disable-tcp-fallback-relay，并重启 zerotier-one | 通过 |
| `service zerotier` 新选项：port tertiary、disable-port-mapping、disable-secondary-port、disable-metrics、exclude-interface-prefix、physical（exclude/trusted-path-id/mtu）、peer（endpoint/exclude-network）正确写入 local.conf | 通过 |
| 校验：端口重复、节点 ID 格式、physical 网段格式 | 通过 |
| 旧写法 primary-port/secondary-port：安装新版后 config.boot 自动迁移并备份，重启后正常加载 | 通过 |
| local.conf 里的 allowManagementFrom 被自动删除 | 通过 |
| 删除 `service zerotier` 后恢复默认 | 通过 |
| 重启 zerotier-one 后，接口设置自动重新应用 | 通过 |
| 校验：接口名必须是 ztN、mtu 范围、network-id 格式、重复的 network-id | 通过 |
| save 后重启虚拟机，配置自动加载、开机无报错（测了两次） | 通过 |
| uninstall.sh 在还有配置时拒绝执行；卸载 → setup.sh 重装 → 重新配置 | 通过 |
| bind 填 IPv6 地址 | 略过（link-local 地址能写入配置，但 ZeroTier 不监听） |
| VyOS 的 `rename` 命令 | 不支持，不测 |
| 升级 VyOS 镜像 | 未测 |

---

## 已知限制与待办

- [ ] 升级镜像后的自动补装还没实测
- [ ] zerotier-one 本身在升级镜像后会丢失，考虑把 .deb 放到 `/config` 下开机自动安装，或者改用容器
- [ ] bind 的 IPv6 支持
- [ ] address 目前只支持 IPv4，以后可加 IPv6
- [ ] allow-dns 只是让 zerotier-one 接收 DNS 设置；Linux 版 zerotier-one 本身不会改系统 DNS，VyOS 上要真正生效还需要另外对接
- [ ] 目前没有办法在不配静态地址的情况下关闭 allowManaged
- [ ] 只在 VyOS 1.5 上测过；1.4 的 configd 和缓存机制不同，不保证可用
- [ ] 本地设置的 MTU 可能会在控制器下发新网络配置时被覆盖
- [ ] `physical mtu` 的范围（1400-10000）是保守值，没有实测 ZeroTier 实际接受的上下限
- [ ] `trusted-path-id` 只测了写入 local.conf，没有在两台机器之间实测可信路径是否生效
- [ ] `peer endpoint` 的校验只检查 `<ip>/<port>` 的大致格式，不检查端口范围
- [ ] `show zerotier info` 还没有显示 tertiary 端口、port mapping 等新设置

### 未来版本的想法

暂不实现，记录下来以后再做：

- `set service zerotier force-tcp-relay`：对应 local.conf 的 `forceTcpRelay`，强制所有流量走 TCP 中继，适合 UDP 被封的环境
- `set service zerotier tcp-fallback-relay <ip/port>`：对应 `settings.tcpFallbackRelay`，把 TCP 中继指向自建的 tcp-proxy，不依赖官方中继
- 自建 moon / 私有 planet 做成配置命令（比如 `set service zerotier moon <id> ...`）

已决定不做：

- 软件自动更新相关键（softwareUpdate 等）：Linux 版 zerotier-one 没有自动更新功能，靠软件包更新
- `management-allow-from`（allowManagementFrom）：所有配置统一由 VyOS 管理，不开放远程管理 API，避免和 VyOS 配置不一致；local.conf 里如果有这个键会被删掉

---

## 仓库结构

```
.
├── README.md
├── setup.sh              # 一键安装
├── uninstall.sh          # 卸载
└── zerotier/
    ├── install.sh        # 开机安装模板、注册缓存和接口类型
    ├── zerotier-conf.py  # commit 脚本
    └── zerotier-op.py    # show zerotier info
```

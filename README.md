在Zyx0rx大佬基础上维护，问题反馈：  
  
[![Telegram](https://img.shields.io/badge/Telegram-@vless__vaio-26A5E4?logo=telegram&logoColor=white)](https://t.me/vless_vaio)  

v3.7.26 修复证书申请误用 ZeroSSL 导致 EAB 凭据受限的问题。HTTP 和 DNS 验证均指定 Let’s Encrypt。HTTP 验证失败后，可直接在菜单中切换到 DNS 验证。

**已有安装升级到 v3.7.26**。运行 `vless`，选择「检查脚本更新 → 1 检查并更新脚本」，看到 `v3.7.26` 后确认。使用预览分支的服务器可运行 `VLESS_SCRIPT_SOURCE_REF=v3.7.26 vless`。

如果旧版在确认更新后提示 `mktemp: Invalid argument`，请退出菜单，以 root 粘贴下面的命令，再从同一菜单确认更新。这条命令只在本次运行中修正旧版的备份文件名，原更新器仍会校验下载并备份当前脚本。更新完成后直接运行 `vless`。

```bash
VLESS_SCRIPT_SOURCE_REF=v3.7.26 bash -c '
mktemp() {
    if [[ $# == 1 && $1 == */script-backups/vless-server-*-XXXXXX.sh ]]; then
        set -- "${1%.sh}"
    fi
    command mktemp "$@"
}
source "$0"
' /usr/local/bin/vless-server.sh
```

v3.7.24 修复 Xray SS2022 默认用户修改路由后提示成功、重新进入却仍显示「全局规则」的问题。遇到过这个问题的用户，更新后请在「用户管理 → 修改用户路由」中重新选择一次出口或主备组。原有单密钥客户端可继续使用。

v3.7.21 新增链式代理主备故障转移、Mieru、HY2 Salamander 和公网 IP 变化检测。sing-box 全局分流规则引用空负载均衡组时，仅拒绝命中该规则的流量。详见[主备故障转移](docs/chain-failover.md)和[负载均衡组行为](docs/singbox-balancer-strategies.md)。

### 重建后更换落地节点

保留列表里的旧节点，打开「分流管理 → 2 链式代理 → 13 更换落地节点（保留规则）」，选择旧节点，再粘贴重建后的分享链接。新链接可以有不同的名称、协议、地址、端口和凭据。核对原连接、新连接、受影响的绑定和新节点实测出口 IP，输入 `y` 应用。探测未取得 IP 时，直接回车可取消。

现有全局规则、端口和用户绑定继续使用旧的本地名称，均衡组成员顺序、主备优先级和 WARP 双层链式设置一并保留。「添加节点」输入已有名称也进入同一更换流程。已经手动删除的规则需要从删除前的备份恢复或重新添加。

### 出口 IP 质量评分

打开「分流管理」即可看到每条规则对应的出口和实测公网 IP，例如 `claude.ai → JP-主节点 → 出口 IPv4 198.51.100.20`（示例地址）。双栈出口在同一行列出 IPv4 和 IPv6，均与同地址族的服务器直连 IP 对照。主备组分别显示 Xray 和 sing-box 当前选中的节点或回落直连；动态均衡组列出各候选节点的出口 IP。按 `7` 刷新探测。结果来自线路回显，具体客户端请求的命中情况可结合「配置分流规则 → d」中的调试命令核实。

运行 `vless`，选择「分流管理 → 10 出口 IP 质量评分」，可比较服务器直连、WARP 和各链式节点。主备组可按成员名称对照。检测通过指定出口请求 IPPure，按实测地址补查 IP99。缺少某个地址族时，会通过同一线路访问 ipify 或 icanhazip 补测。每行只显示属于该 IP 的评分，0–100 分越高表示该来源评估的风险越高。网站限流、缺少字段或线路故障会显示为未取得评分或出口 IP。评分仅供查看。

Ping0 按 IP 计费。要临时启用它，可在 Bash 中执行 `read -rsp 'Ping0 key: ' VLESS_PING0_KEY; echo; VLESS_PING0_KEY="$VLESS_PING0_KEY" vless; unset VLESS_PING0_KEY`。同一轮内多个节点共用一个出口 IP 时，IP99 和 Ping0 各只查询一次。IPLark 可在官网手动输入表中的 IP 复核。

首次安装请在 Alpine、Debian、Ubuntu 或 CentOS 上以 root 运行以下命令。

```sh
sh -c '
set -e
url=https://raw.githubusercontent.com/ErWenF/surge/main/vless-server.sh
if command -v curl >/dev/null 2>&1; then
    curl -fsSL -o vless-server.sh "$url"
elif command -v wget >/dev/null 2>&1; then
    wget -O vless-server.sh "$url"
else
    if command -v apk >/dev/null 2>&1; then
        apk add --no-cache curl ca-certificates
    elif command -v apt-get >/dev/null 2>&1; then
        apt-get update
        DEBIAN_FRONTEND=noninteractive apt-get install -y curl ca-certificates
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y curl ca-certificates
    elif command -v yum >/dev/null 2>&1; then
        yum install -y curl ca-certificates
    else
        echo "错误: 未找到下载工具或受支持的包管理器" >&2
        exit 1
    fi
    curl -fsSL -o vless-server.sh "$url"
fi
exec sh vless-server.sh
'
```
快捷命令
```bash
vless
```

[v3.7.4 核心流程修复与实测范围](docs/core-safety-review.md)。已有安装可直接更新脚本，无需卸载重装。

[v3.7.5 稳定性修复与服务器验证记录](docs/stability-fixes-2026-09-30.md)：补齐 Snell、全局分流、流量清零、订阅及 nftables 的失败处理和回滚。

[v3.7.6 后续修复与验证](docs/followup-fixes-2026-09-30.md)：修复订阅发布、Snell 编辑、配置权限、cron、告警、Realm 和 Po0 模块，并说明流量切换与客户端实测边界。

v3.7.7 支持从开通日期开始，每位用户独立每 30 天重置流量。运行 `vless` → `4 用户管理` → `c 设置用户流量周期`，选择用户并启用；添加新用户时也可选择开启。旧用户默认沿用原设置，启用时不会立即清零当前流量。详细规则和验证见 [用户独立流量周期](docs/user-traffic-cycles.md)。

v3.7.8 修复手动检查更新读取旧缓存的问题：每次直接下载并校验远程脚本，网络或校验失败会明确报错，保留当前脚本。旧版若误报“已是最新版本”，可按上方安装命令重新下载执行，无需卸载节点。见 [更新缓存修复与验证](docs/script-update-cache.md)。

v3.7.9 补齐菜单启动前的 `jq` 等必需依赖，兼容 BusyBox `flock` 的超时等待；依赖安装失败会明确报错并退出。

v3.7.17 的用户 Telegram Bot 默认按脚本的单向净流量显示，管理员仍可按用户选择双向估算（×2）。`/traffic` 查询用量，`/status` 查询账号状态及到期时间，回复省去统计口径及换算说明。已有安装可在「脚本版本管理」选择 `1 检查并更新脚本`；节点、用量和绑定保留。运行 `vless` → `4 用户管理` → `t TG 通知配置` → `8 用户查询机器人`，选择 `7` 设置本服务器所有用户共用的查询 Bot Token，再选择 `1` 启用。详见 [本次调整与验证](docs/tg-bot-query-2026-10-14.md)；首次配置见 [TG Bot 使用说明](docs/tg-bot-improvements-2026-10-14.md)。

v3.7.18 修复 Xray 用户设置到期日期后，日期混入分流出口名称的问题。SS2022 同时配置配额、30 天流量重置和到期日期时，用户路由仍按所选节点生成。升级后需重新保存受影响用户的路由以重建运行配置，无需删除用户或清零流量。见 [问题原因、验证及恢复步骤](docs/user-routing-expiry-fix-2026-10-20.md)。

v3.7.19 修复全脚本复查确认的七类问题：配额十进制解析、到期任务结果与日期校验、手动清零后的超额停用、机器人孤儿锁、卸载误停其他 Nginx 网站，以及双目标脚本更新失败回滚。已有账号、路由和 30 天周期不自动改写；清零流量保留账号启停状态。见 [修复与验证记录](docs/audit-fixes-v3.7.19-2026-10-20.md)。

SS2022 持续校时与特殊策略路由下的 UDP 回程处理见 [说明](docs/ss2022-time-and-udp.md)。

nft脚本使用方法：
```bash
curl -L https://raw.githubusercontent.com/ErWenF/surge/main/nft.sh -o nft.sh
chmod +x nft.sh  
./nft.sh  
```

快捷命令：    
```bash  
nftm
```

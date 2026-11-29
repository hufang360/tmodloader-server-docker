# tModLoader 专用服务器（Docker）

[tModLoader](https://github.com/tModLoader/tModLoader) 专用服务器镜像，`linux/amd64` + `linux/arm64` 双架构。
镜像内是官方 release 包 + 官方 .NET 8 运行时；从创意工坊拉 mod 用
[DepotDownloader](https://github.com/SteamRE/DepotDownloader)，**不含 SteamCMD**，
所以 arm 机器（Mac M 系列、arm 服务器）能原生跑。

源码与使用说明：<https://github.com/hufang360/tmodloader-server-docker>

## 特性

- 双架构：`linux/amd64`、`linux/arm64`，同一个镜像
- 不打 SteamCMD：启动即可用，不像官方 DedicatedServerUtils 那样装 i386 依赖再联网下 tModLoader
- 创意工坊 mod：给 id 就自动下载、更新、同步 `enabled.json`
- 配置全部走环境变量，首次启动生成 `serverconfig.txt`；日志和存档都在挂载目录里
- `docker stop` 会先存盘再退出

## 快速开始

```bash
docker run -d --name tml -i -p 7777:7777 \
  -e PORT=7777 -e LANGUAGE=zh-Hans \
  -e WORLD=Worlds/world.wld -e AUTOCREATE=1 -e WORLDNAME=world -e DIFFICULTY=1 \
  -e MAXPLAYERS=8 -e SECURE=1 \
  -v "$PWD/data:/data" \
  hufang360/tmodloader-server:latest
```

或者用 compose：

```yaml
services:
  tml:
    image: hufang360/tmodloader-server:latest
    container_name: tml
    restart: unless-stopped
    stdin_open: true        # 服务器从 stdin 读控制台指令，必须开
    tty: false
    ports:
      - "7777:7777"
    environment:
      PORT: 7777
      LANGUAGE: zh-Hans
      WORLD: Worlds/world.wld
      AUTOCREATE: 1
      WORLDNAME: world
      DIFFICULTY: 1
      MAXPLAYERS: 8
      PASSWORD: ""
      WORKSHOP_IDS: 2982372319,3449158983
    volumes:
      - ./data:/data
    stop_grace_period: 60s
```

镜像不带世界。要么把 `.wld` 放进 `data/Worlds/` 并用 `WORLD` 指过去，要么让首次启动自动建图
（`AUTOCREATE=1`，2/3 是中图/大图）。

## 数据目录

`/data` 就是 tModLoader 的存档目录，和客户端那份结构一样：

```
data/
├── Mods/                    # 本地 .tmod + enabled.json + install.txt(创意工坊 id 清单)
├── Worlds/                  # .wld、Backups/
├── ModConfigs/
├── config.json
├── serverconfig.txt         # 首次启动生成，之后归你改
├── steamapps/workshop/      # 创意工坊 mod（content/1281930/<工坊id>/）
├── .depotdownloader/        # 下载缓存，删了会重新下全量
└── tModLoader-Logs/         # 服务器日志
```

挂一个已有的 tModLoader 存档目录进来也能直接跑。

## 环境变量

变量名对应 `serverconfig.txt` 里的键名（`PORT` → `port=`，`WORLD` → `world=`）。

| 变量 | 默认 | 说明 |
|---|---|---|
| `PORT` | `7777` | 监听端口 |
| `MAXPLAYERS` | `8` | 最大玩家数 |
| `PASSWORD` | 空 | 空 = 无密码；走命令行 `-pass`，不写进配置文件 |
| `LANGUAGE` | `en-US` | 例如 `zh-Hans` |
| `MOTD` | 空 | 进服提示 |
| `SECURE` | 空 | 非空非 0 = 加 `-secure`（防刷包） |
| `WORLD` | `Worlds/world.wld` | 相对 `/data` 或容器内绝对路径 |
| `WORLDNAME` | 空 | 建图时的世界名 |
| `AUTOCREATE` | 空 | 世界不存在时新建：1 小 / 2 中 / 3 大 |
| `SEED` | 空 | 建图种子 |
| `DIFFICULTY` | 空 | 0 普通 / 1 专家 / 2 大师 / 3 旅途 |
| `NPCSTREAM` | `60` | NPC 同步距离 |
| `UPNP` | `0` | 自动端口映射 |
| `WORKSHOP_IDS` | 空 | 创意工坊 id，逗号分隔，也接受完整链接 |
| `WORKSHOP_DOWNLOAD` | `1` | 设 `0` 只加载已有工坊 mod，不联网 |
| `WORKSHOP_FOLDER` | `/data/steamapps/workshop` | 设 `none` 等于 `-steamworkshopfolder none` |
| `CONFIG_RESET` | `0` | 设 `1` 按环境变量重写 `serverconfig.txt` |
| `MODPATH` / `MODPACK` | 空 | 对应 `-modpath` / `-modpack` |
| `EXTRA_ARGS` | 空 | 额外启动参数，按空格拆分 |

注意：**环境变量只在生成 `serverconfig.txt` 时生效**。tML 里配置文件的值优先于命令行同名参数，
之后请直接改 `data/serverconfig.txt`；想按环境变量重建就 `CONFIG_RESET=1` 再启动一次。

## 创意工坊 mod

两种写法等价，也可以同时用：

```yaml
environment:
  WORKSHOP_IDS: 2982372319,3449158983
```

```
# data/Mods/install.txt   （一行一个 id，# 是注释，文件名沿用官方 manage 脚本的约定）
2982372319
https://steamcommunity.com/sharedfiles/filedetails/?id=3449158983
```

启动时逐个用 DepotDownloader 匿名下载（不需要买 Terraria），落到
`data/steamapps/workshop/content/1281930/<工坊id>/`，并把 mod 名补进 `data/Mods/enabled.json`
（已有条目不动）。已下过的只做增量校验，不会重复拉。

- 下载的是该物品的**全部历史版本**（和 Steam 客户端一致，tML 自己挑能用的那个），
  所以 SpiritMod 这类大 mod 一个就占几百 MB。
- mod 依赖不会自动拉，缺依赖时 tML 会禁用那个 mod —— 把依赖的 id 也加进列表。
- 停用某个工坊 mod：把 id 从 `WORKSHOP_IDS` / `install.txt` 删掉（只删 `enabled.json` 会被补回来）。
- 自己编的 mod 丢 `data/Mods/*.tmod`，并确保在 `enabled.json` 里。

## 控制台指令

服务器从 stdin 读指令，所以容器要 `-i`（compose 里 `stdin_open: true`）、`tty: false`：

```bash
send() { docker exec tml sh -c "printf '%s\n' \"\$1\" > /proc/1/fd/0"; }
send "保存"     # 中文服务器
send save      # en-US
docker logs --tail 20 tml
```

内置指令跟 `LANGUAGE` 走：`zh-Hans` 时是 `帮助`/`保存`/`退出`，mod 加的指令始终是英文。

## 版本与 tag

- `latest`：最近一次发布的版本
- `v2026.09.3.1` 这样的 tML 版本号

**镜像的 tML 版本必须和你客户端 / 打包 mod 用的版本一致**，否则 tML 拒绝加载 mod。
升级就是换 tag（或等新版镜像）。

## 常见问题

- **能不能用 arm 机器跑？** 可以，镜像本身就是 `linux/arm64`，不需要模拟。
- **需要买 Terraria 吗？** 不需要，镜像从 tModLoader 的 GitHub release 取程序，工坊内容是匿名可下的。
- **世界没了 / 想换图？** 改 `data/serverconfig.txt` 的 `world=`，或换 `WORLD` 后 `CONFIG_RESET=1`。
- **日志在哪？** `data/tModLoader-Logs/server.log`。

## 许可

本仓库只做打包。tModLoader 归其作者所有；DepotDownloader 许可见镜像内
`/licenses/DepotDownloader-LICENSE`。

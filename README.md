# tModLoader 专用服务器（Docker）

[tModLoader](https://github.com/tModLoader/tModLoader) 专用服务器镜像，`linux/amd64` + `linux/arm64` 双架构。
镜像里是官方 release 包 + 官方 .NET 8 运行时；启动走官方的 `start-tModLoaderServer.sh`
（原样不改），从创意工坊拉 mod 用
[DepotDownloader](https://github.com/SteamRE/DepotDownloader)，**不含 SteamCMD**。

- 镜像：`hufang360/tmodloader-server`（Docker Hub）、`ghcr.io/hufang360/tmodloader-server`（GHCR）
- tag：`latest` 和 tML 版本号（例如 `v2026.09.3.1`）
- 版本必须和客户端 / 打包 mod 用的 tML 一致，否则 mod 会被拒绝加载

相比官方 `DedicatedServerUtils` 那套：它装 SteamCMD（i386 依赖，arm 机器上根本起不来），
启动时再从 Steam 下 tModLoader。这里直接打官方 GitHub release，启动即可用。

源码与使用说明：<https://github.com/hufang360/tmodloader-server-docker>

## 快速开始

```bash
cp docker-compose.example.yml docker-compose.yml
cp .env.example .env          # 改 PORT / PASSWORD / WORLD / WORKSHOP_IDS ...
docker compose up -d
docker compose logs -f
```

不用 compose（`-it` 两个都要：`-i` 给控制台指令，`-t` 给 Ctrl-P Ctrl-Q 脱附）：

```bash
docker run -d --name tml -it -p 7777:7777 -v "$PWD/data:/data" \
  -e PORT=7777 -e WORLD=Worlds/world.wld -e AUTOCREATE=1 -e WORLDNAME=world \
  hufang360/tmodloader-server:latest
```

镜像不带世界。要么把 `.wld` 放进 `data/Worlds/` 并用 `WORLD` 指过去，要么让首次启动自动建图
（`AUTOCREATE=1`，2/3 是中/大图）。

## 数据目录

`/data` 就是 tModLoader 的存档目录，和客户端那份结构一样：

```
data/
├── Mods/                    # 本地 .tmod + enabled.json + install.txt(创意工坊 id 清单)
├── Worlds/                  # .wld、Backups/
├── ModConfigs/              # mod 自己的配置
├── config.json              # tML 客户端配置
├── serverconfig.txt         # 首次启动由本镜像生成，之后归你改
├── steamapps/workshop/      # 从创意工坊下下来的 mod（content/1281930/<工坊id>/）
├── .depotdownloader/        # DepotDownloader 缓存，删了会重新下全量
└── tModLoader-Logs/         # 服务器日志（server.log 等）
```

挂一个已有的 tModLoader 存档目录进来也能直接跑。

## 环境变量

变量名对应 `serverconfig.txt` 里的键名（`PORT` → `port=`，`WORLD` → `world=`）。

| 变量 | 默认 | 说明 |
|---|---|---|
| `PORT` | `7777` | 监听端口 |
| `MAXPLAYERS` | `8` | 最大玩家数 |
| `PASSWORD` | 空 | 空 = 无密码。走命令行 `-pass`，不落进配置文件 |
| `LANGUAGE` | `en-US` | 例如 `zh-Hans` |
| `MOTD` | 空 | 进服提示 |
| `SECURE` | 空 | 非空非 0 = 加 `-secure`（服务器侧防刷包） |
| `WORLD` | `Worlds/world.wld` | 相对 `/data` 或容器内绝对路径 |
| `WORLDNAME` | 空 | 建图时的世界名 |
| `AUTOCREATE` | 空 | 世界不存在时新建：1 小 / 2 中 / 3 大 |
| `SEED` | 空 | 建图种子 |
| `DIFFICULTY` | 空 | 0 普通 / 1 专家 / 2 大师 / 3 旅途 |
| `NPCSTREAM` | `60` | NPC 同步距离 |
| `UPNP` | `0` | 自动端口映射 |
| `WORKSHOP_IDS` | 空 | 创意工坊 id，逗号分隔，也接受完整链接 |
| `WORKSHOP_DOWNLOAD` | `1` | 设 `0` 只加载已有工坊 mod，不联网下载 |
| `SKIP_MOD_UPDATE` | `0` | 设 `1` 整个 mod 更新阶段都跳过：不下载工坊，也不改 `enabled.json` |
| `WORKSHOP_FOLDER` | `/data/steamapps/workshop` | 设 `none` 等于 `-steamworkshopfolder none` |
| `CONFIG_RESET` | `0` | 设 `1` 按环境变量重写 `serverconfig.txt` |
| `MODPATH` / `MODPACK` | 空 | 对应 `-modpath` / `-modpack` |
| `EXTRA_ARGS` | 空 | 额外启动参数，按空格拆分，不经过 shell |

**环境变量只在生成 `serverconfig.txt` 时生效。** 之后改配置文件才是正道：
tML 里配置文件的值**优先于**命令行同名参数（实测 config 写 `port=7777`、命令行给 `-port 9999`，实际监听 7777）。
想按环境变量重建就 `CONFIG_RESET=1` 再启动一次。

## 创意工坊 mod

两种写法，等价，也可以同时用：

```yaml
environment:
  WORKSHOP_IDS: 2982372319,3449158983     # 逗号分隔，带链接也行
```

```
# data/Mods/install.txt
# 一行一个 id，# 是注释；这个文件名和官方 manage 脚本的约定一致
2982372319
https://steamcommunity.com/sharedfiles/filedetails/?id=3449158983
```

启动时逐个用 DepotDownloader 下载（匿名，不需要买 Terraria），落盘到
`data/steamapps/workshop/content/1281930/<工坊id>/`，并把 mod 名补进 `data/Mods/enabled.json`
（已有条目和顺序不动）。已下载过的只做增量校验，不会重复拉。

几点注意：

- 下载的是该物品的**全部历史版本**（和 Steam 客户端一致，tML 自己挑能用的那个）。所以
  SpiritMod 这类大 mod 一个就占几百 MB。
- mod 之间的依赖不会自动拉，缺依赖时 tML 会禁用那个 mod —— 把依赖的 id 也加进列表即可。
- 想停用某个工坊 mod：把 id 从 `WORKSHOP_IDS` / `install.txt` 里删掉（只删 `enabled.json`
  里的名字，下次启动会被补回来）。
- 自己编的 mod 直接丢 `data/Mods/*.tmod`，并且要出现在 `enabled.json` 里。

## 控制台指令

服务器从 stdin 读指令，所以容器要 `stdin_open: true`（`docker run -i`）、`tty: false`。
宿主机发指令：

```bash
send() { docker exec tml sh -c "printf '%s\n' \"\$1\" > /proc/1/fd/0"; }
send "保存"      # 中文服务器
send save       # en-US
docker compose logs --tail 20
```

内置指令是**跟语言走**的：`LANGUAGE=zh-Hans` 时是 `帮助`/`保存`/`退出`，mod 加的指令始终是英文。

## 停止与备份

`docker stop` 会发 SIGTERM，tML 收到后存盘再退出。入口脚本会向整个进程组转发信号，
并等存盘真正完成才退出（PID 1 提前死的话容器会被直接干掉）。
compose 里给了 `stop_grace_period: 60s`。世界文件在 `data/Worlds/`，`Backups/` 里是 tML 自己的备份。

### 控制台

`docker attach tml` 后直接打指令（`帮助` / `保存` / `退出` …，跟 `LANGUAGE` 走）。
compose 里 `tty: true` 就是为了下面两个键能生效：

| 按键 | 效果 |
|---|---|
| `Ctrl-P` `Ctrl-Q` | 脱离 attach，服务器继续跑 |
| `Ctrl-C` | 存盘并停服（相当于 `docker stop`） |

⚠️ compose 默认带 `restart: unless-stopped`，所以 Ctrl-C 之后容器会被自动拉起来，
体感像“没停”—— 日志里会看到 `正在进行退出前保存……` 然后重启（`docker inspect` 的
`RestartCount` 加一）。真想停就 `docker compose down` 或 `docker stop tml`。

不想 attach 也可以直接往它的 stdin 写，适合写脚本：
`docker exec tml sh -c 'echo 保存 > /proc/1/fd/0'`。

注意 `tty: true` 的代价：tML 会往输出里加 ANSI 颜色和终端标题转义序列，
`docker logs` 里会看到 `^[[39;49m`、`^[]0;Terraria Server: world` 这类字符。

## 构建与发布

```bash
scripts/cli.sh build     # 本机架构，打 :<版本> 和 :latest
scripts/cli.sh buildall  # 双架构构建（只进 buildx 缓存，不 push）
scripts/cli.sh run       # 用 ./data 起一个临时服务器
scripts/cli.sh push      # 双架构构建并推 Docker Hub（需 docker login）
scripts/dockerhub-sync.sh  # 把 README.md 同步成 Docker Hub 仓库说明
```

镜像构成（约 355MB uncompressed）：

| 层 | 体积 | 说明 |
|---|---|---|
| `runtime-deps:8.0-bookworm-slim` | 144MB | Debian 用户空间 + ICU + libssl，**不含 .NET** |
| `/opt/tModLoader/dotnet` | 76MB | 官方 tarball，按 `ARG DOTNET_VERSION` 拉取 |
| tML 本体 | 118MB | 官方 release，删了 Content/ 和别的平台原生库 |
| DepotDownloader | 7.5MB | 源码编成 net8.0 framework-dependent |

DepotDownloader 之所以要从源码编：官方 3.4.0 起只发 net9.0 的 framework 包，
跑不了这里的 .NET 8；而自包含包会再塞一份运行时（86MB）。构建时会拉一次
`dotnet/sdk:8.0` 并编译，那部分不进最终镜像。

⚠️ 改 `ARG DOTNET_VERSION` 时必须和 `tModLoader.runtimeconfig.json` 的 version 一致
（Dockerfile 会自动把后者改成同一个值）。官方脚本用 `DOTNET_ROLL_FORWARD=Disable`
启本地 dotnet，补丁号差一点就启动失败。

⚠️ 跨架构构建时不要在那两个 `--platform=$BUILDPLATFORM` 的阶段里执行目标架构的二进制，
会报 `Exec format error` / `Dynamic loader not found`（本地单架构构建发现不了）。

CI 在 `.github/workflows/`：

- `docker.yml`：推 `v*` tag 或手动触发 → 双架构构建，推 Docker Hub **和** GHCR。
  手动触发可以指定 tML 版本、是否覆盖 `latest`。
  需要的 Secrets：`DOCKERHUB_USERNAME`、`DOCKERHUB_TOKEN`；GHCR 用内置 `GITHUB_TOKEN`。
- `tml-version.yml`：每周一自动查 tML 稳定版，比 Dockerfile 里的新就改 `ARG TMLVERSION`、
  提交 + 打 tag 并触发构建；**失败会自动开 issue**（已有同名 open issue 就追加评论），
  不会静默断掉。注意 GitHub 会在仓库 60 天无活动后自动停用定时任务 ——
  想万无一失就在本机加一条 cron / launchd：`gh workflow run tml-version.yml`。
- `dockerhub-docs.yml`：改 `README.md` 后自动同步到 Docker Hub 仓库说明（两边同一份文档）。

### 手动更新到指定版本

知道版本号后不用等每周检查，直接立刻构建：

```bash
# 指定版本构建并推送（v 前缀可省）
gh workflow run tml-version.yml -f tml_version=v2026.10.1.2 -f push_latest=true

# 或者网页：Actions → Track new tModLoader release → Run workflow → 填 tml_version

# 版本没变但想重发一次镜像
gh workflow run tml-version.yml -f force=true

gh run watch   # 盯进度
```

它会像自动流程一样：改 `ARG TMLVERSION` → 提交 → 打 tag → 构建推送（Docker Hub + GHCR）。
`push_latest` 决定要不要同时覆盖 `latest`。

`ARG TMLVERSION` 是版本唯一来源，手动升级：

```bash
sed -i 's/^ARG TMLVERSION=.*/ARG TMLVERSION=v2026.10.1.2/' Dockerfile
git commit -am "chore: tModLoader v2026.10.1.2" && git tag v2026.10.1.2 && git push --tags
```

## 备注

- 底座是 `runtime-deps:8.0-bookworm-slim`（Debian 用户空间 + ICU），.NET 运行时是预装到
  `/opt/tModLoader/dotnet` 的官方 tarball，版本必须和 `tModLoader.runtimeconfig.json` 一致
  （`Dockerfile` 里 `ARG DOTNET_VERSION` 一处改，两边自动跟随）。
  官方脚本只有在本地找不到 dotnet 时才会联网下载，所以预装好就不会下载。
- `start-tModLoaderServer.sh` 等官方脚本一律不改。它末尾不是 `exec`，dotnet 会是孙子进程，
  所以入口脚本自己当 supervisor 转发信号 + 等存盘；arm64 上还补了 `Libraries/Native/Linux`
  软链（它把原生库路径写死成这个名字，而 Linux arm64 的真目录叫 `Linux-arm64`）。
- 镜像里 `/opt/tModLoader` 是安装目录，**工作目录必须是它**：`tModLoader.runtimeconfig.dev.json`
  的 `additionalProbingPaths`（`Libraries`）按 CWD 解析，换个目录启动会报 `FileNotFound: ReLogic`。
- 本仓库只做打包，tModLoader 的版权和许可归其作者；DepotDownloader 的许可见
  `/licenses/DepotDownloader-LICENSE`。

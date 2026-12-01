# tModLoader 专用服务器（Docker）

[tModLoader](https://github.com/tModLoader/tModLoader) 专用服务器镜像。
镜像里是官方 release 包 + 官方 .NET 8 运行时；启动走官方的 `start-tModLoaderServer.sh`
（原样不改），从创意工坊拉 mod 用
[DepotDownloader](https://github.com/SteamRE/DepotDownloader)，**不含 SteamCMD**
，`linux/amd64` + `linux/arm64` 双架构。

- 镜像：`hufang360/tmodloader-server`（Docker Hub）、`ghcr.io/hufang360/tmodloader-server`（GHCR）
- tag：`latest` 和 tML 版本号（例如 `v2026.10.3.1`）
- 版本必须和客户端 / 打包 mod 用的 tML 一致，否则 mod 会被拒绝加载

相比官方 `DedicatedServerUtils` 那套：它装 SteamCMD（i386 依赖，arm 机器上根本起不来），
启动时再从 Steam 下 tModLoader。这里直接打官方 GitHub release，启动即可用。

源码与构建细节：<https://github.com/hufang360/tmodloader-server-docker>

## 快速开始

把下面这段存成 `docker-compose.yml`（和容器同目录），按需改值，然后 `docker compose up -d`。
配置全在这个文件里，不需要 `.env`。

```yaml
services:
  tml:
    image: hufang360/tmodloader-server:latest
    container_name: tml
    restart: "on-failure:5"
    # 控制台：stdin 开着才能发指令；tty 开着才能用 Ctrl-P Ctrl-Q 脱附（不带停服）
    stdin_open: true
    tty: true
    ports:
      - "8888:8888"          # 改端口的话这里的两个数字和上面的 PORT 一起改
    environment:
      MAXPLAYERS: 8
      PASSWORD: ""
      LANGUAGE: zh-Hans
      # 联机端口；要和下面的 ports 一致
      PORT: 8888
      # 相对 /data 或容器内绝对路径；不存在时配合 AUTOCREATE 自动建图
      WORLD: Worlds/world.wld
      WORLDNAME: world
      AUTOCREATE: 1          # 世界不存在时新建：1 小 / 2 中 / 3 大
      DIFFICULTY: 1          # 0 普通 / 1 专家 / 2 大师 / 3 旅途
      WORKSHOP_IDS: ""       # 创意工坊 id，逗号分隔
      SKIP_MOD_UPDATE: 0     # 1 = 不下载工坊 mod、也不改 enabled.json
      EXTRA_ARGS: ""         # 额外启动参数，例如 "-npcstream 30 -modpack xyz"
      TZ: Asia/Shanghai
    volumes:
      - ./data:/data
    # tML 收到 SIGTERM 会先存世界再退出，给足时间
    stop_grace_period: 60s
```

```bash
docker compose up -d
docker compose logs -f
```

不用 compose 的话（`-i` 给控制台指令，`-t` 给 Ctrl-P Ctrl-Q 脱附，两个都要）：

```bash
docker run -d \
  --name tml \
  -it \
  -p 7777:7777 \
  -v "$PWD/data:/data" \
  --stop-timeout 60 \
  -e LANGUAGE=zh-Hans \
  -e WORLD=Worlds/world.wld \
  -e AUTOCREATE=1 \
  -e WORLDNAME=world \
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

**基本**

- `PORT`（`7777`）监听端口
- `MAXPLAYERS`（`8`）最大玩家数
- `PASSWORD`（空）空 = 无密码。走命令行 `-pass`，不落进配置文件
- `LANGUAGE`（`en-US`）例如 `zh-Hans`
- `MOTD`（空）进服提示
- `SECURE`（空）非空非 0 = 加 `-secure`（服务器侧防刷包）

**世界**

- `WORLD`（`Worlds/world.wld`）相对 `/data` 或容器内绝对路径
- `WORLDNAME`（空）建图时的世界名
- `AUTOCREATE`（空）世界不存在时新建：1 小 / 2 中 / 3 大
- `SEED`（空）建图种子
- `DIFFICULTY`（空）0 普通 / 1 专家 / 2 大师 / 3 旅途
- `NPCSTREAM`（`60`）NPC 同步距离
- `UPNP`（`0`）自动端口映射

**创意工坊 mod**

- `WORKSHOP_IDS`（空）创意工坊 id，逗号分隔，也接受完整链接
- `WORKSHOP_DOWNLOAD`（`1`）设 `0` 只加载已有工坊 mod，不联网下载
- `SKIP_MOD_UPDATE`（`0`）设 `1` 整个 mod 更新阶段都跳过：不下载工坊，也不改 `enabled.json`。
  也可以改用数据卷里的哨兵文件 `/data/.skip_mod_update`，不用重建容器（见下文）
- `WORKSHOP_FOLDER`（`/data/steamapps/workshop`）设 `none` 等于 `-steamworkshopfolder none`

**其它**

- `CONFIG_RESET`（`0`）设 `1` 按环境变量重写 `serverconfig.txt`
- `MODPATH` / `MODPACK`（空）对应 `-modpath` / `-modpack`
- `EXTRA_ARGS`（空）额外启动参数，按空格拆分，不经过 shell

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
- 想完全接管 mod（自己丢 `.tmod`、自己写 `enabled.json`）：用 `SKIP_MOD_UPDATE=1`，
  或者往数据卷里丢个哨兵文件——**不用重建容器**，下次启动就生效：

  ```bash
  docker exec tml touch /data/.skip_mod_update   # 跳过 mod 更新阶段
  docker exec tml rm /data/.skip_mod_update      # 恢复
  ```

  只想去掉联网、但仍让新丢进去的 `.tmod` 自动进 `enabled.json` 的话，用 `WORKSHOP_DOWNLOAD=0`。
- 自己编的 mod 直接丢 `data/Mods/*.tmod`，并且要出现在 `enabled.json` 里。

## 控制台

服务器从 stdin 读指令（`stdin_open: true` / `docker run -i`）。怎么喂进去取决于 `tty`，两种方式互斥。

**`tty: true`（示例里的默认）** —— `docker attach tml` 后直接打指令，附带的键位才生效：

| 按键 | 效果 |
|---|---|
| `Ctrl-P` `Ctrl-Q` | 脱离 attach，服务器继续跑 |
| `Ctrl-C` | 存盘并停服（相当于 `docker stop`） |

**`tty: false`** —— 适合从脚本喂指令，不用 attach、也不用重建容器：

```bash
send() { docker exec tml sh -c "printf '%s\n' \"$1\" > /proc/1/fd/0"; }
send "保存"      # 中文服务器
send save       # en-US
docker compose logs --tail 20
```

同样的写法在 `tty: true` 下**不生效**：那时 fd0 是 pts，往 `/proc/1/fd/0` 写只会回显到
`docker logs`，tML 读不到。

内置指令是**跟语言走**的：`LANGUAGE=zh-Hans` 时是 `帮助`/`保存`/`退出`，mod 加的指令始终是英文。

注意 `tty: true` 的代价：tty 会把换行改成 CRLF，`docker logs` 里每行末尾多一个 `^M`。
（镜像里 `TERM=dumb`，所以没有 ANSI 颜色和终端标题转义；想要颜色自己覆盖 `TERM`。）

## 停止与备份

`docker stop` 会发 SIGTERM，tML 收到后存盘再退出。入口脚本会向整个进程组转发信号，
并等存盘真正完成才退出（PID 1 提前死的话容器会被直接干掉）。
compose 里给了 `stop_grace_period: 60s`，`docker run` 记得加 `--stop-timeout 60`——
默认 10 秒不够，大世界存盘会被 SIGKILL。

世界文件在 `data/Worlds/`，`Backups/` 里是 tML 自己的备份。

示例里的 `restart: "on-failure:5"` 意思是只在非 0 退出（真崩溃）时拉起，最多 5 次：
Ctrl-C 和 `docker stop` 的退出码都是 0，不会被拉起来，体感就是真停了。
改成 `restart: unless-stopped`（顺带重启宿主后自动起）就不一样了 —— Ctrl-C 存完盘会被立刻拉起，
体感像"没停"：日志里会看到 `正在进行退出前保存……` 然后重启（`docker inspect` 的
`RestartCount` 加一），真要停得用 `docker compose down` / `docker stop tml`。

## 自己构建

见 [DEVELOPMENT.md](https://github.com/hufang360/tmodloader-server-docker/blob/main/DEVELOPMENT.md)：
构建脚本、镜像构成、CI 流程、版本升级。

## 许可

本仓库只做打包，tModLoader 的版权和许可归其作者；DepotDownloader 的许可见镜像里的
`/licenses/DepotDownloader-LICENSE`。

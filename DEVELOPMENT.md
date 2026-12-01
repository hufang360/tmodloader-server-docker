# 构建、发布与实现细节

面向改镜像的人。日常使用看 [README.md](README.md)。

## 构建与发布

```bash
scripts/cli.sh build     # 本机架构，打 :<版本> 和 :latest
scripts/cli.sh buildall  # 双架构构建（只进 buildx 缓存，不 push）
scripts/cli.sh run       # 用 ./data 起一个临时服务器（带 --stop-timeout 60）
scripts/cli.sh push      # 双架构构建并推 Docker Hub（需 docker login）
scripts/dockerhub-sync.sh  # 把 README.md 同步成 Docker Hub 仓库说明
```

## 镜像构成

约 355MB uncompressed：

| 层 | 体积 | 说明 |
|---|---|---|
| `runtime-deps:8.0-bookworm-slim` | 144MB | Debian 用户空间 + ICU + libssl，**不含 .NET**。浮动 tag，和运行时版本解耦 |
| `/opt/tModLoader/dotnet` | 76MB | 官方 runtime tarball，按目标架构解压（版本由 `ARG DOTNET_VERSION`） |
| tML 本体 | 118MB | 官方 release，删了 Content/ 和别的平台原生库 |
| DepotDownloader | 7.5MB | 源码编成 net8.0 framework-dependent |

## 为什么 DepotDownloader 要自己编

官方从 3.2.0 起只发 net9.0 的 framework 包（`tfm: net9.0`，3.2/3.3/3.4 实测都是），
跑不了这里的 .NET 8；自包含包又自带一份运行时（zip 30MB，解压后 **83MB**）。
自己编只有 7.5MB。构建时会拉一次 `dotnet/sdk:8.0` 并编译，那部分不进最终镜像。

两个补丁：`net9.0` → `net8.0`（csproj）、`System.Threading.Lock` → `object`
（源码里只有一处，且只用在 `lock (steamLock)`，语义等价）。后面跟了四条守卫：

- sed 必须真的生效（不是空转）
- 不能有 net9 残留
- 不能有其它 `Lock` 用法
- `global.json` 的 SDK pin 必须还在（原来裸 `rm -f` 是静默的，上游换了 pin 方式也不会报错）

上游改了就构建红，不会编出个半 net8 的二进制。"能编译"也不等于"能连 Steam"，
所以 CI 还会真去工坊拉一次 manifest。

## 运行时为什么装在 `/opt/tModLoader/dotnet`

这是 tML 自己装完运行时后的形态：`start-tModLoaderServer.sh` → `ScriptCaller.sh` 看到
`$root/dotnet/dotnet` 就用它，并设 `DOTNET_ROLL_FORWARD=Disable`（日志里
`Launched Using Local Dotnet`）。好处是不依赖 PATH、不和系统里的运行时混；
代价是补丁号必须和 `runtimeconfig.json` 的 version 完全一致，所以两边都从
`ARG DOTNET_VERSION` 写，不手填。

`ARG DOTNET_VERSION` 只决定 tarball 版本和 `runtimeconfig.json` 的 version，
**不管底座 tag**（底座跟 `8.0` 线浮动，自己拿 Debian 安全更新）。
换 major 会在构建时报错——tML 是 net8.0 应用。

官方 `LaunchUtils/InstallDotNet.sh` 被换成空操作（原件 `InstallDotNet.sh.bak`）。
正常情况跑不到（版本已精确匹配），换上是为了把失败模式变清楚：它原本会先删掉
`$root/dotnet` 里版本不符的目录、再下 `dotnet-install.sh`，而镜像里没有 curl/wget，
等于先把自己的运行时删没再报错。

## 其它实现约束

- `start-tModLoaderServer.sh` 等官方脚本一律不改（唯一例外是 `InstallDotNet.sh` 换空操作）。
  它末尾不是 `exec`，dotnet 会是孙子进程，所以入口脚本自己当 supervisor 转发信号 + 等存盘；
  arm64 上还补了 `Libraries/Native/Linux` 软链（它把原生库路径写死成这个名字，
  而 Linux arm64 的真目录叫 `Linux-arm64`）。
- 镜像里 `/opt/tModLoader` 是安装目录，**工作目录必须是它**：
  `tModLoader.runtimeconfig.dev.json` 的 `additionalProbingPaths`（`Libraries`）按 CWD 解析，
  换个目录启动会报 `FileNotFound: ReLogic`。
- 跨架构构建时不要在那两个 `--platform=$BUILDPLATFORM` 的阶段里执行目标架构的二进制，
  会报 `Exec format error` / `Dynamic loader not found`（本地单架构构建发现不了）。

## CI

`.github/workflows/`：

- `docker.yml`：推 `v*` tag 或手动触发 → **先在本机架构上建出来真跑一遍**（`verify` 闸门），
  绿了才做双架构构建并推 Docker Hub **和** GHCR。手动触发可以指定 tML 版本、是否覆盖 `latest`。
  `verify` 做两件事：
  1. 起服务器建图 → 等 `Server started` → `docker stop` 断言存盘退出码 0，
     并确认日志里是 `Launched Using Local Dotnet`；
  2. 用 `DepotDownloader -manifest-only` 真连一次 Steam（约 10s、0 字节内容，但匿名登录 /
     depot key / manifest 请求 / protobuf 解析全跑一遍）。

  需要的 Secrets：`DOCKERHUB_USERNAME`、`DOCKERHUB_TOKEN`；GHCR 用内置 `GITHUB_TOKEN`。
- `tml-version.yml`：每周一自动查 tML 稳定版，比 Dockerfile 里的新就改 `ARG TMLVERSION`、
  提交 + 打 tag 并触发构建；**失败会自动开 issue**（已有同名 open issue 就追加评论），
  不会静默断掉。注意 GitHub 会在仓库 60 天无活动后自动停用定时任务 ——
  想万无一失就在本机加一条 cron / launchd：`gh workflow run tml-version.yml`。
- `dd-version.yml`：每周一查 DepotDownloader 新版，比 `ARG DD_VERSION` 新就改、提交、
  调 `docker.yml` 重建（**不打新 tag**：镜像 tag 跟 tML 版本走，DD 升级只刷新 `latest`）。
  因为走同一个 `verify` 闸门，所以那两个 net9→net8 补丁跟上游对不上时会当场红。
- `dockerhub-docs.yml`：改 `README.md` 后自动同步到 Docker Hub 仓库说明（两边同一份文档）。

## 升级版本

`ARG TMLVERSION` 是版本唯一来源，手动升级：

```bash
sed -i 's/^ARG TMLVERSION=.*/ARG TMLVERSION=v2026.10.1.2/' Dockerfile
git commit -am "chore: tModLoader v2026.10.1.2" && git tag v2026.10.1.2 && git push --tags
```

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

另外两个版本号可以单独 bump（都不影响底座）：

```bash
# .NET 补丁版：会同时换 tarball 和 runtimeconfig 里的 version
sed -i 's/^ARG DOTNET_VERSION=.*/ARG DOTNET_VERSION=8.0.40/' Dockerfile

# DepotDownloader：补丁跟上游对不上时构建会红，看报错改 sed 即可
sed -i 's/^ARG DD_VERSION=.*/ARG DD_VERSION=3.5.0/' Dockerfile
```

`.NET` 补丁版的权威清单是
<https://dotnetcli.blob.core.windows.net/dotnet/release-metadata/8.0/releases.json>
里的 `latest-runtime`。

# tModLoader 专用服务器镜像。
#
# 官方 releases 的 tModLoader.zip 自带 Linux / Linux-arm64 原生库，本身就是跨架构包。
# 不用官方 DedicatedServerUtils 那套：它装 steamcmd（i386，arm 上根本起不来）再在容器里装 tML。
#
# 启动走官方的 start-tModLoaderServer.sh。它自己维护 LaunchUtils/ 那套逻辑（版本探测、
# SDL2 软链、dotnet 目录约定），好处是不用我们跟上游对齐。它找 dotnet 的顺序是：
# 先看 $root/dotnet/dotnet，有就用它并设 DOTNET_ROLL_FORWARD=Disable（“Launched Using
# Local Dotnet”）；没有才联网下载；再不行才用 PATH 里的。第一分支就是 tML 自己装完运行时
# 的行为，这里直接复现它：把 8.0 解压到 /opt/tModLoader/dotnet。
#
# 代价是 Disable 关掉了版本宽松匹配，runtimeconfig.json 的 version 必须和装进去的补丁版
# 完全一致——两边都从 ARG DOTNET_VERSION 来，不手填。
#
# 从创意工坊拉 mod 用 DepotDownloader（SteamRE），从源码编成 net8.0 framework-dependent，
# 复用 $root/dotnet 这份运行时（官方自包含包 83MB，相当于再塞一份运行时）。
#
# 版本必须和客户端 / 打包 mod 用的 tML 一致，否则 tML 拒绝加载 mod。
ARG TMLVERSION=v2026.10.3.1
ARG DD_VERSION=3.4.0
# .NET 运行时补丁版：只决定 tarball 版本和 runtimeconfig 里的 version，与底座 tag 无关。
# 不能跨 major（tML 是 net8.0 应用），下面有 build 期断言。
ARG DOTNET_VERSION=8.0.34

###############################################################################
# .NET 运行时：按目标架构取官方 tarball，解压到 start 脚本约定的 $root/dotnet
# （注意不是 dotnet_arm64：那个分支是 macOS 的，Linux 上 uname -m 是 aarch64）。
###############################################################################
FROM --platform=$BUILDPLATFORM debian:bookworm-slim AS dotnet
ARG DOTNET_VERSION
ARG TARGETARCH
RUN case "${DOTNET_VERSION}" in 8.0.*) ;; \
      *) echo "tML 是 net8.0 应用，DOTNET_VERSION 必须是 8.0.x（当前 ${DOTNET_VERSION}）" >&2; exit 1 ;; \
    esac
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) dn_arch=x64 ;; \
      arm64) dn_arch=arm64 ;; \
      *) echo "不支持的目标架构: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --http1.1 -o /tmp/dotnet.tar.gz \
      "https://dotnetcli.azureedge.net/dotnet/Runtime/${DOTNET_VERSION}/dotnet-runtime-${DOTNET_VERSION}-linux-${dn_arch}.tar.gz"; \
    mkdir -p /out; \
    tar -xzf /tmp/dotnet.tar.gz -C /out; \
    rm -f /tmp/dotnet.tar.gz /out/LICENSE.txt /out/ThirdPartyNotices.txt; \
    # 不能在构建机上跑 /out/dotnet 自检：这个阶段是 $BUILDPLATFORM，跨架构构建时
    # 跑的是别的架构的 ELF（实测 OrbStack 报 Dynamic loader not found）。只能查目录。
    test -x /out/dotnet; \
    test -d "/out/shared/Microsoft.NETCore.App/${DOTNET_VERSION}"

###############################################################################
# 拉包阶段：只在构建机架构上跑（--platform=$BUILDPLATFORM），不进最终镜像
###############################################################################
FROM --platform=$BUILDPLATFORM debian:bookworm-slim AS fetch
ARG TMLVERSION
ARG TARGETARCH
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl unzip \
 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL --http1.1 -o /tmp/tml.zip \
      "https://github.com/tModLoader/tModLoader/releases/download/${TMLVERSION}/tModLoader.zip" \
 && mkdir -p /opt/tModLoader \
 && unzip -q /tmp/tml.zip -d /opt/tModLoader \
 && rm -f /tmp/tml.zip \
 && printf '%s\n' "${TMLVERSION}" > /opt/tModLoader/.ver \
 && chmod +x /opt/tModLoader/*.sh /opt/tModLoader/LaunchUtils/*.sh

# 服务器用不到的东西删掉：别的平台的原生库、调试符号、XML 文档、客户端启动脚本。
# 注意 tModLoader.runtimeconfig.dev.json 名字像调试残留，其实是 Libraries/ 的程序集探测路径
# （additionalProbingPaths），删了启动会 FileNotFound: ReLogic。
# Content/ 是客户端美术资源，服务器用不到（删了实测能正常启动、加载 mod）。
# Libraries/Native/Linux* 里的 SDL2/FNA3D/FAudio 不能删：服务器自己也得解析 SDL2（没有就直接报
# Unable to load shared library 'SDL2'）。
# LaunchUtils/ 和 start-tModLoaderServer.sh 要留着：启动走官方脚本。
RUN cd /opt/tModLoader \
 && rm -rf Content Libraries/Native/Windows Libraries/Native/OSX \
           DedicatedServerUtils tModPorter tModPorter.dll.config \
           tModLoader.pdb tModLoader.xml RecentGitHubCommits.txt tMLMod.targets \
           serverconfig.txt start-tModLoader.sh start-tModLoader-FamilyShare.sh \
 && rm -f ./*.bat \
 && case "${TARGETARCH:-amd64}" in \
      arm64) rm -rf Libraries/Native/Linux \
             && ln -s Linux-arm64 Libraries/Native/Linux ;; \
      *)     rm -rf Libraries/Native/Linux-arm64 ;; \
    esac

# 官方 EnvironmentFix.sh 把 LD_LIBRARY_PATH 和 SDL2 软链写死在 Libraries/Native/Linux，
# arm64 上真正的目录叫 Linux-arm64，上面那个软链就是为了让它能找到。
# 它应用的 SDL2 软链目标名（libSDL2-2.0.so.0）和包里实际文件名（libSDL2-2.0.so）不一致，
# 会造出一个断链；把真名先补上，让两边都能解析。
RUN cd /opt/tModLoader/Libraries/Native && \
    for d in Linux Linux-arm64; do \
      [ -d "$d" ] && [ -f "$d/libSDL2-2.0.so" ] && [ ! -e "$d/libSDL2-2.0.so.0" ] \
        && ln -s libSDL2-2.0.so "$d/libSDL2-2.0.so.0"; \
    done; true

# 除了下面把 InstallDotNet.sh 换成空操作，官方脚本一律不改（start-tModLoaderServer.sh 的
# exec 问题和信号转发由入口脚本在外部处理，见 scripts/entrypoint.sh）。这里只做文件系统
# 层面的配合：arm64 上补 Linux 软链、补 SDL2 的 .so.0 软链，都是为了让
# LaunchUtils/EnvironmentFix.sh 的写死路径能对上。

###############################################################################
# DepotDownloader：按 tag 拉源码编成 net8.0 framework-dependent（约 8MB）。
# 官方从 3.4.0 起只发 net9.0 的 framework 包，跑不了这里的 .NET 8；自包含包又自带一份
# 运行时（解压后 83MB）。所以要打两个补丁：
#   1. csproj 的 TargetFramework net9.0 → net8.0（另外删掉 global.json 里的 SDK 9 约束）
#   2. Steam3Session 里 System.Threading.Lock（net9 新增类型）→ object
# 补丁是 sed 精确匹配的，且后面有守卫：上游改了写法、或者新增一处 net9/Lock 用法，
# 都在构建期就红，不会静默编出个半 net8 的二进制。
# 代价：每次 bump DD_VERSION 都要重跑一遍 CI（含一次真实工坊 manifest 下载）。
###############################################################################
FROM --platform=$BUILDPLATFORM mcr.microsoft.com/dotnet/sdk:8.0 AS depotdownloader
ARG DD_VERSION
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src
RUN curl -fsSL --http1.1 -o /tmp/dd.tar.gz \
      "https://github.com/SteamRE/DepotDownloader/archive/refs/tags/DepotDownloader_${DD_VERSION}.tar.gz" \
 && tar -xzf /tmp/dd.tar.gz -C /src --strip-components=1 \
 && rm -f /tmp/dd.tar.gz \
    # global.json 只是 SDK 版本 pin（9.0.100），删掉让镜像里的 SDK 8 接管。
    # 带上断言而不是裸 rm -f：上游哪天删了它、或把 SDK 约束换了地方，这一行会红——
    # 免得我们以为什么都没变、实际在用另一套 SDK 编。
 && test -f global.json && grep -q '"sdk"' global.json && rm -f global.json \
 && sed -i 's|<TargetFramework>net9.0</TargetFramework>|<TargetFramework>net8.0</TargetFramework>|' \
          DepotDownloader/DepotDownloader.csproj \
 && sed -i 's|private readonly Lock steamLock = new();|private readonly object steamLock = new();|' \
          DepotDownloader/Steam3Session.cs \
    # 守卫：两处 sed 必须真的生效（不是空转），且不能有 net9 残留。
 && grep -q '<TargetFramework>net8.0</TargetFramework>' DepotDownloader/DepotDownloader.csproj \
 && grep -q 'readonly object steamLock' DepotDownloader/Steam3Session.cs \
 && ! grep -rq 'net9\.0' --include='*.csproj' --include='*.props' . \
 && ! grep -rqE '\bLock[[:space:]]+[A-Za-z_]+[[:space:]]*=[[:space:]]*new' --include='*.cs' DepotDownloader/
RUN --mount=type=cache,target=/root/.nuget/packages \
    dotnet publish DepotDownloader/DepotDownloader.csproj -c Release -f net8.0 \
      --self-contained false -p:UseAppHost=false -p:DebugType=none -o /out/app
# 不要 apphost：它是按构建机架构生成的，跨架构构建时架构不对。用 shell 包一层调 dll。
# dotnet 必须写绝对路径：底座是 runtime-deps，PATH 里没有 dotnet。
RUN printf '%s\n' '#!/bin/sh' 'exec /opt/tModLoader/dotnet/dotnet /opt/depotdownloader/DepotDownloader.dll "$@"' > /out/DepotDownloader \
 && chmod +x /out/DepotDownloader \
 && cp /src/LICENSE /out/LICENSE

###############################################################################
# 运行时：runtime-deps = Debian 用户空间 + ICU + tzdata + libssl，没有 .NET 运行时
# （那份由上面的 dotnet 阶段按目标架构解压到 /opt/tModLoader/dotnet）。
# tag 用浮动的 8.0，和 ARG DOTNET_VERSION 解耦：底座只管 OS 层（bookworm 内 ICU/libssl
# 的 ABI 稳定，8.0.x 补丁不影响），补丁号由 tarball 自己带。
###############################################################################
FROM mcr.microsoft.com/dotnet/runtime-deps:8.0-bookworm-slim

ARG TMLVERSION
ARG DOTNET_VERSION

# tML 控制台里有中文指令名和世界名，locale 必须是 UTF-8（runtime-deps 自带 ICU）
# TERM=dumb 是给 tty: true 用的：否则 .NET 会向 stdout 发终端标题（]0;Terraria Server...）
# 和颜色转义（[39;49m），把 docker logs 弄脏。想要彩色输出自己覆盖这个值。
ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    DOTNET_NOLOGO=1 \
    DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    TERM=dumb

COPY --from=dotnet            /out/                /opt/tModLoader/dotnet/
COPY --from=fetch             /opt/tModLoader      /opt/tModLoader
COPY --from=depotdownloader   /out/app/            /opt/depotdownloader/
COPY --from=depotdownloader   /out/DepotDownloader /usr/local/bin/DepotDownloader
COPY --from=depotdownloader   /out/LICENSE         /licenses/DepotDownloader-LICENSE
COPY --chmod=0755 scripts/entrypoint.sh             /usr/local/bin/entrypoint.sh

# ScriptCaller.sh 用 DOTNET_ROLL_FORWARD=Disable 启本地 dotnet，runtimeconfig 的 version
# 必须和装进去的补丁号字面相等，所以两边都从同一个 ARG 写，不手填。
RUN sed -i "s|\"version\": \"[0-9.]*\"|\"version\": \"${DOTNET_VERSION}\"|" \
          /opt/tModLoader/tModLoader.runtimeconfig.json \
 && grep -q "\"version\": \"${DOTNET_VERSION}\"" /opt/tModLoader/tModLoader.runtimeconfig.json \
 && test -d "/opt/tModLoader/dotnet/shared/Microsoft.NETCore.App/${DOTNET_VERSION}"

# 官方 InstallDotNet.sh 在 $root/dotnet 里找不到 dotnet、或版本目录对不上时，会清掉旧版本
# 再去下 dotnet-install.sh。镜像里没有 curl/wget，这条路只会把已装好的运行时删掉然后失败。
# 正常情况下走到这时版本已经精确匹配，脚本本来就是空跑；换成空操作是为了把失败模式变成
# 启动时报 "You must install or update .NET"，而不是先自己把 dotnet 删没。原件留 .bak。
RUN mv /opt/tModLoader/LaunchUtils/InstallDotNet.sh \
       /opt/tModLoader/LaunchUtils/InstallDotNet.sh.bak \
 && printf '%s\n' '#!/bin/sh' \
      'echo ".NET 运行时已预装在 /opt/tModLoader/dotnet，跳过 InstallDotNet.sh（原件见 .bak）"' \
      > /opt/tModLoader/LaunchUtils/InstallDotNet.sh \
 && chmod 0755 /opt/tModLoader/LaunchUtils/InstallDotNet.sh

# 工作目录必须是安装目录：tModLoader.runtimeconfig.dev.json 里的 additionalProbingPaths（Libraries）
# 是相对 CWD 解析的，换到别的目录启动会直接 FileNotFound: ReLogic。
# tML 又把 tModLoader-Logs/ 写在 CWD，所以入口脚本会把它软链到数据卷。
WORKDIR /opt/tModLoader
EXPOSE 7777

# 入口脚本最后起官方的 start-tModLoaderServer.sh，并自己当 supervisor：向整个进程组转发信号、
# 等 dotnet 存完盘才退出（PID 1 先退的话容器会被直接干掉）。
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

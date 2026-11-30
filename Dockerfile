# tModLoader 专用服务器镜像。
#
# 官方 releases 的 tModLoader.zip 自带 Linux / Linux-arm64 原生库，本身就是跨架构包，
# 所以最终镜像只需要官方 .NET 8 运行时。不用官方 DedicatedServerUtils 那套：
# 它装 steamcmd（i386，arm 上根本起不来）再在容器里装 tML。
#
# 从创意工坊拉 mod 用 DepotDownloader（SteamRE），从源码编成 framework-dependent，
# 复用镜像里那份 .NET 8 运行时（官方自包含包相当于再塞一份运行时，多 78MB）。
#
# 版本必须和客户端 / 打包 mod 用的 tML 一致，否则 tML 拒绝加载 mod。
ARG TMLVERSION=v2026.09.3.1
ARG DD_VERSION=3.4.0

###############################################################################
# busybox：运行时底座是 chiseled（没有 shell），入口脚本是 #!/bin/sh，
# 排障也得有 ls/cat。这里做好静态 busybox 的 applet 符号链接树再整体 COPY（约 4MB）。
###############################################################################
FROM busybox:stable AS busybox
RUN mkdir -p /out \
 && cp /bin/busybox /out/ \
 && for a in $(/bin/busybox --list); do ln -sf busybox "/out/$a"; done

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
 && printf '%s\n' "${TMLVERSION}" > /opt/tModLoader/.ver

# 服务器用不到的东西删掉：别的平台的原生库、调试符号、XML 文档、客户端启动脚本。
# 注意 tModLoader.runtimeconfig.dev.json 名字像调试残留，其实是 Libraries/ 的程序集探测路径
# （additionalProbingPaths），删了启动会 FileNotFound: ReLogic。
# Content/ 是客户端美术资源，服务器用不到（删了实测能正常启动、加载 mod）。
# Libraries/Native/Linux* 里的 SDL2/FNA3D/FAudio 不能删：服务器自己也得解析 SDL2（没有就直接报
# Unable to load shared library 'SDL2'）。
RUN cd /opt/tModLoader \
 && rm -rf Content Libraries/Native/Windows Libraries/Native/OSX \
           LaunchUtils DedicatedServerUtils tModPorter tModPorter.dll.config \
           tModLoader.pdb tModLoader.xml RecentGitHubCommits.txt tMLMod.targets \
           serverconfig.txt start-tModLoader.sh start-tModLoader-FamilyShare.sh \
           start-tModLoaderServer.sh \
 && rm -f ./*.bat \
 && case "${TARGETARCH:-amd64}" in \
      arm64) rm -rf Libraries/Native/Linux ;; \
      *)     rm -rf Libraries/Native/Linux-arm64 ;; \
    esac

###############################################################################
# DepotDownloader：按 tag 拉源码编成 net8.0 framework-dependent（约 8MB）。
# 官方从 3.4.0 起只发 net9.0 的 framework 包，跑不了这里的 .NET 8；自包含包又自带一份
# 运行时（86MB）。所以要打两个补丁：
#   1. csproj 的 TargetFramework net9.0 → net8.0（另外删掉 global.json 里的 SDK 9 约束）
#   2. Steam3Session 里 System.Threading.Lock（net9 新增类型）→ object
# 补丁是 sed 精确匹配的，上游一改就编译失败，不会静默编出个坏东西。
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
 && rm -f /tmp/dd.tar.gz /src/global.json \
 && sed -i 's|<TargetFramework>net9.0</TargetFramework>|<TargetFramework>net8.0</TargetFramework>|' \
          DepotDownloader/DepotDownloader.csproj \
 && sed -i 's|private readonly Lock steamLock = new();|private readonly object steamLock = new();|' \
          DepotDownloader/Steam3Session.cs \
 && grep -q '<TargetFramework>net8.0</TargetFramework>' DepotDownloader/DepotDownloader.csproj \
 && grep -q 'readonly object steamLock' DepotDownloader/Steam3Session.cs
RUN --mount=type=cache,target=/root/.nuget/packages \
    dotnet publish DepotDownloader/DepotDownloader.csproj -c Release -f net8.0 \
      --self-contained false -p:UseAppHost=false -p:DebugType=none -o /out/app
# 不要 apphost：它是按构建机架构生成的，跨架构构建时架构不对。用 shell 包一层调 dll。
RUN printf '%s\n' '#!/bin/sh' 'exec dotnet /opt/depotdownloader/DepotDownloader.dll "$@"' > /out/DepotDownloader \
 && chmod +x /out/DepotDownloader \
 && cp /src/LICENSE /out/LICENSE

###############################################################################
# 运行时：chiseled-extra = 精简掉的 Debian + ICU + tzdata（130MB，比 runtime:8.0 省 92MB）
###############################################################################
FROM mcr.microsoft.com/dotnet/runtime:8.0-noble-chiseled-extra

# chiseled 默认 USER app(1654)，但入口脚本要写 /opt/tModLoader/tModLoader-Logs 和数据卷
USER root

# tML 控制台里有中文指令名和世界名，locale 必须是 UTF-8（chiseled-extra 自带 ICU）
ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    DOTNET_NOLOGO=1 \
    DOTNET_CLI_TELEMETRY_OPTOUT=1

# chiseled 的 /bin 是空目录：补上 busybox，入口脚本和 docker exec 才有 shell 和常用命令
COPY --from=busybox           /out/              /bin/
COPY --from=fetch             /opt/tModLoader    /opt/tModLoader
COPY --from=depotdownloader   /out/app/          /opt/depotdownloader/
COPY --from=depotdownloader   /out/DepotDownloader /usr/local/bin/DepotDownloader
COPY --from=depotdownloader   /out/LICENSE        /licenses/DepotDownloader-LICENSE
COPY --chmod=0755 scripts/entrypoint.sh           /usr/local/bin/entrypoint.sh

# 工作目录必须是安装目录：tModLoader.runtimeconfig.dev.json 里的 additionalProbingPaths（Libraries）
# 是相对 CWD 解析的，换到别的目录启动会直接 FileNotFound: ReLogic。
# tML 又把 tModLoader-Logs/ 写在 CWD，所以入口脚本会把它软链到数据卷。
WORKDIR /opt/tModLoader
EXPOSE 7777

# entrypoint 末尾 exec dotnet，dotnet 即 PID 1，docker stop 的 SIGTERM 直接进 tML 的存盘退出流程，
# 所以不需要 tini 之类的 init。
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

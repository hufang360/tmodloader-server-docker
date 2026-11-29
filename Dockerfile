# tModLoader 专用服务器镜像。
#
# 官方 releases 的 tModLoader.zip 自带 Linux / Linux-arm64 原生库，本身就是跨架构包，
# 所以最终镜像只需要官方 .NET 8 运行时。不用官方 DedicatedServerUtils 那套：
# 它装 steamcmd（i386，arm 上根本起不来）再在容器里装 tML。
#
# 从创意工坊拉 mod 用 DepotDownloader（SteamRE 的自包含 .NET 单文件，有 x64/arm64 两种），
# 这样镜像才能在 amd64 和 arm64 上都工作。
#
# 版本必须和客户端 / 打包 mod 用的 tML 一致，否则 tML 拒绝加载 mod。
ARG TMLVERSION=v2026.09.3.1
ARG DD_VERSION=3.4.0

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
RUN cd /opt/tModLoader \
 && rm -rf Libraries/Native/Windows Libraries/Native/OSX \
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
# DepotDownloader：按目标架构取官方自包含发布包
###############################################################################
FROM --platform=$BUILDPLATFORM debian:bookworm-slim AS depotdownloader
ARG DD_VERSION
ARG TARGETARCH
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl unzip \
 && rm -rf /var/lib/apt/lists/*
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) dd_arch=x64 ;; \
      arm64) dd_arch=arm64 ;; \
      *) echo "不支持的目标架构: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    url="https://github.com/SteamRE/DepotDownloader/releases/download/DepotDownloader_${DD_VERSION}/DepotDownloader-linux-${dd_arch}.zip"; \
    curl -fsSL -o /tmp/dd.zip "$url"; \
    mkdir -p /out; \
    unzip -q /tmp/dd.zip -d /out; \
    chmod +x /out/DepotDownloader; \
    rm -f /tmp/dd.zip

###############################################################################
# 运行时
###############################################################################
FROM mcr.microsoft.com/dotnet/runtime:8.0

# tML 控制台里有中文指令名和世界名，locale 必须是 UTF-8（dotnet/runtime 镜像自带 ICU）
ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    DOTNET_NOLOGO=1 \
    DOTNET_CLI_TELEMETRY_OPTOUT=1

COPY --from=fetch            /opt/tModLoader      /opt/tModLoader
COPY --from=depotdownloader  /out/DepotDownloader /usr/local/bin/DepotDownloader
COPY --from=depotdownloader  /out/LICENSE         /licenses/DepotDownloader-LICENSE
COPY --chmod=0755 scripts/entrypoint.sh           /usr/local/bin/entrypoint.sh

# 工作目录必须是安装目录：tModLoader.runtimeconfig.dev.json 里的 additionalProbingPaths（Libraries）
# 是相对 CWD 解析的，换到别的目录启动会直接 FileNotFound: ReLogic。
# tML 又把 tModLoader-Logs/ 写在 CWD，所以入口脚本会把它软链到数据卷。
WORKDIR /opt/tModLoader
EXPOSE 7777

# entrypoint 末尾 exec dotnet，dotnet 即 PID 1，docker stop 的 SIGTERM 直接进 tML 的存盘退出流程，
# 所以不需要 tini 之类的 init。
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

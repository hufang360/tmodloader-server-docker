#!/usr/bin/env bash
# 本地构建 / 运行 / 发布。TMLVERSION 默认取 Dockerfile 里 pin 的那个。
#
#   scripts/cli.sh build     # 本机架构镜像，打 :<version> 和 :latest
#   scripts/cli.sh buildall  # 双架构构建（只留在 buildx 缓存里，不 push，不能 --load）
#   scripts/cli.sh run       # 用 ./data 起一个临时服务器
#   scripts/cli.sh push      # 双架构构建并推送到 Docker Hub（需 docker login）
#   scripts/cli.sh version
set -euo pipefail
cd "$(dirname "$0")/.."

TMLVERSION="${TMLVERSION:-$(sed -n 's/^ARG TMLVERSION=//p' Dockerfile | head -1)}"
DOTNET_VERSION="${DOTNET_VERSION:-$(sed -n 's/^ARG DOTNET_VERSION=//p' Dockerfile | head -1)}"
IMAGE="${IMAGE:-${DOCKERHUB_USER:-$(id -un)}/tmodloader-server}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"

usage() {
	awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
	cat <<-EOF

	环境变量：
	  TMLVERSION=$TMLVERSION
	  DOTNET_VERSION=$DOTNET_VERSION
	  IMAGE=$IMAGE
	  PLATFORMS=$PLATFORMS   (buildall / push)
	  PORT=${PORT:-7777}     (run)
	EOF
}

# 默认的 docker driver 不支持多平台，需要 docker-container builder（CI 里由 setup-buildx-action 提供）
builder_args=()
ensure_builder() {
	case "$PLATFORMS" in
	*,*)
		if ! docker buildx inspect "$1" 2>/dev/null | grep -q 'Driver:.*docker-container'; then
			docker buildx create --name "$1" --driver docker-container >/dev/null
		fi
		builder_args=(--builder "$1")
		;;
	esac
}

[ $# -gt 0 ] || { usage >&2; exit 1; }

case "$1" in
-h | --help)
	usage
	;;
build)
	shift
	docker build --build-arg TMLVERSION="$TMLVERSION" --build-arg DOTNET_VERSION="$DOTNET_VERSION" \
		-t "$IMAGE:$TMLVERSION" -t "$IMAGE:latest" "$@" .
	;;
buildall)
	shift
	ensure_builder tml-multiarch
	docker buildx build "${builder_args[@]}" --platform "$PLATFORMS" \
		--build-arg TMLVERSION="$TMLVERSION" --build-arg DOTNET_VERSION="$DOTNET_VERSION" "$@" .
	;;
run)
	shift
	mkdir -p data
	# --stop-timeout 和 compose 里的 stop_grace_period 对齐：tML 收到 SIGTERM 后要先存世界，
	# 默认 10s 不够，超时会被 SIGKILL（存档直接废）。
	docker run --rm -it --stop-timeout 60 -p "${PORT:-7777}:${PORT:-7777}" \
		-e PORT="${PORT:-7777}" -e AUTOCREATE=1 -e WORLDNAME=Test \
		-v "$PWD/data:/data" "$IMAGE:$TMLVERSION" "$@"
	;;
push)
	shift
	ensure_builder tml-multiarch
	docker buildx build "${builder_args[@]}" --platform "$PLATFORMS" --build-arg TMLVERSION="$TMLVERSION" --build-arg DOTNET_VERSION="$DOTNET_VERSION" \
		-t "$IMAGE:$TMLVERSION" -t "$IMAGE:latest" "$@" --push .
	;;
version)
	echo "$TMLVERSION"
	;;
*)
	usage >&2
	exit 1
	;;
esac

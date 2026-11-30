#!/usr/bin/env bash
# 把 README.md 同步成 Docker Hub 仓库的「说明」（Overview）和一句话简介。
# 两边内容就一份，不另外维护 Docker Hub 专用文档。
#
#   DOCKERHUB_USERNAME=hufang360 DOCKERHUB_TOKEN=dckr_pat_xxx scripts/dockerhub-sync.sh
#
# 可选：
#   REPO=tmodloader-server   仓库名（默认就是这个）
#   SHORT_DESC="..."         覆盖一句话简介
#   PROXY=http://127.0.0.1:7890  走代理（本机直连 hub.docker.com 不通时用）
#
# 注意 PAT 权限：改仓库说明需要能"改仓库设置"的 token（Read/Write/Delete）。
# 只有 Read/Write 的 token 会在 PATCH 时返回 403 insufficient scope。
set -euo pipefail
cd "$(dirname "$0")/.."

: "${DOCKERHUB_USERNAME:?需要 DOCKERHUB_USERNAME}"
: "${DOCKERHUB_TOKEN:?需要 DOCKERHUB_TOKEN}"
REPO="${REPO:-tmodloader-server}"
SHORT_DESC="${SHORT_DESC:-tModLoader 专用服务器镜像，amd64/arm64 双架构；不含 SteamCMD，可从创意工坊自动下载 mod}"
FILE="${FILE:-README.md}"

curl_() { if [ -n "${PROXY:-}" ]; then curl -s -x "$PROXY" "$@"; else curl -s "$@"; fi; }
api="https://hub.docker.com/v2/repositories/$DOCKERHUB_USERNAME/$REPO/"

# PAT 不能直接当 bearer，要先换成 access_token
jwt=$(curl_ -H 'Content-Type: application/json' \
	-d "$(python3 -c 'import json,os;print(json.dumps({"identifier":os.environ["DOCKERHUB_USERNAME"],"secret":os.environ["DOCKERHUB_TOKEN"]}))')" \
	"https://hub.docker.com/v2/auth/token" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("access_token",""))')
[ -n "$jwt" ] || { echo "取 access_token 失败" >&2; exit 1; }

code=$(python3 -c 'import json,sys;print(json.dumps({"description":sys.argv[1],"full_description":open(sys.argv[2],encoding="utf-8").read()},ensure_ascii=False))' "$SHORT_DESC" "$FILE" |
	curl_ -o /tmp/dockerhub-sync.out -w '%{http_code}' -H "Authorization: Bearer $jwt" \
		-X PATCH -H 'Content-Type: application/json' --data-binary @- "$api")

echo "PATCH $api -> HTTP $code"
[ "$code" = "200" ] || { cat /tmp/dockerhub-sync.out; exit 1; }
echo "已更新：$FILE ($(wc -c <"$FILE" | tr -d ' ') 字节) + 简介"

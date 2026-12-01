#!/bin/sh
# 容器入口：按需从创意工坊拉 mod → 维护 enabled.json → 生成 serverconfig.txt → 启动服务器。
#
# 配置都写进 serverconfig.txt，因为 tML 里 -config 文件的值优先于命令行同名参数
# （实测 config 里 port=7777、命令行 -port 9999，实际监听 7777）。
# 只有 PASSWORD 走命令行 -pass：口令不该落进会被备份的配置文件里。
#
# 环境变量名一律对应 serverconfig.txt 里的键名（PORT → port=，WORLD → world= ...）。
set -eu

SAVE_DIR="${TML_SAVE_DIR:-/data}"
CONFIG="${CONFIG:-$SAVE_DIR/serverconfig.txt}"
WORKSHOP_FOLDER="${WORKSHOP_FOLDER:-$SAVE_DIR/steamapps/workshop}"
CACHE_DIR="$SAVE_DIR/.depotdownloader"
APPID=1281930

log() { printf '[entrypoint] %s\n' "$*"; }
warn() { printf '[entrypoint] 警告: %s\n' "$*" >&2; }

mkdir -p "$SAVE_DIR/Mods" "$SAVE_DIR/Worlds"
# tML 的日志目录写死在 CWD 下，软链到数据卷，容器重建后日志还在
mkdir -p "$SAVE_DIR/tModLoader-Logs"
ln -sfn "$SAVE_DIR/tModLoader-Logs" /opt/tModLoader/tModLoader-Logs

# WORKSHOP_IDS（逗号/空格分隔，可给完整创意工坊链接）+ Mods/install.txt（官方脚本同款约定，
# 一行一个 id，# 开头是注释）。统一抽成纯数字 id 列表。
collect_ids() {
	{
		if [ -n "${WORKSHOP_IDS:-}" ]; then
			printf '%s\n' "$WORKSHOP_IDS" | tr ',;' '\n\n'
		fi
		if [ -r "$SAVE_DIR/Mods/install.txt" ]; then
			sed 's/#.*//' "$SAVE_DIR/Mods/install.txt"
		fi
	} | tr -d '\r' | grep -oE '[0-9]{6,}' | sort -u
}

# 想完全手动管 mod（自己丢 .tmod / 自己写 enabled.json）：既不下载工坊，也不动 enabled.json。
# WORKSHOP_DOWNLOAD=0 只关下载，仍会补 enabled.json。
# 除了环境变量，也认数据卷里的哨兵文件——这个不用重建容器：
#   docker exec <容器> touch /data/.skip_mod_update     # 下一次启动生效
#   docker exec <容器> rm /data/.skip_mod_update        # 恢复
skip_mod_update() {
	case "${SKIP_MOD_UPDATE:-0}" in 1|true|True|TRUE|yes|Yes|YES|on|On|ON) return 0 ;; esac
	[ -e "$SAVE_DIR/.skip_mod_update" ]
}

download_workshop_mods() {
	ids=$(collect_ids)
	[ -n "$ids" ] || return 0
	if [ "$WORKSHOP_FOLDER" = "none" ]; then
		log "WORKSHOP_FOLDER=none，跳过创意工坊下载"
		return 0
	fi
	if skip_mod_update; then
		log "SKIP_MOD_UPDATE 生效，跳过创意工坊下载"
		return 0
	fi
	if [ "${WORKSHOP_DOWNLOAD:-1}" = "0" ]; then
		log "WORKSHOP_DOWNLOAD=0，跳过创意工坊下载"
		return 0
	fi
	mkdir -p "$CACHE_DIR" "$WORKSHOP_FOLDER/content/$APPID"

	for id in $ids; do
		# DepotDownloader 给了 -dir 就直接写进这个目录（不再套 depots/<appid>/<depotid>/），
		# 内容就是 workshop.json + <tML版本>/*.tmod，正好和 tML 要的工坊目录结构一致。
		src="$CACHE_DIR/$id"
		dst="$WORKSHOP_FOLDER/content/$APPID/$id"
		log "创意工坊 $id：下载/更新"
		if DepotDownloader -app "$APPID" -pubfile "$id" -dir "$src" ${WORKSHOP_VALIDATE:+-validate}; then
			:
		elif [ -d "$src" ]; then
			warn "创意工坊 $id 下载失败，改用本地缓存"
		else
			warn "创意工坊 $id 下载失败，跳过"
			continue
		fi

		# 硬链接镜像一份（同一份数据、两个路径）：缓存留着让下次续传/校验很快，
		# workshop 目录保持干净（不带 .DepotDownloader）；跨分区时才退化成真复制。
		rm -rf "$dst"
		if ! cp -al "$src" "$dst" 2>/dev/null; then
			rm -rf "$dst"
			cp -a "$src" "$dst" || { warn "创意工坊 $id 落盘失败"; continue; }
		fi
		rm -rf "$dst/.DepotDownloader"
	done
}

# 下载到的 mod 名补进 enabled.json，已有条目和顺序保持不变（只增不删，手动禁用的 mod 不会被拉回来）。
update_enabled_json() {
	ids=$(collect_ids)
	[ -n "$ids" ] || return 0
	if [ "$WORKSHOP_FOLDER" = "none" ]; then
		return 0
	fi
	if skip_mod_update; then
		log "SKIP_MOD_UPDATE 生效，跳过 enabled.json 更新"
		return 0
	fi
	enabled="$SAVE_DIR/Mods/enabled.json"
	list=$(mktemp)
	names=$(mktemp)

	if [ -r "$enabled" ]; then
		grep -o '"[^"]*"' "$enabled" | tr -d '"' > "$list" || true
	fi
	for id in $ids; do
		for f in "$WORKSHOP_FOLDER/content/$APPID/$id"/*/*.tmod; do
			[ -e "$f" ] || continue
			basename "$f" .tmod
		done
	done >> "$list"
	awk 'NF && !seen[$0]++' "$list" > "$names"

	{
		printf '[\n'
		awk '{ printf "%s  \"%s\"", (NR > 1 ? ",\n" : ""), $0 }' "$names"
		printf '\n]\n'
	} > "$names.json"

	if [ -r "$enabled" ] && cmp -s "$names.json" "$enabled"; then
		rm -f "$list" "$names" "$names.json"
		return 0
	fi
	mv "$names.json" "$enabled"
	log "enabled.json 已更新：$(tr '\n' ' ' < "$names")"
	rm -f "$list" "$names"
}

generate_config() {
	if [ -f "$CONFIG" ] && [ "${CONFIG_RESET:-0}" != "1" ]; then
		log "沿用已有配置 $CONFIG（环境变量只在生成时生效；要按环境变量重建请用 CONFIG_RESET=1）"
		return 0
	fi

	world="${WORLD:-Worlds/world.wld}"
	case "$world" in
	/*) : ;;
	*) world="$SAVE_DIR/$world" ;;
	esac
	case "$world" in
	*/*) mkdir -p "${world%/*}" ;;
	esac

	{
		echo "# 由镜像入口脚本生成。改这个文件是有效的：只有文件不存在或 CONFIG_RESET=1 时才重写。"
		echo "# 注意本文件里的键优先于命令行参数。"
		printf 'world=%s\n' "$world"
		case "$world" in
		*/*) printf 'worldpath=%s\n' "${world%/*}" ;;
		esac
		printf 'port=%s\n' "${PORT:-7777}"
		printf 'maxplayers=%s\n' "${MAXPLAYERS:-8}"
		printf 'language=%s\n' "${LANGUAGE:-en-US}"
		printf 'motd=%s\n' "${MOTD:-}"
		printf 'banlist=%s/banlist.txt\n' "$SAVE_DIR"
		printf 'npcstream=%s\n' "${NPCSTREAM:-60}"
		printf 'upnp=%s\n' "${UPNP:-0}"
		if [ -n "${SECURE:-}" ] && [ "${SECURE}" != "0" ]; then
			echo "secure=1"
		fi
		for kv in "worldname:${WORLDNAME:-}" "autocreate:${AUTOCREATE:-}" \
		          "seed:${SEED:-}" "difficulty:${DIFFICULTY:-}"; do
			if [ -n "${kv#*:}" ]; then
				printf '%s=%s\n' "${kv%%:*}" "${kv#*:}"
			fi
		done
	} > "$CONFIG"
	log "已生成配置 $CONFIG"
}

download_workshop_mods
update_enabled_json
generate_config

# -server 由 start-tModLoaderServer.sh 自己拼（它固定先加 -server 再加透传参数），这里不重复。
set -- -tmlsavedirectory "$SAVE_DIR" -config "$CONFIG" -nosteam
if [ "$WORKSHOP_FOLDER" = "none" ]; then
	set -- "$@" -steamworkshopfolder none
elif [ -d "$WORKSHOP_FOLDER" ]; then
	set -- "$@" -steamworkshopfolder "$WORKSHOP_FOLDER"
fi
if [ -n "${PASSWORD:-}" ]; then
	set -- "$@" -pass "$PASSWORD"
fi
if [ -n "${MODPATH:-}" ]; then
	set -- "$@" -modpath "$MODPATH"
fi
if [ -n "${MODPACK:-}" ]; then
	set -- "$@" -modpack "$MODPACK"
fi
# 故意按空格拆分（不交给 shell 解释）；set -f 让通配符保持字面量
if [ -n "${EXTRA_ARGS:-}" ]; then
	set -f
	# shellcheck disable=SC2086
	set -- "$@" $EXTRA_ARGS
	set +f
fi

log "tModLoader $(cat /opt/tModLoader/.ver 2>/dev/null || echo 未知) | 存档 $SAVE_DIR | 口令 $(if [ -n "${PASSWORD:-}" ]; then echo 已设置; else echo 无; fi)"
log "启动参数：$*"

# 启动交给官方的 start-tModLoaderServer.sh（设备探测、SDL2 软链、dotnet 目录约定都是它维护的）。
# 不改它，但它两个行为需要在这里兼容：
#
# 1. 它末尾是 "./LaunchUtils/ScriptCaller.sh $launch_args" 而不是 exec，所以链是
#    “本脚本 → bash(官方脚本) → dotnet”。docker stop 的 SIGTERM 只送给 PID 1，bash 不转发，
#    dotnet 收不到、世界不会存盘。所以这里向整个进程组广播信号。
# 2. 存盘要几秒。如果 PID 1 提前退出，容器被干掉，存盘就断了。所以要等整组退完再走。

group_alive() {
	for p in /proc/[0-9]*; do
		pid=${p#/proc/}
		[ "$pid" = "$$" ] && continue
		# /proc/<pid>/stat 的 comm 里可能有空格，先砍到最后一个 ')'：state ppid pgrp ...
		# 这里就是要拆分成位置参数，不能加引号
		# shellcheck disable=SC2046
		set -- $(sed 's/^[^)]*)//' "$p/stat" 2>/dev/null)
		[ "${3:-}" = "$$" ] && return 0
	done
	return 1
}

# 只由 trap 调用
# shellcheck disable=SC2329
stopping=0
on_signal() {
	trap '' TERM INT
	stopping=1
	# 必须发 TERM：实测 dotnet 收到 SIGINT 既不存盘也不退出（会一直挂着），
	# 只有 SIGTERM 才走“存盘再退出”。tty 下 Ctrl-C 的 SIGINT 是内核发给整个前台组的，
	# 所以这里再补一发 TERM 才真正停得下来。
	kill -TERM 0 2>/dev/null || true
}

trap on_signal TERM INT

# stdin 必须显式接回来：dash 在无 job control 时会把后台命令的 fd0 换成 /dev/null，
# 而且是先换再执行重定向，写 `<&0` 没用；先备份到一个新 fd 再 `<&3` 才成立。
# tML 控制台全靠 stdin 读指令，不接就只有日志没有交互。
exec 3<&0
/opt/tModLoader/start-tModLoaderServer.sh "$@" <&3 &
child=$!
# set -e 下 wait 被信号打断（返回 143）会直接退出脚本，drain 就不跑了，所以显式接住。
# 被打断后要接着等：信号只是通知，dotnet 还要存盘。
status=0
while :; do
	if wait "$child"; then
		status=0
		break
	fi
	status=$?
	# 被打断但子进程还活着 → 继续等（存盘要几秒）；死了 → 这个码就是真结局
	kill -0 "$child" 2>/dev/null || break
done

# 信号之后 dotnet 还在存盘，等整组（含它）退干净。PID 1 先退的话容器会被直接干掉。
while group_alive; do sleep 1; done

# 外部信号触发的停服（docker stop / Ctrl-C）统一报 0，否则 compose 的 restart: on-failure
# 会把“人主动停服”当崩溃拉起来。真崩溃（段错误、kill -9）保留非 0，才能被拉起来。
[ "$stopping" = "1" ] && status=0
exit "$status"

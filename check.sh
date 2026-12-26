#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
source conf/lib.bash

usage() { echo '用法：./check.sh [--help]'; }
case ${1-} in
    -h|--help) usage; exit 0 ;;
    '') ;;
    *) bad_args ;;
esac
(( $# == 0 )) || bad_args
load_env
mkdir -p out
export LC_ALL=C
rc=0
alert() {
    log "告警：$*" | tee -a out/alert.log >&2
    rc=1
}

disk=$(df -P . | awk 'NR==2 {sub(/%/,"",$5); print $5}')
memory=$(free -b | awk -v limit="$MEM_LIMIT" '/^Mem:/ && $2>0 {printf "%.2f %d", $3*100/$2, ($3*100>limit*$2)}')
read -r mem above <<< "$memory"
number "$disk" 0 100 || die '无法读取磁盘使用率'
[[ $mem =~ ^[0-9]+[.][0-9]+$ ]] || die '无法读取内存使用率'
log "磁盘 $disk%，内存 $mem%"
if (( disk > DISK_LIMIT )); then alert "磁盘超过 $DISK_LIMIT%"; fi
if (( above )); then alert "内存超过 $MEM_LIMIT%"; fi

for service in db web; do
    id=$(docker compose ps -aq "$service") || { alert "无法查询 $service"; continue; }
    if [[ -z $id ]]; then alert "$service 容器不存在"; continue; fi
    state=$(docker inspect -f '{{.State.Status}}/{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$id") ||
        { alert "无法检查 $service"; continue; }
    if [[ $state == running/healthy ]]; then
        log "$service $state"
    else
        alert "$service 未正常运行 ($state)"
    fi
done
if ! ss -H -lnt "sport = :$WEB_PORT" | grep -q .; then
    alert "端口 $WEB_PORT 未监听"
fi
if ! curl -fsS --max-time 5 "http://127.0.0.1:$WEB_PORT/health" | grep -qx ok; then
    alert 'HTTP 健康检查失败'
fi
if (( rc == 0 )); then log '巡检通过'; fi
exit "$rc"

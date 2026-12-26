#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
source conf/lib.bash

usage() { echo '用法：./deploy.sh [--help]'; }
case ${1-} in
    -h|--help) usage; exit 0 ;;
    '') ;;
    *) bad_args ;;
esac
(( $# == 0 )) || bad_args
./init.sh
load_env
exec 7>data/run/deploy.lock
flock -n 7 || die '另一个部署正在进行'
docker compose config -q || die 'Compose 配置无效'
[[ -r $LOG_FILE && -f $LOG_FILE ]] || die "无法读取日志：$LOG_FILE"

image="${COMPOSE_PROJECT_NAME:-logops}-web:local"
good="$PWD/data/run/good"
# 重新构建可能使旧镜像 ID 失效，保留独立标签。
saved="${image%:*}:last-good"
previous=$(docker compose ps -aq web)
if [[ -n $previous ]] && ! docker image inspect "$saved" >/dev/null 2>&1; then
    old_id=$(docker inspect -f '{{.Image}}' "$previous")
    if docker image inspect "$old_id" >/dev/null 2>&1; then
        docker tag "$old_id" "$saved"
    else
        docker tag "$image" "$saved"
    fi
fi
stage=$(mktemp -d data/run/deploy.XXXXXX)
day=$(date +%F)
files=(report.md summary.csv preview.html "history/$day-report.md" "history/$day-summary.csv")
mkdir -p "$stage/history"
for file in "${files[@]}"; do
    if [[ -f out/$file ]]; then cp "out/$file" "$stage/$file"; fi
done
started=0
rollback() {
    local result=$?
    trap - EXIT
    if (( result != 0 )); then
        log '部署失败，正在回滚' >&2
        set +e
        if [[ -n $previous ]]; then docker tag "$saved" "$image"; fi
        if (( started )); then
            for file in "${files[@]}"; do
                if [[ -f $stage/$file ]]; then cp "$stage/$file" "out/$file"
                else rm -f -- "out/$file"; fi
            done
            if [[ -n $previous && -f $good/compose.yml ]]; then
                unset WEB_PORT WEB_BIND DB_PORT DB_PASSWORD
                if NGINX_CONF="$good/nginx.conf" docker compose --project-directory "$PWD" \
                    --env-file "$good/.env" -f "$good/compose.yml" up -d --no-build --wait --wait-timeout 120; then
                    log '已恢复上一次健康部署'
                else
                    log '回滚失败，请检查 docker compose ps -a' >&2
                fi
            elif [[ -n $previous ]]; then
                docker compose up -d --no-build --wait || log '请检查已有服务' >&2
            else
                docker compose down || log '首次部署清理失败' >&2
            fi
        fi
    fi
    rm -rf -- "$stage"
    exit "$result"
}
trap rollback EXIT
trap 'exit 1' INT TERM

log '构建 web 镜像'
docker compose build web
log '启动服务并等待 db 和 web 健康'
started=1
docker compose up -d --no-build --wait --wait-timeout "$HEALTH_TIMEOUT"
url="http://127.0.0.1:$WEB_PORT"
curl -fsS --max-time 5 "$url/health" | grep -qx ok || die '健康端点不可达'
./maintain.sh report --verify-web
docker compose ps --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
mkdir -p "$good"
cp compose.yml conf/nginx.conf "$good/"
install -m 600 .env "$good/.env"
docker tag "$image" "$saved"
log "部署成功，本机访问 $url/"
if [[ $WEB_BIND == 0.0.0.0 ]]; then
    log "远程访问 http://<服务器IP>:$WEB_PORT/，请将端口访问限制为可信来源"
fi

#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
source conf/lib.bash

usage() {
    echo '用法：./maintain.sh report [--verify-web] | rotate | backup | restore --file 备份.dump [--into restored_库名]'
}
action=${1-}
case $action in
    -h|--help) usage; exit 0 ;;
    report) [[ $# == 1 || ( $# == 2 && $2 == --verify-web ) ]] || bad_args ;;
    rotate|backup) (( $# == 1 )) || bad_args ;;
    restore)
        [[ ${2-} == --file && -n ${3-} ]] || bad_args
        if (( $# == 5 )); then
            [[ $4 == --into && $5 =~ ^restored_[a-z0-9_]{1,40}$ ]] || bad_args
        elif (( $# != 3 )); then bad_args; fi ;;
    *) bad_args ;;
esac
load_env
check_docker
mkdir -p data/run data/backups out/history data/logs/archive
exec 8>data/run/maintenance.lock
flock -n 8 || die '另一个维护任务正在运行'
today=$(date +%F)
db() { docker compose exec -T --user postgres db "$@"; }
sql() { db psql -X -qAt -v ON_ERROR_STOP=1 -U logops -d logops; }

preview() {
    local url="http://127.0.0.1:$WEB_PORT" file
    curl -fsS --max-time 10 "$url/" > "$tmp/index.html"
    grep -qx '<script>' "$tmp/index.html" || die '看板页面不完整'
    for file in summary.csv report.md; do
        curl -fsS --max-time 10 "$url/report/$file" > "$tmp/$file"
        cmp "$tmp/$file" "out/$file" || die "Web 报表不一致：$file"
    done
    # 从服务实际返回的文件制作离线快照。
    {
        sed '/^<script>$/,$d' "$tmp/index.html"
        printf '<script>window.snapshot={when:"%s",csv:"' "$(date '+%F %T %z')"
        base64 -w0 "$tmp/summary.csv"
        printf '",md:"'
        base64 -w0 "$tmp/report.md"
        printf '"}</script>\n'
        sed -n '/^<script>$/,$p' "$tmp/index.html"
    } > "$tmp/preview.html"
    mv "$tmp/preview.html" out/preview.html
    log '已生成可单独打开的 out/preview.html'
}

report() {
    ./analyze.sh --log "$LOG_FILE" --top "$TOP_N" --out out
    local requests ips errors digest
    if [[ ${1-} == --verify-web ]]; then preview; fi
    requests=$(awk -F, '$1=="requests"{print $3+0}' out/summary.csv)
    ips=$(awk -F, '$1=="unique_ips"{print $3+0}' out/summary.csv)
    errors=$(awk -F, '$1=="errors_5xx"{print $3+0}' out/summary.csv)
    digest=$(sha256sum out/summary.csv | cut -d' ' -f1)
    sql <<SQL
SET client_min_messages TO warning;
CREATE TABLE IF NOT EXISTS daily_reports (
    day date PRIMARY KEY, requests bigint, unique_ips bigint, errors_5xx bigint, checksum text
);
INSERT INTO daily_reports VALUES ('$today',$requests,$ips,$errors,'$digest')
ON CONFLICT (day) DO UPDATE SET requests=excluded.requests, unique_ips=excluded.unique_ips,
    errors_5xx=excluded.errors_5xx, checksum=excluded.checksum;
SQL
    log "已记录 $today 的报表快照"
}

fingerprint() {
    db psql -X -qAt -v ON_ERROR_STOP=1 -U logops -d "$1" \
        -c 'SELECT * FROM daily_reports ORDER BY day' | sha256sum | cut -d' ' -f1
}

backup() {
    umask 077
    local target="data/backups/logops-$today.dump" hash
    hash=$(fingerprint logops)
    db pg_dump -U logops -Fc logops > "$tmp/backup.dump"
    db pg_restore -l < "$tmp/backup.dump" >/dev/null
    [[ $hash == "$(fingerprint logops)" ]] || die '备份期间数据有变更，请重试'
    printf '%s %s\n' "$(sha256sum "$tmp/backup.dump" | cut -d' ' -f1)" "$hash" > "$tmp/backup.verify"
    mv "$tmp/backup.dump" "$target"
    mv "$tmp/backup.verify" "$target.verify"
    log "已完成全库备份：$target"
}

restore() {
    local file=$1 dest=${2:-verify_$$} expected original actual rows
    [[ -s $file && -s $file.verify ]] || die '缺少备份文件或对应的 .verify'
    read -r expected original < "$file.verify"
    [[ $(sha256sum -- "$file" | cut -d' ' -f1) == "$expected" ]] || die '备份文件校验失败'
    db createdb -U logops "$dest" || die '无法新建恢复库，不会覆盖现有数据库'
    temp_db=$dest
    db pg_restore --exit-on-error --single-transaction -U logops -d "$dest" < "$file"
    actual=$(fingerprint "$dest")
    [[ $actual == "$original" ]] || die '恢复后的数据与备份不一致'
    rows=$(db psql -XAt -U logops -d "$dest" -c 'SELECT count(*) FROM daily_reports')
    if [[ -n ${2-} ]]; then temp_db=''; fi
    log "恢复验证通过 $file -> $dest，$rows 行，SHA256=$actual" | tee -a data/backups/restore.log
}

rotate() {
    local yesterday cutoff service id item day
    yesterday=$(date -d yesterday +%F)
    cutoff=$(date -d '6 days ago' +%F)
    for service in web db; do
        id=$(docker compose ps -aq "$service")
        [[ -n $id ]] || die "$service 容器不存在"
        docker logs --since "$(date -d "$yesterday" -Iseconds)" --until "$(date -d "$today" -Iseconds)" \
            "$id" > "$tmp/$service.log" 2>&1 || die "$service 日志导出失败"
        gzip -c "$tmp/$service.log" > "$tmp/$service.gz"
        mv "$tmp/$service.gz" "data/logs/archive/$yesterday-$service.log.gz"
    done
    shopt -s nullglob
    for item in data/logs/archive/????-??-??-{web,db}.log.gz out/history/????-??-??-{report.md,summary.csv,check.log,cron.log}; do
        day=${item##*/}
        if [[ $day =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}- && ${day:0:10} < $cutoff ]]; then
            rm -- "$item"
            log "清理 $item"
        fi
    done
    log "已归档容器日志，日志和历史报表保留 $cutoff 起的 7 个自然日"
}

tmp=$(mktemp -d data/run/task.XXXXXX)
temp_db=''
cleanup() {
    rm -rf -- "$tmp"
    if [[ -n $temp_db ]]; then db dropdb -U logops "$temp_db"; fi
}
trap cleanup EXIT
case $action in
    report) report "${2-}" ;;
    backup) backup ;;
    restore) restore "$3" "${5-}" ;;
    rotate) rotate ;;
esac

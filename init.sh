#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
source conf/lib.bash

usage() { echo '用法：./init.sh [--help]'; }
case ${1-} in
    -h|--help) usage; exit 0 ;;
    '') ;;
    *) bad_args ;;
esac
(( $# == 0 )) || bad_args

check_docker
for cmd in bash awk sed grep sort uniq cut od tr flock gzip ss curl df free sha256sum cmp mktemp install base64; do
    need "$cmd"
done
mkdir -p conf data/logs/archive out/history data/backups data/run
chmod 700 data/backups data/run
if [[ -e .env ]]; then
    log '.env 已存在，跳过'
else
    [[ -r .env.example ]] || die '找不到 .env.example'
    file=$(mktemp .env.XXXXXX)
    trap 'rm -f -- "$file"' EXIT
    password=$(od -An -N 24 -tx1 /dev/urandom | tr -d ' \n')
    [[ ${#password} == 48 ]] || die '生成密码失败'
    sed "s/^DB_PASSWORD=.*/DB_PASSWORD=$password/" .env.example > "$file"
    if ln "$file" .env 2>/dev/null; then
        log '已生成 .env，权限 600'
    elif [[ -f .env ]]; then
        log '.env 已存在，跳过'
    else
        die '无法创建 .env'
    fi
fi
load_env
log '初始化完成'

# shellcheck shell=bash
log() { printf '[%(%F %T)T] %s\n' -1 "$*"; }
die() { log "错误：$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "缺少依赖：$1"; }
bad_args() { usage >&2; exit 2; }

check_docker() {
    need docker
    docker compose version >/dev/null || die '缺少 docker compose'
}

number() {
    [[ $1 =~ ^(0|[1-9][0-9]{0,5})$ ]] && (( $1 >= $2 && $1 <= $3 ))
}

load_env() {
    [[ -r .env ]] || die '请先执行 ./init.sh'
    local key value
    unset WEB_BIND WEB_PORT DB_PORT DB_PASSWORD DISK_LIMIT MEM_LIMIT HEALTH_TIMEOUT TOP_N LOG_FILE
    while IFS='=' read -r key value || [[ -n $key ]]; do
        case $key in
            ''|\#*) continue ;;
            WEB_BIND|WEB_PORT|DB_PORT|DB_PASSWORD|DISK_LIMIT|MEM_LIMIT|HEALTH_TIMEOUT|TOP_N|LOG_FILE)
                printf -v "$key" '%s' "$value" ;;
            *) die ".env 存在未知字段：$key" ;;
        esac
    done < .env
    [[ ${WEB_BIND:-} == 127.0.0.1 || ${WEB_BIND:-} == 0.0.0.0 ]] || die 'WEB_BIND 只支持 127.0.0.1 或 0.0.0.0'
    number "${WEB_PORT:-}" 1024 65535 || die 'WEB_PORT 应为 1024 至 65535'
    number "${DB_PORT:-}" 1024 65535 || die 'DB_PORT 应为 1024 至 65535'
    [[ ${DB_PASSWORD:-} =~ ^[a-zA-Z0-9_-]{16,128}$ ]] || die '请检查 DB_PASSWORD 长度和字符'
    number "${DISK_LIMIT:-}" 0 100 || die '磁盘阈值应为 0 至 100'
    number "${MEM_LIMIT:-}" 0 100 || die '内存阈值应为 0 至 100'
    number "${HEALTH_TIMEOUT:-}" 1 3600 || die 'HEALTH_TIMEOUT 应为 1 至 3600'
    number "${TOP_N:-}" 1 10000 || die 'TOP_N 应为 1 至 10000'
    [[ -n ${LOG_FILE:-} ]] || die '请设置 LOG_FILE'
    export WEB_BIND WEB_PORT DB_PORT DB_PASSWORD
}

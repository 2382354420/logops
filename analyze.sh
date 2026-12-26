#!/usr/bin/env bash
set -euo pipefail
base=$(cd -- "$(dirname -- "$0")" && pwd)
source "$base/conf/lib.bash"

usage() { echo '用法：./analyze.sh --log access.log[.gz] --top N --out 目录'; }
input='' top='' out=''
while (( $# )); do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --log|--top|--out)
            [[ $# -ge 2 && -n $2 && $2 != --* ]] || bad_args
            case $1 in
                --log) input=$2 ;;
                --top) top=$2 ;;
                --out) out=$2 ;;
            esac
            shift 2 ;;
        *) bad_args ;;
    esac
done
[[ -n $input && -n $out ]] || bad_args
number "$top" 1 10000 || bad_args
[[ -f $input && -r $input ]] || die "无法读取日志：$input"

export LC_ALL=C
mkdir -p -- "$out/history"
for file in report.md summary.csv; do
    [[ ! $input -ef $out/$file && ! -d $out/$file ]] || die "输出文件冲突：$out/$file"
done
exec 9>"$out/.analyze.lock"
flock -n 9 || die '该目录正在生成报表'
tmp=$(mktemp -d -- "$out/.build.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
read_log() {
    if [[ $input == *.gz ]]; then gzip -cd -- "$input"; else cat -- "$input"; fi
}

# 先聚合再排序，避免大日志反复扫描。
read_log | awk -v dir="$tmp" -f "$base/conf/metrics.awk" || die '分析失败，原报表已保留'
sort -k2,2nr -k1,1 "$tmp/urls" | sed -n "1,${top}p" > "$tmp/top"
sort "$tmp/status" > "$tmp/codes"
sort -k1,1 -k3,3nr -k2,2 "$tmp/errors" > "$tmp/details"
read -r total ips errors < "$tmp/counts"
{
    printf 'metric,key,value\r\n'
    printf 'requests,all,%s\r\nunique_ips,all,%s\r\nerrors_5xx,all,%s\r\n' "$total" "$ips" "$errors"
    awk '{printf "url,\"%s\",%s\r\n",$1,$2}' "$tmp/top"
    awk '{printf "status,%s,%s\r\n",$1,$2}' "$tmp/codes"
    awk '{printf "detail_5xx,\"%s %s\",%s\r\n",$1,$2,$3}' "$tmp/details"
    awk '{printf "hour,%s,%s\r\n",$1,$2}' "$tmp/hours"
} > "$tmp/summary.csv"

{
    printf '# 网站访问报告\n\n| 指标 | 数量 |\n| --- | ---: |\n'
    printf '| 总请求 | %s |\n| 独立 IP | %s |\n\n' "$total" "$ips"
    printf '## TOP %s URL\n\n| URL | 请求数 |\n| --- | ---: |\n' "$top"
    awk '{gsub(/[|]/,"%7C",$1);printf "| `%s` | %s |\n",$1,$2}' "$tmp/top"
    printf '\n## 状态码分布\n\n| HTTP | 请求数 |\n| --- | ---: |\n'
    awk '{printf "| %s | %s |\n",$1,$2}' "$tmp/codes"
    printf '\n## 5xx 明细\n\n共 %s 次，按状态码与 URL 汇总。\n\n' "$errors"
    printf '| 状态码 | URL | 次数 |\n| --- | --- | ---: |\n'
    awk '{gsub(/[|]/,"%7C",$2);printf "| %s | `%s` | %s |\n",$1,$2,$3}' "$tmp/details"
    printf '\n## 按小时请求趋势\n\n按日志本地时间汇总所有日期。\n\n| 小时 | 请求数 |\n| --- | ---: |\n'
    awk '{printf "| %s:00 | %s |\n",$1,$2}' "$tmp/hours"
} > "$tmp/report.md"

day=$(date +%F)
for file in report.md summary.csv; do
    chmod 644 "$tmp/$file"
    cp -- "$tmp/$file" "$tmp/archive"
    mv -fT -- "$tmp/archive" "$out/history/$day-$file"
    mv -fT -- "$tmp/$file" "$out/$file"
done
log "总请求 $total，独立 IP $ips，5xx $errors"
log "报告：$out/report.md 和 $out/summary.csv"

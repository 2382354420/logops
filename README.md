# LogOps 课程网站访问日志分析

用一份 Nginx 访问日志生成 Markdown 报告、Excel 可读的 CSV 和浏览器看板。仓库自带 10 万条模拟请求，首次使用无需准备业务数据。

## 快速开始

在 Ubuntu 22.04 上准备 Git、Bash、Docker Engine、支持 `up --wait` 的 Compose 插件及常用 Linux 工具。运行用户需要能直接执行 `docker ps`。**看板默认监听所有 IPv4 接口，无登录保护。部署前请在安全组或防火墙中将 TCP 8080 限制为可信来源。** 离线准备见下文。

```bash
git clone https://github.com/2382354420/logops.git && cd logops
./init.sh
./deploy.sh
```

在部署机器上打开 [访问概览](http://127.0.0.1:8080/)。远程浏览器访问 `http://<服务器公网IPv4>:8080/`，把尖括号和里面的文字换成实际地址。看到 **100,000 次请求、389 个独立 IP、3,391 次 5xx** 即为样例结果。点击「查看报告」或「下载 CSV」获取明细。`./check.sh` 可确认两个容器、端口和 HTTP 都正常。

使用云服务器时，入方向选择自定义 TCP，目的端口填 `8080`，来源填访问电脑的公网出口 IPv4 加 `/32`。请检查其他规则是否已向全网开放该端口。只需本机访问时，将 `.env` 中的 `WEB_BIND` 改为 `127.0.0.1` 并重新部署。已有 `.env` 会保留原配置。

在服务器运行 `curl -fsS http://127.0.0.1:8080/health`，返回 `ok` 表示本机 HTTP 检查通过。若更改了端口，请同步替换访问地址中的端口。无法直连时，可通过远程终端的文件管理下载并打开 `out/preview.html` 查看报表快照。更新快照需执行 `./maintain.sh report --verify-web` 后重新下载。

## 分析自己的日志

把日志复制到 `data/logs/` 下并另取文件名。仅生成报表时无需启动 Docker，下面这条命令可以单独运行。

```bash
./analyze.sh --log data/logs/access.log --top 10 --out out
head -n 22 out/report.md
head -n 14 out/summary.csv
```

三个参数均必填。`--log` 接受 common 或 combined 格式的普通文件及 `.gz`，`--top` 取 1 到 10000，`--out` 指定输出目录。分析路径按调用时的工作目录解析。请求目标以 `/` 或 `*` 开头，保留查询串。无效行会指出行号并中止，修正输入后重试。空日志输出零值。

- `report.md` 提供请求总数、独立 IP、热门 URL、状态码分布、按状态码与 URL 汇总的 5xx 明细、24 小时请求量。时段按日志本地小时跨天汇总，同频 URL 按字节序排列。
- `summary.csv` 有 `metric,key,value` 三列。用 Excel 打开或按 UTF-8 导入，按 `metric` 筛选。`hour` 表示小时，`detail_5xx` 表示状态码与 URL 的组合。
- 使用 `--out out` 会更新当前看板，重新点击「刷新数据」即可。单独试算请换其他输出目录。要同时更新数据库，请在 `.env` 修改 `LOG_FILE` 后执行 `./maintain.sh report`。

## 配置与日常操作

`./init.sh` 会生成权限为 600 的 `.env`，再次执行保留原文件。每行使用 `名称=值`，不要增加引号或行尾注释。端口冲突时修改 `WEB_PORT`，再运行 `./deploy.sh`。密码由系统随机生成。保留已有数据库卷时请保管原 `.env`，修改文件不会重设已初始化数据库的口令。

| 配置 | 用途 |
| --- | --- |
| `WEB_BIND`、`WEB_PORT` | 默认 `0.0.0.0:8080`，监听所有 IPv4 接口。浏览器使用服务器的实际地址 |
| `DB_PORT`、`DB_PASSWORD` | 数据库容器内部端口和初始口令，宿主机不发布数据库端口 |
| `DISK_LIMIT`、`MEM_LIMIT` | 使用率超过 80% 或 90% 时分别告警 |
| `HEALTH_TIMEOUT` | 默认最多等待 120 秒达到健康状态 |
| `LOG_FILE`、`TOP_N` | 部署和定时报表读取的日志及显示条数。相对路径从项目根目录开始 |

有 Make 时可以使用下表的快捷命令。所有脚本均支持 `--help`。成功返回 0，运行异常返回非零，参数错误返回 2。

| 目的 | 直接执行 | 快捷命令 |
| --- | --- | --- |
| 构建镜像 | `./init.sh && docker compose build web` | `make build` |
| 部署或更新 | `./deploy.sh` | `make up` |
| 巡检 | `./check.sh` | `make check` |
| 重算并保存当日快照 | `./maintain.sh report` | `make report` |
| 归档和清理 | `./maintain.sh rotate` | `make rotate` |
| 备份数据库 | `./maintain.sh backup` | `make backup` |
| 停止并移除容器，保留数据 | `docker compose down` | `make down` |

## 自动巡检与维护

先执行 `systemctl is-active cron`。用下面的命令输出本机任务，复制到部署用户的 `crontab -e` 中一次，保留其他任务。再用 `crontab -l` 检查。部署脚本不会改写用户的计划任务。

```bash
sed "s|__ROOT__|$PWD|g" conf/crontab.example
```

每 5 分钟巡检。每天 00:05 导出昨日 Web 和数据库容器日志，00:10 按 `LOG_FILE` 的**完整内容**重算，00:20 备份。需要单日指标时，将该配置指向当天要统计的文件。时间以主机时区为准。

- `data/logs/archive/` 和 `out/history/` 按文件名日期清理，仅保留当天及前六天。当前报表、原始日志和备份不会被轮转清理。Docker 原生日志另限每个容器 3 个文件，每个 10 MB。归档取自当时容器仍可读取的日志，重建前需要留存的日志请先导出。
- `out/alert.log` 记录异常。巡检与定时任务的标准输出和错误输出保存在 `out/history/` 下的日期日志中。
- PostgreSQL 使用 `pgdata` 命名卷保存每日指标和报表校验值。同一天重跑更新同一行。`docker compose down -v` 会删除数据库卷。

## 备份和恢复

```bash
./maintain.sh backup
file="data/backups/logops-$(date +%F).dump"
./maintain.sh restore --file "$file"
tail -n 1 data/backups/restore.log
```

`pg_dump` 备份整个 `logops` 数据库。同一天再备份会更新当天的文件。请成对保存 `.dump` 与 `.dump.verify`，并定期复制到其他存储。默认恢复到临时库，校验备份完整性与按日期排序的业务表内容，记录结果后删除临时库。需要保留副本时执行 `./maintain.sh restore --file "$file" --into restored_review`，目标必须是尚不存在的 `restored_` 前缀数据库。

## 检查与排障

```bash
docker compose config -q
docker compose ps
docker compose exec -T web whoami
./check.sh
```

两个服务应为 `healthy`，Web 运行用户为 `nginx`。部署失败时先看终端错误和 `docker compose logs --tail 30`。首次失败会清理本次容器并保留卷。有上一次成功部署时，脚本会尝试恢复已保存的镜像、配置和报表。修复源文件后重新部署。`data/run/` 存有本地回滚配置，请勿共享。

下列命令会短暂停止服务，只在测试环境执行。第二条应显示退出码 1，最后一条应通过。

```bash
docker stop "$(docker compose ps -q web)"
./check.sh; echo "exit=$?"
tail -n 3 out/alert.log
docker compose up -d --wait
./check.sh
```

若要手工复核样例，依次统计请求数、去重 IP 和 5xx。没有匹配时 `grep -c` 输出 0 并返回 1。

```bash
wc -l < data/logs/access.log
cut -d' ' -f1 data/logs/access.log | sort -u | wc -l
grep -cE '" 5[0-9]{2} ' data/logs/access.log
```

## 离线准备

提前在相同架构的联网主机准备镜像与仓库。在已克隆的目录中执行以下命令。

```bash
for image in nginx:stable-alpine nginx:stable postgres:16-alpine; do docker pull "$image"; done
docker save nginx:stable-alpine nginx:stable postgres:16-alpine | gzip > ../logops-linux-amd64.tar.gz
git bundle create ../logops.bundle HEAD main
```

将两个文件复制到离线的 x86-64 Linux 主机。在文件所在目录执行 `docker load -i logops-linux-amd64.tar.gz` 和 `git clone logops.bundle logops && cd logops`，再执行快速开始的后两条命令。

## 分工表

| 姓名 | 学号 | 角色 | 负责模块 |
| --- | --- | --- | --- |
| | | | |
| | | | |
| | | | |
| | | | |
| | | | |
| | | | |

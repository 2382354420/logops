BEGIN {
    OFS = "\t"
    n = split("urls status errors", files)
    for (i = 1; i <= n; i++)
        printf "" > (dir "/" files[i])
}
{
    split($4, t, ":")
    if (NF < 10 || $4 !~ /^\[[0-9][0-9]\/[A-Za-z]+\/[0-9]+:/ || length(t) != 4 ||
        t[3] !~ /^[0-5][0-9]$/ || t[4] !~ /^[0-5][0-9]$/ ||
        t[2] !~ /^(0[0-9]|1[0-9]|2[0-3])$/ ||
        $6 !~ /^"[A-Z]+$/ || $7 !~ /^(\/|[*])/ || $7 ~ /["`<>]/ ||
        $8 !~ /^HTTP\/[0-9.]+"$/ || $9 !~ /^[1-5][0-9][0-9]$/) {
        print "无效的访问日志，第 " NR " 行" > "/dev/stderr"
        exit 1
    }
    ips[$1] = 1
    urls[$7]++
    status[$9]++
    hours[t[2]+0]++
    if ($9 ~ /^5/) {
        errors++
        detail[$9, $7]++
    }
}
END {
    print NR, length(ips), errors+0 > (dir "/counts")
    for (u in urls) print u, urls[u] > (dir "/urls")
    for (s in status) print s, status[s] > (dir "/status")
    for (key in detail) {
        split(key, parts, SUBSEP)
        print parts[1], parts[2], detail[key] > (dir "/errors")
    }
    for (h=0; h<24; h++)
        printf "%02d\t%d\n", h, hours[h]+0 > (dir "/hours")
}

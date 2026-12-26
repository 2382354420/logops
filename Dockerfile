FROM nginx:stable AS baseline
ARG WEB_PORT
ENV WEB_PORT=${WEB_PORT}
COPY conf/nginx.conf /etc/logops/nginx.conf
COPY conf/dashboard.html /srv/index.html
USER nginx
EXPOSE ${WEB_PORT}
HEALTHCHECK --interval=5s --timeout=3s --retries=6 CMD curl -fsS "http://127.0.0.1:$WEB_PORT/health" || exit 1
ENTRYPOINT ["/bin/sh","-ec","sed \"s/__PORT__/$WEB_PORT/g\" /etc/logops/nginx.conf > /tmp/web.conf && exec nginx -c /tmp/web.conf -g 'daemon off;'"]

FROM nginx:stable-alpine AS build
RUN set -eu; \
    mkdir -p /rootfs/bin /rootfs/etc /rootfs/tmp /rootfs/usr/sbin /rootfs/var/log/nginx; \
    chmod 1777 /rootfs/tmp; \
    cp /usr/sbin/nginx /rootfs/usr/sbin/; \
    cp /bin/busybox /rootfs/bin/; \
    for app in sh sed wget whoami id cat ls; do ln -s busybox /rootfs/bin/$app; done; \
    for lib in $(ldd /usr/sbin/nginx | awk '/=>/ {print $3} $1 ~ /^\// {print $1}'); do \
        mkdir -p "/rootfs$(dirname "$lib")"; cp -L "$lib" "/rootfs$lib"; \
    done; \
    grep '^nginx:' /etc/passwd > /rootfs/etc/passwd; \
    grep '^nginx:' /etc/group > /rootfs/etc/group; \
    ln -s /dev/stderr /rootfs/var/log/nginx/error.log

FROM scratch AS web
ARG WEB_PORT
ENV WEB_PORT=${WEB_PORT}
COPY --from=build /rootfs/ /
COPY conf/nginx.conf /etc/logops/nginx.conf
COPY conf/dashboard.html /srv/index.html
USER nginx
EXPOSE ${WEB_PORT}
HEALTHCHECK --interval=5s --timeout=3s --retries=6 CMD wget -qO- "http://127.0.0.1:$WEB_PORT/health" || exit 1
ENTRYPOINT ["/bin/sh","-ec","sed \"s/__PORT__/$WEB_PORT/g\" /etc/logops/nginx.conf > /tmp/web.conf && exec nginx -c /tmp/web.conf -g 'daemon off;'"]

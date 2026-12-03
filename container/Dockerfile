# Hello-world container for Cisco Catalyst 9300X IOx app hosting.
# Base: Alpine 3.24.4, pinned by digest. Packages are upgraded at build
# time because the published image lags behind Alpine's security fixes.
FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

RUN apk upgrade --no-cache && apk add --no-cache busybox-extras git

COPY www/ /www/
COPY --chmod=0755 start.sh /start.sh

EXPOSE 8000

# start.sh prints a greeting to the app log, then serves /www on TCP 8000
# with BusyBox httpd from busybox-extras (foreground, so IOx sees the app as
# running). Use a script, not an inline "sh -c '...'" string: IOx re-quotes
# the command and breaks nested quotes, so the app exits at once.
ENTRYPOINT ["/start.sh"]

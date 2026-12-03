# Hello-world container for Cisco Catalyst 9300X IOx app hosting.
# Base: Alpine 3.24.4, pinned by digest. Packages are upgraded at build
# time because the published image lags behind Alpine's security fixes.
FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

RUN apk upgrade --no-cache && apk add --no-cache busybox-extras

COPY www/ /www/

EXPOSE 8000

# Prints a greeting to the app log, then serves /www on TCP 8000 with
# BusyBox httpd from busybox-extras (foreground, so IOx sees the app as running).
CMD ["/bin/sh", "-c", "echo 'Hello, World from Alpine on a Catalyst 9300X'; exec httpd -f -v -p 8000 -h /www"]

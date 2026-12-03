# Container track: the runtime for the endpoint-probe code bundles.
# Changes rarely (security patches, runtime fixes). The probe code and the
# endpoint list are shipped separately as code bundles; see code/.
# Base: Alpine 3.24.4, pinned by digest; packages upgraded at build time
# because the published image lags behind Alpine's security fixes.
FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

ARG APP_VERSION=dev
ENV APP_VERSION=$APP_VERSION
# Remote syslog for loader events, host:port (UDP). Empty = off. Set per
# deployment with app-hosting run-opts: -e SYSLOG_TARGET=192.168.100.10:5514
ENV SYSLOG_TARGET=""

# busybox-extras: httpd for the status pages.
RUN apk upgrade --no-cache && apk add --no-cache busybox-extras

COPY www/ /www/
COPY --chmod=0755 start.sh /start.sh
COPY --chmod=0755 loader.sh /usr/local/bin/loader.sh

EXPOSE 8000

# Use a script, not an inline "sh -c '...'" string: IOx re-quotes the
# command and breaks nested quotes, so the app exits at once.
ENTRYPOINT ["/start.sh"]

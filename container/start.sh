#!/bin/sh
# Container entrypoint (container track). Kept as a script, not an inline
# sh -c string, because IOx re-quotes CMD/ENTRYPOINT and breaks nested quotes.
# Starts httpd (status pages on :8000), then hands over to the code loader,
# which runs the code bundle selected by /config/code.version.
echo "hello-alpine ${APP_VERSION:-unknown} starting"
httpd -p 8000 -h /www
exec /usr/local/bin/loader.sh

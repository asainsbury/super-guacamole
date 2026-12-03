#!/bin/sh
# Container entrypoint. Kept as a script (not an inline sh -c string) because
# IOx re-quotes CMD/ENTRYPOINT arguments and breaks nested quotes.
# Starts the endpoint prober in the background, then serves /www (including
# status.txt) on TCP 8000 with BusyBox httpd in the foreground.
echo "Hello, World from Alpine on a Catalyst 9300X (hello-alpine ${APP_VERSION:-unknown})"
(sleep 2; exec /usr/local/bin/probe.sh loop) &
exec httpd -f -v -p 8000 -h /www

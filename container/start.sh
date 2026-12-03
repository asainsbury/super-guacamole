#!/bin/sh
# Container entrypoint. Kept as a script (not an inline sh -c string) because
# IOx re-quotes CMD/ENTRYPOINT arguments and breaks nested quotes.
echo "Hello, World from Alpine on a Catalyst 9300X"
exec httpd -f -v -p 8000 -h /www

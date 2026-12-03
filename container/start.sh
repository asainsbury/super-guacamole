#!/bin/sh
# Container entrypoint. Kept as a script (not an inline sh -c string) because
# IOx re-quotes CMD/ENTRYPOINT arguments and breaks nested quotes.
#
# Picks the web root, first match wins:
#   1. $GIT_DEST/$WEB_SUBDIR   when GIT_URL is set (cloned, or pulled if present)
#   2. $CONFIG_DIR/www         a host directory mounted with -v (scp'd files)
#   3. /www                    the page baked into the image
# httpd reads files on each request, so changed files are served at once.

CONFIG_DIR="${CONFIG_DIR:-/config}"
GIT_DEST="${GIT_DEST:-$CONFIG_DIR/repo}"
WEB_SUBDIR="${WEB_SUBDIR:-site/www}"
ROOT=/www

echo "Hello, World from Alpine on a Catalyst 9300X"

if [ -n "$GIT_URL" ]; then
    if [ -d "$GIT_DEST/.git" ]; then
        echo "git pull in $GIT_DEST"
        git -C "$GIT_DEST" pull --ff-only || echo "WARN: git pull failed"
    else
        echo "git clone $GIT_URL -> $GIT_DEST"
        git clone "$GIT_URL" "$GIT_DEST" || echo "WARN: git clone failed"
    fi
fi

if [ -n "$GIT_URL" ] && [ -d "$GIT_DEST/$WEB_SUBDIR" ]; then
    ROOT="$GIT_DEST/$WEB_SUBDIR"
elif [ -d "$CONFIG_DIR/www" ]; then
    ROOT="$CONFIG_DIR/www"
fi

echo "Serving $ROOT on :8000"
exec httpd -f -v -p 8000 -h "$ROOT"

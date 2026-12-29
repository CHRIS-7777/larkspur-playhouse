#!/bin/sh
# Image preparation, kept quiet on purpose.
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update >/dev/null
apt-get install -y --no-install-recommends libmojolicious-perl libdbd-sqlite3-perl libio-socket-ssl-perl ca-certificates tzdata >/dev/null 2>&1
rm -rf /var/lib/apt/lists/*
useradd --system --home-dir /srv/playhouse --shell /usr/sbin/nologin playhouse
mkdir -p /srv/data
chown playhouse:playhouse /srv/data

#!/bin/sh
# Restores the lab to its original data.
set -e
cd "$(dirname "$0")"
docker compose down -v
docker compose up -d
printf 'Starting'
i=0
until curl -fs -o /dev/null "http://127.0.0.1:${APP_PORT:-8120}/"; do
  i=$((i + 1)); [ "$i" -gt 60 ] && { echo ' timed out'; exit 1; }
  printf '.'; sleep 1
done
echo ' ready.'

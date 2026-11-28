#!/bin/sh
set -e
# Print a concise startup line (once) so it's clearly visible in container logs
TS=$(date -u '+%Y-%m-%d %H:%M:%S %z')
IMAGE_VERSION=${IMAGE_VERSION:-dev}
DOCKER_REPO_URL=${DOCKER_REPO_URL:-https://hub.docker.com/r/mrcaringi/yt2s3/tags}
printf "[%s] yt2s3 startup: version=%s repo=%s\n" "$TS" "$IMAGE_VERSION" "$DOCKER_REPO_URL" >&2

# --- Daily yt-dlp/pip auto-update (v2.8.1+) ---
# YouTube periodically breaks older yt-dlp extractor versions. This keeps
# pip and yt-dlp current without manual intervention. Enabled by default;
# disable with YTDLP_AUTO_UPDATE=false. Runs once per day at
# YTDLP_AUTO_UPDATE_HOUR_UTC (HH:MM, UTC, default 04:00). On success it
# sends SIGHUP to Gunicorn (PID 1, no --preload) so workers are replaced
# with new ones that re-import yt_dlp from disk — no container restart.
YTDLP_AUTO_UPDATE=${YTDLP_AUTO_UPDATE:-true}
YTDLP_AUTO_UPDATE_HOUR_UTC=${YTDLP_AUTO_UPDATE_HOUR_UTC:-04:00}
printf "[%s] yt2s3 auto-update config: YTDLP_AUTO_UPDATE=%s YTDLP_AUTO_UPDATE_HOUR_UTC=%s\n" "$TS" "$YTDLP_AUTO_UPDATE" "$YTDLP_AUTO_UPDATE_HOUR_UTC" >&2

auto_update_loop() {
    target_h=${YTDLP_AUTO_UPDATE_HOUR_UTC%:*}
    target_m=${YTDLP_AUTO_UPDATE_HOUR_UTC#*:}
    while true; do
        now_epoch=$(date -u '+%s')
        target_epoch=$(date -u -d "today ${target_h}:${target_m}" '+%s' 2>/dev/null)
        if [ -z "$target_epoch" ] || [ "$target_epoch" -le "$now_epoch" ]; then
            target_epoch=$(date -u -d "tomorrow ${target_h}:${target_m}" '+%s')
        fi
        sleep "$((target_epoch - now_epoch))"

        ts=$(date -u '+%Y-%m-%d %H:%M:%S %z')
        printf "[%s] yt2s3 auto-update: starting daily pip/yt-dlp update\n" "$ts" >&2
        if python -m pip install --upgrade pip >&2 \
            && python -m pip install --upgrade --force-reinstall 'yt-dlp[default]' >&2; then
            ts=$(date -u '+%Y-%m-%d %H:%M:%S %z')
            printf "[%s] yt2s3 auto-update: yt-dlp updated, reloading Gunicorn workers (SIGHUP)\n" "$ts" >&2
            kill -HUP 1
        else
            ts=$(date -u '+%Y-%m-%d %H:%M:%S %z')
            printf "[%s] yt2s3 auto-update: update FAILED, keeping current yt-dlp version\n" "$ts" >&2
        fi
    done
}

if [ "$YTDLP_AUTO_UPDATE" = "true" ]; then
    printf "[%s] yt2s3 auto-update: enabled, daily at %s UTC\n" "$TS" "$YTDLP_AUTO_UPDATE_HOUR_UTC" >&2
    auto_update_loop &
else
    printf "[%s] yt2s3 auto-update: disabled (YTDLP_AUTO_UPDATE=false)\n" "$TS" >&2
fi

# Exec Gunicorn (preserve args from Dockerfile style)
exec gunicorn --bind 0.0.0.0:5000 app:app --workers 2 --threads 4 --log-level info --capture-output --log-file - --access-logfile -

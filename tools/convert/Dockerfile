# ccm-convert with everything it needs: ffmpeg (DFPWM encoder), jq, yt-dlp
# (plus deno, which yt-dlp uses for YouTube) and spotdl.
#
#   docker build -t cc-music-convert tools/convert
#   docker run --rm -it -v "$PWD:/work" cc-music-convert "daft punk one more time"
#   docker run --rm -it -v "$PWD:/work" cc-music-convert      # a shell, for several runs
#
# Songs land in ./upload/drop-NNN/ on the host, owned by whoever owns the
# mounted folder (see entrypoint.sh). Published as ghcr.io/rumblefrog/cc-music-convert.
FROM python:3.12-slim-trixie

# CI passes the current week (e.g. 2026-49) here, so every layer below is
# rebuilt once a week: yt-dlp has to keep up with YouTube changes.
ARG REFRESH=manual

# ffmpeg 5.0+ has the DFPWM encoder (Debian trixie ships 7.x). tini passes
# Ctrl-C and docker stop on to the script and the ffmpeg it is running, so the
# script can clean up its temp folder on the way out.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg jq tini \
 && rm -rf /var/lib/apt/lists/* \
 && ffmpeg -hide_banner -encoders 2>/dev/null | grep -q dfpwm

# Latest yt-dlp and spotdl at build time. deno is the JavaScript runtime
# yt-dlp needs to get YouTube's audio formats.
ENV VIRTUAL_ENV=/opt/venv PATH=/opt/venv/bin:$PATH
RUN python -m venv /opt/venv \
 && pip install --no-cache-dir --upgrade pip \
 && pip install --no-cache-dir "yt-dlp[default,deno]" spotdl \
 && yt-dlp --version && spotdl --version && deno --version

COPY --chmod=755 ccm-convert.sh /usr/local/bin/ccm-convert
COPY --chmod=755 entrypoint.sh /usr/local/bin/ccm-entrypoint
COPY --chmod=644 banner.txt /etc/ccm-banner.txt

# HOME is where yt-dlp and spotdl keep their caches and config. It must be
# writable by any user, since the converter runs as the host user.
ENV HOME=/tmp/home LANG=C.UTF-8 PYTHONDONTWRITEBYTECODE=1
WORKDIR /work
# With no arguments (and -it) you get a shell to run ccm-convert from as often
# as you like; arguments are passed to ccm-convert.
ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/bin/ccm-entrypoint"]

FROM book-shelf-bridge-ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends python3 ca-certificates rclone && rm -rf /var/lib/apt/lists/*
COPY zlib /usr/local/bin/zlib
COPY app /app
COPY web /app/web
RUN mkdir -p /config /books && chmod 700 /config /books
ENTRYPOINT ["python3", "/app/server.py"]

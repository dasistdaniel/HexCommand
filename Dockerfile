# HexCommand-Spielserver (ohne Grafik). Bauen und starten: siehe docker-compose.yml / README.md
FROM debian:bookworm-slim

ARG GODOT_VERSION=4.8
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates wget unzip libfontconfig1 \
 && rm -rf /var/lib/apt/lists/* \
 && wget -q "https://github.com/godotengine/godot-builds/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip" -O /tmp/godot.zip \
 && unzip -q /tmp/godot.zip -d /tmp/godot \
 && mv /tmp/godot/Godot_v${GODOT_VERSION}-stable_linux.x86_64 /usr/local/bin/godot \
 && rm -rf /tmp/godot /tmp/godot.zip \
 && useradd -m -u 1000 hex \
 && mkdir /app && chown hex:hex /app

WORKDIR /app
COPY --chown=hex:hex project.godot build.tx[t] ./
COPY --chown=hex:hex bin ./bin
COPY --chown=hex:hex scenes ./scenes
COPY --chown=hex:hex scripts ./scripts
USER hex
# Klassen registrieren (.godot-Cache), damit der Server sofort startet
RUN godot --headless --path /app --import > /tmp/import.log 2>&1; test -f /app/.godot/global_script_class_cache.cfg || (cat /tmp/import.log; exit 1)

ENV HEX_PORT=7777 HEX_NAME="HexCommand-Server"
EXPOSE 7777/udp
CMD ["sh", "-c", "exec godot --headless --path /app -- --server --port=${HEX_PORT} --name=\"${HEX_NAME}\""]

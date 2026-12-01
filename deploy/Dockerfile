# The game server image: Godot running the project from source, so no export
# templates are needed. deploy/deploy.sh (on the Mac) and
# .github/workflows/release.yml build it for linux/amd64.

# From deploy/build.env, as a build arg.
FROM debian:bookworm-slim
ARG GODOT_VERSION
RUN apt-get update \
	&& apt-get install -y --no-install-recommends ca-certificates curl unzip libfontconfig1 \
	&& curl -fsSL -o /tmp/godot.zip \
		"https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip" \
	&& unzip /tmp/godot.zip -d /tmp \
	&& mv /tmp/Godot_v${GODOT_VERSION}-stable_linux.x86_64 /usr/local/bin/godot \
	&& rm /tmp/godot.zip \
	&& apt-get purge -y curl unzip && apt-get autoremove -y && rm -rf /var/lib/apt/lists/*

RUN useradd --system --create-home game
COPY deploy/entrypoint.sh /usr/local/bin/entrypoint
COPY --chown=game game/ /app/game/
USER game
RUN godot --headless --path /app/game --import

# GAME_PORT in game/net/protocol.gd; reached only on the Compose network.
EXPOSE 9081/tcp
ENTRYPOINT ["entrypoint"]

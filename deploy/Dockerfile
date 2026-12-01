# The production image: the relay, the game server (Godot .NET running the
# project from source, so no export templates are needed) and the web export.
# deploy/deploy.sh (on the Mac) and .github/workflows/release.yml build it
# for linux/amd64, after deploy/export-web.sh has filled deploy/web.

# All versions come from deploy/build.env, as build args.
ARG GO_VERSION
ARG DOTNET_MAJOR

# The relay is cross-compiled natively; only the final stage is emulated.
FROM --platform=$BUILDPLATFORM golang:${GO_VERSION} AS relay
ARG TARGETOS TARGETARCH
WORKDIR /src
COPY relay/go.mod relay/go.sum ./
RUN go mod download
COPY relay/ ./
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -o /relay .

# C# assemblies are IL (architecture-neutral), so build natively in the SDK stage.
FROM --platform=$BUILDPLATFORM mcr.microsoft.com/dotnet/sdk:${DOTNET_MAJOR}-bookworm-slim AS dotnet-build
WORKDIR /src
COPY Directory.Build.props .editorconfig ./
COPY sim-core/ sim-core/
COPY game/PartyQuest.csproj game/
COPY game/server/ game/server/
RUN dotnet build game/PartyQuest.csproj -c Release

FROM mcr.microsoft.com/dotnet/runtime:${DOTNET_MAJOR}-bookworm-slim
ARG GODOT_VERSION
RUN apt-get update \
	&& apt-get install -y --no-install-recommends ca-certificates curl unzip libfontconfig1 \
	&& curl -fsSL -o /tmp/godot.zip \
		"https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_mono_linux_x86_64.zip" \
	&& unzip /tmp/godot.zip -d /opt \
	&& ln -s "/opt/Godot_v${GODOT_VERSION}-stable_mono_linux_x86_64/Godot_v${GODOT_VERSION}-stable_mono_linux_x86_64" /usr/local/bin/godot \
	&& rm /tmp/godot.zip \
	&& apt-get purge -y curl unzip && apt-get autoremove -y && rm -rf /var/lib/apt/lists/*

RUN useradd --system --create-home game && mkdir -p /data/acme && chown game /data/acme
COPY --from=relay /relay /usr/local/bin/relay
COPY deploy/entrypoint.sh /usr/local/bin/entrypoint
COPY --chown=game deploy/web/ /app/web/
COPY --chown=game game/ /app/game/
# Running from source, Godot loads project assemblies from .godot/mono/temp/bin/Debug.
COPY --from=dotnet-build --chown=game /src/game/.godot/mono/temp/bin/Release/ /app/game/.godot/mono/temp/bin/Debug/
USER game
RUN godot --headless --path /app/game --import

# entrypoint.sh's ports; compose.yaml maps 443 and 80 to them.
EXPOSE 8443/udp 8443/tcp 8080/tcp
ENTRYPOINT ["entrypoint"]

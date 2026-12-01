# The relay image: one static Go program plus the compressed web export, no
# shell. deploy/deploy.sh (on the Mac) and .github/workflows/release.yml build
# it for linux/amd64, after deploy/export-web.sh has filled deploy/web.

# From deploy/build.env, as a build arg.
ARG GO_VERSION

# Cross-compiled natively, like the backend.
FROM --platform=$BUILDPLATFORM golang:${GO_VERSION} AS build
ARG TARGETOS TARGETARCH
WORKDIR /src
COPY relay/go.mod relay/go.sum ./
RUN go mod download
COPY relay/ ./
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -o /out/usr/local/bin/relay . \
	&& mkdir -p /out/data/acme /out/tmp

FROM gcr.io/distroless/static-debian12:nonroot
# /data/acme holds the Let's Encrypt certificate (a volume, which gets this
# ownership when it is first made); /tmp holds the start marker, which must
# not outlive the container. deploy/compose.yaml sets both paths.
COPY --from=build --chown=nonroot:nonroot /out/ /
COPY --chown=nonroot:nonroot deploy/web/ /app/web/
USER nonroot
# Unprivileged ports; compose.yaml maps 443 and 80 to them.
EXPOSE 8443/udp 8443/tcp 8080/tcp
ENTRYPOINT ["/usr/local/bin/relay"]

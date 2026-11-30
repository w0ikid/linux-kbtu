# syntax=docker/dockerfile:1
# Multi-stage, multi-arch build. The Go compiler runs on the build machine's
# platform and cross-compiles for TARGETARCH, so no QEMU is needed for
# linux/amd64 + linux/arm64.
FROM --platform=$BUILDPLATFORM golang:1.23-alpine AS build
ARG TARGETOS TARGETARCH
ARG VERSION=dev
WORKDIR /src
COPY go.mod ./
COPY main.go ./
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags "-s -w -X main.version=${VERSION}" -o /out/sis5-hello .

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/sis5-hello /sis5-hello
EXPOSE 8080
USER nonroot:nonroot
HEALTHCHECK NONE
ENTRYPOINT ["/sis5-hello"]

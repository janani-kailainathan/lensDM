# syntax=docker/dockerfile:1
#
# Production image. Cgo is required: the Thirukanitham and Western engines
# link the vendored Astronomy Engine C library (internal/astrology/ephem).
# The binary is linked statically against musl, so the runtime stage is
# `scratch` plus CA certificates (for R2/Postgres TLS). Ephemeris data is
# compiled into astronomy.c and time zones are embedded via time/tzdata, so
# no data files need copying.

FROM golang:1.26-alpine AS build
RUN apk add --no-cache gcc musl-dev ca-certificates
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
ENV CGO_ENABLED=1
ARG VERSION=unknown
RUN go build -trimpath \
      -ldflags "-s -w -X main.version=$VERSION -linkmode external -extldflags '-static'" \
      -o /out/api ./cmd/api

FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /out/api /api
USER 65534:65534
EXPOSE 8080
ENTRYPOINT ["/api"]

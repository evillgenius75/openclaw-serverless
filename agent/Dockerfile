# Base OpenClaw gateway image — change tag as needed
# Pull the OpenClaw gateway base image from GHCR or your own registry.
# See https://openclaw.rocks for available tags.
# Pin to a recent gateway image with google-vertex + metadata-server ADC support.
# Update periodically — see https://github.com/openclaw/openclaw/releases
ARG BASE_IMAGE=ghcr.io/openclaw-rocks/openclaw-gateway:latest
FROM ${BASE_IMAGE}

USER root

# git is needed to fetch shared skills repo at startup
RUN apt-get update && \
    apt-get install -y --no-install-recommends git ca-certificates && \
    rm -rf /var/lib/apt/lists/*

COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

USER 1000
EXPOSE 8080

ENTRYPOINT ["/entrypoint.sh"]

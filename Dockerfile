# Pinned, Alpine-based NGINX image (stable 1.30 branch, "slim" variant: ~19 MB).
FROM nginx:1.30.9-alpine-slim

# Git commit SHA injected by CI (docker build --build-arg BUILD_SHA=$GITHUB_SHA).
ARG BUILD_SHA=dev

LABEL org.opencontainers.image.title="devops-intern-final" \
      org.opencontainers.image.description="Static NGINX app for the DevOps intern final assessment" \
      org.opencontainers.image.source="https://github.com/ishimwejeanluc/devops-intern-final" \
      org.opencontainers.image.revision="${BUILD_SHA}"

# Replace the main config and remove the default server (it listens on port 80).
COPY app/nginx.conf /etc/nginx/nginx.conf
RUN rm -f /etc/nginx/conf.d/default.conf

# Copy the site and stamp the build identifier into the page. Files stay
# root-owned: the server only needs read access to its content.
COPY app/index.html /usr/share/nginx/html/index.html
RUN sed -i "s/__BUILD_SHA__/${BUILD_SHA}/" /usr/share/nginx/html/index.html

# Drop root: everything from here on, including the running server, runs as
# the image's "nginx" user. Numeric IDs let runtimes verify it is not root.
USER 101:101

EXPOSE 8080

# Busybox wget is included in the base image; curl is not. Exec form: no shell
# needed. wget exits non-zero on connection errors and non-2xx responses.
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8080/healthz"]

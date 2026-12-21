# {{app}} {{version}} app image, built by build-images.sh on the build machine.
FROM rocker/r-ver:{{r_version}}
RUN apt-get update && apt-get install -y --no-install-recommends \
      libpq-dev libssl-dev libcurl4-openssl-dev libxml2-dev zlib1g-dev libuv1-dev libsodium-dev postgresql-client curl \
    && rm -rf /var/lib/apt/lists/*
# CRAN packages first: this layer is reused while their versions stay the same,
# so a new app or BrassDB release does not compile duckdb or RPostgres again.
COPY r-packages/src /tmp/r-packages/src
COPY r-packages/install.R /tmp/r-packages/install.R
RUN Rscript /tmp/r-packages/install.R /tmp/r-packages --cran-only && rm -rf /tmp/r-packages
COPY r-packages /tmp/r-packages
RUN Rscript /tmp/r-packages/install.R /tmp/r-packages && rm -rf /tmp/r-packages
WORKDIR /srv/{{app}}
COPY app ./app
COPY scripts ./scripts
ENV BRASS_APP_DIR=/srv/{{app}}/app HOST=0.0.0.0 PORT=3838
EXPOSE 3838
HEALTHCHECK --interval=30s --timeout=5s --start-period=90s CMD curl -fsS http://127.0.0.1:3838/ >/dev/null || exit 1
CMD ["Rscript", "scripts/run_app.R"]

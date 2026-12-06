FROM haproxy:2.8
USER root
RUN apt-get update && apt-get install -y --no-install-recommends postgresql-client \
    && rm -rf /var/lib/apt/lists/*
COPY pg_primary_check.sh /usr/local/bin/pg_primary_check.sh
COPY haproxy.cfg /usr/local/etc/haproxy/haproxy.cfg
RUN chmod +x /usr/local/bin/pg_primary_check.sh

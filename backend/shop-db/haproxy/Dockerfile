FROM rockylinux:9

RUN dnf install -y haproxy postgresql && dnf clean all

COPY pg_primary_check.sh /usr/local/bin/pg_primary_check.sh
COPY haproxy.cfg /usr/local/etc/haproxy/haproxy.cfg
RUN chmod +x /usr/local/bin/pg_primary_check.sh

EXPOSE 5000 8404

CMD ["haproxy", "-f", "/usr/local/etc/haproxy/haproxy.cfg"]

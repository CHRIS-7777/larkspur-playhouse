FROM debian:bookworm-slim
COPY app/setup.sh /tmp/setup.sh
RUN sh /tmp/setup.sh && rm /tmp/setup.sh
COPY app /srv/playhouse
RUN rm /srv/playhouse/setup.sh && chmod -R a+rX,go-w /srv/playhouse && chmod +x /srv/playhouse/start.sh
USER playhouse
WORKDIR /srv/playhouse
VOLUME /srv/data
EXPOSE 8080
CMD ["/srv/playhouse/start.sh"]

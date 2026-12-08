#####################################################################
#                            Build Stage                            #
#####################################################################
FROM docker.io/hugomods/hugo:0.163.3 AS builder

WORKDIR /src
COPY . .

# Build site with minification
RUN hugo --minify

# Set the fallback 404 page if defaultContentLanguageInSubdir is enabled,
# please replace the `en` with your default language code.
# RUN cp ./public/en/404.html ./public/404.html

#####################################################################
#                            Final Stage                            #
#####################################################################
FROM docker.io/caddy:2.11.4-alpine@sha256:5f5c8640aae01df9654968d946d8f1a56c497f1dd5c5cda4cf95ab7c14d58648

# Create non-root user
RUN adduser -D -H -s /sbin/nologin -u 1000 caddy

COPY --from=builder /src/public /usr/share/caddy

# Caddyfile: serve static files, port 8080, proper MIME types built-in
RUN printf ':8080 {\n\troot * /usr/share/caddy\n\tfile_server\n\tlog {\n\t\toutput discard\n\t}\n}\n' > /etc/caddy/Caddyfile

RUN chown -R caddy:caddy /usr/share/caddy /etc/caddy

USER caddy

EXPOSE 8080

ENTRYPOINT ["caddy", "run", "--config", "/etc/caddy/Caddyfile", "--adapter", "caddyfile"]

# tag-test 1 (2026-12-08): #468 sha-tag build trigger (inert comment)

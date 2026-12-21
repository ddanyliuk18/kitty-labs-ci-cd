# Catshop, lab 3. The same app as labs 1 and 2, and the same image, kept from lab 2.
#
#   docker build -t catshop:dev lab-03 && docker run --rm -p 8080:8080 catshop:dev
#
# The pipeline adds org.opencontainers.image.revision at build time (--label), because
# only the pipeline knows which commit it is building.
#
# THE ORDER IS THE CACHE. A layer's cache key includes every layer above it, so the
# file that changes on every commit (app.py) is copied as late as possible. The
# requirements are copied and installed first. Their layers stay valid until
# requirements.txt itself changes: an edit to app.py rebuilds two small layers and
# reuses the pip install.

# ── builder: installs the dependencies; only /opt/deps leaves this stage ─────────────
FROM python:3.12-slim@sha256:191083cdf6c7bda8c76158983163ead5d5cf7b77cf3033e805bb0f5296f51b4b AS builder

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --no-compile --target /opt/deps -r requirements.txt

# ── runtime ───────────────────────────────────────────────────────────────────────────
FROM python:3.12-slim@sha256:191083cdf6c7bda8c76158983163ead5d5cf7b77cf3033e805bb0f5296f51b4b AS runtime

WORKDIR /app
COPY --from=builder /opt/deps /opt/deps
ENV PYTHONPATH=/opt/deps \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1
# Nothing installs packages at runtime, so pip is attack surface with no use.
RUN python -m pip uninstall -y pip
# The counter lives in /data (COUNTER_FILE's default) when there is no DATABASE_URL.
RUN mkdir -p /data && chown 10001:10001 /data
# The source, last: the only layer an ordinary commit invalidates.
COPY app.py .
USER 10001:10001
EXPOSE 8080
# As PID 1, python has no SIGTERM handler and the kernel ignores signals a PID 1 does
# not handle, so `docker stop` waited and then SIGKILLed it (exit 137, measured in
# lab 2). SIGINT is handled: it raises KeyboardInterrupt and the server stops cleanly.
STOPSIGNAL SIGINT
CMD ["python", "app.py"]

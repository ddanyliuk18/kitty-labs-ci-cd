# Catshop, lab 2. Carried over from lab 1: the app and its dependencies are the same.
#
#   docker build -t catshop:dev . && docker run --rm -p 8080:8080 catshop:dev
#
# The pipeline adds org.opencontainers.image.revision at build time (--label), because
# only the pipeline knows which commit it is building.

# ── builder: installs the dependencies; only /opt/deps leaves this stage ─────────────
FROM python:3.12-slim@sha256:191083cdf6c7bda8c76158983163ead5d5cf7b77cf3033e805bb0f5296f51b4b AS builder

WORKDIR /app
# Requirements before the source: this layer is reused until requirements.txt changes,
# so an edit to app.py never reinstalls the dependencies.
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
COPY app.py .
# The counter lives in /data (COUNTER_FILE's default); it is the one writable place.
RUN mkdir -p /data && chown 10001:10001 /data
USER 10001:10001
EXPOSE 8080
# As PID 1, python has no SIGTERM handler and the kernel ignores signals a PID 1 does
# not handle, so `docker stop` waited and then SIGKILLed it (exit 137, measured).
# SIGINT is handled: it raises KeyboardInterrupt and the server stops cleanly.
STOPSIGNAL SIGINT
CMD ["python", "app.py"]

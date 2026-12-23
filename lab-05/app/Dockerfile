# Catshop, lab 5. ONE image, built once by the pipeline, deployed twice.
#
#   docker build --build-arg GIT_SHA=$(git rev-parse HEAD) -t catshop:dev lab-05/app
#
# Nothing in here knows which environment it will run in. APP_ENV, the greeting,
# the secret and the database URL all arrive at run time from the environment;
# the only thing baked in is GIT_SHA, because a version that can be changed
# without rebuilding is not telling you which code is running.
#
# THE ORDER IS THE CACHE (kept from labs 2 and 3): requirements first, app.py
# last, so an ordinary commit rebuilds two small layers and reuses pip install.

# ── builder: installs the dependencies; only /opt/deps leaves this stage ─────
FROM python:3.12-slim@sha256:191083cdf6c7bda8c76158983163ead5d5cf7b77cf3033e805bb0f5296f51b4b AS builder

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --no-compile --target /opt/deps -r requirements.txt

# ── runtime ───────────────────────────────────────────────────────────────────
FROM python:3.12-slim@sha256:191083cdf6c7bda8c76158983163ead5d5cf7b77cf3033e805bb0f5296f51b4b AS runtime

WORKDIR /app
COPY --from=builder /opt/deps /opt/deps
ENV PYTHONPATH=/opt/deps \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1
# Nothing installs packages at run time, so pip is attack surface with no use.
RUN python -m pip uninstall -y pip

# The source, last: the only layer an ordinary commit invalidates.
COPY app.py .

# The commit this image was built from. ARG after the COPY so a new commit does
# not invalidate the cached layers above it; ENV so app.py can read it.
ARG GIT_SHA=unknown
ENV GIT_SHA=${GIT_SHA}
LABEL org.opencontainers.image.revision=${GIT_SHA}

USER 10001:10001
EXPOSE 8080
# As PID 1, python has no SIGTERM handler, so `docker stop` waits 10 s and then
# SIGKILLs (exit 137, measured in lab 2). SIGINT is handled: it raises
# KeyboardInterrupt and the server stops at once.
STOPSIGNAL SIGINT
# Liveness for `docker ps` and for Terraform's `wait = true`. No curl in the
# slim image; python is already here.
HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=6 \
  CMD ["python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=2).status == 200 else 1)"]
CMD ["python", "app.py"]

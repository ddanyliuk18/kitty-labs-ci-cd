FROM python:3.12-slim@sha256:191083cdf6c7bda8c76158983163ead5d5cf7b77cf3033e805bb0f5296f51b4b AS builder

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --no-compile --target /opt/deps -r requirements.txt

FROM python:3.12-slim@sha256:191083cdf6c7bda8c76158983163ead5d5cf7b77cf3033e805bb0f5296f51b4b AS runtime

WORKDIR /app
COPY --from=builder /opt/deps /opt/deps
ENV PYTHONPATH=/opt/deps
ENV PYTHONDONTWRITEBYTECODE=1
RUN python -m pip uninstall -y pip
COPY app.py .
EXPOSE 8080
RUN mkdir -p /data && chown 10001:10001 /data
USER 10001:10001
CMD ["python", "app.py"]
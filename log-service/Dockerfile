FROM python:3.12-slim AS base

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .
COPY release_history.md .

# ---- unit tests: a failing test fails the image build ----
FROM base AS test
RUN pip install --no-cache-dir pytest
COPY tests/ tests/
RUN python -m pytest -q tests && touch /tmp/tests-passed

# ---- runtime image (no pytest inside) ----
FROM base
COPY --from=test /tmp/tests-passed /tmp/tests-passed

EXPOSE 5000

CMD ["sh", "-c", "gunicorn --bind 0.0.0.0:${PORT:-5000} app:app"]
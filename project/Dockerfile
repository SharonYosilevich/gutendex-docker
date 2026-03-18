# =============================================================
# Stage 1: Builder
# python:3.9-alpine AS builder (~50MB vs ~125MB של slim)
# =============================================================
FROM python:3.9-alpine AS builder

# Alpine משתמשת ב-apk (לא apt-get) ו-musl libc (לא glibc).
# musl-dev: headers של libc ל-alpine (שקול ל-libc6-dev ב-Debian).
# gcc: לקומפילציית psycopg2 (C extension).
# postgresql-dev: headers של libpq (שקול ל-libpq-dev ב-Debian).
RUN apk add --no-cache gcc musl-dev postgresql-dev

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

WORKDIR /app
COPY requirements.txt .

# --no-compile: לא מייצר .pyc בזמן install (~15MB חיסכון).
# הניקוי בסוף: מסיר cache/__pycache__/dist-info/tests מה-venv לפני העתקה.
RUN pip install --no-cache-dir --no-compile -r requirements.txt && \
    pip install --no-cache-dir --no-compile "gunicorn==20.1.0" && \
    find /opt/venv -type d -name '__pycache__' -exec rm -rf {} + 2>/dev/null || true && \
    find /opt/venv -type d -name '*.dist-info' -exec rm -rf {} + 2>/dev/null || true && \
    find /opt/venv -type d -name 'tests'       -exec rm -rf {} + 2>/dev/null || true
# ⚠️  לא מוחקים תיקיות בשם 'test' (singular)!
# django/test/ הוא מודול ליבה שrest_framework משתמש בו בruntime:
#   rest_framework/renderers.py → from django.test.client import encode_multipart


# =============================================================
# Stage 2: Final
# base קטן: ~50MB vs ~125MB של python:3.9-slim
# =============================================================
FROM python:3.9-alpine

# libpq: runtime library של PostgreSQL (alpine equivalent של libpq5 ב-Debian).
# tar + rsync: נדרשים ל-updatecatalog.py (שורות 263, 291).
# Alpine's tar מקומפל עם libbz2 - תומך bz2 בלי binary חיצוני.
RUN apk add --no-cache libpq tar rsync

# Alpine: adduser שונה מ-Debian:
# -D = no password, -u = UID (שקול ל-useradd --create-home --uid 1000)
RUN adduser -D -u 1000 appuser

RUN mkdir -p /var/www/gutendex/static /var/www/gutendex/media && \
    chown -R appuser:appuser /var/www/gutendex

COPY --from=builder /opt/venv /opt/venv

WORKDIR /app
COPY --chown=appuser:appuser . .
RUN chmod +x ./entrypoint.sh

ENV PATH="/opt/venv/bin:$PATH"
ENV PYTHONPATH=/app
ENV DJANGO_SETTINGS_MODULE=gutendex.settings
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

USER appuser
EXPOSE 8000
ENTRYPOINT ["./entrypoint.sh"]

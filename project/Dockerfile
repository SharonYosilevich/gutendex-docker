# =============================================================
# Stage 1: Builder
# מתקין תלויות Python כולל כלי קומפילציה (gcc, libpq-dev).
# הstage הזה גדול - לא נשלח לproduction.
# =============================================================
FROM python:3.9-slim AS builder

# gcc + libpq-dev נדרשים כדי לקמפל psycopg2==2.8.6 (C extension).
# בלי gcc תקבלי שגיאת "could not build wheels for psycopg2".
RUN apt-get update && apt-get install -y \
    gcc \
    libpq-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# מעתיקים requirements.txt לפני שאר הקוד - Docker layer caching:
# אם requirements.txt לא השתנה, pip install לא ירוץ שוב.
COPY requirements.txt .
RUN pip install --no-cache-dir --user -r requirements.txt && \
    pip install --no-cache-dir --user "gunicorn==20.1.0"
# gunicorn: production WSGI server. לא ב-requirements.txt המקורי
# כי המקור הניח שרצים עם manage.py runserver (development).


# =============================================================
# Stage 2: Final - image ריצה קטן
# רק מה שצריך להרצה - בלי gcc, בלי libpq-dev.
# =============================================================
FROM python:3.9-slim

# libpq5: runtime library שpsycopg2 צריך כדי לדבר עם Postgres.
# tar + rsync: נדרשים ל-updatecatalog command (ראי updatecatalog.py שורות 263-303).
RUN apt-get update && apt-get install -y \
    libpq5 \
    tar \
    rsync \
    && rm -rf /var/lib/apt/lists/*

# יצירת user לא-root - security best practice.
# אם מישהו פורץ לאפליקציה, הוא מקבל הרשאות appuser בלבד.
RUN useradd --create-home --uid 1000 appuser

# יצירת תיקיות static ו-media לפני ש-appuser עולה.
# חיוני: Docker מעתיק ownership של התיקייה ל-volume בפעם הראשונה.
# בלי זה, collectstatic ייכשל עם "Permission denied".
RUN mkdir -p /var/www/gutendex/static /var/www/gutendex/media && \
    chown -R appuser:appuser /var/www/gutendex

WORKDIR /app

# מעתיקים Python packages מה-builder (לא מתקינים מחדש!).
# --from=builder קורא מהstage הקודם.
COPY --from=builder /root/.local /home/appuser/.local

# מעתיקים את כל קוד הפרויקט עם ownership נכון.
COPY --chown=appuser:appuser . .

# entrypoint.sh חייב להיות executable כדי שניתן יהיה להריץ אותו ישירות.
# Windows שומר קבצים בלי permission bits - RUN chmod מתקן את זה.
RUN chmod +x ./entrypoint.sh

# Python environment variables:
# PYTHONDONTWRITEBYTECODE: לא יוצר קבצי .pyc (מנקה את ה-image)
# PYTHONUNBUFFERED: לוגים מופיעים מיד ב-docker logs (בלי buffer)
ENV PATH=/home/appuser/.local/bin:$PATH
ENV PYTHONPATH=/app
ENV DJANGO_SETTINGS_MODULE=gutendex.settings
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

USER appuser

EXPOSE 8000

ENTRYPOINT ["./entrypoint.sh"]

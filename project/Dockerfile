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

# יוצרים virtualenv ב-/opt/venv.
# venv = סביבה Python מבודדת ועצמאית שניתן להעתיק בשלמותה.
# זו הדרך הנכונה והאמינה ביותר לmulti-stage builds:
# במקום --user (שתלוי בהגדרות ה-user ובPATH), venv הוא תיקייה אחת שמכילה הכל.
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

WORKDIR /app

# מעתיקים requirements.txt לפני שאר הקוד - Docker layer caching:
# אם requirements.txt לא השתנה, pip install לא ירוץ שוב.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt && \
    pip install --no-cache-dir "gunicorn==20.1.0"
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
    bzip2 \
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

# מעתיקים את ה-venv השלם מה-builder - זה כולל את כל הpackages.
# /opt/venv הוא תיקייה עצמאית עם Python + כל הpackages בפנים.
COPY --from=builder /opt/venv /opt/venv

WORKDIR /app

# מעתיקים את כל קוד הפרויקט עם ownership נכון.
COPY --chown=appuser:appuser . .

# entrypoint.sh חייב להיות executable כדי שניתן יהיה להריץ אותו ישירות.
# Windows שומר קבצים בלי permission bits - RUN chmod מתקן את זה.
RUN chmod +x ./entrypoint.sh

# Python environment variables:
# PATH: /opt/venv/bin קודם - Python ישתמש ב-venv ולא ב-system Python.
# PYTHONDONTWRITEBYTECODE: לא יוצר קבצי .pyc
# PYTHONUNBUFFERED: לוגים מופיעים מיד ב-docker logs (בלי buffer)
ENV PATH="/opt/venv/bin:$PATH"
ENV PYTHONPATH=/app
ENV DJANGO_SETTINGS_MODULE=gutendex.settings
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

USER appuser

EXPOSE 8000

ENTRYPOINT ["./entrypoint.sh"]

#!/bin/bash
# set -e: אם פקודה כלשהי נכשלת, הסקריפט עוצר מיד.
# בלי זה, הסקריפט ימשיך גם אחרי שגיאה ועלול להפעיל gunicorn עם DB שבור.
set -e

echo "============================================"
echo "=== Step 1: Waiting for database        ==="
echo "============================================"
# depends_on עם service_healthy בודק שהcontainer עלה,
# אבל Postgres לוקח עוד כמה שניות לקבל חיבורים.
# הloop הזה בודק חיבור אמיתי עם psycopg2.
until python -c "
import psycopg2, os, sys
try:
    conn = psycopg2.connect(
        host=os.environ['DATABASE_HOST'],
        dbname=os.environ['DATABASE_NAME'],
        user=os.environ['DATABASE_USER'],
        password=os.environ['DATABASE_PASSWORD'],
        port=os.environ.get('DATABASE_PORT', '5432')
    )
    conn.close()
except psycopg2.OperationalError:
    sys.exit(1)
"; do
    echo "  DB not ready yet, retrying in 2s..."
    sleep 2
done
echo "  Database is ready!"

echo "============================================"
echo "=== Step 2: Running migrations          ==="
echo "============================================"
# migrate יוצר את כל הטבלאות ב-DB לפי הmodels של Django.
# --noinput: לא שואל שאלות אינטראקטיביות (נדרש ב-container).
# אם הטבלאות כבר קיימות, migrate מדלג עליהן בצורה בטוחה.
python manage.py migrate --noinput

echo "============================================"
echo "=== Step 3: Collecting static files     ==="
echo "============================================"
# collectstatic אוסף קבצים מ-static/ ומהpackages ל-STATIC_ROOT.
# STATIC_ROOT מוגדר ב-.env כ-/var/www/gutendex/static/ (volume משותף עם nginx).
# --noinput: לא שואל "Are you sure?" (נדרש ב-container).
python manage.py collectstatic --noinput

echo "============================================"
echo "=== Step 4: Checking catalog data       ==="
echo "============================================"
# updatecatalog לוקח כמה דקות - מחלץ tar.bz2 ומכניס לDB.
# אנחנו בודקים קודם אם הנתונים כבר קיימים (מ-restart קודם).
# הנתונים נשמרים ב-postgres_data volume, לא ב-container עצמו.
BOOK_COUNT=$(python manage.py shell -c "from books.models import Book; print(Book.objects.count())" 2>/dev/null || echo "0")
echo "  Found $BOOK_COUNT books in database"

if [ "$BOOK_COUNT" -eq "0" ]; then
    echo "  No books found. Loading catalog from catalog_files/tmp/catalog.tar.bz2..."
    echo "  (This may take a few minutes - extracting and processing ~70k books)"
    python manage.py updatecatalog
    echo "  Catalog loaded successfully!"
else
    echo "  Catalog already loaded ($BOOK_COUNT books). Skipping updatecatalog."
fi

echo "============================================"
echo "=== Step 5: Starting Gunicorn           ==="
echo "============================================"
# exec מחליף את תהליך הbash בgunicorn (PID 1).
# חיוני: בלי exec, signals (SIGTERM מ-docker stop) הולכים ל-bash ולא ל-gunicorn.
# --workers 2: שני worker processes לטיפול בrequests במקביל.
# --timeout 120: updatecatalog יכול לקחת זמן, 120s timeout לbody גדול.
exec gunicorn gutendex.wsgi:application \
    --bind 0.0.0.0:8000 \
    --workers 2 \
    --timeout 120 \
    --log-level info \
    --access-logfile -

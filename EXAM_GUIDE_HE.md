# מדריך מבחן - Gutendex Dockerization
> קובץ זה הוא תרגום ופירוש מלא של הקבצים `readme.md` ו-`installation-guide.md`, עם הסברים לאסטרטגיות, החלטות טכניות, ואיך כל דבר מתחבר לקוד הספציפי של הפרויקט הזה.

---

## הבנת הפרויקט

### מה זה Gutendex?

Gutendex הוא Web API (ממשק HTTP שמחזיר JSON) שמאפשר חיפוש בספרייה של **Project Gutenberg** - ספרייה ציבורית של ~70,000 ספרים ישנים שפג עליהם הזכויות.

הוא בנוי על **Django** (Python framework) ומשתמש ב-**PostgreSQL** כבסיס נתונים. כלומר:
- Django **לא** יוצר את הנתונים - הוא מוריד אותם מ-Project Gutenberg ומאחסן ב-DB
- Django **כן** משרת אותם כ-API לשאילתות כמו: `/books?search=arthur%20conan%20doyle`

---

## ארכיטקטורה - מה נבנה ולמה

### 3 סרוויסים ב-Docker Compose

```
┌─────────────────────────────────────────────────────┐
│                    frontend network                  │
│  ┌──────────────────────────────────────────────┐   │
│  │              nginx (port 80)                 │   │
│  │  - מקבל בקשות מהעולם                        │   │
│  │  - משרת static files ישירות                 │   │
│  │  - מעביר בקשות API ל-web (reverse proxy)    │   │
│  └──────────────┬───────────────────────────────┘   │
└─────────────────┼───────────────────────────────────┘
                  │ backend network
  ┌───────────────┼────────────────────┐
  │               │                   │
  │  ┌────────────▼──────────────┐    │
  │  │     web (Django/gunicorn)  │    │
  │  │  - רץ על port 8000 פנימי  │    │
  │  │  - לא נגיש מהאינטרנט!    │    │
  │  └────────────┬──────────────┘    │
  │               │                   │
  │  ┌────────────▼──────────────┐    │
  │  │     db (PostgreSQL)        │    │
  │  │  - port 5432 פנימי בלבד   │    │
  │  └───────────────────────────┘    │
  │          backend network          │
  └───────────────────────────────────┘
```

**למה network isolation?**
- `web` ו-`db` על ה-`backend` network בלבד → **לא נגישים מהאינטרנט ישירות**
- רק `nginx` על שני ה-networks → הוא "השוער" היחיד
- **לספר למראיין:** זו הפרדת Least Privilege - אם מישהו פורץ ל-nginx, הוא עדיין לא יכול לגשת ל-DB ישירות.

---

## שלב 1: Version Control

```bash
cd Exam_1/
git init
git add .
git commit -m "Initial project structure"
```

**למה Git מהתחלה?**
המבחן דורש שה-`.git` folder יהיה בהגשה. commit history צריך לשקף את תהליך הפיתוח - לא commit אחד ענק בסוף.

**אסטרטגיית commits מומלצת:**
```
"Add PostgreSQL service with persistent volume"
"Add Django app Dockerfile and entrypoint"
"Add Nginx config with reverse proxy and static files"
"Add docker-compose.yml connecting all services"
"Fix ALLOWED_HOSTS for container networking"
```

---

## שלב 2: PostgreSQL Configuration

### מה הקוד מצפה (מ-settings.py):

```python
# gutendex/settings.py - שורות 97-106
DATABASES = {
    'default': {
        'ENGINE': 'django.db.backends.postgresql',
        'NAME': env('DATABASE_NAME'),
        'USER': env('DATABASE_USER'),
        'PASSWORD': env('DATABASE_PASSWORD'),
        'HOST': env('DATABASE_HOST'),
        'PORT': env('DATABASE_PORT'),
    }
}
```

Django מחפש את פרטי ה-DB מ-environment variables. ב-`docker-compose.yml`, ה-`DATABASE_HOST` חייב להיות **שם הסרוויס של ה-db** (למשל `db`), לא `127.0.0.1`.

**למה לא `127.0.0.1`?**
ב-monolithic - הכל על אותה מכונה, `127.0.0.1` עובד.
ב-microservices (Docker) - כל container הוא "מכונה" נפרדת. `127.0.0.1` בתוך container `web` מצביע על עצמו. ה-DNS של Docker מאפשר לפנות לשם הסרוויס `db` וזה מתורגם ל-IP הנכון.

### מה לכתוב ב-docker-compose.yml:

```yaml
db:
  image: postgres:14-alpine           # alpine = קטן יותר מ-postgres:14
  environment:
    POSTGRES_DB: gutendex
    POSTGRES_USER: gutendex
    POSTGRES_PASSWORD: gutendex_password
  volumes:
    - postgres_data:/var/lib/postgresql/data   # persistence!
  networks:
    - backend
  healthcheck:
    test: ["CMD-SHELL", "pg_isready -U gutendex"]
    interval: 5s
    timeout: 5s
    retries: 10
```

**למה postgres:14-alpine ולא latest?**
- `latest` משתנה ויכול לשבור דברים בין builds
- `14` הוא גרסה שהinstallation guide ציין כתואמת (9.5-14)
- `alpine` = image קטן יותר, less attack surface (security best practice)

**למה healthcheck?**
`depends_on` ב-Docker ב-default בודק רק שה-container **עלה** - לא שה-DB **מוכן לחיבורים**. PostgreSQL לוקח כמה שניות לאתחל. בלי healthcheck, `web` יתחבר לפני שה-DB מוכן ויקרוס.

**למה volume?**
`/var/lib/postgresql/data` הוא המקום שבו PostgreSQL שומר את הנתונים. בלי volume, כל `docker compose down` יוחק את כל הנתונים.

---

## שלב 3: Gutendex App - Dockerfile

### גילוי חשוב בקוד

**לפני שכותבים Dockerfile, חייבים להבין מה `updatecatalog` עושה:**

קובץ `books/management/commands/updatecatalog.py`:
```python
# שורה 259 - DOWNLOAD מושבת!
log('  Downloading compressed catalog (commented out - to make exam easier)...')
#urllib.request.urlretrieve(URL, DOWNLOAD_PATH)

# שורה 319 - EMAIL מושבת!
log('  Sending E-mails (commented out - to make exam easier)...')
#send_log_email()
```

**מה זה אומר?** הקובץ `catalog_files/tmp/catalog.tar.bz2` **כבר קיים בפרויקט** ומסופק מראש. הcommand לא מוריד מהאינטרנט - הוא רק מחלץ את הtar.bz2 ומכניס לDB.

זה גם אומר שה-command צריך `tar` ו-`rsync` להיות מותקנים ב-container.

### Environment Variables - מה באמת נדרש

ב-`gutendex/.env.template` יש הרבה משתנים. אבל המבחן אומר שEmail **לא נדרש**. הבעיה: `settings.py` עדיין **מחייב** את המשתנים האלה:

```python
# settings.py שורות 171-174
EMAIL_HOST = env('EMAIL_HOST')
EMAIL_HOST_ADDRESS = env('EMAIL_HOST_ADDRESS')
EMAIL_HOST_PASSWORD = env('EMAIL_HOST_PASSWORD')
EMAIL_HOST_USER = env('EMAIL_HOST_USER')
```

**הפתרון: נסתם אותם בערכים ריקים.** Django לא ישלח email כי הפונקציה `send_log_email()` גם מסומנת כ-comment. אבל המשתנים חייבים להיות מוגדרים כדי שהאפליקציה לא תקרוס בסטארטאפ.

### קובץ .env שיש ליצור:

**⚠️ צור קובץ זה ב-Exam_1/ (מחוץ ל-project/) ואל תכניס אותו ל-git!**

```env
# Database
DATABASE_HOST=db
DATABASE_NAME=gutendex
DATABASE_PASSWORD=gutendex_password
DATABASE_PORT=5432
DATABASE_USER=gutendex

# Django
DEBUG=true
SECRET_KEY=exam-secret-key-change-in-production-12345

# ALLOWED_HOSTS - חשוב לארכיטקטורת microservices
ALLOWED_HOSTS=localhost,127.0.0.1,web,nginx

# Paths inside container
STATIC_ROOT=/var/www/gutendex/static/
MEDIA_ROOT=/var/www/gutendex/media/

# Email - required by settings.py but email sending is commented out
ADMIN_EMAILS=admin@example.com
ADMIN_NAMES=Admin
MANAGER_EMAILS=manager@example.com
MANAGER_NAMES=Manager
EMAIL_HOST=smtp.example.com
EMAIL_HOST_ADDRESS=gutendex@example.com
EMAIL_HOST_PASSWORD=dummy
EMAIL_HOST_USER=dummy
```

**למה ALLOWED_HOSTS=localhost,web,nginx ולא `*`?**
ה-installation guide אומר שזה רשימת domains שמותר לשרת עליהם.
- ב-monolithic: `localhost` מספיק
- ב-microservices: nginx מעביר requests ל-web עם ה-Host header של הבקשה המקורית. אם מישהו פונה ל-`localhost`, ה-host header הוא `localhost`. אנחנו מוסיפים גם `web` למקרה שNginx יפנה ישירות לשם הסרוויס.
- **⚠️ אם DEBUG=false, ALLOWED_HOSTS קריטי - Django יחזיר 400 לכל host שלא ברשימה.**

### Dockerfile (Multi-stage):

**למה multi-stage?** המבחן מחייב image מתחת ל-250MB. Django + Python + כל ה-packages גדולים. עם multi-stage:
- **Stage 1 (builder):** מתקין כלי build (gcc, libpq-dev) ו-Python packages. גדול, אבל זמני.
- **Stage 2 (final):** מעתיק רק את מה שצריך לresolution בruntime. קטן יותר.

```dockerfile
# ==============================================================
# Stage 1: Builder - מתקין תלויות Python
# ==============================================================
FROM python:3.9-slim AS builder

# התקנת build dependencies (נדרשות לבניית psycopg2)
RUN apt-get update && apt-get install -y \
    gcc \
    libpq-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# מעתיק requirements ומתקין - layer caching:
# אם requirements.txt לא השתנה, Docker ישתמש ב-cache
COPY requirements.txt .
RUN pip install --no-cache-dir --user -r requirements.txt

# ==============================================================
# Stage 2: Final - image ריצה קטן
# ==============================================================
FROM python:3.9-slim

# התקנת runtime dependencies בלבד (לא gcc!)
# libpq5 - נדרש ל-psycopg2 בruntime
# tar, rsync - נדרשים ל-updatecatalog command
RUN apt-get update && apt-get install -y \
    libpq5 \
    tar \
    rsync \
    && rm -rf /var/lib/apt/lists/*

# יצירת user לא-root (security best practice)
RUN useradd --create-home appuser

WORKDIR /app

# העתקת Python packages מה-builder (לא מתקינים מחדש)
COPY --from=builder /root/.local /home/appuser/.local

# העתקת קוד האפליקציה (ללא static/ - ראה הסבר בסעיף Nginx)
COPY --chown=appuser:appuser . .

# ⚠️ מוחקים את ה-static/ מה-final image
# static files יוגשו ע"י nginx, לא Django
RUN rm -rf static/

ENV PATH=/home/appuser/.local/bin:$PATH
ENV PYTHONPATH=/app
ENV DJANGO_SETTINGS_MODULE=gutendex.settings

USER appuser

# Entrypoint script שמנהל את ה-startup sequence
COPY --chown=appuser:appuser entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 8000

ENTRYPOINT ["/entrypoint.sh"]
```

**למה python:3.9-slim?**
- Django 1.11 תואם Python 3.6-3.9. בוחרים 3.9 - הכי עדכנית שתואמת.
- `slim` = image בסיסי קטן (בלי כלים מיותרים)
- לא `alpine` - כי `psycopg2==2.8.6` צריך קומפילציה ועם alpine זה מסובך

**למה non-root user?**
Security best practice - אם מישהו פורץ לאפליקציה, הוא מקבל הרשאות `appuser` ולא `root`.

### Entrypoint Script:

```bash
#!/bin/bash
set -e  # עצור אם יש שגיאה

echo "Waiting for database..."
# מחכה שה-DB יהיה מוכן לחיבורים
until python -c "
import psycopg2
import os
conn = psycopg2.connect(
    host=os.environ['DATABASE_HOST'],
    dbname=os.environ['DATABASE_NAME'],
    user=os.environ['DATABASE_USER'],
    password=os.environ['DATABASE_PASSWORD']
)
conn.close()
print('DB ready')
" 2>/dev/null; do
  echo "  DB not ready, waiting..."
  sleep 2
done

echo "Running database migrations..."
python manage.py migrate --noinput

echo "Collecting static files..."
python manage.py collectstatic --noinput

echo "Checking if catalog data exists..."
BOOK_COUNT=$(python manage.py shell -c "from books.models import Book; print(Book.objects.count())" 2>/dev/null || echo "0")

if [ "$BOOK_COUNT" -eq "0" ]; then
    echo "Loading catalog data (this may take a few minutes)..."
    python manage.py updatecatalog
else
    echo "Catalog already loaded ($BOOK_COUNT books found), skipping."
fi

echo "Starting Gunicorn..."
exec gunicorn gutendex.wsgi:application \
    --bind 0.0.0.0:8000 \
    --workers 2 \
    --timeout 120
```

**למה לא `python manage.py runserver`?**
- `runserver` הוא development server - לא מתאים לproduction
- `gunicorn` הוא WSGI server - מטפל בrequests concurrently, יציב יותר
- Docker best practice: השתמש בproduction-grade server

**למה לבדוק `BOOK_COUNT` לפני `updatecatalog`?**
`updatecatalog` מחלץ tar.bz2 ומעבד עשרות אלפי קבצים - לוקח דקות. אם ה-DB כבר מלא (כי ה-container הופעל מחדש), לא צריך להריץ שוב.

**מה collectstatic עושה?**
`manage.py collectstatic` אוסף את כל ה-static files (מ-`static/` ומהpackages של Django) ומעתיק ל-`STATIC_ROOT` (כלומר `/var/www/gutendex/static/`). **ה-volume המשותף עם nginx.** כך nginx יכול לשרת אותם.

---

## שלב 4: Nginx Setup

### למה Nginx?

Django יכול לשרת static files כשאת `DEBUG=true`, אבל:
1. זה איטי - Django הוא Python, Nginx הוא C
2. זה לא best practice לproduction
3. המבחן **מפורשות מצריך** זאת

**כיצד לאמת שהstatic files מוגשים ע"י Nginx ולא Django?**
```bash
curl -I http://localhost/static/styles/style.css
# תראה: Server: nginx/1.x.x
# ולא: Server: WSGIServer/0.2
```

### קובץ nginx.conf:

```nginx
upstream django_app {
    server web:8000;   # "web" = שם הסרוויס ב-docker-compose
}

server {
    listen 80;
    server_name localhost;

    # Static files - Nginx משרת ישירות מה-volume
    location /static/ {
        alias /var/www/gutendex/static/;
        expires 30d;
        add_header Cache-Control "public, no-transform";
    }

    # כל שאר הבקשות → Django
    location / {
        proxy_pass http://django_app;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
```

**למה `proxy_set_header Host $host`?**
Django בודק את ה-`Host` header מול `ALLOWED_HOSTS`. nginx מעביר את ה-header המקורי כדי שDjango יוכל לאמת.

**למה ה-upstream block?**
מאפשר load balancing בעתיד (הוספת instances נוספים של web) בלי לשנות את ה-location block.

---

## שלב 5: docker-compose.yml המלא

### אסטרטגיית Volumes:

יש שני volumes:
1. `postgres_data` - נתוני DB (persistence)
2. `static_files` - static files משותפים בין `web` ל-`nginx`

**למה volume משותף לstatic files ולא לbake לתוך nginx image?**
- כי `collectstatic` מאסף גם static files מהpackages (Django admin CSS וכו')
- אי אפשר לדעת בזמן build מה בדיוק יהיה ב-STATIC_ROOT
- Solution: app כותב ל-volume בsync, nginx קורא מאותו volume

```yaml
version: '3.8'

services:

  db:
    image: postgres:14-alpine
    environment:
      POSTGRES_DB: gutendex
      POSTGRES_USER: gutendex
      POSTGRES_PASSWORD: gutendex_password
    volumes:
      - postgres_data:/var/lib/postgresql/data
    networks:
      - backend
    restart: unless-stopped
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U gutendex"]
      interval: 5s
      timeout: 5s
      retries: 10

  web:
    build:
      context: ./project
      dockerfile: Dockerfile
    env_file:
      - .env                         # כל המשתנים מהקובץ
    volumes:
      - static_files:/var/www/gutendex/static/
      - catalog_data:/app/catalog_files/
    networks:
      - backend
    depends_on:
      db:
        condition: service_healthy   # מחכה שה-DB יהיה ready
    restart: unless-stopped

  nginx:
    image: nginx:alpine
    ports:
      - "80:80"                      # רק nginx חשוף לעולם!
    volumes:
      - ./nginx/nginx.conf:/etc/nginx/conf.d/default.conf:ro
      - static_files:/var/www/gutendex/static/:ro  # ro = read-only
    networks:
      - frontend
      - backend
    depends_on:
      - web
    restart: unless-stopped

volumes:
  postgres_data:
  static_files:
  catalog_data:

networks:
  frontend:
    driver: bridge
  backend:
    driver: bridge
```

**למה `catalog_data` volume?**
`catalog_files/` מכיל את `tmp/catalog.tar.bz2` ואת ה-`rdf/` אחרי החילוץ. כשזה volume:
- ה-tar.bz2 נשאר גם אחרי restart
- ה-rdf files נשמרים (לא צריך לחלץ שוב)
- **⚠️ אבל:** אם מתחילים מnull volume, ה-tar.bz2 לא יהיה שם! צריך לוודא שה-Dockerfile מעתיק את `catalog_files/` לתוך ה-image.

---

## מבנה קבצים סופי

```
Exam_1/
├── .env                      # ← תיצורי (לא ב-git!)
├── .gitignore                # ← מוסיף .env
├── docker-compose.yml        # ← הקובץ הראשי
├── nginx/
│   └── nginx.conf            # ← הגדרות Nginx
├── project/                  # ← קוד המקור (לא לשנות!)
│   ├── Dockerfile            # ← תכתוב כאן
│   ├── entrypoint.sh         # ← תכתוב כאן
│   ├── .dockerignore         # ← תכתוב כאן
│   ├── books/
│   ├── catalog_files/
│   │   └── tmp/
│   │       └── catalog.tar.bz2  # ← קיים! לא למחוק!
│   ├── gutendex/
│   ├── static/
│   ├── manage.py
│   └── requirements.txt
├── EXAM_GUIDE_HE.md          # ← הקובץ הזה
└── README.md                 # ← תכתוב בסוף (Additional Requirements)
```

### .dockerignore (ב-project/):

```
.git
__pycache__
*.pyc
*.pyo
*.pyd
.Python
.env
*.egg-info
.DS_Store
```

**למה .dockerignore?**
בלי זה, `COPY . .` מעתיק הכל כולל `__pycache__`, `.git` וכו'. זה:
1. מגדיל את ה-image
2. עלול לדרוס קבצים שנוצרו ב-build stage
3. Security: `.env` לא אמור להיות ב-image

---

## שלב 5: Verification - איך לוודא שהכל עובד

### הפעלה ראשונה:
```bash
docker compose up --build
# לחכות! updatecatalog לוקח כמה דקות
# מחפשים בלוגים: "Loading catalog data..."
# ואז: "Done!" מה-updatecatalog
```

### בדיקת Backend:
```bash
# צריך להחזיר 14 ספרים!
curl http://localhost/books/?search=arthur%20conan%20doyle

# בדיקת count:
curl http://localhost/books/?search=arthur%20conan%20doyle | python -m json.tool | grep '"count"'
```

### בדיקת Static Files (Nginx משרת, לא Django):
```bash
curl -I http://localhost/static/styles/style.css
# מחפשים: Server: nginx/X.X.X
```

### בדיקת Network Isolation:
```bash
# db לא אמור להיות נגיש מחוץ לDocker
telnet localhost 5432  # צריך להיכשל!
# רק port 80 פתוח לעולם
```

### בדיקת Persistence:
```bash
docker compose down
docker compose up -d  # ללא --build
curl http://localhost/books/?search=arthur%20conan%20doyle
# עדיין אמור להיות 14 ספרים - בלי להריץ updatecatalog שוב
```

---

## שאלות נפוצות מהמראיין

**ש: למה בחרת gunicorn ולא runserver?**
ת: `runserver` הוא development server, לא thread-safe ולא מתאים לproduction. `gunicorn` הוא WSGI production server שמטפל בrequests מרובים ב-workers מקביליים.

**ש: למה multi-stage build?**
ת: כדי להפריד בין build-time dependencies (gcc, libpq-dev לקומפילציית psycopg2) ל-runtime dependencies. ה-final image כולל רק מה שצריך להרצה, לא כלי build. זה מקטין את ה-image ומצמצם attack surface.

**ש: איך הbody של `depends_on` עובד?**
ת: `depends_on: db: condition: service_healthy` אומר לDocker לחכות לא רק שה-container `db` עלה, אלא שה-healthcheck שלו עבר (כלומר `pg_isready` החזיר OK). בלי זה, `web` יתחיל לפני שPostgres מוכן לקבל חיבורים.

**ש: למה static files בvolume משותף ולא baked ב-nginx image?**
ת: `collectstatic` מאסף קבצים מכל הinstalled Django apps (כולל `rest_framework`). אי אפשר לדעת בזמן build מה יהיה שם. הvolume המשותף מאפשר ל-web לכתוב ול-nginx לקרוא מאותו מקום.

**ש: למה ה-static files לא אמורים להיות ב-app container?**
ת: Django לא אמור לשרת static files ב-production. Nginx עושה זאת מהר יותר (C vs Python) ומאפשר caching, compression וכו'. ה-static/ source יכול להיות ב-image (נדרש לcollectstatic), אבל השירות הסופי הוא דרך nginx בלבד.

**ש: ALLOWED_HOSTS מכיל `web` ו-`nginx` - למה?**
ת: ב-Docker, כשnginx מעביר בקשה ל-web, ה-`Host` header שנשלח הוא של הבקשה המקורית (בד"כ `localhost`). הוספנו גם `web` ו-`nginx` למקרה שסביבת הDocker שולחת את שם הcontainer. ב-DEBUG=false, Django מחמיר עם ALLOWED_HOSTS.

---

## Additional Requirements (לאחר שהכל עובד)

### Documentation (README.md):
לכתוב README.md בroot שמסביר:
- איך להריץ: `docker compose up --build`
- איך לאמת: `curl /books/?search=arthur%20conan%20doyle`
- ההחלטות הארכיטקטוניות שנעשו

### Image Optimization (מתחת ל-250MB):
טכניקות שנשתמש בהן:
1. **Multi-stage build** - הכי גדול impact
2. **python:3.9-slim** ולא `python:3.9` (חוסך ~400MB)
3. `--no-cache-dir` ב-pip
4. `rm -rf /var/lib/apt/lists/*` אחרי apt-get
5. `.dockerignore` מניעת העתקת קבצים מיותרים

לבדוק גודל:
```bash
docker images | grep gutendex
```

---

## סיכום סדר עבודה

```
[ ] git init + initial commit
[ ] כתוב .env (מחוץ ל-project)
[ ] כתוב .gitignore (מוסיף .env)
[ ] כתוב project/Dockerfile (multi-stage)
[ ] כתוב project/entrypoint.sh
[ ] כתוב project/.dockerignore
[ ] כתוב nginx/nginx.conf
[ ] כתוב docker-compose.yml
[ ] docker compose up --build (לחכות לupdatecatalog)
[ ] verify: curl /books/?search=arthur%20conan%20doyle → 14 books
[ ] verify: curl -I /static/styles/style.css → Server: nginx
[ ] verify: docker compose down && up → data persists
[ ] commit כל שלב בנפרד עם meaningful message
[ ] README.md + architecture diagram
```

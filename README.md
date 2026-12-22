# Singapura Layout RWA

Events and attendance for the Singapura Layout Residents Welfare Association, as an Android app and a website built from the same code.

- [Setup guide](docs/SETUP.md): putting it online, making the APK, releasing updates
- [Guide for admins](docs/ADMIN_GUIDE.md): using the app

| Folder | What it is |
|---|---|
| `app/` | The Android app and website (Flutter) |
| `server/`, `api/` | The API (TypeScript, runs on Vercel) |
| `server/migrations/` | The database tables. Never edit a file here once it is live; add a new one. |

## Running it on a computer

Needs Node 22, Postgres, and the Flutter version in `.flutter-version`.

```sh
npm ci
export DATABASE_URL=postgres://localhost/sra APP_SECRET=dev SETUP_CODE=dev
npm run migrate
bash scripts/build-web.sh
npm run dev          # http://localhost:3000
```

Tests wipe the database they use, so give them their own:

```sh
TEST_DATABASE_URL=postgres://localhost/sra_test npm test
cd app && flutter test
```

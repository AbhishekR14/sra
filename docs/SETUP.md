# Setup guide

Do steps 1 to 4 once. Use an association email for these accounts, so they stay with the association when office bearers change.

## 1. Database (Neon)

1. Sign up at [neon.com](https://neon.com) and create a project. Choose the **Singapore** region.
2. Click **Connect** and copy the connection string. It starts with `postgresql://`.

This string is a password. Do not put it in GitHub or WhatsApp.

## 2. Website and server (Vercel)

1. Sign up at [vercel.com](https://vercel.com) with any email, such as the association's.
2. Choose **Add New > Project**, connect GitHub, and log in there as the account that **owns** this repository. The free plan does not import a repository where you are only a collaborator.
3. Import this repository.
4. Under **Environment Variables**, add:

   | Name | Value |
   |---|---|
   | `DATABASE_URL` | The string from Neon |
   | `APP_SECRET` | A long random text, 40 characters or more. **Never change it later**, or every PIN stops working. |
   | `SETUP_CODE` | A code you make up. It makes you the first main admin. |
   | `CRON_SECRET` | Another long random text |

5. Click **Deploy**. It takes a few minutes and creates the database tables by itself.
6. Open the website address Vercel shows, such as `https://sra-xyz.vercel.app`.

## 3. First main admin

1. On the website choose **Register**. Fill in your details and type your setup code in the **Setup code** box.
2. You are logged in as main admin. The box disappears for everyone after this.

## 4. Android app

1. In GitHub open **Settings > Secrets and variables > Actions**.
2. On the **Secrets** tab add `ANDROID_KEYSTORE_BASE64` and `ANDROID_KEYSTORE_PASSWORD`.
3. On the **Variables** tab add `API_URL` with your website address, without a `/` at the end.
4. Open the **Actions** tab, choose **Release Android app > Run workflow**, type `1.0.0` and run it.

About 10 minutes later the APK is on the **Releases** page. This link always gives the newest one, so you can share it on WhatsApp:

`https://github.com/AbhishekR14/sra/releases/latest/download/sra.apk`

**Back up the signing key.** Phones accept an update only if it is signed with the same key. If it is lost, everyone has to uninstall and install again.

## 5. Phone notifications (Firebase)

This is only for the Android app. Website notifications need no setup. Until it is done, people using the Android app see notices only when they open it.

1. At [console.firebase.google.com](https://console.firebase.google.com) create a project. The free plan is enough.
2. Add an **Android app** with the package name `org.singapura.sra`, and download `google-services.json`.
3. In GitHub, add these **Variables** (same place as `API_URL`) using values from that file:

   | Variable | In `google-services.json` |
   |---|---|
   | `FIREBASE_API_KEY` | `current_key` |
   | `FIREBASE_APP_ID` | `mobilesdk_app_id` |
   | `FIREBASE_PROJECT_ID` | `project_id` |
   | `FIREBASE_SENDER_ID` | `project_number` |

4. In Firebase open **Project settings > Service accounts > Generate new private key**.
5. In Vercel add an environment variable `FIREBASE_SERVICE_ACCOUNT` and paste the whole contents of that file. Then redeploy.
6. Release a new version of the app (below).

The service account file is a password. Do not put it in GitHub.

## Releasing an update

1. Merge the changes into `main`. The website updates by itself.
2. Run **Release Android app** again with a higher version, such as `1.0.1`.

The app shows members an "Update" message within about half an hour.

function required(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`Missing environment variable ${name}`);
  return value;
}

export const env = {
  get databaseUrl() { return required('DATABASE_URL'); },
  /** Mixed into every PIN hash. Changing it makes all existing PINs stop working. */
  get appSecret() { return required('APP_SECRET'); },
  /** Lets the first main admin in while no main admin exists. */
  get setupCode() { return process.env.SETUP_CODE ?? ''; },
  get cronSecret() { return process.env.CRON_SECRET ?? ''; },
  get firebaseServiceAccount() { return process.env.FIREBASE_SERVICE_ACCOUNT ?? ''; },
  get timeZone() { return process.env.TIME_ZONE ?? 'Asia/Kolkata'; },
  get githubRepo() { return process.env.GITHUB_REPO ?? 'AbhishekR14/sra'; },
};

import { readFile, writeFile } from 'node:fs/promises';

function replaceOnce(content, oldValue, newValue, description) {
  const firstIndex = content.indexOf(oldValue);
  if (firstIndex < 0 || content.indexOf(oldValue, firstIndex + oldValue.length) >= 0) {
    throw new Error(`Expected one ${description} in the generated Capacitor project.`);
  }
  return content.slice(0, firstIndex) + newValue + content.slice(firstIndex + oldValue.length);
}

for (const name of [
  'ANDROID_UPLOAD_KEYSTORE_PATH',
  'ANDROID_UPLOAD_STORE_PASSWORD',
  'ANDROID_UPLOAD_KEY_ALIAS',
  'ANDROID_UPLOAD_KEY_PASSWORD',
  'ANDROID_VERSION_CODE',
  'ANDROID_VERSION_NAME',
]) {
  if (!process.env[name]) {
    throw new Error(`Required environment variable ${name} is not set.`);
  }
}

const versionCode = Number(process.env.ANDROID_VERSION_CODE);
if (!Number.isInteger(versionCode) || versionCode < 1 || versionCode > 2_100_000_000) {
  throw new Error('ANDROID_VERSION_CODE must be an integer between 1 and 2,100,000,000.');
}

const variables = await readFile('variables.gradle', 'utf8');
if (!/^\s*minSdkVersion\s*=\s*26\s*$/m.test(variables)) {
  throw new Error('Expected the Capacitor 9 Android minimum API level to be 26.');
}

let appGradle = await readFile('app/build.gradle', 'utf8');
appGradle = replaceOnce(
  appGradle,
  '        versionCode 1\n        versionName "1.0"',
  '        versionCode Integer.parseInt(System.getenv("ANDROID_VERSION_CODE"))\n' +
    '        versionName System.getenv("ANDROID_VERSION_NAME")',
  'default app version',
);
appGradle = replaceOnce(
  appGradle,
  '    buildTypes {\n        release {\n',
  '    signingConfigs {\n' +
    '        playRelease {\n' +
    '            storeFile file(System.getenv("ANDROID_UPLOAD_KEYSTORE_PATH"))\n' +
    '            storeType "PKCS12"\n' +
    '            storePassword System.getenv("ANDROID_UPLOAD_STORE_PASSWORD")\n' +
    '            keyAlias System.getenv("ANDROID_UPLOAD_KEY_ALIAS")\n' +
    '            keyPassword System.getenv("ANDROID_UPLOAD_KEY_PASSWORD")\n' +
    '        }\n' +
    '    }\n\n' +
    '    buildTypes {\n' +
    '        release {\n' +
    '            signingConfig signingConfigs.playRelease\n',
  'release build type',
);
await writeFile('app/build.gradle', appGradle);

# Signing the Android APK

Android installs an update only when it has the same application ID and the same signing key as the installed app. The application ID is `io.github.nancyfeuy.jarvis`. If you publish your own fork, choose another one in `mobile/android/app/build.gradle.kts`.

## Create a key once

Run this outside the repository, and choose a strong password when asked:

```bash
keytool -genkeypair -keystore jarvis-release.jks -storetype PKCS12 -alias jarvis -keyalg RSA -keysize 4096 -validity 10950
```

Next to it, create `key.properties`:

```properties
storeFile=/absolute/path/to/jarvis-release.jks
storePassword=<password>
keyAlias=jarvis
keyPassword=<password>
```

Back up both files. A lost key cannot be replaced: phones with the app would have to uninstall it before they can install a new version. Never commit them; `mobile/android/.gitignore` ignores `key.properties`, `*.jks`, and `*.keystore`.

## Build with the key

The build reads `mobile/android/key.properties`, or the file that `JARVIS_KEY_PROPERTIES` points to:

```bash
export JARVIS_KEY_PROPERTIES=/absolute/path/to/key.properties
python mobile/tool/build_apk.py --release
```

Without either file, the build uses the debug key of the machine.

Check the result with `apksigner` from the Android build tools:

```bash
apksigner verify --print-certs mobile/build/app/outputs/flutter-apk/app-release.apk
```

## Moving from v0.5.0 or older

Up to `v0.5.0` the application ID was `dev.jarvis.jarvis_mobile`. Android treats the new version as another app: install it, sign in, and uninstall the old one. Your data is on the server and stays there.

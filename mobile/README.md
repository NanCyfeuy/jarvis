# JARVIS app

The Flutter client: Android first, and a web client. The Android app contains the backend in `../backend`, so it works without a server.

```bash
flutter pub get
flutter analyze
flutter test
python tool/build_apk.py run         # on a connected phone
python tool/build_apk.py --release   # APK
flutter run -d chrome                # web client, needs a running server
```

- `lib/core`: API client, storage, notifications, on-device server, theme
- `lib/features`: one folder for each feature
- `android/`: voice panel, widgets, alarms and icons in Kotlin
- `tool/make_sounds.py`: makes the notification sounds

Plain `flutter build apk` and `flutter run` fail for Android, because the server has to be packed first. See the [README](../README.md), [On-Device Mode](../docs/ON_DEVICE.md) and [Signing the Android APK](../docs/ANDROID_SIGNING.md). Colours, type and components are described in [DESIGN.md](../DESIGN.md).

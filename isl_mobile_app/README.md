# HandSpeak ISL — Flutter Mobile App (Android & iOS)

Two-way **Indian Sign Language (ISL)** & Speech assistive communication mobile app with **Firebase Authentication** (Sign-In / Sign-Up / Password Reset), **Cloud Firestore** sync, **2-Hand MediaPipe Landmark Recognition**, **Custom ISL Sign Trainer**, and an **Official ISL Reference Dictionary**.

## Project Structure
- `lib/main.dart` — Firebase initialization & `AuthGate`
- `lib/screens/auth_screen.dart` — Email/Password Sign-In, Sign-Up & Password Reset
- `lib/screens/home_screen.dart` — Live 2-hand camera, ISL HUD, Sentence Builder, Quick Phrases, STT/TTS, Firestore chat log
- `lib/screens/dictionary_screen.dart` — Searchable Official ISL Reference (`assets/data/isl_dictionary.json`)
- `lib/isl/isl_classifier.dart` — 126-D 2-hand landmark normalizer + Official ISL rules + Custom KNN matcher
- `lib/isl/isl_debouncer.dart` — Hold-frame debouncer + SentenceBuilder
- `lib/services/` — `auth_service.dart`, `firestore_service.dart`, `speech_service.dart`

## Setup & Deployment Checklist

### 1. Install Mobile Toolchain (on your Windows PC)
1. Install **Flutter SDK** (stable) and add `flutter\bin` to `PATH`.
2. Install **Android Studio** (with Android SDK + Platform Tools) and **Java 17** (recommended for Android Gradle).
3. Verify with:
   ```powershell
   flutter doctor
   ```

### 2. Connect Your Firebase Project
1. Create a project in the [Firebase Console](https://console.firebase.google.com/).
2. Enable **Authentication → Sign-in method → Email/Password**.
3. Create a **Cloud Firestore** database (with rules restricting `/users/{uid}/**` to `request.auth.uid == uid`).
4. Install Firebase & FlutterFire CLI and generate `lib/firebase_options.dart` + `android/app/google-services.json`:
   ```powershell
   npm install -g firebase-tools
   firebase login
   dart pub global activate flutterfire_cli
   cd isl_mobile_app
   flutter create . --org com.handspeak --project-name handspeak_isl
   flutterfire configure
   ```

### 3. Android Permissions (`android/app/src/main/AndroidManifest.xml`)
After `flutter create .`, add inside `<manifest>`:
```xml
<uses-permission android:name="android.permission.CAMERA" />
<uses-permission android:name="android.permission.RECORD_AUDIO" />
<uses-permission android:name="android.permission.INTERNET" />
```

### 4. Test & Build Release APK / App Bundle
```powershell
flutter pub get
flutter test
flutter build apk --release
# Or for Google Play Store:
flutter build appbundle --release
```
*(iOS `.ipa` builds require macOS + Xcode or a CI runner such as Codemagic / GitHub Actions.)*

# Prism (working name)

Direct-play Jellyfin client. Flutter + libmpv (media_kit). Android + Windows.

## First-time setup

1. Install Flutter, Android Studio (SDK), and Visual Studio 2022 with "Desktop development with C++".
2. Windows: enable Developer Mode (Settings > For developers), needed for plugin symlinks.
3. Generate the platform folders, then drop these files in:

       flutter create --platforms=android,windows --org lol.pr1me prism
       # copy this project's lib/ and pubspec.yaml over the generated ones
       cd prism
       flutter pub get

4. Android only, edit android/app/src/main/AndroidManifest.xml:
   - above <application>:  <uses-permission android:name="android.permission.INTERNET"/>
   - on <application>:     android:usesCleartextTraffic="true"   (allows http:// LAN servers)
   - android/app/build.gradle(.kts): minSdk = 21 (or higher)

## Run / build

    flutter run -d windows
    flutter run -d <android device id>

    flutter build apk --release --split-per-abi
    flutter build windows --release
    # exe + dlls: build/windows/x64/runner/Release/  (zip the whole folder)

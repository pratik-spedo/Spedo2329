# Spedo AI - Flutter Android App Setup Guide

## 1. Open in VS Code & Push to GitHub
1. Extract `spedo_flutter_app.zip` to `D:\spedo\spedo_flutter_app`.
2. Open the folder in VS Code.
3. Optional (29's Custom PNGs): Copy your 3 transparent PNGs (`body_front_29.png`, `body_back_29.png`, `body_squish_29.png`) into `assets/companions/29/`. (The app already includes an identical glossy 3D SVG fallback if they are not copied yet.)
4. Optional (Firebase Login & History): Download `google-services.json` from Firebase Console and place it in `android/app/google-services.json`. (The APK also builds cleanly without it until you add it.)
5. Push to GitHub from PowerShell:
```powershell
git init
git add .
git commit -m "Initial Spedo AI complete release build"
git branch -M main
git remote add origin https://github.com/pratik-spedo/Spedo-new.git
git push -u origin main
```
6. Open GitHub -> **Actions** -> download `SpedoAI-Release-APK`.
7. To publish on `spedo2329.netlify.app`, push a tag (`git tag v1.0.0 && git push origin v1.0.0`) so GitHub automatically creates a Release with `SpedoAI-release.apk` and link your Netlify download button to that release URL.

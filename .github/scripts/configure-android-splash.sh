#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: configure-android-splash.sh <android-res-dir> <splash-icon>" >&2
  exit 2
fi

res_dir="$1"
splash_icon="$2"
styles_file="$res_dir/values/styles.xml"
splash_image="$res_dir/drawable/splash.png"

if [[ ! -d "$res_dir" ]]; then
  echo "Android resources directory not found: $res_dir" >&2
  exit 1
fi
if [[ ! -f "$splash_icon" ]]; then
  echo "Splash icon not found: $splash_icon" >&2
  exit 1
fi
if [[ ! -f "$styles_file" ]]; then
  echo "Android theme file not found: $styles_file" >&2
  exit 1
fi
if [[ ! -f "$splash_image" ]]; then
  echo "Generated splash image not found: $splash_image" >&2
  exit 1
fi

if grep -Fq '<item name="android:background">@null</item>' "$styles_file"; then
  updated_styles_file="$styles_file.tmp"
  sed 's|<item name="android:background">@null</item>|<item name="android:background">#01081a</item>|' "$styles_file" > "$updated_styles_file"
  mv "$updated_styles_file" "$styles_file"
elif grep -Fq '<item name="android:background">@drawable/splash</item>' "$styles_file"; then
  updated_styles_file="$styles_file.tmp"
  sed 's|<item name="android:background">@drawable/splash</item>|<item name="android:background">#01081a</item>|' "$styles_file" > "$updated_styles_file"
  mv "$updated_styles_file" "$styles_file"
elif ! grep -Fq '<item name="android:background">#01081a</item>' "$styles_file"; then
  echo "Expected Android window background setting not found in $styles_file" >&2
  exit 1
fi

mkdir -p "$res_dir/drawable-nodpi" "$res_dir/values-v31"
cp "$splash_icon" "$res_dir/drawable-nodpi/splash_icon.png"
cat > "$res_dir/values-v31/styles.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="AppTheme.NoActionBarLaunch" parent="Theme.SplashScreen">
        <item name="android:windowSplashScreenBackground">#01081a</item>
        <item name="android:windowSplashScreenAnimatedIcon">@drawable/splash_icon</item>
        <item name="postSplashScreenTheme">@style/AppTheme.NoActionBar</item>
    </style>
</resources>
EOF

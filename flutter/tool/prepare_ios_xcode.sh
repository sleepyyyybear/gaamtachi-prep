#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

flutter pub get
flutter build ios --config-only --no-codesign

manifest="ios/Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage/Package.swift"
if ! /usr/bin/grep -Fq '.iOS("16.4")' "$manifest"; then
  printf 'Expected %s to declare iOS 16.4; check the Runner deployment target and Flutter plugin requirements.\n' "$manifest" >&2
  exit 1
fi
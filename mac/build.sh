#!/bin/sh
set -eu
cd "$(dirname "$0")"

APP=build/got.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -parse-as-library \
  -target "$(uname -m)-apple-macos15.0" \
  -o "$APP/Contents/MacOS/got" \
  GotApp.swift
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

echo "built mac/$APP"

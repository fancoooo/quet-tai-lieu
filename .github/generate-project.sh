#!/bin/bash
# Sinh QuetTaiLieu.xcodeproj bằng bản XcodeGen dựng sẵn của tác giả.
# Không dùng Homebrew: trên máy Intel nó phải tự dịch từ mã nguồn, mất 5-30 phút.
set -euo pipefail
VERSION=2.49.1
SHA256=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
FOLDER=$(mktemp -d)
curl -fsSL --retry 3 -o "$FOLDER/xcodegen.zip" \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip"
echo "$SHA256  $FOLDER/xcodegen.zip" | shasum -a 256 -c -
unzip -q "$FOLDER/xcodegen.zip" -d "$FOLDER"
"$FOLDER/xcodegen/bin/xcodegen" generate

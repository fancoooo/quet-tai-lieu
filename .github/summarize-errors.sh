#!/bin/bash
# Gom các dòng lỗi của một tệp nhật ký xcodebuild vào một chú thích, xem được ngay ở trang tóm tắt.
errors=$(grep -E 'error:|Fatal error|\*\* .* FAILED' "$1" 2>/dev/null | sed "s|$PWD/||g" | sort -u | head -60)
[ -n "$errors" ] || errors="Không tìm thấy dòng lỗi trong $1."
echo "$errors"
echo "::error title=Build iOS::$(echo "$errors" | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}')"

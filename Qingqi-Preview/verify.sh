#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -gt 1 ]]; then echo '用法：bash verify.sh [核验结果目录]' >&2; exit 64; fi
export QINGQI_PREVIEW_EXPORT="${1:-}"
if [[ -n "$QINGQI_PREVIEW_EXPORT" ]]; then
    [[ "$QINGQI_PREVIEW_EXPORT" == /* ]] || QINGQI_PREVIEW_EXPORT="$PWD/$QINGQI_PREVIEW_EXPORT"
    if [[ -e "$QINGQI_PREVIEW_EXPORT" || -L "$QINGQI_PREVIEW_EXPORT" ]]; then
        echo '核验结果目录已经存在。请另选新目录。' >&2
        exit 1
    fi
fi
exec /bin/bash ../PinchGrid/tests/check.sh preview --skip-focus

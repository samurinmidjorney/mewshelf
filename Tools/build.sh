#!/bin/sh
# Собирает приложение и параллельно прогоняет тесты. Показывает только ошибки, предупреждения и итог.
cd "$(dirname "$0")/.." && xcodegen generate -q || exit 1
run() {
  xcodebuild -project Polka.xcodeproj -scheme Polka -destination 'platform=macOS,arch=arm64' -derivedDataPath "$2" "$1" 2>&1 | grep -v "xcodebuild\[" \
    | grep -E '^/.*(error|warning):|^macro expansion.*error:|<unknown>.*error|✘|Expectation failed|Test run with|\*\* .* (FAILED|SUCCEEDED) \*\*' | sed "s|$PWD/||" | sort -u
}
run test build/tests > build-tests.log & run build build; wait; cat build-tests.log; rm -f build-tests.log
rm -rf "${TMPDIR:-/tmp}/polka-tests"
# Тесты оставляют после себя пустые файлы настроек.
find "$HOME/Library/Preferences" -maxdepth 1 -name 'polka-tests-*.plist' -size -2 -delete
python3 -I Tools/check-strings.py

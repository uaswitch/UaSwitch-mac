# Спільна перевірка --status (для check-args.sh і selftest-dmg.sh); підключається через source.
# Самого коду 0 замало: --status повертає його й тоді, коли словники не завантажились.
status_check() { # <бінарник> [аргументи]; STATUS_OUT — вивід, STATUS_CODE — код виходу
    STATUS_OUT=$(perl -e 'alarm shift; exec @ARGV' 60 "$@" 2>&1); STATUS_CODE=$?
    [ "$STATUS_CODE" = 0 ] \
        && grep -qE 'Словники: UA [1-9][0-9]*, EN [1-9][0-9]*' <<<"$STATUS_OUT" \
        && grep -qE '^Accessibility=(true|false) ' <<<"$STATUS_OUT"
}

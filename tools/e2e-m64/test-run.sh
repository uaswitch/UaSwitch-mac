#!/usr/bin/env bash
# Перевірка run.sh і sources.swift на підставних процесі та джерелах введення: справжні розкладки не чіпаються.
set -um # -m: кожен фоновий запуск — окрема група процесів, і SIGINT у ньому не проігнорований
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/e2e-m64-test.XXXXXX")" || exit 2
trap 'rm -rf "$T"' EXIT
swiftc "$HERE/sources.swift" -o "$T/sources" || exit 2
cat > "$T/child" <<'CHILD'
#!/usr/bin/env bash
echo $$ > "$CASE/child.pid"
[ -n "${FOREIGN:-}" ] && printf '\nenabled com.third.ime' >> "$E2E_M64_FAKE"
case "${MODE:-ok}" in
  ok) exit 0 ;;
  fail) exit 7 ;;
  slow) trap 'sleep 1; echo child-exit >> "$E2E_M64_LOG"; exit 0' TERM; touch "$CASE/ready"; while :; do sleep 0.1; done ;;
  stubborn) trap '' TERM; touch "$CASE/ready"; while :; do sleep 0.1; done ;;
esac
CHILD
chmod +x "$T/child"
for n in 0 1 2 3; do printf '#!/bin/sh\nexit %s\n' "$n" > "$T/pgrep$n"; chmod +x "$T/pgrep$n"; done

fails=0
check() { if eval "$2"; then echo "OK   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
# start <ім'я> — готує ізольований випадок; далі run / runbg.
start() {
  CASE="$T/$1"; mkdir -p "$CASE/tmp"
  printf 'current test.UA\nenabled test.UA\nenabled test.US\nenabled com.apple.keylayout.PolishPro' > "$CASE/state"
  : > "$CASE/log"
}
# exec: $! фонового запуску має бути самим run.sh, а не проміжним subshell; тому поза `&` викликаємо в дужках.
env_run() {
  exec env CASE="$CASE" TMPDIR="$CASE/tmp" E2E_M64_BIN="$T/child" E2E_M64_SOURCES="$T/sources" E2E_M64_FAKE="$CASE/state" \
      E2E_M64_LOG="$CASE/log" E2E_M64_DOMAIN="ua.uaswitch.mac.test-run-none" E2E_M64_PGREP="$T/pgrep1" "$@" "$HERE/run.sh"
}
ours_left() { grep -cE '^enabled .*keylayout\.(Russian|Byelorussian)' "$CASE/state"; }
kept() { ls "$CASE/tmp"/e2e-m64.*/snapshot >/dev/null 2>&1; }
removed() { [ -z "$(ls "$CASE/tmp")" ]; }

start ok; (env_run) > "$CASE/out" 2>&1; rc=$?
check "успіх: код 0" '[ $rc = 0 ]'
check "успіх: увімкнене тестом вимкнено, тека прибрана" '[ "$(ours_left)" = 0 ] && removed'
check "успіх: раніше увімкнений PolishPro не чіпали" 'grep -q PolishPro "$CASE/state" && ! grep -qE "(enable|disable) .*PolishPro" "$CASE/log"'

start fail; (env_run MODE=fail) > "$CASE/out" 2>&1; rc=$?
check "провал тесту: код 7 збережено, стан відновлено" '[ $rc = 7 ] && [ "$(ours_left)" = 0 ] && removed'

start foreign; (env_run FOREIGN=1) > "$CASE/out" 2>&1; rc=$?
check "стороннє джерело не вимикається, лише попередження" '[ $rc = 0 ] && grep -q com.third.ime "$CASE/state" && grep -q "сторонні" "$CASE/out" && ! grep -q "disable com.third" "$CASE/log"'

for sig in HUP:129 INT:130 TERM:143; do
  name="${sig%:*}"; want="${sig#*:}"
  for scope in process group; do
    start "$name-$scope"; env_run MODE=slow > "$CASE/out" 2>&1 & pid=$!
    for _ in $(seq 100); do [ -f "$CASE/ready" ] && break; sleep 0.1; done
    if [ "$scope" = group ]; then kill -"$name" -- -"$pid"; else kill -"$name" "$pid"; fi
    wait "$pid"; rc=$?
    cpid="$(cat "$CASE/child.pid")"
    check "$name ($scope): код $want" '[ $rc = $want ]'
    check "$name ($scope): дочірній процес завершено, стан відновлено" '! kill -0 "$cpid" 2>/dev/null && [ "$(ours_left)" = 0 ] && removed'
    if [ "$scope" = process ]; then # за сигналу всій групі дочірній отримує його сам, порядок тут не відрізнити
      check "$name ($scope): спершу завершився дочірній, потім відновлення" '[ "$(grep -nm1 child-exit "$CASE/log" | cut -d: -f1)" -lt "$(grep -nm1 "^disable" "$CASE/log" | cut -d: -f1)" ]'
    fi
  done
done

start stubborn; env_run MODE=stubborn > "$CASE/out" 2>&1 & pid=$!
for _ in $(seq 100); do [ -f "$CASE/ready" ] && break; sleep 0.1; done
kill -TERM "$pid"; sleep 1; kill -TERM "$pid" 2>/dev/null; wait "$pid"; rc=$?
check "дочірній ігнорує TERM, повторний сигнал: KILL, стан відновлено" '[ $rc = 143 ] && ! kill -0 "$(cat "$CASE/child.pid")" 2>/dev/null && [ "$(ours_left)" = 0 ] && removed'

for f in select noswitch; do
  start "$f"
  # тест «перемкнув» розкладку: під час відновлення її треба повернути, а це не виходить
  printf '#!/usr/bin/env bash\nsed -i "" "s/^current .*/current com.apple.keylayout.Russian/" "$E2E_M64_FAKE"\n' > "$T/child-switch"; chmod +x "$T/child-switch"
  (env_run E2E_M64_BIN="$T/child-switch" E2E_M64_FAKE_FAIL="$f") > "$CASE/out" 2>&1; rc=$?
  check "$f: перемикання не підтверджене — код 1, нічого не вимкнено, знімок збережено" '[ $rc = 1 ] && ! grep -q "^disable" "$CASE/log" && [ "$(ours_left)" = 4 ] && kept'
done

start disable; (env_run E2E_M64_FAKE_FAIL=disable) > "$CASE/out" 2>&1; rc=$?
check "помилка TISDisable: код 1, знімок збережено" '[ $rc = 1 ] && kept'

start enable; (env_run E2E_M64_FAKE_FAIL=enable) > "$CASE/out" 2>&1; rc=$?
check "помилка TISEnable: тест не запускається, код 2" '[ $rc = 2 ] && [ ! -f "$CASE/child.pid" ] && removed'

start nobin; (env_run E2E_M64_BIN="$T/absent") > "$CASE/out" 2>&1; rc=$?
check "немає програми: код 2, нічого не чіпали" '[ $rc = 2 ] && [ ! -s "$CASE/log" ]'

for n in 0 2 3; do
  start "case-pgrep$n"; (env_run E2E_M64_PGREP="$T/pgrep$n") > "$CASE/out" 2>&1; rc=$?
  check "pgrep повернув $n: код 2, тест і розкладки не чіпались" '[ $rc = 2 ] && [ ! -f "$CASE/child.pid" ] && [ ! -s "$CASE/log" ]'
done

# справжній pgrep: підставний процес з іменем uaswitch-mac, запущений з аргументами
cp /bin/sleep "$T/uaswitch-mac"
"$T/uaswitch-mac" 60 & other=$!
sleep 0.5
start running; (env_run E2E_M64_PGREP=pgrep) > "$CASE/out" 2>&1; rc=$?
check "запущений uaswitch-mac з аргументами: код 2, тест не стартує" '[ $rc = 2 ] && [ ! -f "$CASE/child.pid" ] && [ ! -s "$CASE/log" ]'
check "сторонній процес не завершено" 'kill -0 "$other" 2>/dev/null'
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null

echo "test-run: провалів $fails"
exit $((fails > 0))

#!/bin/bash
# Единая установка клиентов remote-pc-manager на физические устройства через xcrun devicectl
# (маршрут Xcode CLI — без AltStore): iPhone / iPad / Apple Watch — один скрипт, кнопками или аргументом.
#
# Режимы:
#   ./install_devicectl.sh                 # выбор устройства кнопками (osascript-список;
#                                        #   если диалог недоступен — нумерованное меню в терминале)
#   ./install_devicectl.sh iphone | ipad | watch | all   # неинтерактивно (для повтора/cron)
#   ./install_devicectl.sh all skip-build  # переустановить без пересборки
#
# Маппинг: iPhone/iPad → таргет RemotePC, sdk iphoneos, bundle ru.vmitin.remotepc
#          Apple Watch  → таргет RemotePC-Watch, sdk watchos27.2, bundle ru.vmitin.remotepc.watch
#
# Сборка один раз на таргет, не на устройство: all = 2 сборки (iOS + watch), до 3 установок.
# iPad — тот же iOS-таргет, что и iPhone (универсальный RemotePC.app), отличается только UDID.
#
# Требования: Apple ID в Xcode (Settings → Accounts), устройство paired/по USB, Developer Mode ON,
# экран разблокирован в момент install/launch (иначе «device was still locked»/таймаут туннеля —
# ретраи встроены, но спящее устройство ретраем не лечится). Подпись: бесплатный Apple ID, 7 дней.
# Bash 3.2-совместимо (macOS /bin/bash): без ассоциативных массивов и mapfile.

set -euo pipefail
cd "$(dirname "$0")"

ROOT="$(pwd)"
CONFIG="Debug"
SKIP_BUILD=0
MODE=""
UDID_PHONE="${RPCM_IOS_UDID:-}"
UDID_WATCH="${RPCM_WATCH_UDID:-}"

IOS_SCHEME="RemotePC"
IOS_TARGET="RemotePC"
IOS_BUNDLE="ru.vmitin.remotepc"
IOS_SDK="iphoneos"
IOS_APP="$ROOT/build/Build/Products/$CONFIG-$IOS_SDK/$IOS_TARGET.app"
IOS_APP="$ROOT/build/Build/Products/Debug-$IOS_SDK/$IOS_TARGET.app"
IOS_BIN="$IOS_APP/$IOS_TARGET"

WATCH_TARGET="RemotePC-Watch"
WATCH_BUNDLE="ru.vmitin.remotepc.watch"
WATCH_SDK="watchos27.2"
WATCH_APP="$ROOT/build/Debug-watchos/$WATCH_TARGET.app"
WATCH_BIN="$WATCH_APP/$WATCH_TARGET"

# ── Скаляры инвентаря (bash 3.2: без declare -A) ──
N_IPHONE=""; U_IPHONE=""; S_IPHONE=""
N_IPAD=""; U_IPAD=""; S_IPAD=""
N_WATCH=""; U_WATCH=""; S_WATCH=""

scan_devices() {
  local line ud name state type
  while IFS= read -r line || [ -n "$line" ]; do
    line="$(sed -E 's/[[:space:]]+$//' <<<"$line")"
    [[ "$line" =~ (physical|simulated)[[:space:]]*$ ]] || continue
    [ "${BASH_REMATCH[1]}" = "physical" ] || continue
    ud="$(grep -oE '0000[0-9A-Fa-f-]{21}' <<<"$line" | head -1)"
    [ -z "$ud" ] && continue
    name="$(sed -E "s/$ud.*//" <<<"$line" | sed -E 's/[[:space:]]+$//')"
    state="$(grep -oE 'available|shutdown|connected|no DDI' <<<"$line" | head -1 || echo unknown)"
    if [[ "$line" == *"Apple Watch"* ]]; then type=watch
    elif [[ "$line" == *"iPad"* ]]; then type=ipad
    elif [[ "$line" == *"iPhone"* ]]; then type=iphone
    else continue
    fi
    case "$type" in
      iphone) U_IPHONE="$ud"; N_IPHONE="$name"; S_IPHONE="$state";;
      ipad)   U_IPAD="$ud";   N_IPAD="$name";   S_IPAD="$state";;
      watch)  U_WATCH="$ud";  N_WATCH="$name";  S_WATCH="$state";;
    esac
  done < <(xcrun devicectl list devices 2>/dev/null | sed '1d' || true)
}
scan_devices

# ── Выбор режима: кнопки (osascript) или нумерованное меню ──
choose_mode() {
  local opts=() first o t sel idx pick list
  [ -n "$U_IPHONE" ] && opts+=("iPhone — $N_IPHONE")
  [ -n "$U_IPAD" ]   && opts+=("iPad — $N_IPAD")
  [ -n "$U_WATCH" ]  && opts+=("Apple Watch — $N_WATCH")
  if [ ${#opts[@]} -eq 0 ]; then echo "Нет физических устройств в devicectl (проверьте USB/Developer Mode)."; exit 1; fi
  if [ ${#opts[@]} -gt 1 ]; then opts+=("Все три"); fi
  if command -v osascript >/dev/null 2>&1; then
    list="choose from list {"
    first=1
    for o in "${opts[@]}"; do
      [ $first -eq 1 ] && first=0 || list="$list,"
      list="$list \"$o\""
    done
    list="$list} with title \"devicectl install\" with prompt \"Куда ставить?\""
    pick="$(osascript -e "$list" 2>/dev/null || true)"
    [ -z "$pick" ] && { echo "Отменено."; exit 1; }
    case "$pick" in
      *"Apple Watch"*) MODE="watch";; *"Все три"*) MODE="all";; *"iPad"*) MODE="ipad";; *"iPhone"*) MODE="iphone";;
    esac
  else
    echo "Устройства:"; idx=1
    [ -n "$U_IPHONE" ] && echo "  $idx) $N_IPHONE (iphone)" && idx=$((idx+1))
    [ -n "$U_IPAD" ]   && echo "  $idx) $N_IPAD (ipad)"     && idx=$((idx+1))
    [ -n "$U_WATCH" ]  && echo "  $idx) $N_WATCH (watch)"   && idx=$((idx+1))
    ALL_IDX=""
    [ $idx -gt 2 ] && echo "  $idx) Все три" && ALL_IDX=$idx
    read -rp "Выбор: " sel
    idx=1
    [ -n "$U_IPHONE" ] && { [ "$sel" = "$idx" ] && MODE="iphone"; idx=$((idx+1)); }
    [ -n "$U_IPAD" ]   && { [ "$sel" = "$idx" ] && MODE="ipad";   idx=$((idx+1)); }
    [ -n "$U_WATCH" ]  && { [ "$sel" = "$idx" ] && MODE="watch";  idx=$((idx+1)); }
    [ -n "${ALL_IDX:-}" ] && [ "$sel" = "$ALL_IDX" ] && MODE="all"
    [ -z "$MODE" ] && { echo "Отменено."; exit 1; }
  fi
}

if [ -z "$MODE" ]; then choose_mode; fi

case "$MODE" in
  iphone) KINDS="iphone";; ipad) KINDS="ipad";; watch) KINDS="watch";; all) KINDS="iphone ipad watch";;
esac

# xcodeproj: перегенерировать, только если project.yml новее (правило из skill)
[ "$ROOT/project.yml" -nt "$ROOT/RemotePC.xcodeproj" ] && { echo "→ project.yml новее xcodeproj: xcodegen generate"; xcodegen generate; }

# ── Gate: бинарник новее последней правки исходников (урок stale-билда 02:53) ──
gate() {
  local bin="$1" bm ns
  bm="$(stat -f %m "$bin" 2>/dev/null || echo 0)"
  ns="$(find "$ROOT" -name '*.swift' -not -path '*/build/*' -print 2>/dev/null | xargs stat -f %m 2>/dev/null | sort -rn | head -1)"
  if [ "$bm" -lt "$ns" ]; then
    echo "⚠️  Gate провален: бинарник старее исходников (stale-билд). Пересоберите без skip-build."
    exit 1
  fi
  echo "→ gate OK: бинарник новее исходников ($(stat -f '%Sm' "$bin"))"
}

# ── Сборка одного таргета: ios (общий для iPhone/iPad) | watch ──
build_ios() {
  [ "$SKIP_BUILD" = 1 ] && return 0
  rm -rf build
  # generic/platform=iphoneos: реестр xcodebuild сейчас не видит iPhone/iPad (видит только
  # devicectl) — generic-сборка от реестра не зависит, подпись/UDID применяет devicectl при install
  echo "→ сборка $IOS_TARGET ($CONFIG-$IOS_SDK, generic/platform=iphoneos)"
  xcodebuild build -project "$ROOT/RemotePC.xcodeproj" -scheme "$IOS_SCHEME" \
    -configuration "$CONFIG" -sdk "$IOS_SDK" -destination "generic/platform=iphoneos" \
    -allowProvisioningUpdates -derivedDataPath "$ROOT/build/" \
    2>&1 | grep --color=always -E "error:|warning:|BUILD" | tail -3 || true
  [ -d "$IOS_APP" ] || { echo "ОШИБКА: не собрано $IOS_APP"; return 1; }
  gate "$IOS_BIN"
  BUILD_IOS_OK=1
}

build_watch() {
  [ "$SKIP_BUILD" = 1 ] && return 0
  rm -rf build
  echo "→ сборка $WATCH_TARGET ($CONFIG-$WATCH_SDK, fast path без destination — UDID уже в профиле)"
  if xcodebuild build -target "$WATCH_TARGET" -sdk "$WATCH_SDK" -configuration "$CONFIG" \
       2>&1 | tail -1 | grep -q 'BUILD SUCCEEDED'; then
    : # ok
  else
    echo "→ fast path не удался (профиль/UDID?) — полный flow с destination + allowProvisioningUpdates"
    WATCH_APP="$ROOT/build/Build/Products/Debug-$WATCH_SDK/$WATCH_TARGET.app"
    WATCH_BIN="$WATCH_APP/$WATCH_TARGET"
    xcodebuild build -project "$ROOT/RemotePC.xcodeproj" -scheme "$WATCH_TARGET" \
      -sdk "$WATCH_SDK" -configuration "$CONFIG" -destination "platform=watchOS,id=${U_WATCH}" \
      -allowProvisioningUpdates -derivedDataPath "$ROOT/build/" \
      2>&1 | grep --color=always -E "error:|warning:" | tail -3 || true
  fi
  [ -d "$WATCH_APP" ] || { echo "ОШИБКА: не собрано $WATCH_APP"; return 1; }
  gate "$WATCH_BIN"
  BUILD_WATCH_OK=1
}

# ── Установка + launch + verify одного устройства (транзиент: 3 попытки) ──
install_one() {
  local kind="$1" app="$2" bundle="$3" ud="$4" attempt
  echo "→ install $kind ($ud)"
  for attempt in 1 2 3; do
    if xcrun devicectl device install app --device "$ud" "$app" 2>&1 | tail -1 | grep -q 'bundleID'; then break; fi
    echo "  попытка $attempt (транзиент туннеля — пауза 15 с)"; sleep 15
  done
  if ! xcrun devicectl device install app --device "$ud" "$app" 2>&1 | tail -2; then
    echo "  ❌ install $kind не удался после 3 попыток"; return 1
  fi
  echo "→ launch $bundle"
  xcrun devicectl device process launch --device "$ud" "$bundle" 2>&1 | tail -1 || true
  sleep 6
  if xcrun devicectl device info processes --device "$ud" 2>/dev/null | grep -qi remotepc; then
    echo "✅ $kind: процесс жив"; return 0
  fi
  echo "⚠️  $kind: процесс не найден после launch (экран разблокирован? Developer Mode ON?)"
  return 1
}

# ── main ──
DID_IOS=0 DID_WATCH=0
BUILD_IOS_OK=0 BUILD_WATCH_OK=0
FAILS=()
for t in $KINDS; do
  case "$t" in iphone) ud="$U_IPHONE"; st="$S_IPHONE"; name="$N_IPHONE";; esac
  case "$t" in ipad)   ud="$U_IPAD";   st="$S_IPAD";   name="$N_IPAD";; esac
  case "$t" in watch)  ud="$U_WATCH";  st="$S_WATCH";  name="$N_WATCH";; esac
  [ -z "$ud" ] && { echo "⚠️  нет физического $t в devicectl (пропуск)"; continue; }
  case "$st" in *"no DDI"*) echo "⚠️  $t («$name»): no DDI — Developer Mode OFF (Настройки → Конфиденциальность → Developer Mode → ON, перезапуск)";; esac
  case "$st" in *"shutdown"*) echo "⚠️  $t («$name»): спят — разбудите и разблокируйте, иначе туннель порвётся";; esac
  if [ "$t" = "watch" ]; then
    ud="${UDID_WATCH:-$ud}"
    if [ "$DID_WATCH" = 0 ]; then
      build_watch && DID_WATCH=1
      [ "$DID_WATCH" = 0 ] && { echo "❌ watch: сборка не удалась — установка пропущена"; FAILS+=("watch"); continue; }
    fi
    [ "$BUILD_WATCH_OK" = 1 ] && install_one watch "$WATCH_APP" "$WATCH_BUNDLE" "$ud" || FAILS+=("watch")
  else
    if [ "$DID_IOS" = 0 ]; then
      build_ios && DID_IOS=1
      [ "$DID_IOS" = 0 ] && { echo "❌ ios: сборка не удалась — установка $t пропущена"; FAILS+=("$t"); continue; }
    fi
    install_one "$t" "$IOS_APP" "$IOS_BUNDLE" "$ud" || FAILS+=("$t")
  fi
done

echo ""
echo "Готово. Удалить: xcrun devicectl device uninstall app --device <UDID> <bundle>"
echo "Подпись живёт 7 дней (бесплатный аккаунт) — потом пересобрать и переставить."
[ ${#FAILS[@]} -gt 0 ] && { echo "❌ провалены: ${FAILS[*]}"; exit 1; }
exit 0

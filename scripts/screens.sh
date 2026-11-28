#!/bin/zsh
# Captures raw simulator screenshots of each screen (Debug build with demo data).
# Usage: scripts/screens.sh <sim-udid> <outdir> <lang> <locale>
SIM=$1; OUT=$2; LANG=$3; LOC=$4
mkdir -p $OUT
for s in chats chat group feed nearby settings; do
  xcrun simctl terminate $SIM com.vocemesh.messenger 2>/dev/null
  xcrun simctl launch $SIM com.vocemesh.messenger -resetVoce -demoData -screen $s -AppleLanguages "($LANG)" -AppleLocale $LOC >/dev/null
  sleep 5
  xcrun simctl io $SIM screenshot $OUT/$s.png >/dev/null 2>&1
done
echo captured

#!/bin/sh
# Renders THIRD-PARTY-NOTICES.md as Credits.rtf, which the standard About panel shows.
# usage: tools/make-credits.sh <notices.md> <Credits.rtf>
set -eu
[ $# -eq 2 ] || { echo "usage: $0 <notices.md> <Credits.rtf>" >&2; exit 2; }
perl -CSD -ne '
  BEGIN { print "{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0\\fswiss Helvetica;}}\\f0\\fs18\n" }
  chomp; s/^#+\s*//; s/^```.*$//;
  s/([\\{}])/\\$1/g;
  s/([^\x00-\x7f])/sprintf("\\u%d?", ord($1) > 32767 ? ord($1) - 65536 : ord($1))/ge;
  print "$_\\line\n";
  END { print "}\n" }
' "$1" > "$2"

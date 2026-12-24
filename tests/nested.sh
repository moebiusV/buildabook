#!/bin/sh
# nested.sh -- the nested sections (DESIGN-NESTING.md): each directory of tests/nested holds an outline.txt and
# either rendered.txt (the expected "uuid rendered depth" of every entry) or error.txt (text the error must contain).
# Run by `make check`.  BUILDABOOK names the program (default ./buildabook).
BUILDABOOK=${BUILDABOOK:-./buildabook}
case $BUILDABOOK in /*) ;; *) BUILDABOOK=$PWD/$BUILDABOOK ;; esac
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$(dirname "$0")/../tmp"; T=$(mktemp -d "$(cd "$(dirname "$0")/.." && pwd)/tmp/test.XXXXXX"); trap 'rm -rf "$T"' EXIT
ok=0; bad=0
for d in "$HERE"/nested/*/; do
	name=$(basename "$d")
	cp "$d/outline.txt" "$T/outline.txt"
	rm -f "$T/nm.csv"
	if [ -f "$d/error.txt" ]; then
		if (cd "$T" && "$BUILDABOOK" number-map --number-map nm.csv) >"$T/out.txt" 2>&1; then
			echo "FAIL $name: expected an error, the build succeeded"; bad=$((bad+1))
		elif grep -qF "$(cat "$d/error.txt")" "$T/out.txt"; then ok=$((ok+1))
		else echo "FAIL $name: the error is not as expected"; cat "$T/out.txt"; bad=$((bad+1)); fi
	else
		if ! (cd "$T" && "$BUILDABOOK" number-map --number-map nm.csv) >"$T/out.txt" 2>&1; then
			echo "FAIL $name: the build failed"; cat "$T/out.txt"; bad=$((bad+1)); continue
		fi
		# uuid, rendered and (when the outline is nested) depth; the chapters carry no depth
		tr -d '\r' < "$T/nm.csv" | awk -F, 'NR>1 {print $1, $8, $10}' | sed 's/ *$//' > "$T/got.txt"
		if diff -u "$d/rendered.txt" "$T/got.txt" >"$T/diff.txt"; then ok=$((ok+1))
		else echo "FAIL $name"; cat "$T/diff.txt"; bad=$((bad+1)); fi
	fi
done
echo "nested sections: $ok passed, $bad failed"
[ "$bad" -eq 0 ]

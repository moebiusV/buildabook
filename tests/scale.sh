#!/bin/sh
# scale.sh -- the big synthetic set, NOT run by `make check`: a work of the size of the Encyclopaedia Britannica.
#
#   tests/scale.sh [DIR [VOLUMES [ARTICLES_PER_VOLUME [KB_PER_ARTICLE]]]]
#
# Generates (tests/scale-gen.py) 30 volumes of 2,000 articles of 20 KB by default (60,000 articles as chapters,
# about 480,000 sections, 90,000 figures, a table of 10,000 rows, a bibliography, hundreds of thousands of index
# markers; about 1.5 GB and 870,000 lines of outline), runs every stage under /usr/bin/time -v and prints the wall
# time and the peak memory of each.  DIR defaults to /var/tmp/buildabook-scale (it needs about 2 GB free and is
# removed at the end unless KEEP=1).  BUILDABOOK names the program; JOBS the number of volumes built at once.
# The PDF stage is run for one volume only (typst compiles tens of thousands of pages slowly: see the output).
BUILDABOOK=${BUILDABOOK:-./buildabook}
export BUILDABOOK_STACK_MB=${BUILDABOOK_STACK_MB:-8192}   # chapters of hundreds of MB
case $BUILDABOOK in /*) ;; *) BUILDABOOK=$PWD/$BUILDABOOK ;; esac
HERE=$(cd "$(dirname "$0")" && pwd)
D=${1:-/var/tmp/buildabook-scale}
VOLS=${2:-30}; ARTS=${3:-2000}; KB=${4:-20}; JOBS=${JOBS:-4}
[ -n "$KEEP" ] || trap 'rm -rf "$D"' EXIT
rm -rf "$D"; mkdir -p "$D"
echo "free: $(df -h "$D" | tail -1 | awk '{print $4}') on $D; memory: $(free -g | awk '/Mem:/ {print $2" GB"}')"
python3 "$HERE/scale-gen.py" "$D/set" "$VOLS" "$ARTS" "$KB" --table-rows 10000 || exit 1
du -sh "$D/set" | awk '{print "size of the sources: "$1}'
cd "$D/set" || exit 1
run() {   # run NAME ARGS...
	name=$1; shift
	/usr/bin/time -v "$BUILDABOOK" "$@" >"$D/$name.out" 2>"$D/$name.err"; st=$?
	t=$(grep "Elapsed (wall" "$D/$name.err" | sed 's/.*): //'); m=$(grep "Maximum resident" "$D/$name.err" | awk '{printf "%.1f GB", $6/1048576}')
	echo "$name: exit $st, wall $t, peak memory $m (of the largest process; volumes run $JOBS at a time)"
}
run check check
run number-map number-map
run typst typst --jobs "$JOBS"
run typst-again typst --jobs "$JOBS"
run markdown markdown --jobs "$JOBS"
run set-page set
# typst's own time: a volume of tens of thousands of pages is not compiled here; a sample of about 1,000 pages is, with
# every stage (typst, pdf, the second pass for the page maps, the set title page, the markdown copy), and the figures are
# for extrapolation (the time of typst is linear in the pages: see LANGUAGE.md, Tables)
SAMPLE_ARTS=${SAMPLE_ARTS:-60}
python3 "$HERE/scale-gen.py" "$D/sample" 2 "$SAMPLE_ARTS" "$KB" --table-rows 1000 --page-refs >/dev/null || exit 1
cd "$D/sample" || exit 1
run sample-build
for f in syn-1.pdf syn-2.pdf syn-3.pdf; do
	[ -f "$f" ] && echo "  $f: $(pdfinfo "$f" 2>/dev/null | sed -n 's/^Pages: *//p') pages"
done
run sample-html html --jobs "$JOBS"
run sample-markdown markdown --jobs "$JOBS"

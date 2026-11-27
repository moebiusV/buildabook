#!/bin/sh
# mkdeb.sh -- a static buildabook_<version>_amd64.deb from a commit of this repository.
#
#   tools/mkdeb.sh [-o OUTDIR] [-t] [COMMIT]
#
# COMMIT defaults to HEAD; OUTDIR to ./dist.  -t runs the unit, nested and features tests against the binary first
# and stops if one fails.  The version is 0.1.0+N, where N is the number of commits up to COMMIT (git rev-list
# --count), so a later commit is always a later version, whatever its hash; the hash is in the notes file.
# Writes OUTDIR/buildabook_<version>_amd64.deb, its .sha256 and buildabook-build-notes.txt.
#
# The build runs in the ada-toolchain container (IMAGE=... to change it), the same one build.sh uses.  gprbuild
# cannot link the Ada runtime statically here (it asks for -lgnat-15), so the link is done by hand from the
# objects gprbuild made.  Nothing in the working tree is used or changed: the source is `git archive COMMIT`.
set -eu

OUT=dist; TEST=0
while getopts o:t o; do
    case $o in o) OUT=$OPTARG ;; t) TEST=1 ;; *) echo "usage: $0 [-o OUTDIR] [-t] [COMMIT]" >&2; exit 2 ;; esac
done
shift $((OPTIND - 1))
REV=$(git rev-parse --verify "${1:-HEAD}^{commit}")
SHORT=$(git rev-parse --short "$REV")
COUNT=$(git rev-list --count "$REV")
BASE=$(sed -n 's/^AC_INIT(\[buildabook\], \[\([0-9.]*\)\].*/\1/p' configure.ac)
VERSION="${BASE}+${COUNT}"
IMAGE=${IMAGE:-ada-toolchain:edge}
DEB="buildabook_${VERSION}_amd64.deb"

mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
W=$(mktemp -d "$OUT/work.XXXXXX")
trap 'rm -rf "$W"' EXIT
mkdir "$W/src" "$W/root"
git archive "$REV" | tar -x -C "$W/src"

# the static link, and the aunit tests (they need the container's aunit)
docker run --rm -u "$(id -u):$(id -g)" -v "$W/src":/build -w /build "$IMAGE" sh -ec '
    gprbuild -P buildabook.gpr -p -j0 >/dev/null
    A=$(dirname "$(gcc -print-file-name=adalib/libgnat.a)")
    cd obj
    gcc -static-pie buildabook_cli.o b__buildabook_cli.o $(ls *.o | grep -v buildabook_cli) \
        "$A/libgnarl.a" "$A/libgnat.a" -lpthread -lrt -o ../buildabook
    cd ..
    strip buildabook
    gnatls --version | head -1 > compiler.txt
    gprbuild -P tests/tests.gpr -p -j0 >/dev/null
    ./tests/tests | tee tests/unit.txt | grep -E "Run|Success|Failed|Unexpected"
    grep -q "Failed Assertions: 0" tests/unit.txt'
B="$W/src/buildabook"
file "$B" | grep -q 'static-pie linked' || { echo "mkdeb: $B is not statically linked" >&2; exit 1; }
if strings -a "$B" | grep -q -E '/home/|/Users/'; then echo "mkdeb: a home path is in the binary" >&2; exit 1; fi
if [ $TEST = 1 ]; then
    (cd "$W/src" && BUILDABOOK="$W/src/buildabook" sh tests/nested.sh && BUILDABOOK="$W/src/buildabook" sh tests/features.sh)
fi

# the package
R="$W/root"
install -d "$R/DEBIAN" "$R/usr/bin" "$R/usr/share/man/man1" "$R/usr/share/man/man5" \
    "$R/usr/share/buildabook/template" "$R/usr/share/buildabook/tools" "$R/usr/share/doc/buildabook"
install -m 0755 "$B" "$R/usr/bin/buildabook"
gzip -9n -c "$W/src/man/buildabook.1" > "$R/usr/share/man/man1/buildabook.1.gz"
for f in "$W"/src/man/buildabook-*.5; do gzip -9n -c "$f" > "$R/usr/share/man/man5/$(basename "$f").gz"; done
install -m 0644 "$W"/src/template/*.typ "$R/usr/share/buildabook/template/"
install -m 0644 "$W"/src/tools/*.py "$R/usr/share/buildabook/tools/"
install -m 0644 "$W/src/COPYING" "$R/usr/share/doc/buildabook/copyright"
install -m 0644 "$W/src/README.md" "$W/src/LANGUAGE.md" "$W/src/NEWS" "$R/usr/share/doc/buildabook/"
cat > "$R/DEBIAN/control" <<EOF
Package: buildabook
Version: $VERSION
Architecture: amd64
Maintainer: buildabook packagers <noreply@example.org>
Installed-Size: $(du -sk "$R" | cut -f1)
Section: text
Priority: optional
Homepage: https://github.com/moebiusV/buildabook
Description: outline-language book builder (static build)
 buildabook reads a book's outline and book.conf, resolves cross-references
 and writes a Typst document (PDF, HTML) with a number map.  This is a
 statically linked build with no dependencies.  The build and html commands
 need typst on the PATH.
EOF
fakeroot dpkg-deb --build --root-owner-group "$R" "$OUT/$DEB" >/dev/null
(cd "$OUT" && sha256sum "$DEB" > "$DEB.sha256")
cat > "$OUT/buildabook-build-notes.txt" <<EOF
buildabook build notes
======================

Package:   $DEB   (version $BASE+<number of commits up to the revision>)
git:       $REV  ($COUNT commits)
Compiler:  $(cat "$W/src/compiler.txt"), musl, in the $IMAGE container
Binary:    $(file -b "$B")
Tests:     aunit $(grep -E 'Successful Tests' "$W/src/tests/unit.txt" | tr -s ' ')$( [ $TEST = 1 ] && echo '; nested and features pass' || echo '; nested and features not run (-t)')
Build:     tools/mkdeb.sh $REV  (git archive, gprbuild, a hand-made static link, strip, fakeroot dpkg-deb)
Contents:  /usr/bin/buildabook, man pages (1 and 5), /usr/share/buildabook/{template,tools}, /usr/share/doc/buildabook/
typst is not included: 'buildabook build' and 'html' need it on the PATH.

Install:   sudo dpkg -i $DEB
EOF
echo "==> $OUT/$DEB ($SHORT)"

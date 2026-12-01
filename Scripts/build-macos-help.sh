#!/bin/sh
set -eu

source_book=$1
installed_book=$2

/bin/mkdir -p "$installed_book"
/usr/bin/rsync -r --delete "$source_book/" "$installed_book/"

for language in cs en; do
    localized_help="$installed_book/Contents/Resources/$language.lproj"
    /usr/bin/hiutil -I lsm -C -a -l "$language" -f "$localized_help/Kastan.helpindex" "$localized_help"
    /usr/bin/hiutil -I corespotlight -C -a -l "$language" -f "$localized_help/Kastan.cshelpindex" "$localized_help"
done

#!/bin/sh
set -eu

source_book=$1
installed_book=$2
app_version=${MARKETING_VERSION:-}
if [ -n "$app_version" ] && [ -n "${CURRENT_PROJECT_VERSION:-}" ]; then
    app_version="$app_version ($CURRENT_PROJECT_VERSION)"
fi

/bin/mkdir -p "$installed_book"
/usr/bin/rsync -r --delete --exclude='help-contents.html' "$source_book/" "$installed_book/"
/usr/bin/xcrun swift -module-cache-path "${MODULE_CACHE_DIR:-${TMPDIR:-/tmp}/kastan-help-module-cache}" \
    "$(dirname "$0")/generate-help-tip-symbol.swift" \
    "$installed_book/Contents/Resources/help-tip-lightbulb.png"

for language in cs en; do
    localized_help="$installed_book/Contents/Resources/$language.lproj"
    contents="$source_book/Contents/Resources/$language.lproj/help-contents.html"
    for page in "$localized_help"/*.html; do
        /usr/bin/awk -v contents="$contents" -v current_link="href=\"${page##*/}\"" -v app_version="$app_version" '
            /<!-- Help contents -->/ {
                while ((status = getline line < contents) > 0) {
                    if (index(line, current_link)) {
                        sub(current_link, "& aria-current=\"page\"", line)
                    }
                    print line
                }
                if (status < 0) exit 1
                next
            }
            /@APP_VERSION@/ {
                if (app_version != "") {
                    sub(/@APP_VERSION@/, app_version)
                    print
                }
                next
            }
            { print }
        ' "$page" > "$page.tmp"
        /bin/mv "$page.tmp" "$page"
    done
    /usr/bin/hiutil -I lsm -C -a -l "$language" -f "$localized_help/Kastan.helpindex" "$localized_help"
    /usr/bin/hiutil -I corespotlight -C -a -l "$language" -f "$localized_help/Kastan.cshelpindex" "$localized_help"
done

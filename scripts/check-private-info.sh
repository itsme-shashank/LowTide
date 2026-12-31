#!/bin/bash
# Stops private information from being committed or pushed.
#
#   scripts/check-private-info.sh            check every file git would publish
#   scripts/check-private-info.sh --staged   check the next commit (used by the pre-commit hook)
#   scripts/check-private-info.sh --push     check commits about to leave this Mac (used by the pre-push hook)
#   scripts/check-private-info.sh --build x  check the finished app in folder x (used by release.sh)
#
# Your details are read from this Mac each time, so nothing private is written in this file.
# To block more words, run: git config --add lowtide.private "some words"   (stays on this Mac)
# To allow an email address you're happy to publish: git config lowtide.publicEmail "address"

set -uo pipefail
export LC_ALL=C   # so that grep and tr also read files that aren't text
cd "$(git rev-parse --show-toplevel)" || exit 1

problems=0
text="$(mktemp -t lowtide-check)"
trap 'rm -f "$text"' EXIT

report() {
    printf '  %s\n' "$1"
    problems=$((problems + 1))
}

# MARK: What counts as private

public_email="$(git config lowtide.publicEmail)"

is_private_email() {
    case "$1" in
        "" | "$public_email" | *@users.noreply.github.com | noreply@*) return 1 ;;
        *) return 0 ;;
    esac
}

words=()
add_word() {
    case "$1" in
        "" | admin | guest | local | MacBook* | iMac* | "Mac mini"* | "Mac Studio"*) return ;;
    esac
    [ "${#1}" -ge 5 ] && words+=("$1")
}
add_word "$(id -un)"
add_word "$(id -F 2>/dev/null)"
add_word "$(scutil --get ComputerName 2>/dev/null)"
add_word "$(scutil --get LocalHostName 2>/dev/null)"
for email in "$(git config --global user.email)" "$(git config user.email)"; do
    is_private_email "$email" && add_word "$email"
done
while IFS= read -r word; do add_word "$word"; done < <(git config --get-all lowtide.private)

secrets=(
    'private key|-----BEGIN [A-Z ]*PRIVATE KEY-----'
    'AWS key|AKIA[0-9A-Z]{16}'
    'GitHub token|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,}'
    'API key|sk-[A-Za-z0-9_-]{24,}|AIza[0-9A-Za-z_-]{35}|xox[abprs]-[A-Za-z0-9-]{10,}'
    'Apple team ID|DEVELOPMENT_TEAM = "?[A-Z0-9]{10}'
    "password or token|(password|passwd|secret|api[_-]?key|token)[\"' ]*[:=] *[\"'][^\"' ]{8,}[\"']"
)

private_files='(^|/)(xcuserdata|build|DerivedData|\.claude)/|\.(xcuserstate|p12|p8|cer|pem|key|mobileprovision|provisionprofile)$|\.keychain|(^|/)\.env(\.|$)|(^|/)\.DS_Store$'
placeholder_homes='^/Users/(you|me|name|user|username|example|tester|someone|Shared)$'
harmless_emails='@users\.noreply\.github\.com$|^noreply@|@example\.(com|org)$|^git@github\.com$|@[23]x\.'

# MARK: Checks

# Looks for your details in $text. $1 says where it came from.
check_words() {
    local word line
    for word in ${words[@]+"${words[@]}"}; do
        line="$(grep -a -n -i -F -m1 -- "$word" "$text" | cut -d: -f1)"
        [ -n "$line" ] && report "$1, line $line: a personal detail from this Mac"
    done
}

# Checks the text in $text for everything.
check_text() {
    local entry line found
    check_words "$1"
    found="$(grep -a -o -E '/Users/[A-Za-z0-9._-]+' "$text" | sort -u | grep -v -E "$placeholder_homes")"
    [ -n "$found" ] && report "$1: the path of someone's home folder"
    found="$(grep -a -o -E '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+' "$text" | sort -u | grep -v -E "$harmless_emails")"
    [ -n "$public_email" ] && found="$(printf '%s' "$found" | grep -v -x -F -- "$public_email")"
    # Compressed images can contain random text that looks like an address.
    [ -n "$found" ] && ! is_image "$1" && report "$1: an email address"
    for entry in "${secrets[@]}"; do
        line="$(grep -a -n -i -E -m1 -- "${entry#*|}" "$text" | cut -d: -f1)"
        [ -n "$line" ] && ! is_image "$1" && report "$1, line $line: looks like a ${entry%%|*}"
    done
}

is_image() {
    case "$1" in *.png | *.jpg | *.jpeg | *.gif | *.icns | *.webp) return 0 ;; *) return 1 ;; esac
}

check_name() {
    printf '%s\n' "$1" | grep -q -E "$private_files" && report "$1: this kind of file must stay on your Mac"
}

check_email() {
    is_private_email "$1" && report "$2 would publish a personal email address"
}

email_of() { git var "$1" 2>/dev/null | sed -E 's/.*<(.*)>.*/\1/'; }

case "${1:-}" in
    --staged)
        check_email "$(email_of GIT_AUTHOR_IDENT)" "This commit"
        while IFS= read -r -d '' file; do
            check_name "$file"
            git show ":$file" > "$text"
            check_text "$file"
        done < <(git diff --cached --name-only --diff-filter=ACMR -z)
        ;;
    --push)
        none="0000000000000000000000000000000000000000"
        while read -r _ local_sha _ remote_sha; do
            [ "$local_sha" = "$none" ] && continue
            if [ "$remote_sha" = "$none" ]; then
                commits="$(git rev-list "$local_sha" --not --remotes)"
            else
                commits="$(git rev-list "$remote_sha..$local_sha")"
            fi
            for commit in $commits; do
                short="${commit:0:7}"
                for email in $(git show -s --format='%ae %ce' "$commit"); do check_email "$email" "Commit $short"; done
                git show -s --format='%an%n%cn%n%B' "$commit" > "$text"
                check_text "Commit $short (author or message)"
                while IFS= read -r -d '' file; do
                    check_name "$file"
                    git show "$commit:$file" > "$text"
                    check_text "$file"
                done < <(git diff-tree -r --root --no-commit-id --name-only --diff-filter=ACMR -z "$commit")
            done
        done
        ;;
    --build)
        while IFS= read -r -d '' file; do
            # Some files store text with an empty byte between the letters.
            tr -d '\0' < "$file" > "$text"
            check_words "${file#"$2"/}"
        done < <(find "$2" -type f -print0)
        ;;
    *)
        while IFS= read -r -d '' file; do
            [ -f "$file" ] || continue
            check_name "$file"
            cat -- "$file" > "$text"
            check_text "$file"
        done < <(git ls-files -co --exclude-standard -z)
        ;;
esac

if [ "$problems" -gt 0 ]; then
    cat <<'END'

Stopped, because this would publish private information.
Remove it and try again. For a personal email, use the private address from
GitHub > Settings > Emails:
  git config user.email "ID+username@users.noreply.github.com"
END
    exit 1
fi
[ -t 1 ] && echo "No private information found."
exit 0

#!/bin/zsh
# Publishes site/ to GitHub Pages (the gh-pages branch). Run after pushing main.
set -e
cd "$(dirname "$0")/.."
git branch -D gh-pages >/dev/null 2>&1 || true
git subtree split --prefix site -b gh-pages >/dev/null
git push -f origin gh-pages
git branch -D gh-pages >/dev/null
echo "Site published"

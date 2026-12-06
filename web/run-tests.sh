#!/bin/sh
# Builds both pages, then runs every check against each. Needs: npm i jsdom fake-indexeddb
set -e
cd "$(dirname "$0")"
node build.mjs
node test.mjs | tail -1                     # engine
for PAGE in onedrive-backup.html arcmac-onedrive-backup.html; do
  export PAGE
  echo "== $PAGE"
  node page-test.mjs | tail -1              # the page, driven like a person
  node privacy-test.mjs | tail -1           # "Remember folders" off keeps handles out of storage
  node windows-test.mjs | tail -1           # Windows wording, defaults, switching, a backup
  node schedule-test.mjs | tail -1          # scheduled backup runs by itself when the clock passes its time
  for m in old new legacy-db; do node attack-test.mjs "$PAGE" $m; done   # tampered storage from another local page
done
echo "== branding"
node migrate-test.mjs | tail -1             # plain build: old storage moves over; no old name, arcmac or logo
node brand-test.mjs | tail -1               # arcmac build: logo, credit, contact everywhere
shasum -a 256 onedrive-backup.html arcmac-onedrive-backup.html 2>/dev/null || sha256sum onedrive-backup.html arcmac-onedrive-backup.html

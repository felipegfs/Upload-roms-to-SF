#!/bin/bash
SF_USER="wolfredicopa"
BASE="/home/frs/project/bootleggers-bkp/Shishufied"
UA="Mozilla/5.0"

resolve_afh() {
  local fid="${1##*fid=}"; fid="${fid%%&*}"
  local jar; jar=$(mktemp)
  curl -s -c "$jar" -A "$UA" "https://androidfilehost.com/?fid=$fid" >/dev/null
  curl -s -b "$jar" -A "$UA" \
    -H "Referer: https://androidfilehost.com/?fid=$fid" \
    -H "X-Requested-With: XMLHttpRequest" \
    -d "submit=submit&action=getdownloadmirrors&fid=$fid" \
    "https://androidfilehost.com/libs/otf/mirrors.otf.php" \
  | jq -r '.MIRRORS[0].url // empty'
  rm -f "$jar"
}

while IFS='|' read -r url dest; do
  url=$(echo "$url" | xargs); dest=$(echo "$dest" | xargs)
  [ -z "$url" ] && continue
  echo ">> $url -> $dest"
  direct=$(resolve_afh "$url")
  [ -z "$direct" ] && { echo "$url | $dest" >> falhas.txt; continue; }
  file=$(basename "${direct%%\?*}")

  # monta batch do sftp: cria cada nível da pasta (erro ignorado com "-") e envia
  { p="$BASE"
    IFS='/' read -ra parts <<< "$dest"
    for d in "${parts[@]}"; do p="$p/$d"; echo "-mkdir $p"; done
    echo "put \"$file\" \"$p/$file\""; } > batch.txt

  if curl -fL -A "$UA" -C - -o "$file" "$direct" \
     && sftp -b batch.txt "$SF_USER@frs.sourceforge.net"; then
    rm -f "$file"
  else
    echo "$url | $dest" >> falhas.txt
  fi
done < "$1"

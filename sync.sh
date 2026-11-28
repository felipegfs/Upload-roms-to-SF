#!/bin/bash
SF_USER="wolfredicopa"
BASE="/home/frs/project/bootleggers-bkp/Shishufied"
UA="Mozilla/5.0"
HOST="$SF_USER@frs.sourceforge.net"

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

get_md5() {
  local fid="${1##*fid=}"; fid="${fid%%&*}"
  curl -s -A "$UA" "https://androidfilehost.com/?fid=$fid" \
  | tr '\n' ' ' | grep -oiE 'md5.{0,400}' | grep -oiE '[a-f0-9]{32}' \
  | head -1 | tr 'A-F' 'a-f'
}

remote_has() {  # $1 = caminho remoto completo
  echo "ls \"$1\"" | sftp -q -b - "$HOST" >/dev/null 2>&1
}

while IFS='|' read -r url dest; do
  url=$(echo "$url" | xargs); dest=$(echo "$dest" | xargs)
  [ -z "$url" ] && continue
  echo ">> $url -> $dest"

  direct=$(resolve_afh "$url")
  if [ -z "$direct" ]; then
    echo "   sem mirror no AFH (arquivo removido ou quebrado)"
    echo "$url | $dest" >> falhas.txt
    continue
  fi
  file=$(basename "${direct%%\?*}")
  dir="$BASE/$dest"

  if remote_has "$dir/$file" "$file"; then
    echo "   já existe, pulando: $file"
    continue
  fi

  if ! curl -fL -A "$UA" -C - -o "$file" "$direct"; then
    echo "   falha no download"
    echo "$url | $dest" >> falhas.txt; rm -f "$file"; continue
  fi

  expected=$(get_md5 "$url")
  if [ -n "$expected" ]; then
    actual=$(md5sum "$file" | cut -d' ' -f1)
    if [ "$expected" != "$actual" ]; then
      echo "   MD5 diferente (esperado $expected, veio $actual)"
      echo "$url | $dest" >> falhas.txt; rm -f "$file"; continue
    fi
    echo "   MD5 ok"
  else
    echo "   aviso: não consegui ler o MD5 da página, enviando sem conferir"
  fi

  { p="$BASE"
    IFS='/' read -ra parts <<< "$dest"
    for d in "${parts[@]}"; do p="$p/$d"; echo "-mkdir \"$p\""; done
    echo "put \"$file\" \"$dir/$file.part\""
    echo "rename \"$dir/$file.part\" \"$dir/$file\""; } > batch.txt

  if sftp -b batch.txt "$HOST"; then
    echo "   enviado"
  else
    echo "$url | $dest" >> falhas.txt
  fi
  rm -f "$file"
done < "$1"

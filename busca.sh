#!/bin/bash
# uso: ./buscar.sh [-p] [-m MAXPAGINAS] [termo ...]
# ex:  ./buscar.sh -m 2            (só as 2 primeiras páginas de cada termo)
#      ./buscar.sh -p -shishufied unshishufied
UA="Mozilla/5.0"
LINKS="links.txt"
PUSH=0; MAXP=30
while getopts "pm:" o; do
  case $o in p) PUSH=1;; m) MAXP=$OPTARG;; esac
done
shift $((OPTIND-1))
terms=("$@"); [ ${#terms[@]} -eq 0 ] && terms=("-shishufied" "unshishufied")

touch "$LINKS"; : > $HOME/achados.txt

for term in "${terms[@]}"; do
  for ((page=1; page<=MAXP; page++)); do
    html=$(curl -s -A "$UA" -G "https://androidfilehost.com/" \
      --data-urlencode "w=search" --data-urlencode "s=$term" \
      --data "type=files&sort_by=upload_date&sort_dir=DESC&page=$page")
    items=$(echo "$html" | tr '\n' ' ' \
      | grep -oE 'fid=[0-9]+[^>]*>[[:space:]]*BootleggersROM-[A-Za-z0-9._-]+\.zip' \
      | sed -E 's/^fid=([0-9]+)[^>]*>[[:space:]]*/\1 /')
    [ -z "$items" ] && break
    # para se a página não trouxe nenhum arquivo novo
    novos=$(echo "$items" | awk '{print $1}' | sort -u \
      | grep -vxFf <(awk '{print $1}' $HOME/achados.txt))
    [ -z "$novos" ] && break
    echo "$items" >> $HOME/achados.txt
    echo "'$term' página $page: $(echo "$novos" | wc -l) novos"
    sleep 2
  done
done

added=0
while read -r fid name; do
  grep -q "fid=$fid" "$LINKS" && continue
  if [[ "$name" =~ ^BootleggersROM-[A-Za-z]+4([A-Za-z0-9_]+)\.([0-9]+)\.[0-9]+ ]]; then
    echo "https://androidfilehost.com/?fid=$fid | ${BASH_REMATCH[1]}/${BASH_REMATCH[2]}.x" >> "$LINKS"
    added=$((added+1))
  else
    echo "https://androidfilehost.com/?fid=$fid  # $name" >> revisar.txt
  fi
done < <(sort -u -k1,1 $HOME/achados.txt)

echo "adicionados ao links.txt: $added"
if [ "$PUSH" = 1 ] && [ "$added" -gt 0 ]; then
  git add links.txt && git commit -m "Add $added link(s) da busca" && git push
fi

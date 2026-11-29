#!/bin/bash
SF_USER="wolfredicopa"
ROOT="/home/frs/project/bootleggers-bkp"
UA="Mozilla/5.0"
HOST="$SF_USER@frs.sourceforge.net"
SSH_OPTS="-o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -o ControlMaster=auto -o ControlPath=/tmp/sfmux-%C -o ControlPersist=10m"

PAUSA=3600        # pausa (segundos) quando o SourceForge para de responder
MAX_SEGUIDAS=2    # falhas de conexão seguidas que disparam a pausa
MAX_PAUSAS=2      # depois de tantas pausas, desiste e para
MAX_ENVIOS=3000     # envios por execução (0 = sem limite)
enviados=0

resolve_afh() {
  local fid="${1##*fid=}"; fid="${fid%%&*}"
  local jar resp url try
  jar=$(mktemp)
  for try in 1; do
    curl -s -c "$jar" -A "$UA" "https://androidfilehost.com/?fid=$fid" >/dev/null
    resp=$(curl -s -b "$jar" -A "$UA" \
      -H "Referer: https://androidfilehost.com/?fid=$fid" \
      -H "X-Requested-With: XMLHttpRequest" \
      -d "submit=submit&action=getdownloadmirrors&fid=$fid" \
      "https://androidfilehost.com/libs/otf/mirrors.otf.php")
    url=$(echo "$resp" | jq -r '.MIRRORS[0].url // empty' 2>/dev/null)
    if [ -n "$url" ]; then echo "$url"; rm -f "$jar"; return 0; fi
    echo "   tentativa $try sem link. Resposta: $(echo "$resp" | head -c 150)" >&2
    sleep $((try * 3))
  done
  rm -f "$jar"
  return 1
}

get_md5() {
  local fid="${1##*fid=}"; fid="${fid%%&*}"
  curl -s -A "$UA" "https://androidfilehost.com/?fid=$fid" \
  | tr '\n' ' ' | grep -oiE 'md5.{0,400}' | grep -oiE '[a-f0-9]{32}' \
  | head -1 | tr 'A-F' 'a-f'
}

remote_has() {  # 0 = existe, 1 = não existe, 255 = sem conexão
  local t rc
  for t in 1 2 3; do
    rsync --list-only -e "ssh $SSH_OPTS" "$HOST:$1" >/dev/null 2>&1; rc=$?
    case $rc in
      0) return 0 ;;
      23|3) return 1 ;;
      255|12|30|35) sleep $((t * 5)) ;;
      *) return 1 ;;
    esac
  done
  return 255
}

# retorna 0 = ok/pulado, 1 = falha definitiva (já anotada), 2 = sem conexão
processar() {
  local url="$1" dest="$2" direct file lname kind dir rc expected actual t ok path

  direct=$(resolve_afh "$url")
  if [ -z "$direct" ]; then
    echo "   sem mirror no AFH (arquivo removido ou quebrado)"
    echo "$url | $dest" >> falhas.txt; return 1
  fi
  file=$(basename "${direct%%\?*}")

  lname=$(echo "$file" | tr 'A-Z' 'a-z')
  if   [[ "$lname" == *unshishufied* ]]; then kind="Unshishufied"
  elif [[ "$lname" == *shishufied* ]];   then kind="Shishufied"
  else
    echo "   nome sem Shishufied/Unshishufied: $file"
    echo "$url | $dest" >> falhas.txt; return 1
  fi
  echo "   tipo: $kind"

  dir="$ROOT/$kind/$dest"
  remote_has "$dir/$file"; rc=$?
  if [ $rc -eq 0 ]; then
    echo "   já existe, pulando: $file"; return 0
  elif [ $rc -eq 255 ]; then
    echo "   sem conexão com o SourceForge (nada foi baixado)"; return 2
  fi

  path="$kind/$dest/$file"
  mkdir -p "$kind/$dest"
  if ! curl -fL -A "$UA" -C - -o "$path" "$direct"; then
    echo "   falha no download"
    echo "$url | $dest" >> falhas.txt; rm -f "$path"; return 1
  fi

  expected=$(get_md5 "$url")
  if [ -n "$expected" ]; then
    actual=$(md5sum "$path" | cut -d' ' -f1)
    if [ "$expected" != "$actual" ]; then
      echo "   MD5 diferente (esperado $expected, veio $actual)"
      echo "$url | $dest" >> falhas.txt; rm -f "$path"; return 1
    fi
    echo "   MD5 ok"
  else
    echo "   aviso: não consegui ler o MD5 da página, enviando sem conferir"
  fi

  ok=0
  for t in 1 2 3; do
    if rsync -rtR --partial-dir=.rsync-partial -e "ssh $SSH_OPTS" "$path" "$HOST:$ROOT/"; then
      ok=1; break
    fi
    echo "   rsync falhou (tentativa $t), aguardando..."
    sleep $((t * 5))
  done
  rm -f "$path"
  if [ "$ok" = 1 ]; then
    echo "   enviado"; enviados=$((enviados+1)); return 0
  fi
  return 2
}

seguidas=0; pausas=0
while IFS='|' read -r -u 3 url dest; do
  url=$(echo "$url" | xargs); dest=$(echo "$dest" | xargs)
  [ -z "$url" ] && continue
  echo ">> $url -> $dest"
  processar "$url" "$dest"; rc=$?

  if [ $rc -eq 2 ]; then
    seguidas=$((seguidas+1))
    if [ $seguidas -ge $MAX_SEGUIDAS ]; then
      pausas=$((pausas+1))
      if [ $pausas -gt $MAX_PAUSAS ]; then
        echo "SourceForge continua sem responder. Parando e salvando o restante."
        echo "$url | $dest" >> falhas.txt
        cat <&3 >> falhas.txt
        break
      fi
      echo "   $seguidas falhas de conexão seguidas: pausando $((PAUSA/60)) min..."
      sleep $PAUSA
      seguidas=0
      processar "$url" "$dest"; rc=$?
    fi
  fi

  case $rc in
    0) seguidas=0 ;;
    2) echo "$url | $dest" >> falhas.txt ;;
  esac

  if [ "$MAX_ENVIOS" -gt 0 ] && [ $enviados -ge $MAX_ENVIOS ]; then
    echo "Limite de $MAX_ENVIOS envios atingido. Salvando o restante."
    cat <&3 >> falhas.txt
    break
  fi
  sleep 5
done 3< "$1"

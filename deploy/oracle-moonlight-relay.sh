#!/usr/bin/env bash
# oracle-moonlight-relay.sh - Puente en un VPS (Oracle Cloud) para jugar a la PS5 con
# Moonlight desde una TV en otra casa:
#
#   TV (Moonlight) --internet--> VPS --Tailscale--> PS5 (ProsperoSunshine)
#
# El VPS recibe los puertos de Moonlight y los reenvia (DNAT) a la PS5 por Tailscale.
# La PS5 no abre ningun puerto en el router de casa. Solo pueden entrar las IP
# permitidas (la IP de la casa de la TV, sacada de su dominio DuckDNS).
#
# Uso (como root):
#   TS_AUTHKEY=tskey-...  ALLOW_DOMAIN=casa-de-la-tv.duckdns.org  ./oracle-moonlight-relay.sh
#   ./oracle-moonlight-relay.sh --update      # vuelve a calcular las IP permitidas
#   ./oracle-moonlight-relay.sh --status
#   ./oracle-moonlight-relay.sh --uninstall
#
# Desbloqueo con PS5NAS (si moonlight-unlock.py esta junto a este script al instalar):
# una pagina (servicio moonlight-unlock, en la IP de Tailscale del VPS, puerto 8790) que
# se publica como app de PS5NAS con subdominio. Quien inicia sesion en PS5NAS y pulsa
# "Desbloquear" anade su IP publica a la lista blanca durante UNLOCK_HOURS.
#
# Variables (o en /etc/moonlight-relay.env, que el script crea con permisos 600):
#   TS_AUTHKEY    Clave de Tailscale. Solo hace falta la primera vez; no se guarda.
#   PS5_IP        Destino (obligatorio al instalar). La IP 100.x de Tailscale de la PS5, o
#                 su IP en la red de casa si llega por un router de subred de Tailscale.
#   ALLOW_DOMAIN  Dominio(s) DuckDNS de la casa de la TV, separados por espacios.
#   ALLOW_IPS     IP o redes fijas permitidas, separadas por espacios (opcional).
#   WAN_IF        Interfaz publica del VPS (por defecto, la de la ruta por defecto).
#   UNLOCK        1 = instalar el desbloqueo con PS5NAS (por defecto, si esta moonlight-unlock.py).
#   UNLOCK_PORT   Puerto de la pagina de desbloqueo (8790).
#   UNLOCK_HOURS  Duracion por defecto de cada desbloqueo, en horas (12; de 1 a 168). La
#                 pagina ofrece ademas 7 dias, 30 dias y permanente.
#
# Es idempotente: se puede ejecutar las veces que haga falta.
set -euo pipefail

NAME=moonlight-relay
ENV_FILE=/etc/$NAME.env
BIN=/usr/local/sbin/$NAME
TCP_PORTS="47984,47989,48010"     # HTTPS, HTTP (emparejar y lista de apps), RTSP
UDP_PORTS="47998:48000"           # video, control, audio
CH_NAT=MOONLIGHT_DNAT
CH_FWD=MOONLIGHT_FWD
CH_ALLOW=MOONLIGHT_ALLOW
CH_POST=MOONLIGHT_SNAT
CH_IN=MOONLIGHT_IN
STATE_DIR=/var/lib/$NAME
UNLOCK_FILE=$STATE_DIR/unlocked
UNLOCK_APP=/usr/local/lib/$NAME/moonlight-unlock.py
UNLOCK_USER=moonlight-unlock

log()  { echo "[$NAME] $*"; }
die()  { echo "[$NAME] ERROR: $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "ejecutalo como root (sudo)."

# ---------------------------------------------------------------- ajustes
load_env() {
  # El archivo guarda los ajustes; las variables de entorno tienen prioridad.
  local k v
  if [ -f "$ENV_FILE" ]; then
    while IFS='=' read -r k v; do
      case "$k" in PS5_IP|ALLOW_DOMAIN|ALLOW_IPS|WAN_IF|UNLOCK|UNLOCK_PORT|UNLOCK_HOURS)
        if [ -z "${!k:-}" ]; then printf -v "$k" '%s' "${v%\"}"; printf -v "$k" '%s' "${!k#\"}"; fi ;;
      esac
    done < "$ENV_FILE"
  fi
  PS5_IP=${PS5_IP:-}
  ALLOW_DOMAIN=${ALLOW_DOMAIN:-}
  ALLOW_IPS=${ALLOW_IPS:-}
  UNLOCK=${UNLOCK:-}
  UNLOCK_PORT=${UNLOCK_PORT:-8790}
  UNLOCK_HOURS=${UNLOCK_HOURS:-12}
  [[ "$UNLOCK_PORT" =~ ^[0-9]+$ ]] || die "UNLOCK_PORT no es un numero"
  [[ "$UNLOCK_HOURS" =~ ^[0-9]+$ ]] && [ "$UNLOCK_HOURS" -ge 1 ] && [ "$UNLOCK_HOURS" -le 168 ] ||
    die "UNLOCK_HOURS tiene que estar entre 1 y 168"
  WAN_IF=${WAN_IF:-$(ip -4 route show default | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')}
  [ -n "$WAN_IF" ] || die "no encuentro la interfaz publica; pon WAN_IF=..."
}

save_env() {
  umask 077
  cat > "$ENV_FILE" <<EOF
# Ajustes de $NAME (sin secretos: la clave de Tailscale no se guarda)
PS5_IP="$PS5_IP"
ALLOW_DOMAIN="$ALLOW_DOMAIN"
ALLOW_IPS="$ALLOW_IPS"
WAN_IF="$WAN_IF"
UNLOCK="$UNLOCK"
UNLOCK_PORT="$UNLOCK_PORT"
UNLOCK_HOURS="$UNLOCK_HOURS"
EOF
}

# ---------------------------------------------------------------- Tailscale
install_tailscale() {
  if ! command -v tailscale >/dev/null 2>&1; then
    log "Instalando Tailscale..."
    command -v curl >/dev/null 2>&1 || { apt-get install -y curl 2>/dev/null || dnf install -y curl; }
    curl -fsSL https://tailscale.com/install.sh | sh
  fi
  systemctl enable --now tailscaled >/dev/null 2>&1 || true

  if tailscale status >/dev/null 2>&1; then
    # Con la IP 100.x de la PS5 no hacen falta rutas de subred. No se cambia nada del
    # Tailscale que ya hay (puede ser el de la pasarela ps5nas-gateway).
    if [[ "$PS5_IP" =~ ^100\. ]]; then
      log "Tailscale ya esta conectado; destino 100.x: no se cambia su configuracion."
    else
      log "Tailscale ya esta conectado. Aceptando las rutas de subred de la PS5..."
      tailscale set --accept-routes=true >/dev/null
    fi
  else
    [ -n "${TS_AUTHKEY:-}" ] || die "Tailscale no esta conectado: pasa TS_AUTHKEY=... (no se guarda en ningun sitio)."
    log "Uniendo el VPS a tu tailnet..."
    tailscale up --authkey="$TS_AUTHKEY" --accept-routes --hostname="$NAME"
  fi
}

# ---------------------------------------------------------------- reglas
ipt() { iptables -w "$@"; }

ensure_chain() {   # tabla cadena
  ipt -t "$1" -N "$2" 2>/dev/null || ipt -t "$1" -F "$2"
}
ensure_jump() {    # tabla cadena-padre cadena [posicion]
  ipt -t "$1" -C "$2" -j "$3" 2>/dev/null || ipt -t "$1" -I "$2" 1 -j "$3"
}

apply_rules() {
  [ -n "$PS5_IP" ] || die "falta PS5_IP (la IP 100.x de Tailscale de la PS5)"
  sysctl -q -w net.ipv4.ip_forward=1
  echo "net.ipv4.ip_forward = 1" > /etc/sysctl.d/99-$NAME.conf

  # DNAT: lo que llega a la IP publica en los puertos de Moonlight va a la PS5
  ensure_chain nat "$CH_NAT"
  ipt -t nat -A "$CH_NAT" -i "$WAN_IF" -p tcp -m multiport --dports "$TCP_PORTS" -j DNAT --to-destination "$PS5_IP"
  ipt -t nat -A "$CH_NAT" -i "$WAN_IF" -p udp --dport "$UDP_PORTS" -j DNAT --to-destination "$PS5_IP"
  ensure_jump nat PREROUTING "$CH_NAT"

  # MASQUERADE: la PS5 ve las conexiones como del VPS y le contesta por Tailscale
  ensure_chain nat "$CH_POST"
  ipt -t nat -A "$CH_POST" -o tailscale0 -d "$PS5_IP" -j MASQUERADE
  ensure_jump nat POSTROUTING "$CH_POST"

  # FORWARD: solo IP permitidas hacia la PS5; las respuestas siempre.
  # Va al principio de FORWARD, antes del REJECT que traen las imagenes de Oracle.
  ensure_chain filter "$CH_ALLOW"
  ensure_chain filter "$CH_FWD"
  ipt -A "$CH_FWD" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
  ipt -A "$CH_FWD" -i "$WAN_IF" -o tailscale0 -d "$PS5_IP" -m conntrack --ctstate DNAT -j "$CH_ALLOW"
  ipt -A "$CH_FWD" -i "$WAN_IF" -o tailscale0 -d "$PS5_IP" -j DROP
  ensure_jump filter FORWARD "$CH_FWD"

  # Pagina de desbloqueo: solo desde la propia maquina (Caddy), nunca por Tailscale
  # ni por internet. Va antes de ts-input, que acepta todo lo que llega por tailscale0.
  if [ "$UNLOCK" = 1 ]; then
    ensure_chain filter "$CH_IN"
    ipt -A "$CH_IN" -p tcp --dport "$UNLOCK_PORT" ! -i lo -j DROP
    ensure_jump filter INPUT "$CH_IN"
  fi

  update_allow
}

resolve_v4() { getent ahostsv4 "$1" 2>/dev/null | awk '{print $1}' | sort -u || true; }

unlocked_ips() {   # IP desbloqueadas con PS5NAS que no han caducado ("perm" = permanente)
  [ -f "$UNLOCK_FILE" ] || return 0
  awk -v now="$(date +%s)" 'NF >= 2 && ($2 == "perm" || $2 + 0 > now) { print $1 }' "$UNLOCK_FILE"
}

update_allow() {
  local ips="" d ip res now
  for d in $ALLOW_DOMAIN; do
    res=$(resolve_v4 "$d" | tr '\n' ' ')
    if [ -z "${res// /}" ]; then
      log "AVISO: no se pudo resolver '$d'; se mantienen las IP permitidas de antes."
      return 0
    fi
    ips="$ips $res"
  done
  ips="$ips $ALLOW_IPS $(unlocked_ips | tr '\n' ' ')"
  # shellcheck disable=SC2086
  ips=$(printf '%s\n' $ips | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?$' | sort -u | tr '\n' ' ' || true)
  ips=${ips% }

  # Solo se reescribe si cambia
  now=$(ipt -S "$CH_ALLOW" 2>/dev/null | awk '/-s /{for(i=1;i<=NF;i++) if($i=="-s") print $(i+1)}' | sed 's#/32$##' | sort -u | tr '\n' ' ' || true)
  now=${now% }
  if grep -q -- '-j DROP' <<< "$(ipt -S "$CH_ALLOW" 2>/dev/null)" && [ "$now" = "$ips" ]; then return 0; fi

  ipt -F "$CH_ALLOW"
  for ip in $ips; do ipt -A "$CH_ALLOW" -s "$ip" -j ACCEPT; done
  ipt -A "$CH_ALLOW" -j DROP

  # Las IP que salen de la lista pierden tambien las conexiones que ya tenian abiertas.
  for ip in $now; do
    case " $ips " in *" $ip "*) ;; *)
      if command -v conntrack >/dev/null 2>&1; then conntrack -D -s "$ip" >/dev/null 2>&1 || true; fi ;;
    esac
  done
  log "IP permitidas: ${ips:-ninguna}"
}

remove_rules() {
  local t c p
  for spec in "nat PREROUTING $CH_NAT" "nat POSTROUTING $CH_POST" "filter FORWARD $CH_FWD" "filter INPUT $CH_IN"; do
    set -- $spec; t=$1; p=$2; c=$3
    while ipt -t "$t" -C "$p" -j "$c" 2>/dev/null; do ipt -t "$t" -D "$p" -j "$c"; done
  done
  for spec in "nat $CH_NAT" "nat $CH_POST" "filter $CH_FWD" "filter $CH_ALLOW" "filter $CH_IN"; do
    set -- $spec
    ipt -t "$1" -F "$2" 2>/dev/null || true
    ipt -t "$1" -X "$2" 2>/dev/null || true
  done
}

# ---------------------------------------------------------------- systemd
install_units() {
  install -m 755 "$(readlink -f "$0")" "$BIN"
  cat > /etc/systemd/system/$NAME.service <<EOF
[Unit]
Description=Puente de Moonlight hacia la PS5 (reglas de iptables)
After=network-online.target tailscaled.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$BIN --apply
ExecStop=$BIN --remove-rules

[Install]
WantedBy=multi-user.target
EOF
  cat > /etc/systemd/system/$NAME-update.service <<EOF
[Unit]
Description=Actualiza las IP permitidas del puente de Moonlight

[Service]
Type=oneshot
ExecStart=$BIN --update
EOF
  cat > /etc/systemd/system/$NAME-update.timer <<EOF
[Unit]
Description=Actualiza las IP permitidas del puente de Moonlight cada minuto

[Timer]
OnBootSec=1min
OnUnitActiveSec=1min

[Install]
WantedBy=timers.target
EOF
  systemctl daemon-reload
  systemctl enable $NAME.service $NAME-update.timer >/dev/null
  systemctl restart $NAME.service
  systemctl start $NAME-update.timer
  if [ "$UNLOCK" = 1 ]; then install_unlock; fi
}

install_unlock() {
  local src listen
  src="$(dirname "$(readlink -f "$0")")/moonlight-unlock.py"
  if [ -f "$src" ]; then
    install -d -m 755 "$(dirname "$UNLOCK_APP")"
    install -m 644 "$src" "$UNLOCK_APP"
  fi
  [ -f "$UNLOCK_APP" ] || { log "AVISO: falta moonlight-unlock.py; no se instala el desbloqueo."; return 0; }
  listen=$(tailscale ip -4 2>/dev/null | head -n1)
  [ -n "$listen" ] || die "no encuentro la IP de Tailscale del VPS (tailscale ip -4)"

  id "$UNLOCK_USER" >/dev/null 2>&1 ||
    useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$UNLOCK_USER"
  install -d -m 755 -o "$UNLOCK_USER" -g "$UNLOCK_USER" "$STATE_DIR"

  cat > /etc/systemd/system/moonlight-unlock.service <<UNIT
[Unit]
Description=Pagina de desbloqueo de Moonlight (app de PS5NAS)
After=network-online.target tailscaled.service
Wants=network-online.target

[Service]
User=$UNLOCK_USER
Group=$UNLOCK_USER
Environment=UNLOCK_LISTEN=$listen UNLOCK_PORT=$UNLOCK_PORT UNLOCK_HOURS=$UNLOCK_HOURS UNLOCK_FILE=$UNLOCK_FILE
ExecStart=/usr/bin/python3 -I $UNLOCK_APP
Restart=always
RestartSec=5
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ReadWritePaths=$STATE_DIR
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
CapabilityBoundingSet=
LockPersonality=yes
MemoryDenyWriteExecute=yes

[Install]
WantedBy=multi-user.target
UNIT
  # Cada desbloqueo se aplica al momento (ademas del temporizador de cada minuto).
  cat > /etc/systemd/system/$NAME-update.path <<UNIT
[Unit]
Description=Aplica al momento los desbloqueos de Moonlight

[Path]
PathChanged=$UNLOCK_FILE
Unit=$NAME-update.service

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable moonlight-unlock.service $NAME-update.path >/dev/null
  systemctl restart moonlight-unlock.service
  systemctl restart $NAME-update.path
  log "Desbloqueo con PS5NAS: http://$listen:$UNLOCK_PORT (solo para la pasarela)."
}

uninstall() {
  systemctl disable --now $NAME-update.timer $NAME-update.path moonlight-unlock.service $NAME.service >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/$NAME.service /etc/systemd/system/$NAME-update.service /etc/systemd/system/$NAME-update.timer \
        /etc/systemd/system/$NAME-update.path /etc/systemd/system/moonlight-unlock.service
  rm -rf "/usr/local/lib/$NAME" "/var/lib/$NAME"
  userdel "$UNLOCK_USER" >/dev/null 2>&1 || true
  systemctl daemon-reload
  remove_rules
  # ps5nas-gateway.sh guarda el iptables con netfilter-persistent: si en ese momento
  # estaban estas reglas, volverian al reiniciar. Se guarda de nuevo ya sin ellas.
  if grep -qs "MOONLIGHT_" /etc/iptables/rules.v4 && command -v netfilter-persistent >/dev/null; then
    netfilter-persistent save >/dev/null 2>&1 || true
    log "Quitadas tambien de /etc/iptables/rules.v4."
  fi
  rm -f /etc/sysctl.d/99-$NAME.conf "$BIN"
  log "Desinstalado. Se conservan Tailscale y $ENV_FILE (borralo a mano si quieres)."
  log "Recuerda cerrar los puertos en la Security List de Oracle."
}

status() {
  echo "Destino PS5: $PS5_IP   Interfaz publica: $WAN_IF"
  echo "--- Tailscale"; tailscale status 2>/dev/null | head -n 15 || echo "sin Tailscale"
  echo "--- ¿Llega a la PS5? (47989/tcp)"
  if timeout 4 bash -c "echo > /dev/tcp/$PS5_IP/47989" 2>/dev/null; then echo "Si"; else echo "NO: revisa la ruta de subred en Tailscale y que ProsperoSunshine este abierto"; fi
  echo "--- IP permitidas"; ipt -S "$CH_ALLOW" 2>/dev/null | grep -- '-s ' || echo "ninguna"
  if [ -f "$UNLOCK_FILE" ]; then
    echo "--- Desbloqueadas con PS5NAS (IP, hasta cuando, como)"
    unlocked_ips | while read -r ip; do
      exp=$(awk -v ip="$ip" '$1 == ip { print $2 }' "$UNLOCK_FILE")
      extra=$(awk -v ip="$ip" '$1 == ip { for (i = 3; i <= NF; i++) printf " %s", $i }' "$UNLOCK_FILE")
      if [ "$exp" = perm ]; then when="permanente"
      else when="hasta $(TZ=Europe/Madrid date -d "@$exp" '+%d/%m %H:%M') (hora de Madrid)"; fi
      echo "$ip  $when$extra"
    done
    echo "Registro: $STATE_DIR/registro.log (y journalctl -u moonlight-unlock)"
    echo "Pagina de desbloqueo: $(systemctl is-active moonlight-unlock.service 2>/dev/null)"
  fi
  echo "--- Contadores (paquetes/bytes)"; ipt -L "$CH_FWD" -v -n 2>/dev/null || echo "sin reglas"
  echo "--- Conexiones activas hacia la PS5"
  (command -v conntrack >/dev/null && conntrack -L -d "$PS5_IP" 2>/dev/null | head -n 20) || grep -h "$PS5_IP" /proc/net/nf_conntrack 2>/dev/null | head -n 20 || true
}

firewalld_check() {
  if systemctl is-active --quiet firewalld 2>/dev/null; then
    die "firewalld esta activo (Oracle Linux). Este script usa iptables directamente.
  Opcion facil: usa una imagen Ubuntu, o desactiva firewalld (systemctl disable --now firewalld)
  sabiendo que entonces el VPS solo queda protegido por la Security List de Oracle."
  fi
}

# ---------------------------------------------------------------- main
load_env
case "${1:-install}" in
  --apply)        apply_rules ;;
  --update)       update_allow ;;
  --remove-rules) remove_rules ;;
  --status)       status ;;
  --uninstall)    uninstall ;;
  install|--install)
    [ -n "$PS5_IP" ] || die "falta PS5_IP: sudo PS5_IP=100.x.y.z $0"
    firewalld_check
    command -v iptables >/dev/null || { apt-get install -y iptables 2>/dev/null || dnf install -y iptables; }
    command -v conntrack >/dev/null || { apt-get install -y conntrack 2>/dev/null || dnf install -y conntrack-tools || true; }
    if [ -z "$UNLOCK" ]; then
      if [ -f "$(dirname "$(readlink -f "$0")")/moonlight-unlock.py" ] || [ -f "$UNLOCK_APP" ]; then UNLOCK=1; else UNLOCK=0; fi
    fi
    install_tailscale
    save_env
    install_units
    log "Hecho. Estado:"
    status
    cat <<EOF

[$NAME] FALTA EN LA WEB DE ORACLE (el script no puede hacerlo):
  VCN > Security List (o el NSG de la instancia) > Ingress Rules (origen 0.0.0.0/0: filtra la lista blanca del VPS):
    TCP 47984, 47989, 48010
    UDP 47998-48000
  Si PS5_IP no es una 100.x: aprueba en el panel de Tailscale la ruta de subred de la red de casa de la PS5.
EOF
    ;;
  *) die "opcion desconocida: $1 (usa --update, --status o --uninstall)" ;;
esac

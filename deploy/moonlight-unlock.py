#!/usr/bin/env python3
# moonlight-unlock.py - Pagina de "desbloqueo" para el puente de Moonlight
# (oracle-moonlight-relay.sh). Se publica como app de PS5NAS en la pasarela:
#
#   navegador --HTTPS--> Caddy (login de PS5NAS, forward_auth) --> este servicio
#
# "Desbloquear" anade a la lista blanca de Moonlight la IP publica del navegador (la
# que pone Caddy en X-Forwarded-For) o una IP escrita a mano, durante 12 h (o lo que
# diga UNLOCK_HOURS), 7 dias, 30 dias o de forma permanente. El script del puente lee
# el archivo de estado y aplica/caduca las IP.
#
# Seguridad:
#  - Escucha solo en la IP de Tailscale de la propia pasarela, y solo acepta
#    conexiones cuyo origen es esa misma IP (Caddy, en la misma maquina). Ademas
#    el puente pone una regla de iptables que descarta este puerto si no llega
#    por la interfaz lo.
#  - Las acciones van por POST con una cabecera propia y se comprueba Origin.
#  - Solo admite IPv4 publicas.
#  - Las IP permanentes solo se quitan con "Quitar" (ni "Cerrar mi acceso" ni
#    "Cerrar el acceso a todos" las tocan).
#
# Archivo de estado (UNLOCK_FILE), una linea por IP:
#   IP CADUCIDAD [manual] [by=IP] [dur=CLAVE]
# CADUCIDAD es un tiempo Unix o "perm". El puente solo lee las dos primeras columnas.
#
# Registro (UNLOCK_LOG, ademas de journald): una linea por accion, con la hora, la
# IP, la duracion y la IP desde la que se pidio.
#
# Variables (las pone el servicio de systemd):
#   UNLOCK_LISTEN  IP donde escuchar (obligatoria; la 100.x de la pasarela)
#   UNLOCK_PORT    puerto (8790)
#   UNLOCK_HOURS   duracion por defecto en horas (12; de 1 a 168)
#   UNLOCK_FILE    archivo de estado (/var/lib/moonlight-relay/unlocked)
#   UNLOCK_LOG     registro (el mismo directorio, registro.log)
#   UNLOCK_MAX     maximo de IP desbloqueadas a la vez, permanentes incluidas (20)
#   UNLOCK_TZ      zona horaria para mostrar las horas (Europe/Madrid)
import html
import ipaddress
import json
import os
import sys
import tempfile
import threading
import time
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

try:
    from zoneinfo import ZoneInfo
except ImportError:  # pragma: no cover
    ZoneInfo = None


def env_int(name, default, lo, hi):
    try:
        v = int(os.environ.get(name, default))
    except ValueError:
        v = default
    return max(lo, min(hi, v))


LISTEN = os.environ.get("UNLOCK_LISTEN", "").strip()
PORT = env_int("UNLOCK_PORT", 8790, 1, 65535)
HOURS = env_int("UNLOCK_HOURS", 12, 1, 168)
STATE = os.environ.get("UNLOCK_FILE", "/var/lib/moonlight-relay/unlocked")
REGLOG = os.environ.get("UNLOCK_LOG", os.path.join(os.path.dirname(STATE) or ".", "registro.log"))
MAX_IPS = env_int("UNLOCK_MAX", 20, 1, 200)
TZNAME = os.environ.get("UNLOCK_TZ", "Europe/Madrid")
try:
    TZ = ZoneInfo(TZNAME) if ZoneInfo else None
except Exception:
    TZ = None

# Duraciones: clave -> (texto, segundos; None = permanente). La primera es la de por defecto.
DURS = {
    "def": (f"{HOURS} h", HOURS * 3600),
    "7d": ("7 días", 7 * 86400),
    "30d": ("30 días", 30 * 86400),
    "perm": ("permanente", None),
}

LOCK = threading.Lock()
LOG_MAX = 512 * 1024


def now_local():
    return datetime.now(TZ) if TZ else datetime.now()


def log(msg):
    """Al journal y al registro propio (con rotacion sencilla: registro.log.1)."""
    print(msg, flush=True)
    try:
        if os.path.exists(REGLOG) and os.path.getsize(REGLOG) > LOG_MAX:
            os.replace(REGLOG, REGLOG + ".1")
        with open(REGLOG, "a", encoding="utf-8") as f:
            f.write(now_local().strftime("%Y-%m-%d %H:%M:%S") + " " + msg + "\n")
    except OSError as e:
        print(f"no se pudo escribir el registro: {e}", flush=True)


# ------------------------------------------------------------ estado
def read_state():
    """{ip: {"exp": tiempo o None (permanente), "manual", "by", "dur"}} sin las caducadas."""
    now = int(time.time())
    out = {}
    try:
        with open(STATE, encoding="ascii") as f:
            for line in f:
                p = line.split()
                if len(p) < 2:
                    continue
                try:
                    ip = str(ipaddress.IPv4Address(p[0]))
                    exp = None if p[1] == "perm" else int(p[1])
                except ValueError:
                    continue
                if exp is not None and exp <= now:
                    continue
                e = {"exp": exp, "manual": False, "by": "", "dur": ""}
                for tok in p[2:]:
                    if tok == "manual":
                        e["manual"] = True
                    elif tok.startswith("by="):
                        e["by"] = tok[3:]
                    elif tok.startswith("dur=") and tok[4:] in DURS:
                        e["dur"] = tok[4:]
                out[ip] = e
    except FileNotFoundError:
        pass
    return out


def write_state(st):
    d = os.path.dirname(STATE) or "."
    fd, tmp = tempfile.mkstemp(prefix=".unlocked.", dir=d)
    try:
        with os.fdopen(fd, "w", encoding="ascii") as f:
            for ip, e in sorted(st.items(), key=sort_key):
                line = f"{ip} {'perm' if e['exp'] is None else e['exp']}"
                if e["manual"]:
                    line += " manual"
                if e["by"]:
                    line += " by=" + e["by"]
                if e["dur"]:
                    line += " dur=" + e["dur"]
                f.write(line + "\n")
        os.chmod(tmp, 0o644)
        os.replace(tmp, STATE)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def sort_key(item):
    exp = item[1]["exp"]
    return (exp is None, exp or 0, item[0])  # las permanentes al final


def fmt_time(ts):
    if ts is None:
        return "sin caducidad"
    dt = datetime.fromtimestamp(ts, TZ) if TZ else datetime.fromtimestamp(ts)
    days = (dt.date() - now_local().date()).days
    if days == 0:
        return "hasta las " + dt.strftime("%H:%M")
    if days == 1:
        return "hasta mañana a las " + dt.strftime("%H:%M")
    return "hasta el " + dt.strftime("%d/%m a las %H:%M")


def dur_text(key):
    return DURS[key][0] if key in DURS else "?"


# ------------------------------------------------------------ pagina
PAGE = """<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Moonlight · desbloqueo</title>
<style>
body{font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;max-width:34rem;margin:0 auto;padding:1.2rem;
 background:#0f1115;color:#e8e8ea;line-height:1.45}
h1{font-size:1.35rem;margin:.2rem 0 1rem}
.card{background:#1a1d24;border-radius:12px;padding:1rem 1.1rem;margin:0 0 1rem}
.ok{border-left:4px solid #3fb950}.no{border-left:4px solid #d29922}
.big{font-size:1.15rem;font-weight:600}
button{font:inherit;border:0;border-radius:10px;padding:.75rem 1rem;width:100%;margin:.35rem 0;cursor:pointer}
.prim{background:#2f81f7;color:#fff}.sec{background:#30363d;color:#e8e8ea}.dang{background:#6e1b1b;color:#fff}
table{width:100%;border-collapse:collapse}td{padding:.35rem 0;border-bottom:1px solid #2a2e36;vertical-align:middle}
td:last-child{width:1%;padding-left:.6rem;text-align:right}.when{color:#9da5b0;font-size:.85rem}.me{color:#3fb950}
small,.muted{color:#9da5b0}#msg{color:#f0b72f}#msgbox:has(#msg:empty){display:none}
input,select{font:inherit;width:100%;box-sizing:border-box;padding:.7rem;border-radius:10px;border:1px solid #30363d;
 background:#0f1115;color:#e8e8ea;margin:.5rem 0 .2rem}
label{display:block;margin-top:.5rem;color:#9da5b0;font-size:.9rem}
button.mini{width:auto;margin:0;padding:.3rem .6rem;font-size:.85rem;background:#30363d;color:#e8e8ea}
.tag{font-size:.8rem;background:#30363d;border-radius:6px;padding:.05rem .4rem;margin-left:.3rem;color:#c9d1d9;white-space:nowrap}
.tag.perm{background:#5a3e00;color:#ffd58a}
.warn{background:#2b2111;border-left:4px solid #d29922;border-radius:8px;padding:.6rem .8rem;margin:.6rem 0 0;font-size:.9rem}
</style></head><body>
<h1>Jugar a la PS5 con Moonlight</h1>
<div class="card {cls}"><div class="big">{status}</div>
<div class="muted">Tu IP pública: <b>{ip}</b></div></div>
<div class="card">
{mine}
<small>Abre esta página desde un móvil o PC <b>conectado al mismo wifi que la TV</b>: se desbloquea la IP de esa
conexión. Después, en Moonlight: <b>{host}</b>.</small>
</div>
<div class="card"><b>Desbloquear otra IP</b>
<div class="muted">Para dar acceso a la casa de la TV desde fuera: escribe su IP pública (IPv4).</div>
<input id="otherip" inputmode="decimal" autocomplete="off" spellcheck="false" placeholder="p. ej. 203.0.113.25" maxlength="15">
<label for="dur_other">Duración</label>
<select id="dur_other">{opts}</select>
<button class="sec" data-act="unlock_ip" data-dur="dur_other">Desbloquear esa IP</button>
</div>
<div class="warn"><b>IP permanente:</b> solo sirve mientras esa casa tenga la misma IP. Si su compañía de
internet (operador) se la cambia, por ejemplo al reiniciar el router, la permanente deja de valer y hay que
desbloquear la nueva (y quitar la vieja con «Quitar»).</div>
<div class="card" style="margin-top:1rem"><b>IP con acceso ahora</b>
<table>{rows}</table>
<button class="dang" data-act="lockall">Cerrar el acceso a todos (menos las permanentes)</button>
</div>
<div class="card" id="msgbox"><span id="msg"></span></div>
<script src="app.js"></script>
</body></html>
"""

JS = """
document.querySelectorAll('button[data-act]').forEach(function (b) {
  b.addEventListener('click', function () {
    var act = b.getAttribute('data-act');
    var m = document.getElementById('msg');
    var data = {};
    var sel = b.getAttribute('data-dur');
    if (sel) data.dur = document.getElementById(sel).value;
    if (act === 'unlock_ip') data.ip = document.getElementById('otherip').value.trim();
    if (act === 'lock_ip') data.ip = b.getAttribute('data-ip');
    if (data.dur === 'perm' && !confirm('¿Desbloquear de forma permanente? Solo se quitará con «Quitar».')) return;
    if (act === 'lockall' && !confirm('¿Cerrar el acceso a todas las IP? Las permanentes se quedan.')) return;
    if (act === 'lock_ip' && b.getAttribute('data-perm') === '1' &&
        !confirm('¿Quitar esta IP permanente?')) return;
    m.textContent = '...';
    fetch('api/' + act, {method: 'POST', credentials: 'same-origin',
      headers: {'X-Moonlight-Unlock': '1', 'Content-Type': 'application/json'}, body: JSON.stringify(data)})
      .then(function (r) { return r.json().then(function (j) { return [r.ok, j]; }); })
      .then(function (x) { if (x[0]) { location.reload(); } else { m.textContent = x[1].error || 'Error'; } })
      .catch(function () { m.textContent = 'No se pudo conectar. Vuelve a cargar la página.'; });
  });
});
"""


def options_html():
    return "".join('<option value="%s"%s>%s</option>' % (k, " selected" if k == "def" else "", html.escape(v[0]))
                   for k, v in DURS.items())


class Handler(BaseHTTPRequestHandler):
    server_version = "moonlight-unlock"
    sys_version = ""

    def log_message(self, fmt, *args):  # sin log de cada peticion
        pass

    # -------------------------------------------------- comprobaciones
    def peer_ok(self):
        return self.client_address[0] == LISTEN

    @staticmethod
    def check_ip(text):
        """IPv4 publica o un error."""
        try:
            ip = ipaddress.ip_address(text.strip())
        except ValueError:
            return None, "Esa IP no es válida."
        if ip.version != 4:
            return None, "Solo se admiten IPv4: Moonlight no entra por IPv6."
        if not ip.is_global:
            return None, "Esa IP no es pública."
        return str(ip), None

    def client_ip(self):
        """IP real del cliente: el ultimo valor de X-Forwarded-For (lo pone Caddy)."""
        xff = self.headers.get("X-Forwarded-For", "")
        last = xff.split(",")[-1].strip() if xff else ""
        try:
            ip = ipaddress.ip_address(last)
        except ValueError:
            return None, "No se pudo saber tu IP."
        if ip.version != 4:
            return None, "Tu conexión usa IPv6; Moonlight solo funciona con IPv4."
        if not ip.is_global:
            return None, "Esa IP no es pública."
        return str(ip), None

    def origin_ok(self):
        host = self.headers.get("Host", "")
        origin = self.headers.get("Origin", "")
        return bool(host) and origin == "https://" + host

    # -------------------------------------------------- respuestas
    def send(self, code, body, ctype):
        data = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy",
                         "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; "
                         "connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)

    def send_json(self, code, obj):
        self.send(code, json.dumps(obj, ensure_ascii=False), "application/json; charset=utf-8")

    # -------------------------------------------------- GET
    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        if not self.peer_ok():
            return self.send(403, "Prohibido", "text/plain; charset=utf-8")
        path = self.path.split("?", 1)[0]
        if path == "/app.js":
            return self.send(200, JS, "application/javascript; charset=utf-8")
        if path != "/":
            return self.send(404, "No existe", "text/plain; charset=utf-8")
        ip, err = self.client_ip()
        with LOCK:
            st = read_state()
        e = st.get(ip) if ip else None
        sel = '<label for="dur_mine">Duración</label><select id="dur_mine">' + options_html() + "</select>"
        if err:
            cls, status, mine = "no", html.escape(err), ""
        elif e and e["exp"] is None:
            cls, status = "ok", "IP desbloqueada de forma permanente"
            mine = ('<div class="muted">Es permanente: se quita con «Quitar» en la lista de abajo.</div>')
        elif e:
            cls, status = "ok", "IP desbloqueada " + html.escape(fmt_time(e["exp"]))
            mine = (sel + '<button class="prim" data-act="unlock" data-dur="dur_mine">Renovar</button>'
                    '<button class="sec" data-act="lock">Cerrar mi acceso</button>')
        else:
            cls, status = "no", "Esta IP no tiene acceso"
            mine = sel + '<button class="prim" data-act="unlock" data-dur="dur_mine">Desbloquear esta IP</button>'
        rows = []
        for i, x in sorted(st.items(), key=sort_key):
            tags = ""
            if x["exp"] is None:
                tags += '<span class="tag perm">permanente</span>'
            if x["manual"]:
                tags += '<span class="tag">a mano</span>'
            rows.append(
                '<tr><td><span class="%s">%s%s</span>%s<div class="when">%s</div></td>'
                '<td><button class="mini" data-act="lock_ip" data-ip="%s" data-perm="%s">Quitar</button></td></tr>'
                % ("me" if i == ip else "", html.escape(i), " (tú)" if i == ip else "", tags,
                   html.escape(fmt_time(x["exp"])), html.escape(i), "1" if x["exp"] is None else "0"))
        rows_html = "".join(rows) or '<tr><td class="muted">Ninguna</td><td></td></tr>'
        host = self.headers.get("Host", "").split(":")[0]
        body = (PAGE.replace("{cls}", cls).replace("{status}", status)
                .replace("{ip}", html.escape(ip or "desconocida")).replace("{mine}", mine)
                .replace("{opts}", options_html()).replace("{host}", html.escape(host))
                .replace("{rows}", rows_html))
        return self.send(200, body, "text/html; charset=utf-8")

    # -------------------------------------------------- POST
    def do_POST(self):
        if not self.peer_ok():
            return self.send_json(403, {"error": "Prohibido"})
        if self.headers.get("X-Moonlight-Unlock") != "1" or not self.origin_ok():
            return self.send_json(403, {"error": "Petición no válida"})
        try:
            n = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            n = 0
        if n > 4096:
            return self.send_json(413, {"error": "Petición demasiado grande"})
        raw = self.rfile.read(n) if n > 0 else b""
        try:
            data = json.loads(raw.decode("utf-8") or "{}")
        except (ValueError, UnicodeDecodeError):
            data = {}
        if not isinstance(data, dict):
            data = {}
        act = self.path.split("?", 1)[0]
        ip, err = self.client_ip()
        who = ip or "IP desconocida"

        dur = data.get("dur", "def")
        if act in ("/api/unlock", "/api/unlock_ip") and (not isinstance(dur, str) or dur not in DURS):
            return self.send_json(400, {"error": "Duración no válida."})

        other = None
        if act in ("/api/unlock_ip", "/api/lock_ip"):
            want = data.get("ip", "")
            if not isinstance(want, str) or not want.strip():
                return self.send_json(400, {"error": "Escribe una IP."})
            other, oerr = self.check_ip(want[:64])
            if oerr:
                return self.send_json(400, {"error": oerr})

        with LOCK:
            st = read_state()
            if act in ("/api/unlock", "/api/unlock_ip"):
                target = other if act == "/api/unlock_ip" else ip
                if target is None:
                    return self.send_json(400, {"error": err})
                cur = st.get(target)
                if cur and cur["exp"] is None:
                    return self.send_json(409, {"error": "Esa IP ya es permanente. Para cambiar su duración, "
                                                         "quítala con «Quitar» y vuelve a desbloquearla."})
                if not cur and len(st) >= MAX_IPS:
                    return self.send_json(409, {"error": "Hay demasiadas IP desbloqueadas; quita alguna."})
                secs = DURS[dur][1]
                st[target] = {"exp": None if secs is None else int(time.time()) + secs,
                              "manual": act == "/api/unlock_ip", "by": ip or "", "dur": dur}
                write_state(st)
                log(f"desbloqueo ip={target} duracion={dur_text(dur)} ({fmt_time(st[target]['exp'])}) "
                    f"tipo={'a mano' if act == '/api/unlock_ip' else 'la propia'} pedido-desde={who}")
            elif act == "/api/lock":
                if err:
                    return self.send_json(400, {"error": err})
                cur = st.get(ip)
                if cur and cur["exp"] is None:
                    return self.send_json(409, {"error": "Tu IP es permanente: se quita con «Quitar» en la lista."})
                if st.pop(ip, None):
                    write_state(st)
                    log(f"cierre ip={ip} (su propio acceso) pedido-desde={who}")
            elif act == "/api/lock_ip":
                cur = st.pop(other, None)
                if cur:
                    write_state(st)
                    log(f"quitada ip={other}{' (permanente)' if cur['exp'] is None else ''} pedido-desde={who}")
            elif act == "/api/lockall":
                keep = {k: v for k, v in st.items() if v["exp"] is None}
                gone = sorted(set(st) - set(keep))
                write_state(keep)
                log(f"cierre de todas ({len(gone)} IP: {' '.join(gone) or 'ninguna'}; "
                    f"se quedan {len(keep)} permanentes) pedido-desde={who}")
            else:
                return self.send_json(404, {"error": "No existe"})
        return self.send_json(200, {"ok": True})


def main():
    if not LISTEN:
        sys.exit("Falta UNLOCK_LISTEN (la IP de Tailscale de la pasarela).")
    os.makedirs(os.path.dirname(STATE) or ".", exist_ok=True)
    srv = ThreadingHTTPServer((LISTEN, PORT), Handler)
    srv.daemon_threads = True
    print(f"moonlight-unlock en {LISTEN}:{PORT}, {HOURS} h por defecto, estado en {STATE}, registro en {REGLOG}",
          flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()

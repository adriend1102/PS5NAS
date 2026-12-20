# Jugar a la PS5 desde una TV Samsung en otra casa (Moonlight)

```
TV Samsung (Moonlight) --internet--> VPS Oracle (ps5nas-gateway) --Tailscale, directo--> PS5 (ProsperoSunshine)
```

- **En la PS5:** ProsperoSunshine 0.5.0 (app *ProsperoSunshine*, PPSA47989), el servidor que habla el
  protocolo de Moonlight.
- **En la TV:** Moonlight para Tizen.
- **En el VPS de Oracle:** la misma pasarela de PS5NAS (`ps5nas-gateway`) con
  `deploy/oracle-moonlight-relay.sh`. Recibe los puertos de Moonlight y los reenvía a la PS5 por Tailscale.
  Solo deja entrar a las IP de la lista blanca.
- **Dirección que se pone en la TV:** `moonlight.tu-dominio.duckdns.org` (el comodín de DuckDNS de
  `tu-dominio.duckdns.org` ya apunta al VPS).
- **La PS5 no abre ningún puerto en el router de casa.** No se usa Remote Play de Sony ni PSN.

## Puertos

| Protocolo | Puertos | Para qué | Dónde |
|---|---|---|---|
| TCP | 47984, 47989, 48010 | Emparejar, lista de apps, arranque del stream | Security List de Oracle + DNAT del VPS |
| UDP | 47998–48000 | Vídeo, control y audio | Security List de Oracle + DNAT del VPS |
| TCP | 47990 | Panel web de ProsperoSunshine | **Nunca a internet.** Solo por Tailscale |
| TCP | 47995 | Socket de control de ProsperoSunshine (sin contraseña) | **Nunca a internet.** Conviene ponerlo en *ownerOnlyPorts* del Tailscale de la PS5 |

## 1. PS5

1. ProsperoSunshine tiene que estar abierto (app o su payload en el autoload).
2. Tailscale de la PS5: versión **0.7.6-adrian7** o posterior. Desde la 0.7.4, el relé UDP ya no corta
   el audio de Moonlight/Sunshine.
3. **El VPS usa la IP de Tailscale de la PS5** (`PS5_IP=100.x.y.z`), no la de casa. Si otro equipo
   de casa anuncia la ruta de subred de la red de casa y Tailscale la eligiera, el juego pasaría por ese
   equipo.
4. **Conexión directa:** en el VPS, `tailscale status` debe mostrar la PS5 como `direct`, no `relay`.
   Por ejemplo `direct 203.0.113.10:64842` y `tailscale ping` de unos 15 ms. No hace falta abrir nada
   en el router.

## 2. VPS de Oracle (la pasarela ps5nas-gateway)

Está instalado en la pasarela (Ubuntu 24.04, ARM). No choca con ella: la pasarela usa 80/443 (Caddy),
2222 (SFTP), 2022 y 25565, y reglas en `INPUT`; el puente usa `PREROUTING`, `FORWARD` y `POSTROUTING`
con cadenas propias (`MOONLIGHT_*`). No cambia la configuración de Tailscale de la pasarela.

```bash
sudo PS5_IP=100.x.y.z ./oracle-moonlight-relay.sh                  # instalar o reinstalar
sudo ALLOW_IPS="1.2.3.4" ./oracle-moonlight-relay.sh              # IP fijas (se guardan; normalmente no hacen falta)
```

- `ALLOW_IPS`: IP o redes que siempre tienen acceso, separadas por espacios. Se guarda en
  `/etc/moonlight-relay.env` al instalar; para quitarlas, `ALLOW_IPS=" " ./oracle-moonlight-relay.sh`.
  Ahora está vacía: el acceso se da con la página de desbloqueo.
- `ALLOW_DOMAIN` (opcional): un dominio que apunte a la IP de la casa de la TV. **No se usa**: en esa
  casa no hay DuckDNS. La TV entra con el *desbloqueo con PS5NAS* (abajo).
- El desbloqueo se instala solo si `moonlight-unlock.py` está junto al script (`UNLOCK=0` para no
  instalarlo). Necesita `conntrack` (el script lo instala).
- Copia de las reglas anteriores: `/root/iptables-antes-moonlight-*.txt` en el VPS.

**Security List de Oracle** (VCN > Security List o NSG > Ingress Rules): TCP 47984, 47989, 48010 y
UDP 47998-48000. Como la IP de la casa de la TV puede cambiar, el origen puede ser `0.0.0.0/0`: quien
filtra de verdad es la lista blanca del VPS (todo lo que no está en ella se descarta).

Comandos útiles:

```bash
sudo moonlight-relay --status      # ¿llega a la PS5?, IP permitidas, tráfico
sudo moonlight-relay --update      # recalcula las IP permitidas (lo hace solo cada minuto)
sudo moonlight-relay --uninstall   # quita reglas y servicios (también de rules.v4)
```

### Desbloqueo con PS5NAS

La TV entra solo si la IP pública de su casa está en la lista blanca. Para no depender de DuckDNS en esa
casa, la IP se desbloquea desde una página protegida con el login de PS5NAS:

```
móvil en el wifi de la casa de la TV --HTTPS--> Caddy de la pasarela (login de PS5NAS)
   --> moonlight-unlock (<IP 100.x del VPS>:8790) --> /var/lib/moonlight-relay/unlocked --> lista blanca
```

- **Página:** `https://moonlight.tu-dominio.duckdns.org`. Muestra:
  - tu IP y «IP desbloqueada hasta las HH:MM», con una **duración** y botones para desbloquear (o
    renovar) y cerrar mi acceso;
  - **Desbloquear otra IP:** un campo para dar acceso a una IP concreta (por ejemplo, la de la casa de la
    TV cuando la persona de allí te la pasa y tú estás fuera), también con su duración y las mismas
    comprobaciones;
  - un aviso de que una IP permanente deja de valer si el operador cambia la IP de esa casa;
  - la lista de IP activas, con hasta cuándo, las etiquetas **permanente** y **a mano**, y un botón
    **Quitar** en cada una; y **Cerrar el acceso a todos (menos las permanentes)**.
- **Duraciones:** **12 h** (por defecto; `UNLOCK_HOURS`, de 1 a 168), **7 días**, **30 días** y
  **permanente**. Se aplican al momento.
  - Las **permanentes** no caducan y **solo se quitan con «Quitar»**: «Cerrar mi acceso» y «Cerrar el
    acceso a todos» no las tocan. Para cambiarle la duración a una permanente, quítala y desbloquéala otra
    vez. La página pide confirmación al crearlas y al quitarlas.
  - **Ojo:** una permanente es una IP concreta. Si el operador de esa casa le cambia la IP (por ejemplo,
    al reiniciar el router), deja de valer: hay que desbloquear la nueva y quitar la vieja. Cuenta en el
    máximo de 20 IP.
  - Al quitar una IP, o cuando caduca, se cortan también las partidas en curso de esa IP.
- **Saber la IP de la casa de la TV:** desde un móvil o PC conectado a su wifi, una web como
  `https://ifconfig.me` o buscar «cuál es mi IP». Tiene que ser IPv4 (cuatro números con puntos).
- **Seguridad:**
  - El servicio escucha solo en la IP de Tailscale de la pasarela y solo acepta conexiones de esa misma
    IP (Caddy). Una regla de iptables (`MOONLIGHT_IN`) descarta el puerto 8790 si no llega por `lo`, así
    que no se llega a él ni desde la tailnet ni desde internet.
  - La IP del cliente sale de `X-Forwarded-For`, que pone Caddy (descarta la que mande el navegador).
    Tanto esa IP como la del campo tienen que ser IPv4 públicas: se rechazan las privadas
    (192.168.x, 10.x…), las de CGNAT (100.64.0.0/10), las mal escritas y las IPv6.
  - Las acciones van por POST con una cabecera propia y se comprueba `Origin`.
  - Máximo 20 IP a la vez.
  - No sabe qué **usuario** de PS5NAS desbloqueó: PS5NAS se lo dice a Caddy (`X-PS5NAS-User`), pero la
    pasarela no lo copia hacia el servicio, y sin esa copia un navegador podría inventarse la cabecera, así
    que no se usa. Para tenerlo haría falta `copy_headers X-PS5NAS-User` en el `forward_auth` que genera
    `ps5nas-gateway.sh` (cambio en PS5NAS, no hecho).
  - Sin iniciar sesión en PS5NAS, Caddy redirige al login (comprobado: 302, también en los POST).
- **Registro:** `/var/lib/moonlight-relay/registro.log` (y `journalctl -u moonlight-unlock`). Una línea
  por acción: hora (de Madrid), IP, duración y hasta cuándo, si es la propia o a mano, y desde qué IP se
  pidió (`pedido-desde=`). Al pasar de 512 KB se guarda como `registro.log.1` y empieza uno nuevo.
  Ejemplo:
  `2026-12-20 23:53:40 desbloqueo ip=203.0.113.25 duracion=permanente (sin caducidad) tipo=a mano pedido-desde=203.0.113.80`
- **Archivo de estado:** `/var/lib/moonlight-relay/unlocked`, una línea por IP:
  `IP caducidad [manual] [by=IP] [dur=def|7d|30d|perm]`, donde la caducidad es un tiempo Unix o `perm`.
  `moonlight-relay --status` lo muestra con fechas.
- **En PS5NAS** (solo configuración, como administrador): *Apps* > *Añadir app*:
  - Nombre: `Moonlight`
  - Destino: `http://<IP 100.x del VPS>:8790`
  - Subdominio: `moonlight`
  - Quién la ve: solo los usuarios que deban poder desbloquear.
  - **Sin** marcar que se publique sin el login de PS5NAS.

  En un minuto la pasarela la publica con su certificado. El mismo nombre sirve para la página (443) y
  para Moonlight (puertos 479xx).
- **Para quitarlo:** borra la app en PS5NAS. `moonlight-relay --uninstall` quita también el servicio.

## 3. TV Samsung (lo hace alguien en la casa de la TV)

### Instalar Moonlight

1. **Modo desarrollador de la TV:** *Apps* > con el mando escribe `12345` (si no tiene números, botón
   **123**) > **Developer mode: On** > en *Host PC IP* pon la IP local del PC o móvil desde el que vas a
   instalar > reinicia la TV (apagar y encender de verdad, manteniendo el botón de encendido).
2. **Instalador:** *Samsung Jellyfin Installer*, ahora llamado **Apps2Samsung**
   (github.com/Jellyfin2Samsung/Samsung-Jellyfin-Installer, versión para Windows, Mac, Linux o Android).
   Ábrelo, elige la TV, en el catálogo elige **Moonlight** e instala.
   - En TV con Tizen 7 o posterior (las de 2023 en adelante) el instalador pide iniciar sesión con una
     **cuenta de Samsung** para firmar la app. Es gratis.
   - Si el instalador no ve la TV: mismo wifi, modo desarrollador activo y la *Host PC IP* correcta
     (algunas TV la guardan al revés, p. ej. `2.1.168.192`; vuelve a escribirla).
3. Para actualizar Moonlight más adelante, repite el paso 2 desde el mismo instalador.

### Añadir la PS5 y emparejar

1. Primero, desbloquea la IP de la casa: con un móvil **conectado al wifi de esa casa** (no con datos),
   abre `https://moonlight.tu-dominio.duckdns.org`, inicia sesión con tu usuario de PS5NAS y pulsa
   **Desbloquear esta IP** con la duración que quieras (12 h por defecto; también 7 días, 30 días o
   permanente). Al caducar, se vuelve a pulsar (o **Renovar**).
   Si en esa casa nadie tiene usuario de PS5NAS, que te pasen su IP pública y la desbloqueas tú desde
   fuera con **Desbloquear otra IP**.
2. En Moonlight: **Añadir equipo a mano** > `moonlight.tu-dominio.duckdns.org`.
3. Moonlight muestra un **PIN** de 4 cifras. Se introduce en ProsperoSunshine:
   - en la PS5, con la app *ProsperoSunshine* > **Pairing** (si hay alguien en casa), o
   - desde fuera, en su panel web por Tailscale (abajo).
4. Al emparejar, **marca al menos un perfil** para la TV. Sin ninguno queda como **espectador**: ve la
   imagen pero el mando no juega. Se cambia después en *Devices* del panel.
5. En Moonlight, elige el **"PS5 Screen"** del perfil. Ajustes recomendados para empezar: 1080p a 60 fps
   y 15-20 Mbps, H.264.

### Panel web de ProsperoSunshine (emparejar desde fuera)

Lo activa el dueño **una vez, en la PS5**: app *ProsperoSunshine* > **Settings** > **Web page** > usuario
y contraseña (8 a 128 caracteres). Arranca al momento. **Turn off** lo apaga y guarda el usuario.

Desde un equipo con Tailscale: `https://<IP 100.x de la PS5>:47990` (el navegador avisa del certificado
propio la primera vez). Menú **PIN** para el PIN de Moonlight y **Devices** para los perfiles. El panel
solo responde a la red de casa y a Tailscale; **no se publica en el VPS ni en el router.** La contraseña
no se escribe en ningún chat ni archivo.

## Problemas frecuentes

| Síntoma | Qué mirar |
|---|---|
| Moonlight no encuentra el equipo | `moonlight-relay --status`; Security List de Oracle; que la IP de la casa de la TV esté en la lista blanca |
| Empareja pero no arranca | UDP 47998-48000 abiertos en la Security List; ProsperoSunshine abierto |
| Imagen sí, sonido no | Versión del Tailscale de la PS5 (0.7.6-adrian7 o posterior). El audio va por UDP 48000: compruébalo en la Security List de Oracle |
| El mando no hace nada | La TV está como espectador: dale un perfil en *Devices* del panel |
| Cortes o imagen rota | Baja resolución y bitrate (720p/1080p, 10-20 Mbps). Moonlight usa paquetes pequeños fuera de la red local, que caben en Tailscale (MTU 1280) |
| Mucho retraso | `tailscale status` en el VPS: la PS5 debe salir `direct` (apartado 1.4). Cable en la TV y en la PS5 |
| Funcionaba y deja de entrar | Ha caducado el desbloqueo o la IP de la casa ha cambiado (también con una permanente): vuelve a desbloquear desde el móvil en ese wifi y quita la IP vieja |
| La página de desbloqueo dice que no hay acceso tras pulsar | El móvil va por datos o por IPv6: conéctalo al wifi de la casa de la TV |

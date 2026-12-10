# Arquitectura Técnica de DecoTUN

Este documento detalla el flujo de paquetes en Capa 2, 3 y 4, la gestión de tablas de enrutamiento en Windows y Android, las decisiones de transporte UDP y el análisis de superficie de ataque.

---

## 1. Topología de Red y Direccionamiento

| Segmento | Interfaz | Dirección IPv4 | Máscara | Gateway | Rol |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Túnel Virtual (Windows) | `DecoTUN` (Wintun) | `198.18.0.1` | `/30` (`255.255.255.252`) | Auto (`sing-box`) | Captura todo el tráfico saliente del SO |
| Enlace Punto a Punto (PC) | `Ethernet` (NIC física) | `10.10.10.1` | `/24` (`255.255.255.0`) | *(Vacío)* | Transporte físico exclusivo hacia el TV Box |
| Enlace Punto a Punto (Deco) | `eth0` (Android TV) | `10.10.10.2` | `/24` (`255.255.255.0`) | `10.10.10.1` *(sin salida)* | Escucha SOCKS5 TCP + UoT en puerto `1080` |
| Red WAN (Deco) | `wlan0` (Android TV) | DHCP (ej. `192.168.x.x`) | `/24` | Router Wi-Fi | Salida real a internet (TCP y UDP nativos) |

> **¿Por qué `198.18.0.1/30` para la interfaz TUN?**  
> El bloque `198.18.0.0/15` está reservado por RFC 2544 para pruebas de laboratorio/interconexión. Evita colisiones con redes domésticas (`192.168.0.0/16`), corporativas (`10.0.0.0/8`) y VPNs comerciales (`172.16.0.0/12`, `100.64.0.0/10`, `26.0.0.0/8`).

---

## 2. Flujo de Paquetes (TCP y UDP/WebRTC)

### 2.1 Tráfico TCP (Navegadores, HTTPS, gRPC, SSH, IDEs)

```mermaid
sequenceDiagram
    participant App as App Windows (gRPC / Browser)
    participant TUN as DecoTUN (198.18.0.1/30)
    participant SBC as sing-box Windows
    participant SBS as sing-box Android (10.10.10.2:1080)
    participant WAN as Servidor Destino (Internet)

    App->>TUN: SYN TCP destino:443
    TUN->>SBC: Captura paquete L3 (stack mixed)
    SBC->>SBS: SOCKS5 CONNECT destino:443 (por Ethernet)
    SBS->>WAN: Socket TCP nativo por wlan0
    WAN-->>SBS: SYN-ACK / Datos TLS
    SBS-->>SBC: Retransmisión por Ethernet (0-3 ms)
    SBC-->>TUN: Inyección L3 hacia la app
    TUN-->>App: Conexión transparente establecida
```

### 2.2 Tráfico UDP en Tiempo Real (Discord Voice, WebRTC, STUN, DNS)

```mermaid
sequenceDiagram
    participant Disc as Discord / Cliente STUN
    participant TUN as DecoTUN (198.18.0.1/30)
    participant SBC as sing-box Windows
    participant SBS as sing-box Android (10.10.10.2:1080)
    participant Voice as Servidor Voz / STUN (UDP)

    Disc->>TUN: Datagrama UDP (ej. puerto 19302 o 50000+)
    TUN->>SBC: Captura datagrama en stack gVisor (mixed)
    Note over SBC,SBS: Encapsulación UoT (UDP-over-TCP)<br/>solo en el cable Ethernet de 1 metro
    SBC->>SBS: Trama UoT por TCP :1080 (Ethernet)
    Note over SBS,Voice: Desencapsulación a UDP nativo en WAN
    SBS->>Voice: Datagrama UDP nativo por wlan0
    Voice-->>SBS: Respuesta UDP nativa
    SBS-->>SBC: Trama UoT por TCP :1080 (Ethernet)
    SBC-->>TUN: Datagrama UDP restaurado
    TUN-->>Disc: Audio / STUN recibido (~27 ms)
```

---

## 3. Decisiones Técnicas Críticas

### 3.1 Multi-homing en Android (`ConnectivityService`)
En Android moderno, cada interfaz de red pasa por un proceso de validación de conectividad (`connectivitycheck.gstatic.com`).
- Al conectar `eth0` directamente a una PC sin enrutamiento hacia internet, Android marca `eth0` como **red local sin acceso a internet**, manteniendo `wlan0` como la **red por defecto** para el tráfico saliente.
- Sin embargo, la interfaz `eth0` permanece activa en Capa 2/3 para tráfico dirigido a su subred `10.10.10.0/24`.
- Esto permite que un proceso en espacio de usuario (`sing-box SFA`) reciba tráfico entrante por `eth0` (`10.10.10.2:1080`) y abra sockets salientes que el kernel de Android enruta automáticamente por `wlan0` — **sin requerir `iptables`, `ip rule` ni permisos `root`**.

### 3.2 ¿Por qué falló `SOCKS5 UDP ASSOCIATE` nativo y por qué UoT fue superior?
En las pruebas reales contra `10.10.10.2:1080`:
- El comando RFC 1928 `UDP ASSOCIATE` completaba el *handshake* TCP y devolvía un puerto UDP efímero (ej. `10.10.10.2:46147`), pero los datagramas de retorno expiraban por timeout debido a restricciones de firewall/enrutamiento asimétrico entre puertos efímeros en un dispositivo multi-homed.
- Al activar `"udp_over_tcp": true` (protocolo UoT de SagerNet):
  1. Todo el tráfico UDP entre Windows y el TV Box viaja encapsulado por el **mismo socket TCP `:1080`** ya verificado.
  2. Como el enlace Ethernet local es un cable directo de 100 Mbps con **0% de pérdida y < 2 ms de RTT**, no se produce el fenómeno de *TCP meltdown* (pérdida en cascada).
  3. Al llegar al TV Box, `sing-box` extrae cada datagrama y lo transmite a internet por **UDP nativo**, logrando latencias de **~27 ms en STUN**.

### 3.3 Prevención de Bucles de Enrutamiento (Routing Loops)
Al activar `auto_route: true` y `strict_route: true` en Windows, `sing-box` captura `0.0.0.0/0` hacia `DecoTUN`. Si el tráfico dirigido al propio servidor proxy (`10.10.10.2:1080`) volviera a caer en `DecoTUN`, se produciría un bucle infinito.

Se aplican **tres capas de defensa** simultáneas:
1. **`route_exclude_address`** en `tun-in`: excluye `10.10.10.0/24`, `192.168.0.0/16` y `127.0.0.0/8` de las rutas capturadas por `DecoTUN`.
2. **`bind_interface: "Ethernet"`** en el outbound `deco-socks`: obliga a los sockets salientes de `sing-box` a vincularse directamente a la NIC física `Ethernet`, incluso cuando el Wi-Fi de la laptop está desconectado y `Ethernet` no tiene puerta de enlace por defecto.
3. **Gateway vacío en Windows (`ncpa.cpl`)**: evita que Windows cree una ruta `0.0.0.0/0 -> 10.10.10.1` en competencia con `Wi-Fi` o `DecoTUN`.

### 3.4 Captura de DNS (`hijack-dns`)
Cuando el Wi-Fi de la laptop está apagado, Windows carece de un servidor DNS local alcanzable. `sing-box` intercepta todas las consultas DNS (`protocol: "dns"` y `port: 53`) en `DecoTUN` y las reenvía a `1.1.1.1:53` a través de `deco-socks`, garantizando resolución consistente sin fugas DNS ni bloqueos.

---

## 4. Análisis de Seguridad y Superficie de Ataque

| Vector / Riesgo | Mitigación Aplicada |
| :--- | :--- |
| **Exposición de proxy abierto en la red Wi-Fi** | `configs/deco-server.json` fija `"listen": "10.10.10.2"` en lugar de `"0.0.0.0"`. Ningún dispositivo en la red Wi-Fi (`wlan0`) puede alcanzar el puerto `1080`. |
| **Compromiso de integridad del dispositivo (Root / AVB)** | No se desbloquea el bootloader ni se modifican particiones del sistema; se preservan Widevine L1, Verified Boot y las credenciales almacenadas en el sistema. |
| **Persistencia indeseada de rutas en Windows** | Al cerrar `sing-box` (`Ctrl+C`), el adaptador virtual Wintun `DecoTUN` se destruye automáticamente y Windows restaura sus tablas de enrutamiento originales. |
| **Tráfico sin cifrado en el salto local** | El tráfico HTTPS/TLS y WebRTC/SRTP mantiene cifrado extremo a extremo (E2EE) desde la aplicación en Windows hasta el servidor final; el TV Box solo reenvía flujos cifrados opacos. |

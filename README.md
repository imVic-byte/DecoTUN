# DecoTUN — Convirtiendo un Android TV Box bloqueado en un Router TCP/UDP transparente (sin root)

> **Caso de estudio de Ingeniería de Redes y Seguridad en Sistemas Operativos**  
> Cómo transformar un decodificador Android TV certificado de operador (**SDMC / Entel DIW586**, sin root, bootloader bloqueado y sin modo desarrollador) en un **gateway transparente de Capa 3/4 (TCP + UDP)** para una estación de trabajo Windows, utilizando un enlace Ethernet punto a punto (`10.10.10.0/24`), tunelización en espacio de usuario (`sing-box` + Wintun) y encapsulación **UDP-over-TCP (UoT)** sobre el salto cableado local.

---

## Contexto y Motivación

Muchos dispositivos embebidos domésticos (como decodificadores IPTV/Android TV certificados) cuentan con doble interfaz física (**Wi-Fi + Ethernet**), pero imponen fuertes restricciones de seguridad:

- **Android Verified Boot (AVB) y bootloader firmado/bloqueado:** imposible obtener permisos `root` sin comprometer o formatear el equipo.
- **Opciones de desarrollador bloqueadas por el operador:** sin acceso a ADB.
- **Hardware y firmware sin tethering nativo:** sin soporte simultáneo `STA+AP` (Hotspot + Wi-Fi), sin interfaz QR de Android móvil (`TvSettings`), y con `WifiP2pManager` (Wi-Fi Direct) rechazando la creación de grupos (`Broadcast error`).

El objetivo de **DecoTUN** fue resolver este escenario **respetando íntegramente el modelo de seguridad de Android** (sin exploits, sin root y sin extraer credenciales), logrando que un PC Windows navegue y ejecute aplicaciones TCP y UDP en tiempo real (navegadores, clientes gRPC/IDE, DNS y llamadas de voz WebRTC/Discord) utilizando el TV Box como un mini-router de respaldo.

---

## Arquitectura Final

```mermaid
flowchart LR
    subgraph WIN["Windows Host (Estación de Trabajo)"]
        APPS["Apps TCP / UDP / DNS / Discord"]
        TUN["Interfaz Virtual DecoTUN (198.18.0.1/30)"]
        SBC["sing-box Cliente (Wintun + DNS Hijack)"]
        ETHW["Ethernet NIC (10.10.10.1/24 - Sin Gateway)"]
        APPS --> TUN --> SBC --> ETHW
    end

    subgraph DECO["Android TV Box - DIW586 (Sin Root)"]
        ETHD["eth0 (10.10.10.2/24 - Sin Internet)"]
        SBS["sing-box Android SFA (SOCKS5 TCP + UoT)"]
        WIFI["wlan0 (Wi-Fi WAN - Ruta por Defecto)"]
        ETHD --> SBS --> WIFI
    end

    WAN["Internet (TCP / HTTPS / UDP / STUN)"]

    ETHW <-- "Cable Ethernet Directo (0-3 ms) | TCP + UoT :1080" --> ETHD
    WIFI <-- "TCP y UDP Nativo" --> WAN
```

### Conceptos Clave de Redes y Seguridad Aplicados

| Área | Solución Implementada |
| :--- | :--- |
| **Seguridad del SO (Zero-Root)** | Operación 100% en espacio de usuario (`sing-box` sobre sockets estándar sin privilegios en Android; sin `VpnService` en el TV Box ni root). |
| **Principio de Mínimo Privilegio (Binding)** | El servidor SOCKS5 del TV Box escucha **únicamente** en `10.10.10.2:1080` (interfaz Ethernet), evitando exponer un proxy abierto sin autenticación hacia la red Wi-Fi (`0.0.0.0`). |
| **Multi-homing en Android** | Aprovechamiento de `ConnectivityService`: al asignar una IP estática sin salida a internet en `eth0`, Android valida la falta de conectividad en Ethernet y mantiene `wlan0` como ruta por defecto para el tráfico saliente, conservando `eth0` alcanzable a nivel LAN. |
| **Prevención de Bucles de Enrutamiento** | Exclusión explícita de subredes privadas (`route_exclude_address`), vinculación directa del socket saliente (`bind_interface: "Ethernet"`) y eliminación de la puerta de enlace en la NIC Ethernet de Windows. |
| **Transporte UDP Completo sin Bloqueos** | Uso de **UDP-over-TCP (UoT)** únicamente en el enlace Ethernet de 1 metro (0–3 ms, 0% pérdida) para evitar fallos de puertos efímeros en `SOCKS5 UDP ASSOCIATE`, mientras el tráfico sale del TV Box hacia internet como **UDP nativo** (evitando congestión *TCP-over-TCP* en WAN). |

---

## Evolución de Iteraciones (Resumen)

El diseño final surgió tras diagnosticar y superar cinco limitaciones reales en campo (ver bitácora completa en [docs/ENGINEERING_LOG.md](docs/ENGINEERING_LOG.md)):

| Fase | Enfoque Probado | Resultado / Cuello de Botella Detectado |
| :--- | :--- | :--- |
| **1** | Hotspot Wi-Fi nativo / QR Wi-Fi | Descartado: chip sin modo simultáneo `STA+AP` y `TvSettings` de Android TV no incluye UI de QR ni acceso sin root a `WifiConfigStore.xml`. |
| **2** | Wi-Fi Direct (`TetherFuseNet`) | Falló (`java.lang.RuntimeException: Broadcast error` en `WifiP2pManager`): el firmware/driver del deco no permite crear grupos Wi-Fi Direct. |
| **3** | Proxy HTTP por Ethernet (`Android Proxy Server`) | **Parcial:** navegadores funcionaron, pero aplicaciones que ignoran el proxy WinINET de Windows (backends gRPC, CLIs, IDEs) perdían conectividad; además no soportaba UDP. |
| **4** | Interfaz TUN en Windows + SOCKS5 TCP (`sing-box`) | **Casi completo:** toda la PC (incluyendo clientes gRPC/IDEs y DNS-over-TCP) funcionó transparente, pero llamadas de voz (Discord) fallaban con *"Sin ruta"* al requerir UDP. |
| **5** | **TUN en Windows + `sing-box` en TV Box (TCP + UoT)** | **Solución definitiva:** TCP, HTTPS, DNS UDP y WebRTC/STUN UDP operativos extremo a extremo con ~27 ms en STUN y sin exponer puertos en Wi-Fi. |

---

## Resultados de Verificación Real

Pruebas ejecutadas con [`scripts/verify-tunnel.ps1`](scripts/verify-tunnel.ps1) con la interfaz Wi-Fi de la laptop desconectada o secundaria y el tráfico enrutado por `DecoTUN`:

| Prueba | Protocolo | Resultado | Latencia Observada |
| :--- | :--- | :--- | :--- |
| Ping punto a punto (`10.10.10.1` ↔ `10.10.10.2`) | ICMP (L3) | 0% pérdida | **1–3 ms** |
| Enlace SOCKS5 (`10.10.10.2:1080`) | TCP | Abierto (solo Ethernet) | < 2 ms |
| Navegación HTTPS (`google.com` / Cloudflare trace) | TCP / TLS | `HTTP 200` (cambio verificado de IP pública de salida) | ~500–750 ms |
| Resolución DNS (`1.1.1.1:53` vía `hijack-dns`) | UDP → UoT → UDP | Respuesta válida | ~190 ms |
| STUN Binding Request (`stun.l.google.com:19302`) | UDP (WebRTC/Discord) | **OK (32 bytes)** | **27 ms** |

---

## Inicio Rápido

1. **Descargar binarios oficiales y validar configuraciones:**
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\setup.ps1
   ```
2. **Configurar el enlace Ethernet punto a punto** (`10.10.10.2/24` en el TV Box, `10.10.10.1/24` **sin gateway** en Windows) e importar [`configs/deco-server.json`](configs/deco-server.json) en **sing-box for Android (SFA)**.  
   *(Ver guía detallada en [docs/SETUP_GUIDE.md](docs/SETUP_GUIDE.md)).*
3. **Iniciar el túnel en Windows:** ejecutar [`scripts/iniciar-tun.bat`](scripts/iniciar-tun.bat) como Administrador.
4. **Verificar conectividad TCP y UDP:**
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\verify-tunnel.ps1
   ```

---

## Estructura del Repositorio

```text
DecoTUN/
├── README.md                    # Resumen ejecutivo, arquitectura y resultados
├── LICENSE                      # Licencia MIT
├── .gitignore                   # Excluye binarios (*.exe, *.apk) y artefactos temporales
├── configs/
│   ├── deco-server.json         # Perfil servidor sing-box (Android TV - SOCKS5 en 10.10.10.2:1080)
│   └── windows-client.json      # Perfil cliente sing-box (Windows Wintun + UoT + DNS Hijack)
├── scripts/
│   ├── setup.ps1                # Descarga oficial de sing-box (Windows + SFA APK) y validación
│   ├── iniciar-tun.bat          # Lanzador de un clic con elevación UAC y chequeo previo
│   └── verify-tunnel.ps1        # Suite de pruebas L2/L3/TCP/UDP/STUN
└── docs/
    ├── ARCHITECTURE.md          # Análisis técnico de paquetes, rutas, UoT y superficie de ataque
    ├── ENGINEERING_LOG.md       # Bitácora cronológica de diagnóstico y toma de decisiones
    └── SETUP_GUIDE.md           # Guía paso a paso reproducible
```

---

## Nota Ética y de Seguridad

Este proyecto documenta técnicas estándar de redes y tunelización en espacio de usuario para **uso exclusivo en dispositivos y redes sobre las cuales el usuario posee autorización explícita**. No incluye ni promueve métodos para vulnerar controles de acceso, extraer credenciales protegidas ni evadir mecanismos de seguridad del fabricante.

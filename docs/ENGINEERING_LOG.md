# Bitácora de Ingeniería y Diagnóstico (`Engineering Log`)

Registro cronológico de hipótesis, pruebas diagnósticas, fallos encontrados y resoluciones técnicas durante la construcción de **DecoTUN** sobre un **DECO ENTEL DIW586** (fabricante SDMC, Amlogic S905X4, 2 GB RAM, 8 GB eMMC, Android TV certificado).

---

## Fase 0 — Reconocimiento del Dispositivo y Restricciones

- **Descubrimiento pasivo en LAN:** escaneo de puertos de servicio estándar sobre el dispositivo detectó los puertos `8008` y `8009` abiertos (Google Cast / DIAL) y el puerto `5555` (ADB) cerrado.
- **Identificación exacta:** mediante consulta HTTP estándar a `/ssdp/device-desc.xml` y `/setup/eureka_info` se confirmó el modelo `DECO ENTEL DIW586` (SDMC, Android TV certificado).
- **Restricciones verificadas:**
  1. **Opciones de desarrollador bloqueadas** por contraseña de operador (descartando despliegue vía ADB).
  2. **Bootloader bloqueado + Android Verified Boot:** imposible obtener root sin formateo/riesgo de pérdida de datos; además las apps sin root no pueden leer `WifiConfigStore.xml` ni generar códigos QR de redes guardadas.
  3. **Transferencia de archivos:** se utilizó **LocalSend** (puerto `53317`) ya disponible en el equipo para transferir APKs y archivos JSON sin necesidad de formatear unidades USB ni habilitar ADB.

---

## Fase 1 — Intento con Wi-Fi Direct (`TetherFuseNet`)

- **Hipótesis:** aunque el chip Wi-Fi no soporte modo repetidor `STA+AP` (Hotspot + Wi-Fi simultáneo), Android suele permitir crear un grupo **Wi-Fi Direct** (`WifiP2pManager`) mientras mantiene conexión Wi-Fi activa.
- **Prueba:** se instaló `TetherFuseNet` v78 (fork open-source de *TetherFi*).
- **Resultado:** fallo inmediato con la excepción:
  ```text
  unable to start hotspot, java.lang.RuntimeException: Broadcast error
  ```
- **Diagnóstico:** `WifiDirectNetwork.kt` lanza `Broadcast error` cuando `WifiP2pManager` rechaza la creación del grupo P2P a nivel de firmware/driver. Confirmado que el deco no soporta compartición por Wi-Fi Direct.

---

## Fase 2 — Validación de Multi-homing Ethernet + Wi-Fi

- **Hipótesis:** conectar un cable Ethernet punto a punto entre la laptop y el puerto RJ45 del TV Box, verificando si el equipo mantiene `wlan0` activo al detectar enlace físico en `eth0`.
- **Hallazgo inicial en Windows:** la NIC Ethernet mostró enlace físico (`Up a 100 Mbps`), pero contenía una IP estática residual (`192.168.1.13/24`) en conflicto con la subred Wi-Fi (`192.168.1.0/24`).
- **Solución de direccionamiento:**
  - Se asignó una subred dedicada `10.10.10.0/24` (`10.10.10.2` estática en el Deco, `10.10.10.1` en Windows).
  - La app moderna de *Configuración* de Windows 11 bloqueaba guardar una IP estática con puerta de enlace vacía; se resolvió usando el panel clásico **`ncpa.cpl` → Propiedades IPv4**, dejando el campo de Gateway completamente en blanco para evitar competencia de métricas (`RouteMetric` empatado en `35`).
- **Confirmación:**
  - Ping a `10.10.10.2`: **1–3 ms**, 0% pérdida.
  - Consulta a `http://10.10.10.2:8008/setup/eureka_info` respondió por Ethernet reportando simultáneamente `"connected": true` en Wi-Fi. **Multi-homing confirmado.**

---

## Fase 3 — Primer Puente Funcional: Proxy HTTP (`Android Proxy Server`)

- **Implementación:** se instaló `Android Proxy Server v1.1.1` (open-source) en el TV Box, escuchando en `0.0.0.0:8080` (HTTP) y `1080` (SOCKS5 TCP).
- **Prueba:** `Invoke-WebRequest -Proxy http://10.10.10.2:8080` respondió correctamente por HTTPS.
- **Limitaciones detectadas en uso real:**
  1. **Aplicaciones fuera de WinINET:** los navegadores funcionaban, pero procesos en segundo plano que no consultan el proxy gráfico de Windows (ej. backends gRPC, clientes de desarrollo, CLIs) quedaban sin conectividad.
  2. **Suspensión en segundo plano:** Android TV cerró el servicio al estar optimizado por batería hasta desactivar la optimización energética de la app.
  3. **Superficie de exposición:** al escuchar en `0.0.0.0`, el proxy quedaba teóricamente accesible desde la red Wi-Fi.
  4. **Ausencia de UDP:** el núcleo de `Android Proxy Server` solo implementa `TCP CONNECT` (sin `SOCKS5 UDP ASSOCIATE`).

---

## Fase 4 — Salto a Capa 3: Interfaz Virtual TUN en Windows (`sing-box`)

- **Objetivo:** eliminar la configuración de proxy por aplicación y dar conectividad transparente a toda la estación de trabajo.
- **Implementación:** despliegue de `sing-box v1.14.7` en Windows con interfaz Wintun (`DecoTUN`, `198.18.0.1/30`, `stack: mixed`, `auto_route: true`, `strict_route: true`), DNS por TCP (`1.1.1.1:53`) y salida hacia `10.10.10.2:1080`.
- **Incidente en script lanzador:** en la primera versión del `.bat`, un paréntesis dentro de un `echo` (`SOCKS5 (1080)`) cerró prematuramente un bloque `if (...)` en `cmd.exe`. Se refactorizó con etiquetas `goto` y rutas portables.
- **Resultado:** con el Wi-Fi de la laptop completamente desconectado (`Disconnected`), navegadores, terminal `curl` y clientes gRPC funcionaron de forma totalmente transparente.
- **Nuevo cuello de botella detectado:** al entrar a llamadas de voz en **Discord**, el cliente mostraba **"Sin ruta" (`No Route`)**, ya que Discord Voice depende de paquetes **UDP (WebRTC/SRTP)** y el servidor proxy del Deco seguía siendo solo TCP.

---

## Fase 5 — Solución Definitiva: `sing-box` Extremo a Extremo + UoT (TCP + UDP)

- **Descarte de alternativas:** se evaluaron servidores SOCKS5 Android con soporte UDP (`DataProxy`, `SocksBypass`), pero ambos fijan sus sockets salientes estrictamente a `TRANSPORT_CELLULAR` (datos móviles), incompatible con un TV Box que solo posee Wi-Fi.
- **Selección final:** **sing-box for Android (`SFA-1.14.7-armeabi-v7a.apk`)** en modo servidor puro (sin inbound `tun`, por lo que corre en Foreground Service sin requerir `VpnService`), con `listen` restringido a **`10.10.10.2:1080`**.
- **Diagnóstico diferencial de UDP (hallazgo clave):**
  Se ejecutó una prueba comparativa directa enviando consultas DNS UDP a `1.1.1.1:53` desde Windows hacia el Deco en dos modos:
  - **SOCKS5 UDP nativo (RFC 1928):** `UDP ASSOCIATE` respondía con puerto efímero, pero los datagramas expiraban por timeout.
  - **UDP-over-TCP (`udp_over_tcp: true`):** **éxito inmediato en el primer paquete (61 bytes)**.
- **Validación final extremo a extremo (`verify-tunnel.ps1`):**
  - Cambio confirmado de IP pública de salida respecto al Wi-Fi de la laptop.
  - **TCP/HTTPS:** `HTTP 200` estable.
  - **UDP DNS (`1.1.1.1:53`):** operativo.
  - **UDP STUN (`stun.l.google.com:19302`):** **32 bytes en 27 ms**, habilitando llamadas de voz en Discord y aplicaciones UDP en tiempo real sin errores de ruta.

# Guía de Instalación Paso a Paso

Esta guía permite reproducir **DecoTUN** desde cero en cualquier estación de trabajo Windows 10/11 y un Android TV Box con puertos Wi-Fi + Ethernet (sin requerir root ni ADB).

---

## Requisitos Previos

- **TV Box / Android TV** conectado a su red Wi-Fi de salida y con puerto Ethernet (RJ45).
- **PC con Windows 10/11** con puerto Ethernet (y permisos de Administrador para levantar el adaptador virtual Wintun).
- **1 cable Ethernet** (directo, Cat5e o superior; cualquier tarjeta moderna negocia Auto-MDIX).
- Una app de transferencia local en el TV Box (ej. **LocalSend**, *Send Files to TV* o un pendrive FAT32) y preferiblemente un **mouse USB** para navegar apps Android estándar en el TV Box.

---

## Paso 1 — Descargar Binarios Oficiales en Windows

Ejecutá el script de preparación desde la raíz del repositorio:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\setup.ps1
```

Esto descargará y validará en `./bin/`:
- `bin/sing-box.exe` (cliente Windows amd64).
- `bin/SFA-1.14.7-armeabi-v7a.apk` (servidor para Android TV; `armeabi-v7a` es compatible tanto con Android TV 32-bit como 64-bit).

---

## Paso 2 — Configurar el Enlace Ethernet Punto a Punto (`10.10.10.0/24`)

Conectá el cable Ethernet directamente entre la laptop y el TV Box.

### A. En el TV Box (Android TV)
1. Entrá a **Ajustes → Red e Internet → Ethernet → Configuración de IP → Estática**.
2. Configurá:
   - **Dirección IP:** `10.10.10.2`
   - **Longitud de prefijo de red:** `24`
   - **Puerta de enlace:** `10.10.10.1`
   - **DNS 1:** `8.8.8.8`
3. Verificá que el **Wi-Fi del TV Box siga conectado** y con acceso a internet.

### B. En Windows (sin Gateway para evitar conflictos de rutas)
> **Importante:** la app moderna de *Configuración* de Windows 11 no permite guardar una IP estática con el campo de puerta de enlace vacío. Usá el panel clásico:

1. Presioná **`Win + R`**, escribí **`ncpa.cpl`** y presioná Enter.
2. Clic derecho en **Ethernet → Propiedades**.
3. Doble clic en **Protocolo de Internet versión 4 (TCP/IPv4)** y elegí **Usar la siguiente dirección IP**:
   - **Dirección IP:** `10.10.10.1`
   - **Máscara de subred:** `255.255.255.0`
   - **Puerta de enlace predeterminada:** *(dejar en blanco)*
4. Guardá con **Aceptar → Aceptar**.
5. *(Opcional)* Confirmá conectividad básica con `ping 10.10.10.2` (debería responder en 1–3 ms).

---

## Paso 3 — Instalar y Configurar `sing-box` en el TV Box

1. Transferí al TV Box (por ejemplo usando **LocalSend** directo a `10.10.10.2`) estos dos archivos:
   - `bin/SFA-1.14.7-armeabi-v7a.apk`
   - `configs/deco-server.json`
2. Instalá el APK en el TV Box (habilitando *Instalar apps desconocidas* si lo solicita).
3. Abrí **sing-box** *(si no aparece en la pantalla principal de Android TV, abrilo desde **Ajustes → Aplicaciones → Ver todas las apps → sing-box → Abrir**)*.
4. Importá la configuración:
   - Andá a **Profiles → + (Create Manually)**.
   - Nombre: `Deco`
   - **File → Import** → seleccioná `deco-server.json` → **Create**.
5. Volvé a **Dashboard** y presioná **Start (▶)**.  
   *(Como el perfil no define interfaz TUN, arranca directamente como servidor proxy local sin solicitar permiso VPN).*
6. **Recomendado para estabilidad:** en **Ajustes → Aplicaciones → Acceso especial → Optimización de energía**, marcá **sing-box** como **No optimizar** para que Android TV no detenga el servicio cuando se apague la pantalla.

---

## Paso 4 — Iniciar `DecoTUN` en Windows

1. Asegurate de tener **desactivado** el Proxy manual en *Configuración de Windows → Red e Internet → Proxy*.
2. Si tu placa Ethernet en Windows tiene un nombre distinto a `Ethernet` (por ejemplo `Ethernet 2`), actualizá el campo `"bind_interface"` en [`configs/windows-client.json`](../configs/windows-client.json).
3. Ejecutá [`scripts/iniciar-tun.bat`](../scripts/iniciar-tun.bat) y aceptá el aviso de **Administrador** (UAC).
4. Para detener el túnel y restaurar tu red normal, presioná **`Ctrl + C`** o cerrá la ventana de consola.

---

## Paso 5 — Verificación Extremo a Extremo

Con `DecoTUN` corriendo (y opcionalmente con el Wi-Fi de Windows desconectado), ejecutá:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify-tunnel.ps1
```

Deberías ver los 5 checks en verde (`[OK]`): enlace Ethernet, puerto `10.10.10.2:1080`, HTTPS/TCP, DNS UDP (`1.1.1.1:53`) y STUN UDP (`stun.l.google.com:19302`).

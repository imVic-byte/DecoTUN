<#
.SYNOPSIS
    Verifica conectividad extremo a extremo de DecoTUN:
    1) Estado de adaptadores (Ethernet, Wi-Fi, DecoTUN)
    2) Enlace L2/L3 hacia el TV Box (10.10.10.2) y puerto SOCKS5 (1080)
    3) Trafico TCP/HTTPS (Cloudflare trace + Google)
    4) Trafico UDP DNS (1.1.1.1:53)
    5) Trafico UDP STUN (stun.l.google.com:19302 - mismo patron que voz WebRTC/Discord)
#>
param(
    [string]$DecoIp = "10.10.10.2",
    [int]$SocksPort = 1080
)

Write-Host "=== 1. Adaptadores de Red ===" -ForegroundColor Cyan
Get-NetAdapter | Where-Object { $_.Name -in @("Wi-Fi", "Ethernet", "DecoTUN") } |
    Format-Table Name, Status, LinkSpeed -AutoSize

Write-Host "=== 2. Enlace Ethernet y SOCKS5 ($DecoIp`:$SocksPort) ===" -ForegroundColor Cyan
ping -n 2 -w 1000 $DecoIp | Select-String "tiempo=|time=|Media|Average|perdidos|Lost"

$tcp = New-Object System.Net.Sockets.TcpClient
$iar = $tcp.BeginConnect($DecoIp, $SocksPort, $null, $null)
if ($iar.AsyncWaitHandle.WaitOne(1000, $false) -and $tcp.Connected) {
    Write-Host "[OK] $DecoIp`:$SocksPort ABIERTO" -ForegroundColor Green
} else {
    Write-Host "[FAIL] $DecoIp`:$SocksPort CERRADO" -ForegroundColor Red
}
$tcp.Close()

Write-Host "`n=== 3. Prueba TCP / HTTPS ===" -ForegroundColor Cyan
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$trace = curl.exe -s --max-time 6 https://1.1.1.1/cdn-cgi/trace | Select-String "ip=|loc=|colo="
$sw.Stop()
if ($trace) {
    $trace | ForEach-Object { Write-Host "  $_" }
    Write-Host "[OK] Cloudflare HTTPS en $($sw.ElapsedMilliseconds) ms" -ForegroundColor Green
} else {
    Write-Host "[FAIL] Sin respuesta HTTPS" -ForegroundColor Red
}

Write-Host "`n=== 4. Prueba UDP DNS (1.1.1.1:53) ===" -ForegroundColor Cyan
try {
    $u = New-Object System.Net.Sockets.UdpClient
    $u.Client.ReceiveTimeout = 3000
    $dns = [byte[]](0x12,0x34, 0x01,0x00, 0x00,0x01, 0x00,0x00, 0x00,0x00, 0x00,0x00,
                    7,100,105,115,99,111,114,100, 3,99,111,109, 0, 0x00,0x01, 0x00,0x01)
    $sw2 = [System.Diagnostics.Stopwatch]::StartNew()
    [void]$u.Send($dns, $dns.Length, "1.1.1.1", 53)
    $ep = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
    $resp = $u.Receive([ref]$ep)
    $sw2.Stop()
    Write-Host "[OK] UDP DNS recibido ($($resp.Length) bytes) en $($sw2.ElapsedMilliseconds) ms" -ForegroundColor Green
    $u.Close()
} catch {
    Write-Host "[FAIL] UDP DNS: $($_.Exception.Message)" -ForegroundColor Red
}

Write-Host "`n=== 5. Prueba UDP STUN (WebRTC / Discord Voice) ===" -ForegroundColor Cyan
try {
    $stunIp = [System.Net.Dns]::GetHostAddresses("stun.l.google.com") |
        Where-Object { $_.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1
    $u2 = New-Object System.Net.Sockets.UdpClient
    $u2.Client.ReceiveTimeout = 3000
    # RFC 5389 STUN Binding Request
    $stunReq = [byte[]](0x00,0x01, 0x00,0x00, 0x21,0x12,0xA4,0x42,
                        0x01,0x02,0x03,0x04,0x05,0x06,0x07,0x08,0x09,0x0A,0x0B,0x0C)
    $sw3 = [System.Diagnostics.Stopwatch]::StartNew()
    [void]$u2.Send($stunReq, $stunReq.Length, $stunIp.IPAddressToString, 19302)
    $ep2 = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
    $resp2 = $u2.Receive([ref]$ep2)
    $sw3.Stop()
    Write-Host "[OK] UDP STUN ($($stunIp.IPAddressToString):19302) en $($sw3.ElapsedMilliseconds) ms" -ForegroundColor Green
    $u2.Close()
} catch {
    Write-Host "[FAIL] UDP STUN: $($_.Exception.Message)" -ForegroundColor Red
}

# CyberTime — أداة تشخيص اتصال البلايستيشن (PS4/PS5) على شبكة المحل.
# شغّلها من كمبيوتر الكاشير (نفس شبكة الـPS) عشان تتأكد إن البرنامج هيقدر يتحكم في الجهاز.
#   powershell -ExecutionPolicy Bypass -File ps-diagnostics.ps1 -Ip 192.168.1.50
# البايلود بيشتغل HTTP فقط، على شبكة محلية خاصة، وبورت >= 1024.
param(
  [Parameter(Mandatory=$true)][string]$Ip,
  [int]$Port = 34288,          # بورت الوكيل/التايمر على البلايستيشن
  [int]$FtpPort = 1337          # بورت FTP للبايلود (GoldHEN/etaHEN)
)

function Line($ok,$msg){ if($ok){Write-Host "  [✓] $msg" -ForegroundColor Green}else{Write-Host "  [✗] $msg" -ForegroundColor Red} }

Write-Host "تشخيص CyberTime للجهاز $Ip`n----------------------------------------"

# 1) هل العنوان شبكة محلية خاصة؟ (البايلود بيرفض العناوين العامة)
$b = $Ip.Split('.')
$private = ($b[0] -eq '10') -or ($b[0] -eq '192' -and $b[1] -eq '168') -or ($b[0] -eq '172' -and [int]$b[1] -ge 16 -and [int]$b[1] -le 31)
Line $private "العنوان داخل شبكة محلية خاصة (شرط أساسي للبايلود)"

# 2) هل البورت صالح؟ (البايلود بيرفض أي بورت < 1024)
Line ($Port -ge 1024) "بورت الوكيل $Port صالح (>= 1024)"

# 3) هل الجهاز بيرد على الـping؟
$ping = Test-Connection -ComputerName $Ip -Count 2 -Quiet -ErrorAction SilentlyContinue
Line $ping "الجهاز بيرد على الشبكة (ping)"

# 4) هل بورت الوكيل مفتوح؟ (يعني البايلود شغّال)
$tcp = Test-NetConnection -ComputerName $Ip -Port $Port -WarningAction SilentlyContinue
Line $tcp.TcpTestSucceeded "بورت الوكيل $Port مفتوح (البايلود شغّال)"

# 5) هل بورت الـFTP مفتوح؟ (لقراءة التوكن/الربط التلقائي)
$ftp = Test-NetConnection -ComputerName $Ip -Port $FtpPort -WarningAction SilentlyContinue
Line $ftp.TcpTestSucceeded "بورت FTP $FtpPort مفتوح (للربط التلقائي)"

# 6) هل البايلود بيرد على /api/status؟
$statusOk = $false; $statusText = ""
try {
  $r = Invoke-WebRequest -Uri "http://$($Ip):$($Port)/api/status" -TimeoutSec 5 -UseBasicParsing
  $statusOk = ($r.StatusCode -eq 200); $statusText = $r.Content.Substring(0,[Math]::Min(120,$r.Content.Length))
} catch { $statusText = $_.Exception.Message }
Line $statusOk "البايلود بيرد على /api/status"
if($statusText){ Write-Host "      رد: $statusText" -ForegroundColor DarkGray }

Write-Host "`n----------------------------------------"
if($private -and $ping -and $tcp.TcpTestSucceeded -and $statusOk){
  Write-Host "النتيجة: الجهاز جاهز للتحكم من CyberTime ✓" -ForegroundColor Green
} else {
  Write-Host "النتيجة: في مشكلة اتصال — راجع العلامات الحمرا فوق." -ForegroundColor Yellow
  Write-Host "أهم الأسباب: البايلود مش متحمّل، أو الجهاز على شبكة تانية، أو الفايروول مانع البورت."
}

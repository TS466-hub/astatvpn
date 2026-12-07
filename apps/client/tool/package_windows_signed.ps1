param(
  [Parameter(Mandatory = $true)]
  [ValidatePattern('^[0-9a-fA-F]{40}$')]
  [string]$CertificateThumbprint,

  [Parameter(Mandatory = $true)]
  [ValidatePattern('^\d+\.\d+\.\d+$')]
  [string]$Version,

  [ValidateSet('x64', 'arm64')]
  [string]$Architecture = 'x64',

  [string]$SignTool = 'signtool.exe',
  [string]$InnoSetup = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
)

$ErrorActionPreference = 'Stop'
$certificate = Get-Item -LiteralPath "Cert:\CurrentUser\My\$CertificateThumbprint" -ErrorAction SilentlyContinue
if (-not $certificate -or -not $certificate.HasPrivateKey) {
  throw 'An Authenticode signing certificate with a private key is required in CurrentUser\My.'
}

$signer = (Get-Command $SignTool -CommandType Application).Source
$compiler = (Get-Command $InnoSetup -CommandType Application).Source
$root = Split-Path -Parent $PSScriptRoot
$binaries = Join-Path $root "build\windows\$Architecture\runner\Release"
$timestamp = 'http://timestamp.digicert.com'

foreach ($name in @('astatvpn.exe', 'astat-helper.exe', 'wintun.dll')) {
  if (-not (Test-Path -LiteralPath (Join-Path $binaries $name) -PathType Leaf)) {
    throw "Release build is missing $name."
  }
}

$executables = Get-ChildItem -LiteralPath $binaries -File -Recurse |
  Where-Object { $_.Extension -in '.exe', '.dll' }
foreach ($file in $executables) {
  $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
  if ($signature.Status -eq 'Valid') {
    continue
  }
  if ($signature.Status -ne 'NotSigned') {
    throw "Invalid signature on $($file.Name): $($signature.Status)."
  }
  & $signer sign /sha1 $CertificateThumbprint /fd SHA256 /tr $timestamp /td SHA256 $file.FullName
  if ($LASTEXITCODE -ne 0) {
    throw "Could not sign $($file.Name)."
  }
  & $signer verify /pa /tw $file.FullName
  if ($LASTEXITCODE -ne 0) {
    throw "Could not verify the signature of $($file.Name)."
  }
}

$signToolArgument = '/sastat_release=$q{0}$q sign /sha1 {1} /fd SHA256 /tr {2} /td SHA256 $f' -f $signer, $CertificateThumbprint, $timestamp
$setup = Join-Path $root 'windows\installer\astatvpn.iss'
& $compiler "/DAppVersion=$Version" "/DArch=$Architecture" /DAstatSignSetup $signToolArgument $setup
if ($LASTEXITCODE -ne 0) {
  throw 'Could not compile and sign the Windows installer.'
}

$installer = Join-Path $root "build\installer\AstatVPN-$Version-$Architecture-setup.exe"
& $signer verify /pa /tw $installer
if ($LASTEXITCODE -ne 0) {
  throw 'Could not verify the Windows installer signature.'
}
Write-Output $installer

# Run with PowerShell 7 and the Windows SDK on the Windows packaging runners.
param(
    [Parameter(Mandatory)][ValidateSet('Check', 'Pack', 'Bundle')][string]$Stage,
    [ValidateSet('x64', 'arm64')][string]$Arch
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location "$PSScriptRoot/../.."

$validation = $env:STORE_MODE -ceq 'validation'
if ($env:VERSION -cnotmatch '^(0|[1-9][0-9]{0,4})(\.(0|[1-9][0-9]{0,4})){2}$' -or
    (!$validation -and $env:VERSION.StartsWith('0.')) -or
    ($env:VERSION.Split('.') | Where-Object { [int]$_ -gt 65535 })) {
    throw 'Use X.Y.Z with components below 65536 and a nonzero major version for submission.'
}
# Partner Center reserves the fourth version component.
$version = "$env:VERSION.0"
if ($validation) {
    # Only the disposable MSIX identity needs a positive major for pre-1.0 clients.
    $version = $version -replace '^0\.', '1.'
    $identity = 'Tutti.StoreValidation'
    $publisher = 'CN=Tutti Store Validation'
    $publisherName = 'Tutti Store Validation'
    $displayName = 'Tutti Validation'
} elseif ($env:STORE_MODE -ceq 'submission') {
    $identity = $env:TUTTI_STORE_IDENTITY
    $publisher = $env:TUTTI_STORE_PUBLISHER
    $publisherName = $env:TUTTI_STORE_PUBLISHER_NAME
    $displayName = $env:TUTTI_STORE_DISPLAY_NAME
    if (!$displayName) { $displayName = 'Tutti' }
    if ($identity -notmatch '^[a-zA-Z0-9.-]{3,50}$' -or $identity -eq 'Tutti.StoreValidation' -or
        $publisher -notmatch '^CN=\S[^\r\n]*$' -or $publisher -eq 'CN=Tutti Store Validation' -or
        [string]::IsNullOrWhiteSpace($publisherName) -or [string]::IsNullOrWhiteSpace($displayName)) {
        throw 'Set the reserved Partner Center identity, publisher and publisher display name. See tools/workflow/windows-store.md.'
    }
} else { throw 'Choose validation or submission.' }

$sdk = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin" -Directory |
    Where-Object { $_.Name -match '^10\.0\.\d+\.0$' -and (Test-Path "$($_.FullName)\x64\makeappx.exe") } |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1 -ExpandProperty FullName
if (!$sdk) { throw 'Windows SDK MakeAppx not found.' }
if ($Stage -eq 'Check') { return }

function Invoke-MakeAppx {
    & "$sdk\x64\makeappx.exe" @args
    if ($LASTEXITCODE -ne 0) { throw "MakeAppx failed with exit code $LASTEXITCODE." }
}

function Assert-SameFile([string]$Before, [string]$After) {
    if ((Get-FileHash -LiteralPath $Before).Hash -ne (Get-FileHash -LiteralPath $After).Hash) {
        throw "Package round trip changed $Before."
    }
}

$prefix = "Tutti-$env:VERSION-$env:STORE_MODE"
if ($Stage -eq 'Pack') {
    if (!$Arch -or (node -p process.arch) -cne $Arch) { throw 'Use a native runner for each architecture.' }
    $app, $extra = @(Get-ChildItem dist -Directory -Filter 'win*-unpacked')
    if (!$app -or $extra) { throw 'Expected one unpacked Windows application.' }
    $root = $app.FullName
    # Electron Builder appends the CI build number to the PE product version.
    $product = (Get-Item "$root\Tutti.exe").VersionInfo.ProductVersion
    if ([version]::Parse($product).ToString(3) -ne $env:VERSION) {
        throw "Unexpected executable version $product for $version."
    }
    # The Store manages the binary. Do not ship an electron-updater feed.
    if (Test-Path "$root\resources\app-update.yml") { Remove-Item "$root\resources\app-update.yml" }
    Add-Type -AssemblyName System.Drawing
    New-Item -ItemType Directory "$root\StoreAssets" | Out-Null
    $icon = [Drawing.Image]::FromFile((Resolve-Path 'build/icon.png').Path)
    try {
        foreach ($size in 44, 50, 150) {
            $image = [Drawing.Bitmap]::new($icon, $size, $size)
            try { $image.Save("$root\StoreAssets\Logo$size.png", [Drawing.Imaging.ImageFormat]::Png) }
            finally { $image.Dispose() }
        }
    } finally { $icon.Dispose() }

    $label = [Security.SecurityElement]::Escape($displayName)
    @"
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
         xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
         xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities"
         IgnorableNamespaces="uap rescap">
  <Identity Name="$identity" Publisher="$([Security.SecurityElement]::Escape($publisher))"
            Version="$version" ProcessorArchitecture="$Arch" />
  <Properties>
    <DisplayName>$label</DisplayName>
    <PublisherDisplayName>$([Security.SecurityElement]::Escape($publisherName))</PublisherDisplayName>
    <Logo>StoreAssets\Logo50.png</Logo>
  </Properties>
  <Dependencies>
    <TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.19041.0" MaxVersionTested="10.0.26100.0" />
  </Dependencies>
  <Resources><Resource Language="en-US" /><Resource Language="zh-CN" /></Resources>
  <Applications>
    <Application Id="Tutti" Executable="Tutti.exe" EntryPoint="Windows.FullTrustApplication">
      <uap:VisualElements DisplayName="$label" Description="Run coding agents locally and on your Linux computers."
        Square150x150Logo="StoreAssets\Logo150.png" Square44x44Logo="StoreAssets\Logo44.png" BackgroundColor="transparent" />
    </Application>
  </Applications>
  <Capabilities><rescap:Capability Name="runFullTrust" /></Capabilities>
</Package>
"@ | Set-Content "$root\AppxManifest.xml" -Encoding utf8NoBOM
    $package = "dist\$prefix-$Arch.msix"
    Invoke-MakeAppx pack /o /d $root /p $package
    Invoke-MakeAppx unpack /o /p $package /d dist\store-check
    foreach ($file in 'Tutti.exe', 'resources\app.asar', 'AppxManifest.xml') {
        Assert-SameFile "$root\$file" "dist\store-check\$file"
    }
    return
}

$bundle = "dist\$prefix.msixbundle"
$packages = @(Get-ChildItem dist\packages -File)
if ($packages.Count -ne 2) { throw 'Expected exactly two architecture packages.' }
Invoke-MakeAppx bundle /o /bv $version /d dist\packages /p $bundle
Invoke-MakeAppx unbundle /o /p $bundle /d dist\unbundled
foreach ($cpu in 'x64', 'arm64') {
    $name = "$prefix-$cpu.msix"
    Assert-SameFile "dist\packages\$name" "dist\unbundled\$name"
}

if ($validation) {
    # Exercise SignTool on a disposable copy. Never install a trust anchor or upload this copy.
    Add-Type -AssemblyName System.Security.Cryptography.Pkcs
    $copy = Join-Path $env:RUNNER_TEMP 'signature-check.msixbundle'
    Copy-Item $bundle $copy
    $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $publisher -KeyExportPolicy NonExportable `
        -CertStoreLocation 'Cert:\CurrentUser\My' -NotAfter (Get-Date).AddDays(1)
    try {
        & "$sdk\x64\signtool.exe" sign /fd SHA256 /s My /sha1 $cert.Thumbprint $copy
        if ($LASTEXITCODE -ne 0) { throw 'The test bundle could not be signed.' }
        $zip = [IO.Compression.ZipFile]::OpenRead($copy)
        try {
            $data = [IO.MemoryStream]::new()
            $zip.GetEntry('AppxSignature.p7x').Open().CopyTo($data)
            $cms = [Security.Cryptography.Pkcs.SignedCms]::new()
            # The MSIX signature has a four-byte PKCX prefix.
            $cms.Decode($data.ToArray()[4..($data.Length - 1)] -as [byte[]])
            $cms.CheckSignature($true)
            if ($cms.SignerInfos[0].Certificate.Thumbprint -ne $cert.Thumbprint) { throw 'Wrong test signer.' }
        } finally { $zip.Dispose() }
    } finally {
        Remove-Item "Cert:\CurrentUser\My\$($cert.Thumbprint)" -DeleteKey
        Remove-Item $copy
    }
}
Get-FileHash $bundle | Format-List

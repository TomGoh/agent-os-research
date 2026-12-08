param(
    [Parameter(Mandatory = $true)][string]$SourceDirectory,
    [Parameter(Mandatory = $true)][string]$ImageName
)

$ErrorActionPreference = 'Stop'
$image = Get-Item -LiteralPath (Join-Path $SourceDirectory $ImageName)
$expected = ([IO.File]::ReadAllText($image.FullName + '.sha256')).Trim()
if ($expected -notmatch ('^([0-9a-f]{64})  ' + [regex]::Escape($ImageName) + '$')) {
    throw 'Invalid source checksum file'
}
$sha = $Matches[1]
$volumes = @(Get-Volume | Where-Object { $_.FileSystemLabel -ceq 'Ventoy' -and $_.DriveLetter })
$bootVolumes = @(Get-Volume | Where-Object { $_.FileSystemLabel -ceq 'VTOYEFI' -and $_.DriveLetter })
if ($volumes.Count -ne 1 -or $bootVolumes.Count -ne 1) { throw 'Ventoy USB is ambiguous or disconnected' }
$volume = $volumes[0]
$letter = $volume.DriveLetter
$data = Get-Partition -DriveLetter $letter
$boot = Get-Partition -DriveLetter $bootVolumes[0].DriveLetter
if ($data.DiskNumber -ne $boot.DiskNumber -or (Get-Disk -Number $data.DiskNumber).BusType -ne 'USB') {
    throw 'Ventoy and VTOYEFI are not on the same USB disk'
}
if ($volume.FileSystem -ne 'exFAT' -or $volume.HealthStatus -ne 'Healthy' -or $volume.SizeRemaining -lt ($image.Length + 1MB)) {
    throw 'The Ventoy data volume is unsuitable for this ISO'
}
$root = $letter + ':\'
$final = Join-Path $root $ImageName
if ((Test-Path -LiteralPath $final) -or (Test-Path -LiteralPath ($final + '.sha256'))) {
    throw 'A file with the final ISO or checksum name already exists'
}
$stage = Join-Path $root ('.agent-os-copy-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
$stagedImage = Join-Path $stage $ImageName
$verified = $false
try {
    Write-Output "Writing $($image.Length) bytes to Ventoy $letter`:"
    robocopy.exe $image.DirectoryName $stage $ImageName /J /R:1 /W:2 /COPY:DAT /NP /NFL /NDL /NJH /NJS
    if ($LASTEXITCODE -ge 8) { throw "Robocopy failed with code $LASTEXITCODE" }
    $stream = [IO.FileStream]::new($stagedImage, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite,
        [IO.FileShare]::Read, 4096, [IO.FileOptions]::WriteThrough)
    try { $stream.Flush($true) } finally { $stream.Dispose() }
    if ((Get-Item -LiteralPath $stagedImage).Length -ne $image.Length) { throw 'Ventoy ISO length differs' }
    Write-Output 'Reading the ISO back from Ventoy for SHA-256 verification'
    $readback = (Get-FileHash -Algorithm SHA256 -LiteralPath $stagedImage).Hash.ToLowerInvariant()
    if ($readback -cne $sha) { throw 'Ventoy ISO SHA-256 does not match' }
    $stagedChecksum = $stagedImage + '.sha256'
    $bytes = [Text.Encoding]::ASCII.GetBytes($expected + "`n")
    $stream = [IO.FileStream]::new($stagedChecksum, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write,
        [IO.FileShare]::None, 4096, [IO.FileOptions]::WriteThrough)
    try {
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
    [IO.File]::Move($stagedImage, $final)
    [IO.File]::Move($stagedChecksum, $final + '.sha256')
    $verified = $true
} finally {
    if ($verified) { Remove-Item -LiteralPath $stage }
}

Write-Output "VENTOY_VERIFIED=$final"
Write-Output "SHA256=$sha"

try {
    $shell = New-Object -ComObject Shell.Application
    $drive = $shell.Namespace(17).ParseName($letter + ':')
    if ($drive) { $drive.InvokeVerb('Eject') }
    Start-Sleep -Seconds 3
    $present = Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue
    if (-not $present -or $present.Size -eq 0) {
        Write-Output 'VENTOY_EJECTED=1'
    } else {
        Write-Output 'VENTOY_EJECTED=0'
    }
} catch {
    Write-Output 'VENTOY_EJECTED=0'
}

param([string]$Destino = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $Destino) { $Destino = Join-Path $root 'output/ccg/package-local' }
$package = Join-Path $Destino 'package'
$null = New-Item -ItemType Directory -Force $package
foreach ($file in @('folder-registro-peso','card-capturar-peso','activity-capturar-peso','implementation-guide','library-registro-peso')) {
    $resource = Get-Content "$root/data/ccg/$file.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($resource.resourceType -eq 'Library') {
        $resource.content[0].data = [Convert]::ToBase64String([IO.File]::ReadAllBytes("$root/cql/RegistroPesoCCG.cql"))
    }
    $json = $resource | ConvertTo-Json -Depth 60
    [IO.File]::WriteAllText((Join-Path $package "$($resource.resourceType)-$($resource.id).json"), $json, (New-Object Text.UTF8Encoding $false))
}
$manifest = @{
    name='local.ccg.registro-peso'; version='0.1.0'; type='fhir.ig'; license='CC0-1.0'
    title='Piloto CCG de registro de peso'; description='Piloto local experimental, sin declaracion de conformidad completa IHE CCG'
    canonical='http://example.org/fhir/ImplementationGuide/ccg-registro-peso'
    fhirVersions=@('4.0.1'); dependencies=@{'hl7.fhir.r4.core'='4.0.1'}
}
[IO.File]::WriteAllText((Join-Path $package 'package.json'), ($manifest | ConvertTo-Json -Depth 20), (New-Object Text.UTF8Encoding $false))
$archive = Join-Path $Destino 'local.ccg.registro-peso-0.1.0.tgz'
& tar -czf $archive -C $Destino package
if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear el paquete con tar.' }
Write-Host "Paquete local creado: $archive. No se publico en ningun registro."

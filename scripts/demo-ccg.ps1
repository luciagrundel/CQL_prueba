param(
    [string]$BaseUrl = 'http://localhost:8080/fhir',
    [switch]$SoloCargar,
    [int]$EsperaSegundos = 240
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$BaseUrl = $BaseUrl.TrimEnd('/')
$out = Join-Path $root 'output/ccg'
$null = New-Item -ItemType Directory -Force $out
function Save-Json($Name, $Value) {
    $Value | ConvertTo-Json -Depth 80 | Set-Content (Join-Path $out "$Name.json") -Encoding UTF8
}
function Send-Fhir($Method, $Path, $Value) {
    $json = $Value | ConvertTo-Json -Depth 80
    try {
        Invoke-RestMethod -Method $Method -Uri "$BaseUrl/$Path" -Headers @{Accept='application/fhir+json'} `
            -ContentType 'application/fhir+json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 120
    } catch {
        if ($_.ErrorDetails.Message) { $_.ErrorDetails.Message | Set-Content "$out/ultimo-error.txt" -Encoding UTF8 }
        throw
    }
}
function Put-Resource($Resource) {
    $null = Send-Fhir PUT "$($Resource.resourceType)/$($Resource.id)" $Resource
}
function New-Context($Id, $Birth, $Status) {
    $patient = @{resourceType='Patient'; id=$Id; name=@(@{text="Paciente ficticio $Id"})}
    if ($Birth) { $patient.birthDate = $Birth }
    $entries = @(
        @{fullUrl="$BaseUrl/Patient/$Id"; resource=$patient},
        @{fullUrl="$BaseUrl/Encounter/ccg-$Id"; resource=@{
            resourceType='Encounter'; id="ccg-$Id"; status='in-progress'
            class=@{system='http://terminology.hl7.org/CodeSystem/v3-ActCode'; code='AMB'}
            subject=@{reference="Patient/$Id"}; period=@{start='2025-12-15T10:00:00-03:00'}
        }}
    )
    if ($Status) {
        $entries += @{fullUrl="$BaseUrl/Observation/$Id-peso"; resource=@{
            resourceType='Observation'; id="$Id-peso"; status=$Status
            code=@{coding=@(@{system='http://loinc.org'; code='29463-7'})}
            subject=@{reference="Patient/$Id"}; effectiveDateTime='2025-12-01'
            valueQuantity=@{value=70; system='http://unitsofmeasure.org'; code='kg'; unit='kg'}
        }}
    }
    return @{resourceType='Bundle'; type='collection'; entry=$entries}
}
function Apply-Context($Label, $Id, $Context, $Expected) {
    $request = @{resourceType='Parameters'; parameter=@(
        @{name='subject'; valueString="Patient/$Id"},
        @{name='encounter'; valueString="Encounter/ccg-$Id"},
        @{name='useServerData'; valueBoolean=$false},
        @{name='data'; resource=$Context}
    )}
    Save-Json "$Label-request" $request
    $result = Send-Fhir POST 'PlanDefinition/ccg-folder-peso/$apply' $request
    Save-Json "$Label-response" $result
    # Recorrer tanto CarePlan/contained (HAPI) como Bundle (CPG STU2), sin alterar la respuesta.
    $queue = New-Object System.Collections.Queue
    $queue.Enqueue($result)
    $tasks = @()
    while ($queue.Count -gt 0) {
        $resource = $queue.Dequeue()
        if ($resource.resourceType -eq 'OperationOutcome') {
            foreach ($issue in $resource.issue) {
                if ($issue.severity -in @('error','fatal')) { throw "$Label : $($issue.diagnostics)" }
            }
        }
        if ($resource.resourceType -eq 'Task') { $tasks += $resource }
        foreach ($contained in $resource.contained) { if ($contained) { $queue.Enqueue($contained) } }
        foreach ($entry in $resource.entry) { if ($entry.resource) { $queue.Enqueue($entry.resource) } }
    }
    if ($tasks.Count -ne $Expected) { throw "$Label : esperadas $Expected Task, recibidas $($tasks.Count). Ver $out" }
    foreach ($task in $tasks) {
        if ($task.for.reference -ne "Patient/$Id") { throw "$Label : Task asociada a otro paciente" }
        if ($task.instantiatesUri -ne 'http://example.org/fhir/PlanDefinition/ccg-card-peso|0.1.0') { throw "$Label : falta trazabilidad de CARD" }
        if ($task.intent -notin @('proposal','option')) { throw "$Label : la solicitud debe ser una propuesta" }
        if (-not @($task.code.coding | Where-Object { $_.code -eq 'collect-information' -and $_.system -eq 'http://hl7.org/fhir/uv/cpg/CodeSystem/cpg-activity-type-cs' }).Count) { throw "$Label : codigo de Task inesperado" }
    }
    Write-Host "OK $Label : $Expected propuestas; respuesta $($result.resourceType)"
    return $tasks
}

$deadline = (Get-Date).AddSeconds($EsperaSegundos)
Save-Json 'verificacion' @{fecha=(Get-Date).ToString('o'); resultado='EN_CURSO'; version='0.1.0'}
do {
    try {
        $metadata = Invoke-RestMethod "$BaseUrl/metadata" -TimeoutSec 5
        if ($metadata.resourceType -eq 'CapabilityStatement') { break }
    } catch { }
    if ((Get-Date) -ge $deadline) { throw "HAPI no esta listo en $BaseUrl. Ejecuta docker compose up -d" }
    Start-Sleep -Seconds 3
} while ($true)

$source = [IO.File]::ReadAllText("$root/cql/RegistroPesoCCG.cql")
$library = @{
    resourceType='Library'; id='ccg-registro-peso'; url='http://example.org/fhir/Library/RegistroPesoCCG'
    name='RegistroPesoCCG'; version='0.1.0'; status='draft'; experimental=$true
    type=@{coding=@(@{system='http://terminology.hl7.org/CodeSystem/library-type'; code='logic-library'})}
    content=@(@{contentType='text/cql'; data=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($source))})
}
$library | ConvertTo-Json -Depth 50 | Set-Content "$root/data/ccg/library-registro-peso.json" -Encoding UTF8
Put-Resource $library
foreach ($file in @('activity-capturar-peso','card-capturar-peso','folder-registro-peso')) {
    Put-Resource (Get-Content "$root/data/ccg/$file.json" -Raw -Encoding UTF8 | ConvertFrom-Json)
}
if ($SoloCargar) { Write-Host 'Library, actividad, CARD y Folder cargados.'; return }

# IDs nuevos por ejecucion: las resoluciones anteriores no contaminan la prueba.
$run = [Guid]::NewGuid().ToString('N').Substring(0,8)
$ana = "ccg-ana-$run"; $bruno = "ccg-bruno-$run"; $carla = "ccg-carla-$run"
$missing = "ccg-sin-edad-$run"; $rejectId = "ccg-rechazo-$run"
$null = Apply-Context 'ana' $ana (New-Context $ana '1990-01-01' 'final') 0
$null = Apply-Context 'bruno' $bruno (New-Context $bruno '2010-06-15' 'final') 0
$null = Apply-Context 'sin-nacimiento' $missing (New-Context $missing '' '') 0
$context = New-Context $carla '1985-05-20' 'preliminary'
$tasks = @(Apply-Context 'carla-antes' $carla $context 1)

# Performer: simula completar la captura, guarda la tarea y el dato resultante.
$observation = @{
    resourceType='Observation'; id="$carla-peso-confirmado"; status='final'
    code=@{coding=@(@{system='http://loinc.org'; code='29463-7'})}
    subject=@{reference="Patient/$carla"}; encounter=@{reference="Encounter/ccg-$carla"}
    effectiveDateTime='2025-12-15T10:05:00-03:00'
    valueQuantity=@{value=70; unit='kg'; system='http://unitsofmeasure.org'; code='kg'}
}
$completed = $tasks[0]
$completed.id = "$carla-captura"
$completed.status = 'completed'
$completed | Add-Member -NotePropertyName output -NotePropertyValue @(@{
    type=@{text='Peso registrado'}; valueReference=@{reference="Observation/$($observation.id)"}
}) -Force
$context.entry += @{fullUrl="$BaseUrl/Observation/$($observation.id)"; resource=$observation}
$context.entry += @{fullUrl="$BaseUrl/Task/$($completed.id)"; resource=$completed}
$null = Apply-Context 'carla-despues' $carla $context 0

$rejectedContext = New-Context $rejectId '1985-05-20' ''
$rejectedTasks = @(Apply-Context 'rechazo-antes' $rejectId $rejectedContext 1)
$rejected = $rejectedTasks[0]
$rejected.id = "$rejectId-captura"
$rejected.status = 'rejected'
$rejected | Add-Member -NotePropertyName encounter -NotePropertyValue @{reference="Encounter/ccg-$rejectId"} -Force
$rejected | Add-Member -NotePropertyName statusReason -NotePropertyValue @{text='Rechazo simulado durante este encuentro'} -Force
$rejectedContext.entry += @{fullUrl="$BaseUrl/Task/$($rejected.id)"; resource=$rejected}
$null = Apply-Context 'rechazo-despues' $rejectId $rejectedContext 0
Save-Json 'verificacion' @{fecha=(Get-Date).ToString('o'); modo='solo-bundle'; casos=7; resultado='OK'; version='0.1.0'; ids=@($ana,$bruno,$carla,$missing,$rejectId)}
Write-Host "Siete escenarios CCG verificados. Evidencia en $out"

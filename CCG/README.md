# Piloto CCG: completar el registro de peso

Este modulo reutiliza HAPI FHIR v8.12.0-1 y CQL. Implementa un Folder que
referencia una CARD, una Library y una ActivityDefinition que genera una Task.
Es una demostracion tecnica con pacientes ficticios, no una guia clinica aprobada.

## Ejecutar

Desde la raiz del proyecto, con Docker Desktop iniciado:

```powershell
docker compose up -d
powershell -ExecutionPolicy Bypass -File .\scripts\demo-ccg.ps1
```

No necesita ejecutar demo.ps1 ni cargar los pacientes originales. El script espera
HAPI, carga cuatro artefactos de conocimiento y verifica siete escenarios reales:

| Caso | Task esperadas |
|---|---:|
| Ana adulta con peso final | 0 |
| Bruno menor | 0 |
| Paciente sin nacimiento | 0 |
| Carla adulta con peso preliminar | 1 |
| Carla despues de registrar peso final y completar Task | 0 |
| Adulta sin peso, antes del rechazo | 1 |
| Mismo encuentro despues de rechazar Task | 0 |

Las fechas son fijas: edad al 2025-01-01 y pesos durante 2025. La regla exige
Observation final, LOINC 29463-7, effectiveDateTime en el periodo y cantidad positiva
con sistema UCUM y codigo kg. No admite effectivePeriod, otras unidades ni estados
corrected/amended en esta version. No estima si los datos recibidos son completos.
La ausencia de nacimiento no confirma elegibilidad.

Cada ejecucion usa IDs distintos. Los datos de paciente viajan exclusivamente en
`Parameters.data`, con Patient y Encounter, y `useServerData=false`. No se guardan
en HAPI: el script simula el Performer actualizando el Bundle y vuelve a ejecutar
`PlanDefinition/ccg-folder-peso/$apply`. Solo se persiste el conocimiento; las
Task y Observation del loop son transitorias y quedan en los archivos de evidencia.
No hay una interfaz de usuario: aceptacion y rechazo son ramas simuladas del script.

La resolucion por rechazo se representa por Task.status=rejected, motivo,
instantiatesUri de la CARD y referencia al encuentro. La convencion local de ID del
encuentro es `ccg-` + Patient.id; cambiar ese convenio requiere cambiar la regla.
El rechazo no significa que exista un peso final y no resuelve otros encuentros.
No se deben reutilizar estas convenciones de laboratorio como modelo productivo.

## Evidencia y uso manual

`output/ccg/` contiene cada request y respuesta sin transformar, ademas de
`verificacion.json`, que solo se escribe al pasar todos los casos. Revisar su fecha
para distinguir una ejecucion previa. Los errores del motor incluidos en
OperationOutcome tambien hacen fallar el script, aunque HTTP sea exitoso.

Para repetir una peticion, cargar primero los artefactos con `-SoloCargar` y usar:

```powershell
$body = [IO.File]::ReadAllText((Join-Path $PWD 'output/ccg/carla-antes-request.json'))
Invoke-RestMethod -Method Post `
  -Uri 'http://localhost:8080/fhir/PlanDefinition/ccg-folder-peso/$apply' `
  -ContentType 'application/fhir+json; charset=utf-8' `
  -Body ([Text.Encoding]::UTF8.GetBytes($body)) | ConvertTo-Json -Depth 80
```

Despues de cambiar CQL, ejecutar nuevamente demo-ccg.ps1. Si HAPI conserva una
traduccion anterior, reiniciar el contenedor y recargar. El reinicio elimina todos
los recursos del laboratorio porque H2 esta en memoria.

## Paquete local

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\empaquetar-ccg.ps1
```

Produce `output/ccg/package-local/local.ccg.registro-peso-0.1.0.tgz` con manifest,
ImplementationGuide, Folder, CARD, actividad y Library con CQL embebido actualizado.
No requiere publicar ni contactar un registro NPM. No incluye datos de paciente.
No sustituye la compilacion y validacion de un IG con el paquete oficial de IHE.

## Alcance de compatibilidad

Probado en HAPI: resolucion Folder -> CARD -> ActivityDefinition, ejecucion CQL
sobre Bundle sin datos de paciente en servidor, generacion de Task con trazabilidad
a la CARD mediante instantiatesUri, y reevaluacion tras resultado o rechazo.

HAPI devuelve CarePlan con recursos contenidos. El script acepta esa estructura y
tambien puede recorrer Bundles, pero conserva siempre la respuesta original.
No convierte CarePlan a Bundle ni afirma implementar el contrato CPG STU2 completo.
Combinar el mismo paciente en servidor y Bundle produjo un error de multiples
elementos en este HAPI; por eso el piloto usa exclusivamente el contexto enviado.

Pendiente para reclamar conformidad IHE CCG: Data-In/IPS y Patient Plans completos,
perfiles Collect Information/QuestionnaireTask y Resulting Data normativos,
validacion con ihe.qrph.ccg#1.0.0, contrato de respuesta QRPH-64, auditoria BALP,
transacciones de repositorio QRPH-61/62/63 y seguridad de despliegue. Los recursos
no declaran meta.profile de CCG porque esa conformidad aun no se ha validado.

Referencias normativas:
- https://profiles.ihe.net/QRPH/CCG/CCG_v2_x4.html
- https://profiles.ihe.net/QRPH/CCG/artifacts.html
- https://profiles.ihe.net/QRPH/CCG/ActivityDefinition-activity-example-collectinformation-ad.html
- https://hl7.org/fhir/uv/cpg/STU2/OperationDefinition-cpg-plandefinition-apply.html
